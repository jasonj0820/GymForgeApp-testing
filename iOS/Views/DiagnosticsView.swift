import SwiftUI
import UIKit
import UserNotifications
import WidgetKit

/// MK23: one page that says what this install can and can't do, and what went wrong lately.
/// "Copy report" puts it all on the clipboard to paste into a chat.
struct DiagnosticsView: View {
    @EnvironmentObject private var store: PhoneAppStore
    @State private var pending = 0
    @State private var permission = "Checking…"
    @State private var entries = AppLog.entries
    @State private var copied = false
    @State private var showUsage = false

    var body: some View {
        Form {
            Section("This build") {
                LabeledContent("Version", value: BuildInfo.summary)
                LabeledContent("iOS", value: UIDevice.current.systemVersion)
                NavigationLink("What's new") { WhatsNewView() }
            }

            Section {
                row("Data file", store.saveProblem == nil ? "Saving normally" : "Not saving", ok: store.saveProblem == nil)
                if let problem = store.saveProblem {
                    Text(problem).font(.footnote).foregroundStyle(.red)
                }
                LabeledContent("Workouts / routines", value: "\(store.workoutLogs.count) / \(store.routines.count)")
                LabeledContent("Data file size", value: store.dataFileSize)
                row("Files backup", BackupStatus.filesLine, ok: BackupStatus.filesOK)
                row("Safety copies on this iPhone", "\(SafetyCopy.all.count)", ok: true)
                row("Full export (with More Training)", BackupStatus.exportLine, ok: BackupStatus.exportOK)
            } header: {
                Text("Your data")
            }

            Section {
                row("Widget storage", SharedGroup.status, ok: SharedGroup.id != nil)
                row("Notifications", permission, ok: permission == "Allowed")
                row("Planned notifications", "\(pending) of 64", ok: pending < 60)
                row("Apple Health", Capabilities.healthLine(store), ok: Capabilities.healthWorks(store))
                row("Apple Watch", store.watchBridge.statusText, ok: store.watchBridge.lastError == nil)
                row("Heart rate from the Watch", Capabilities.watchHeartRateLine(store), ok: Capabilities.watchHeartRateWorks(store))
                if !Capabilities.healthWorks(store) {
                    row("Health through Shortcuts", HealthBridge.last.map { "Last " + $0.date.formatted(.relative(presentation: .named)) } ?? "Not set up",
                        ok: HealthBridge.last.map { Date().timeIntervalSince($0.date) < 3 * 86_400 } ?? false)
                }
            } header: {
                Text("What this install can do")
            } footer: {
                Text("Everything here works in a build run from Xcode. Sideloading tools usually remove Apple Health.")
            }

            Section {
                if entries.isEmpty {
                    Text("Nothing has gone wrong.").foregroundStyle(.secondary)
                }
                ForEach(entries.reversed()) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(entry.area) · \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(entry.message).font(.footnote)
                    }
                }
                if !entries.isEmpty {
                    Button("Clear", role: .destructive) { AppLog.clear() }
                }
            } header: {
                Text("Recent problems")
            }

            Section {
                DisclosureGroup("Screens you open", isExpanded: $showUsage) {
                    let counts = Usage.counts.sorted { $0.value > $1.value }
                    if counts.isEmpty {
                        Text("Nothing counted yet.").foregroundStyle(.secondary)
                    }
                    ForEach(counts, id: \.key) { item in
                        LabeledContent(item.key, value: "\(item.value)")
                    }
                    if !counts.isEmpty {
                        Button("Reset counts", role: .destructive) { Usage.reset(); showUsage = false }
                    }
                }
            } footer: {
                Text("Counted on this iPhone only\(Usage.since.map { ", since " + $0.formatted(date: .abbreviated, time: .omitted) } ?? ""). Nothing is sent anywhere. It's in the report below so we can see what's worth keeping.")
            }

            Section {
                Button {
                    UIPasteboard.general.string = report
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy report", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            } footer: {
                Text("The report has the lines above and nothing from More Training.")
            }
        }
        .navigationTitle("Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: AppLog.changed)) { _ in entries = AppLog.entries }
    }

    private func row(_ title: String, _ value: String, ok: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? .green : .orange)
                .font(.footnote)
            Text(title)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func refresh() async {
        let center = UNUserNotificationCenter.current()
        pending = await center.pendingNotificationRequests().count
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: permission = "Allowed"
        case .denied: permission = "Turned off in iPhone Settings"
        case .notDetermined: permission = "Not asked yet"
        @unknown default: permission = "Unknown"
        }
    }

    private var report: String {
        var lines = [
            "Splitday \(BuildInfo.summary) · iOS \(UIDevice.current.systemVersion)",
            "Data: \(store.saveProblem.map { "NOT SAVING (\($0))" } ?? "saving normally") · \(store.workoutLogs.count) workouts · \(store.routines.count) routines · \(store.dataFileSize)",
            "Files backup: \(BackupStatus.filesLine)",
            "Full export: \(BackupStatus.exportLine)",
            "Safety copies: \(SafetyCopy.all.count)",
            "Widget storage: \(SharedGroup.status)",
            "Notifications: \(permission) · \(pending) of 64 planned",
            "Apple Health: \(Capabilities.healthLine(store))",
            "Apple Watch: \(store.watchBridge.statusText)"
        ]
        let problems = entries.suffix(12)
        lines.append(problems.isEmpty ? "Recent problems: none" : "Recent problems:")
        for entry in problems {
            lines.append("- \(entry.date.formatted(date: .numeric, time: .shortened)) \(entry.area): \(entry.message)")
        }
        let counts = Usage.counts.sorted { $0.value > $1.value }
        if !counts.isEmpty {
            lines.append("Screens opened: " + counts.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }
}

/// What this install can really do. A build run from Xcode has all of it (MK29); sideloading tools strip Apple Health,
/// and then the app says so plainly instead of offering buttons that do nothing.
@MainActor
enum Capabilities {
    /// Health answered with data, or at least without an error.
    static func healthWorks(_ store: PhoneAppStore) -> Bool {
        store.healthKit.authorizationError == nil && store.healthKit.hasRequestedAuthorization
    }

    static func healthLine(_ store: PhoneAppStore) -> String {
        if let error = store.healthKit.authorizationError { return "Not available (\(error))" }
        return store.healthKit.hasRequestedAuthorization ? "Connected" : "Not asked yet"
    }

    /// MK24: the Watch app has its own Health access. If workouts it ran came back with a heart rate,
    /// that access works on this install even when the iPhone's doesn't.
    static func watchHeartRateWorks(_ store: PhoneAppStore) -> Bool {
        store.workoutLogs.contains { ($0.averageHeartRateBPM ?? 0) > 0 && Date().timeIntervalSince($0.startedAt) < 30 * 86_400 }
    }

    static func watchHeartRateLine(_ store: PhoneAppStore) -> String {
        guard let last = store.workoutLogs.filter({ ($0.averageHeartRateBPM ?? 0) > 0 }).max(by: { $0.startedAt < $1.startedAt }) else {
            return "Never seen: start a workout from the Watch to test"
        }
        return "Working · last " + last.startedAt.formatted(.relative(presentation: .named))
    }
}

// MARK: - What's new

/// MK23: shown once the first time a new build opens, and from Settings → Diagnostics.
struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss
    /// Shown as a sheet (with a Done button) the first time; pushed from Diagnostics otherwise.
    var asSheet = false

    static let seenKey = "whatsnew.seenBuild"
    /// The version these notes were written for. MK24.3: the sheet comes back when the notes change, not on
    /// every new version name (so a small update doesn't show the same notes twice).
    static let notesVersion = "MK29"
    /// True when these notes haven't been shown yet.
    static var isDue: Bool {
        guard !Demo.isOn else { return false }
        let seen = UserDefaults.standard.string(forKey: seenKey)
        return seen != notesVersion
    }
    static func markSeen() { UserDefaults.standard.set(notesVersion, forKey: seenKey) }

    struct Note: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let text: String
    }

    static let notes: [Note] = [
        Note(icon: "link", title: "One exercise, every routine",
             text: "The same exercise on Back Day and Back 1 goes on from the same last weight, however you typed it. Change its weight step, rest or notes in one and the others follow. When you add an exercise, the ones you have come first."),
        Note(icon: "bed.double", title: "Your coach's brief when you tap Start",
             text: "What day it is, whether you're rested, and what that changes. Under 6 hours' sleep, low recovery, a big night, or a muscle that's still tired: one set less for every muscle. Or do them all anyway."),
        Note(icon: "heart", title: "Quotes: best version of you, for her",
             text: "A new quote category, on from the start. Choose your categories in Settings → Notifications → Topics, tone and the quote widget."),
        Note(icon: "bubble.left.and.text.bubble.right", title: "One coach, one thing at a time",
             text: "It tells you what matters most now and suggests one change. Before a session: the main lift and why. Between sets: how that one went and what's next. On Sunday: how the week was. When sessions are being missed it's about the next one, never about training harder."),
        Note(icon: "arrow.up.forward", title: "Weights that hold",
             text: "A lift goes up once you can keep it there, and a last set to failure no longer holds it back. Two weeks off: same as last time. Three or more: a bit lighter."),
        Note(icon: "arrow.triangle.2.circlepath", title: "Smith bench counts toward your bench",
             text: "Do a lift on other kit and the first session sets the conversion: 60 kg there = your usual 50. Records and Progress carry on from there. Change it in the workout, the summary or on the lift's page."),
        Note(icon: "questionmark.circle", title: "100 kg? You usually do 50",
             text: "A weight far above your usual asks first: count it, leave it out of your progress, or fix the number."),
        Note(icon: "heart.text.square", title: "Apple Health, directly",
             text: "Last night's sleep, your weight and body fat, resting heart rate and HRV come in by themselves, also while Splitday is closed. On your weigh-in day the scale's reading is saved as the weigh-in. You can delete the Splitday Health Shortcut and its automations."),
        Note(icon: "figure.strengthtraining.traditional", title: "Workouts go to Health",
             text: "The Watch saves its own, with heart rate. A workout done without it is now saved from the iPhone, with calories estimated at 5 a minute."),
        Note(icon: "applewatch", title: "Apple Watch",
             text: "The Watch app installs together with this version: log sets from your wrist, see your heart rate and calories, and record runs.")
    ]

    var body: some View {
        List {
            Section {
                ForEach(Self.notes) { note in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: note.icon).font(.title3).foregroundStyle(.tint).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.title).font(.headline)
                            Text(note.text).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text(BuildInfo.summary)
            }
        }
        .navigationTitle("What's new")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if asSheet {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onAppear { Self.markSeen() }
    }
}

// MARK: - Demo screens

/// MK23: `-demo YES -screen <name>` opens one screen directly, so a picture of it can be taken.
/// A name ending in "-end" shows the bottom of the page.
struct DemoRoot: View {
    @EnvironmentObject private var store: PhoneAppStore
    let screen: String

    static let tabs = ["today", "workouts", "routine", "progress", "body"]
    /// Today, with something going on.
    static let todays = ["tired", "brief", "workout", "grip", "kit", "outlier", "lockin", "timer", "rest", "done"]

    /// Tonight if it's Friday, else the next Friday.
    static var comingFriday: Date {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
            .first { cal.component(.weekday, from: $0) == 6 } ?? today
    }

    var body: some View {
        let atEnd = screen.hasSuffix("-end")
        let name = atEnd ? String(screen.dropLast(4)) : screen
        Group {
            if Self.tabs.contains(name) || Self.todays.contains(name) {
                RootTabView(startTab: Self.tabs.contains(name) ? name : "today")
                    .task {
                        if name == "lockin" { store.demoLockIn() }   // MK24.7
                        if name == "timer" { StepTimers.shared.start(.retainer(order: 0), minutes: 60) }   // MK28
                        if name == "rest" { store.restToday(reason: nil) }
                        if name == "done", var log = store.sortedLogs.first(where: \.countsAsTraining) {
                            let length = log.duration
                            log.id = UUID()
                            log.isManual = true
                            log.endedAt = .now
                            log.startedAt = .now.addingTimeInterval(-length)
                            store.saveCorrectedWorkout(log)
                        }
                        // MK29.2: Start opens the brief, "Not now" goes back to Today ("tired"), "Let's go" opens the workout.
                        if name == "tired" || name == "brief" { store.demoShortNight() }
                        if ["tired", "brief", "workout", "grip"].contains(name), let routine = store.routines.first {
                            await store.startWorkout(routine)
                            if name != "brief" { try? await Task.sleep(for: .seconds(1)) }
                            if name == "tired" { store.startBrief = nil }
                            if name == "workout" || name == "grip" { await store.startWorkout(routine, briefed: true) }
                        }
                        // MK24.6: a different grip today, to show "its own weight" and Same weight.
                        if name == "grip", let item = store.activeWorkout?.currentItem { store.setVariation("Wide grip", for: item) }
                        // MK29: a lift on other kit, between sets; and a weight that's far off.
                        if name == "kit" || name == "outlier" {
                            store.demoOtherKit()
                            await store.startWorkout(SeedData.homeChest1, briefed: true)
                            if let target = store.activeWorkout?.currentItem.map({ store.prefill(for: $0) }) {
                                store.completeSetOnPhone(weightKg: name == "kit" ? target.weightKg : 2 * target.weightKg, reps: target.reps, rir: 2)
                            }
                        }
                    }
            } else if name == "lockinsummary" {
                Color.clear.task { store.demoLockIn() }
                    .overlay { if let lock = store.lockIn { LockInSummaryView(lockIn: lock) } }
            } else if name == "liftkit" || name == "link", let smith = SeedData.homeChest1.exercises.first?.exercise {
                // MK29: the usual lift's page with the other kit on it, and changing the conversion.
                Group {
                    if store.liftLinks.isEmpty { Color.clear.task { store.demoOtherKit() } }
                    else if name == "link" { LiftLinkSheet(exercise: smith) }
                    else { NavigationStack { LiftDetailView(exercise: smith, range: .threeMonths) } }
                }
            } else if name == "nightout" || name == "nightouts" {
                // MK24.5: the night-out planner has its own navigation: the coming Friday, or the list of nights.
                NightOutPlanner(night: name == "nightout" ? Self.comingFriday : nil)
            } else {
                NavigationStack { pushed(name) }
            }
        }
        .defaultScrollAnchor(atEnd ? .bottom : nil)
        .task {
            // A List ignores the anchor: scroll it ourselves (again as its rows get their real heights).
            for _ in 0..<(atEnd ? 6 : 0) {
                try? await Task.sleep(for: .milliseconds(600))
                Self.scrollListToEnd()
            }
        }
    }

    private static func scrollListToEnd() {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        var views: [UIView] = windows
        while let view = views.popLast() {
            if let list = view as? UICollectionView, list.window != nil {
                let end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
                if end > 0 { list.setContentOffset(CGPoint(x: 0, y: end), animated: false) }
            }
            views += view.subviews
        }
    }

    @ViewBuilder
    private func pushed(_ name: String) -> some View {
        switch name {
        case "settings": SettingsView()
        case "settings-you": SettingsYouPage()
        case "settings-training": SettingsTrainingPage()
        case "settings-sounds": SettingsSoundsPage()
        case "settings-data": SettingsDataPage()
        case "settings-health": SettingsHealthPage().onAppear { store.healthKit.hasRequestedAuthorization = true }   // MK29: connected
        case "notifications": NotificationsHubView()
        case "diagnostics": DiagnosticsView()
        case "whatsnew": WhatsNewView()
        case "coach": CoachView()
        case "sunday": SundayResetView()
        case "history": HistoryView()
        case "nutrition": NutritionView()
        case "recovery": RecoveryView()
        case "plan": WeekPlanView()
        case "review": WeeklyReviewView()
        case "month": MonthlyReportView()
        case "preview":
            if let routine = store.routines.first { SessionPreviewView(routine: routine).onAppear { store.demoShortNight(sore: true) } }   // MK29.2
        case "same", "same-exercise", "same-add":
            // MK29.3: Back 1 goes on from Back Day's pulldown; its settings; and adding one you have.
            if let back = store.routines.first(where: { $0.name == "Back 1" }), let lift = back.exercises.first?.exercise, lift.notes != nil {
                if name == "same" { SessionPreviewView(routine: back) }
                else if name == "same-exercise" { ExerciseEditorView(exercise: lift) { _ in } }
                else { ExercisePickerSheet(title: "Add exercise", suggestions: []) { _, _ in } }
            } else {
                Color.clear.task { store.demoSamePulldown() }
            }
        case "lift":
            if let exercise = store.progressExercises.first(where: { $0.name == "Leg Press" }) ?? store.progressExercises.first {
                LiftDetailView(exercise: exercise, range: .threeMonths)
            }
        default:
            ContentUnavailableView("No demo screen called \"\(name)\"", systemImage: "questionmark.square.dashed")
        }
    }
}
