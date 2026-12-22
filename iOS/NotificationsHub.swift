@preconcurrency import UserNotifications
import SwiftUI

// MARK: - MK24 (147): one budget for every notification, with priorities (iOS keeps only 64)

@MainActor
enum NotificationBudget {
    static let limit = 60   // a little under iOS's 64, for the rest timer and one-offs

    /// Higher keeps. Prefixes are the identifiers each scheduler uses.
    static func priority(_ id: String) -> Int {
        // MK24.2: More Training's timer alerts are timers too. Unlisted, they ranked 30 and were the first to go
        // (before Sergeant Cluck) whenever a long program pushed the total past the limit.
        let table: [(String, Int)] = [
            ("gymforge.rest", 100), ("gymforge.preview", 100), ("gymforge.mt.int.", 95), ("gymforge.mt.stamina", 95),
            ("gymforge.mt.limit", 90), ("gymforge.sleep", 90), ("gymforge.wake", 90), ("gymforge.bed", 90),
            ("gymforge.mt.train", 60), ("gymforge.mt.daily", 60), ("gymforge.mt.", 55), ("gymforge.fullbackup", 55),
            ("gymforge.reminder", 55),
            ("dayfold.timer", 85), ("dayfold.step", 80), ("dayfold.home", 80), ("gymforge.weighin", 75), ("dayfold.", 70),
            ("gymnudge.", 65), ("brief.", 60), ("gymforge.protein", 50), ("gymforge.review", 50), ("gymforge.recap", 45),
            ("gymforge.cluck.m", 15), ("gymforge.cluck", 40), ("health.import", 35), ("gymforge.quote", 10),
        ]
        return table.first { id.hasPrefix($0.0) }?.1 ?? 30
    }

    private static var pendingRun: Task<Void, Never>?

    /// After the schedulers have had a moment to add theirs.
    static func enforceSoon() {
        guard !Demo.isOn else { return }
        pendingRun?.cancel()
        pendingRun = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            await enforce()
        }
    }

    static func fireDate(_ request: UNNotificationRequest) -> Date? {
        (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
            ?? (request.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
    }

    static func repeats(_ request: UNNotificationRequest) -> Bool {
        (request.trigger as? UNCalendarNotificationTrigger)?.repeats == true
            || (request.trigger as? UNTimeIntervalNotificationTrigger)?.repeats == true
    }

    static func enforce() async {
        let center = UNUserNotificationCenter.current()
        var pending = await center.pendingNotificationRequests()
        // Quiet hours and the at-work window: low-priority ones are dropped, the rest wait until it's over.
        let windows = QuietHours.windows
        var removed: [String] = []
        if !windows.isEmpty {
            for request in pending {
                let p = priority(request.identifier)
                // A repeating reminder (weekly backup, monthly import) can't be moved once without losing its
                // repeat, and removing it would switch it off for good. Those are left as they are.
                guard p < 80, !repeats(request), let fire = fireDate(request), QuietHours.isQuiet(fire, windows: windows) else { continue }
                if p >= 45, let content = request.content.mutableCopy() as? UNMutableNotificationContent {
                    let moved = QuietWindow.firstFree(after: fire, windows: windows)
                    let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: moved)
                    try? await center.add(UNNotificationRequest(identifier: request.identifier, content: content,
                                                                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
                } else {
                    removed.append(request.identifier)
                }
            }
            center.removePendingNotificationRequests(withIdentifiers: removed)
            pending = await center.pendingNotificationRequests()
        }
        // Over the limit: keep the most important, soonest first. Repeating reminders (wind-down, the weekly
        // backup, the monthly Health import) are never removed: they're only planned again when their setting
        // changes, so dropping one would switch it off for good (MK24.2).
        guard pending.count > limit else { return }
        let repeating = pending.filter(repeats)
        let ranked = pending.filter { !repeats($0) }.sorted {
            let a = priority($0.identifier), b = priority($1.identifier)
            if a != b { return a > b }
            return (fireDate($0) ?? .distantFuture) < (fireDate($1) ?? .distantFuture)
        }
        center.removePendingNotificationRequests(withIdentifiers: ranked.dropFirst(max(limit - repeating.count, 0)).map(\.identifier))
    }
}

/// MK24 (145): quiet hours, and an at-work / in-class window (fixed times, or your calendar).
@MainActor
enum QuietHours {
    static let quietKey = "quiet.night", workKey = "quiet.work", calendarKey = "quiet.calendar"

    static func load(_ key: String) -> QuietWindow? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(QuietWindow.self, from: data)
    }

    static func save(_ window: QuietWindow?, _ key: String) {
        UserDefaults.standard.set(window.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
        NotificationBudget.enforceSoon()
    }

    static var windows: [QuietWindow] { [load(quietKey), load(workKey)].compactMap { $0 } }

    static var useCalendar: Bool {
        get { UserDefaults.standard.bool(forKey: calendarKey) }
        set { UserDefaults.standard.set(newValue, forKey: calendarKey) }
    }

    static let busyWords = ["work", "shift", "class", "lecture", "tutorial", "lab", "seminar", "meeting", "exam"]

    static func isQuiet(_ date: Date, windows: [QuietWindow]) -> Bool {
        if windows.contains(where: { $0.contains(date) }) { return true }
        guard useCalendar else { return false }
        return DayAgenda.events(on: date).contains { event in
            !event.allDay && event.start <= date && event.end > date
                && event.title.lowercased().split { !$0.isLetter }.contains { busyWords.contains(String($0)) }
        }
    }
}

// MARK: - MK24 (143, 144): every notification on one page. MK28: the only one (the check and the workout reminder had
// pages of their own).

struct NotificationsHubView: View {
    @EnvironmentObject private var store: PhoneAppStore
    @Environment(\.openURL) private var openURL
    @State private var settings: UNNotificationSettings?
    @State private var alarms = TimerAlarm.permission
    @State private var sent = false
    @State private var pending: [UNNotificationRequest] = []
    @State private var quiet = QuietHours.load(QuietHours.quietKey)
    @State private var work = QuietHours.load(QuietHours.workKey)
    @State private var useCalendar = QuietHours.useCalendar
    @AppStorage("protein.nags") private var proteinOn = true
    @State private var quotesOn = QuoteSettings.notify
    @State private var weighInOn = WeighInReminder.enabled
    @State private var tick = 0
    /// Only "Reset all times" rebuilds the pickers. Rebuilding on every change closed the wheel mid-scroll.
    @State private var resetTick = 0

    var body: some View {
        Form {
            status
            YourDaySettingsSection()

            Section {
                row(store.profile.cluckEnabled ? "Monthly report is ready" : "Workout reminders and monthly report",
                    isOn: Binding(get: { store.profile.reminders }, set: { v in Task { await store.setReminders(enabled: v) } }),
                    preview: store.profile.cluckEnabled ? ("Your report is ready", "Workouts, PRs, strength gained and body trends.")
                        : ("Time to train", "You're one session behind this week."))
                if store.profile.reminders, !store.profile.cluckEnabled {
                    DatePicker("Workout reminder at", selection: reminderTime, displayedComponents: .hourAndMinute).font(.subheadline)
                }
            } footer: {
                Text(store.profile.cluckEnabled ? "On the 1st. Sergeant Cluck does the reminding while he's on."
                     : "When you're falling behind your weekly goal or have had 2+ days off, in your coach style, and on the 1st when last month's report is ready.")
            }

            Section {
                row("Weigh-in", isOn: Binding(get: { weighInOn }, set: { weighInOn = $0; WeighInReminder.enabled = $0
                    WeighInReminder.reschedule(weighIns: store.extras.weighIns) }), preview: ("Weigh-in", "Log your weight and body fat for the week."))
                timeRow(NotificationTimes.weighIn) { WeighInReminder.reschedule(weighIns: store.extras.weighIns) }
            } header: {
                Text("Weigh-in")
            }

            Section {
                row("Protein nags", isOn: $proteinOn, preview: ("Protein check", "60 g to go by dinner."))
                ForEach(NotificationTimes.protein) { slot in timeRow(slot) { ProteinNotifier.reschedule(store: store) } }
            } header: {
                Text("Protein")
            } footer: {
                Text("A nag only comes if you're behind at that time; log protein and they reschedule. The + buttons on it log straight away.")
            }

            Section {
                if store.profile.cluckEnabled {
                    ForEach(NotificationTimes.cluck) { slot in timeRow(slot) { store.rescheduleReminders() } }
                    if let next = nextCluck {
                        LabeledContent("Next", value: next.formatted(.dateTime.weekday(.abbreviated).hour().minute())).font(.subheadline)
                    }
                    Button("Preview") { preview("🪖 Sergeant Cluck", "Still no session today. The bar isn't going to lift itself.") }
                } else {
                    Text("Off. Turn him on in Settings → Training and coach.").font(.subheadline).foregroundStyle(.secondary)
                }
            } header: {
                Text("Sergeant Cluck")
            } footer: {
                Text("Nudges when you're down to 1 or 0 spare rest days, in order through the evening.")
            }

            Section {
                row("Quotes", isOn: Binding(get: { quotesOn }, set: { quotesOn = $0; QuoteSettings.notify = $0; QuoteNotifier.reschedule() }),
                    preview: ("Discipline", "Motivation gets you started; habit keeps you going."))
                ForEach(NotificationTimes.quotes) { slot in timeRow(slot) { QuoteNotifier.reschedule() } }
                NavigationLink("Topics, tone and the quote widget") { MotivationSettingsView() }
            } header: {
                Text("Quotes")
            }

            Section {
                NavigationLink("Routine reminders and follow-ups") { DayfoldSettingsView() }
                NavigationLink("Bedtime and wake-up") { SleepScheduleView() }
            } header: {
                Text("Routine and sleep")
            } footer: {
                Text("Steps can also have their own time, a timer or a \"when I get home\" reminder (Routine → Edit → a step → Extras).")
            }

            Section {
                windowRows("Quiet hours", $quiet, key: QuietHours.quietKey, defaultWindow: QuietWindow(start: 22 * 60 + 30, end: 6 * 60 + 30))
            } footer: {
                Text("Nothing but timers, bedtime and steps you set yourself. Quotes and motivation are skipped; the rest wait until it's over.")
            }
            Section {
                windowRows("At work or in class", $work, key: QuietHours.workKey,
                           defaultWindow: QuietWindow(start: 9 * 60, end: 17 * 60, weekdays: [2, 3, 4, 5, 6]))
                Toggle("Also when my calendar says work, class or a lecture", isOn: Binding(get: { useCalendar }, set: {
                    useCalendar = $0
                    QuietHours.useCalendar = $0
                    NotificationBudget.enforceSoon()
                }))
                .disabled(!DayAgenda.enabled)
            } footer: {
                Text(DayAgenda.enabled ? "The calendar check uses events named work, shift, class, lecture, tutorial, lab or meeting."
                     : "Turn on \"Show my calendar on Today\" (Your day) to use your calendar here too.")
            }

            Section {
                Button("Reset all times to the defaults") {
                    NotificationTimes.reset(NotificationTimes.cluck + NotificationTimes.quotes + NotificationTimes.protein + [NotificationTimes.weighIn])
                    tick += 1
                    resetTick += 1
                    Task { await store.appBecameActive() }
                }
            }
        }
        .navigationTitle("Notifications")
        .task(id: tick) { await refresh() }
        .onChange(of: proteinOn) { _, _ in ProteinNotifier.reschedule(store: store) }
    }

    private var groups: [(String, Int)] {
        let names: [(String, String)] = [("dayfold.", "Routine"), ("gymforge.cluck", "Sergeant Cluck"), ("gymforge.protein", "Protein"),
                                         ("gymforge.quote", "Quotes"), ("brief.", "Morning brief"), ("gymnudge.", "Training nudge"),
                                         ("gymforge.weighin", "Weigh-in"), ("gymforge.sleep", "Bedtime"), ("gymforge.wake", "Wake-up")]
        var counts: [String: Int] = [:]
        for request in pending {
            let name = names.first { request.identifier.hasPrefix($0.0) }?.1 ?? "Other"
            counts[name, default: 0] += 1
        }
        return counts.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    private func refresh() async {
        try? await Task.sleep(nanoseconds: 600_000_000)
        settings = await UNUserNotificationCenter.current().notificationSettings()
        pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        alarms = TimerAlarm.permission
    }

    /// Whether they can arrive at all, and what's coming.
    private var status: some View {
        Section {
            LabeledContent("Notifications", value: permission)
            if let settings, settings.authorizationStatus == .authorized {
                let off = [("banners", settings.alertSetting), ("Lock Screen", settings.lockScreenSetting), ("sounds", settings.soundSetting)]
                    .filter { $0.1 == .disabled }.map(\.0)
                if !off.isEmpty {
                    Label("Turned off in the iPhone's Settings: \(off.joined(separator: ", "))", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            LabeledContent("Timer alarms", value: alarmText)
            switch settings?.authorizationStatus {
            case .denied?:
                Button("Open iPhone Settings") { open(UIApplication.openNotificationSettingsURLString) }
            case .notDetermined?:
                Button("Allow notifications") { Task { await store.ensureNotifications(); store.rescheduleReminders(); tick += 1 } }
            default:
                Button(sent ? "Sent: lock the iPhone, it comes in 5 seconds" : "Send a test") { sendTest() }
            }
            if alarms == .notAsked { Button("Allow timer alarms") { Task { _ = await TimerAlarm.allowed(); alarms = TimerAlarm.permission } } }
            if alarms == .denied { Button("Allow timer alarms in iPhone Settings") { open(UIApplication.openSettingsURLString) } }
            DisclosureGroup("\(pending.count) planned") {
                ForEach(groups, id: \.0) { group in
                    LabeledContent(group.0, value: "\(group.1)").font(.subheadline)
                }
                Button("Plan them all again") {
                    Task {
                        await store.appBecameActive()
                        tick += 1
                    }
                }
            }
        } footer: {
            Text("iOS holds 64 at a time; quotes and Sergeant Cluck's motivation make way first. In a Focus (Sleep, Work), Splitday has to be an allowed app. With the iPhone locked and your Watch on, they go to the Watch.")
        }
    }

    private var permission: String {
        switch settings?.authorizationStatus {
        case .authorized?: return "Allowed"
        case .provisional?: return "Delivered quietly"
        case .ephemeral?: return "Temporary"
        case .denied?: return "Not allowed"
        case .notDetermined?: return "Not asked yet"
        default: return "Checking…"
        }
    }

    private var alarmText: String {
        switch alarms {
        case .allowed: return "Allowed"
        case .denied: return "Not allowed"
        case .notAsked: return "Asked with your first timer"
        case .needsUpdate: return "Needs iOS 26.1"
        }
    }

    /// Sergeant Cluck's next nag (his motivation and Sunday recap aren't nags).
    private var nextCluck: Date? {
        pending.filter { id in id.identifier.hasPrefix("gymforge.cluck.") && !["m.", "recap", "reply"].contains { id.identifier.hasPrefix("gymforge.cluck." + $0) } }
            .compactMap(NotificationBudget.fireDate).min()
    }

    private func open(_ link: String) {
        if let url = URL(string: link) { openURL(url) }
    }

    private func sendTest() {
        preview("🪖 Sergeant Cluck", "Test received. Now go to the gym.", after: 5)
        sent = true
    }

    private var reminderTime: Binding<Date> {
        minutesBinding((store.profile.reminderHour ?? 17) * 60 + (store.profile.reminderMinute ?? 30)) { minutes in
            var profile = store.profile
            profile.reminderHour = minutes / 60
            profile.reminderMinute = minutes % 60
            store.setProfile(profile)
        }
    }

    private func row(_ title: String, isOn: Binding<Bool>, preview sample: (title: String, body: String)) -> some View {
        HStack {
            Toggle(title, isOn: isOn)
            Button { preview(sample.title, sample.body) } label: { Image(systemName: "eye") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Preview \(title)")
        }
    }

    private func timeRow(_ slot: NotificationTimes.Slot, changed: @escaping () -> Void) -> some View {
        DatePicker(slot.title, selection: Binding(
            get: { Calendar.current.date(byAdding: .minute, value: NotificationTimes.minutes(slot), to: Calendar.current.startOfDay(for: .now)) ?? .now },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                NotificationTimes.set(slot, (c.hour ?? 0) * 60 + (c.minute ?? 0))
                changed()
                tick += 1
            }
        ), displayedComponents: .hourAndMinute)
        .font(.subheadline)
        .id("\(slot.key)-\(resetTick)")
    }

    @ViewBuilder
    private func windowRows(_ title: String, _ window: Binding<QuietWindow?>, key: String, defaultWindow: QuietWindow) -> some View {
        Toggle(title, isOn: Binding(get: { window.wrappedValue != nil }, set: { on in
            window.wrappedValue = on ? defaultWindow : nil
            QuietHours.save(window.wrappedValue, key)
        }))
        if let current = window.wrappedValue {
            DatePicker("From", selection: minutesBinding(current.start) { var w = current; w.start = $0; window.wrappedValue = w; QuietHours.save(w, key) },
                       displayedComponents: .hourAndMinute)
            DatePicker("Until", selection: minutesBinding(current.end) { var w = current; w.end = $0; window.wrappedValue = w; QuietHours.save(w, key) },
                       displayedComponents: .hourAndMinute)
            if current.weekdays.count < 7 || key == QuietHours.workKey {
                HStack(spacing: 4) {
                    ForEach(1...7, id: \.self) { day in
                        let on = current.weekdays.contains(day)
                        Button(String(Calendar.current.veryShortWeekdaySymbols[day - 1])) {
                            var w = current
                            if on { w.weekdays.remove(day) } else { w.weekdays.insert(day) }
                            window.wrappedValue = w
                            QuietHours.save(w, key)
                        }
                        .buttonStyle(.bordered)
                        .tint(on ? .accentColor : .gray)
                    }
                }
            }
        }
    }

    private func minutesBinding(_ minutes: Int, _ set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding(get: { Calendar.current.date(byAdding: .minute, value: minutes, to: Calendar.current.startOfDay(for: .now)) ?? .now },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); set((c.hour ?? 0) * 60 + (c.minute ?? 0)) })
    }

    private func preview(_ title: String, _ body: String, after seconds: TimeInterval = 3) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "gymforge.preview.\(UUID().uuidString)", content: content,
                                                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)))
        Haptics.tap()
    }
}
