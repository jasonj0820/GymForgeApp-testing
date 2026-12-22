import SwiftUI
@preconcurrency import UserNotifications

/// Running step timers. MK28: they're saved, ring like an alarm (`TimerAlarm`), and tick their step when they're done.
/// They used to live in memory and end with a notification that any tick, or opening the app, deleted.
@MainActor
final class StepTimers: ObservableObject {
    static let shared = StepTimers()
    private static let key = "dayfold.timers"

    @Published private(set) var timers: [StepTimer] {
        didSet { if !Demo.isOn { UserDefaults.standard.set(try? JSONEncoder().encode(timers), forKey: Self.key) } }
    }
    /// Ticks the step. Set by the app at launch.
    var onDone: (StepTimer) -> Void = { _ in }
    /// One started or went away: the step's own reminder doesn't come while it's running.
    var onChange: () -> Void = {}
    private var nextCheck: Task<Void, Never>?

    private init() {
        let saved = Demo.isOn ? nil : UserDefaults.standard.data(forKey: Self.key)
        timers = saved.flatMap { try? JSONDecoder().decode([StepTimer].self, from: $0) } ?? []
    }

    func timer(for taskID: UUID) -> StepTimer? { timers.first { $0.taskID == taskID } }

    /// Finished once its alarm is set.
    @discardableResult
    func start(_ task: RoutineTask, minutes: Int) -> Task<Void, Never>? {
        guard timer(for: task.id) == nil else { return nil }
        let timer = StepTimer(taskID: task.id, title: task.title, minutes: minutes)
        timers.append(timer)
        planNotification(timer)
        checkAtNextEnd()
        onChange()
        Haptics.tap()
        return ring(timer)
    }

    func pause(_ timer: StepTimer) {
        TimerAlarm.pause(timer.alarmID)
        change(timer) { $0.pause(at: .now) }
    }

    func resume(_ timer: StepTimer) {
        guard let now = change(timer, { $0.resume(at: .now) }), !TimerAlarm.resume(now.alarmID) else { return }
        ring(now)
    }

    /// Five more minutes, while it's running or once it's up.
    func addTime(_ timer: StepTimer) {
        if TimerAlarm.states()?[timer.alarmID] == .ringing, TimerAlarm.ringAgain(timer.alarmID) {
            change(timer) { $0.again(TimerAlarm.again, at: .now) }
            return
        }
        // A running alarm can't be made longer: a new one takes over.
        TimerAlarm.cancel(timer.alarmID)
        guard let longer = change(timer, { $0.alarmID = UUID(); $0.rings = false; $0.add(TimerAlarm.again, at: .now) }),
              longer.paused == nil else { return }
        ring(longer)
    }

    /// Stops it without ticking the step.
    func cancel(_ timer: StepTimer) {
        TimerAlarm.cancel(timer.alarmID)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID(timer)])
        if timer.rings { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notificationID(timer)]) }
        timers.removeAll { $0.id == timer.id }
        checkAtNextEnd()
        onChange()
    }

    func finish(_ timer: StepTimer) {
        cancel(timer)
        onDone(timer)
        Haptics.success()
    }

    /// The alarm's own buttons, and the ones on its Lock Screen card.
    func press(_ action: TimerAlarmIntent.Action, alarmID: UUID) {
        guard let timer = timers.first(where: { $0.alarmID == alarmID }) else { return }
        switch action {
        case .done: finish(timer)
        case .pause: pause(timer)
        case .resume: resume(timer)
        case .again: change(timer) { $0.again(TimerAlarm.again, at: .now) }   // iOS has restarted the countdown itself
        }
    }

    /// Lines the saved timers up with what really happened: buttons pressed while the app was closed, time that ran out.
    func sync(now: Date = .now) {
        guard let alarms = TimerAlarm.states() else { return }
        for timer in timers {
            switch alarms[timer.alarmID] {
            case .ringing?:
                objectWillChange.send()   // its card says the time's up
                if !timer.isUp(at: now) { change(timer) { $0.paused = nil; $0.end = now } }
            case .paused?:
                if timer.paused == nil { change(timer) { $0.pause(at: now) } }
            case .counting?:
                if timer.paused != nil { change(timer) { $0.resume(at: now) } }
                // "5 more min" on the alarm (a few seconds late is just the alarm starting to ring).
                if timer.isUp(at: now.addingTimeInterval(-10)) { change(timer) { $0.again(TimerAlarm.again, at: now) } }
            case nil:
                if timer.isUp(at: now) { finish(timer) }
                // Its alarm is gone before its time, and no button of ours did that: set it again.
                else if timer.rings, timer.paused == nil, let again = change(timer, { $0.rings = false }) { ring(again) }
            }
        }
        checkAtNextEnd()
    }

    @discardableResult
    private func change(_ timer: StepTimer, _ edit: (inout StepTimer) -> Void) -> StepTimer? {
        guard let index = timers.firstIndex(where: { $0.id == timer.id }) else { return nil }
        var copy = timers[index]
        edit(&copy)
        guard copy != timers[index] else { return copy }
        timers[index] = copy
        planNotification(copy)
        checkAtNextEnd()
        return copy
    }

    @discardableResult
    private func ring(_ timer: StepTimer) -> Task<Void, Never> {
        Task {
            guard await TimerAlarm.start(timer.alarmID, title: timer.title, until: timer.end) else { return }
            // Stopped, paused or replaced while the alarm was being set (the first time, iOS asks for permission).
            guard let now = timers.first(where: { $0.alarmID == timer.alarmID }), now.end == timer.end, now.paused == nil else {
                TimerAlarm.cancel(timer.alarmID)
                return
            }
            change(now) { $0.rings = true }
        }
    }

    /// Without an alarm this is how it ends. With one it's the backup (see `TimerAlarm.backup`); stopping the alarm takes it away.
    private func planNotification(_ timer: StepTimer) {
        guard !Demo.isOn else { return }
        let center = UNUserNotificationCenter.current()
        guard timer.paused == nil, !timer.isUp(at: .now) else {
            center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID(timer)])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "\(timer.title): time's up"
        content.body = "Tap Done to tick it off."
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.categoryIdentifier = "dayfold.step"
        content.userInfo = ["taskID": timer.taskID.uuidString, "routine": RoutineKind.daily.rawValue]
        center.add(UNNotificationRequest(identifier: Self.notificationID(timer), content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: timer.left(at: .now) + (timer.rings ? TimerAlarm.backup : 0.1), repeats: false)))
    }

    private static func notificationID(_ timer: StepTimer) -> String { "dayfold.timer.\(timer.taskID.uuidString)" }

    /// While the app is open: look again when the next one runs out.
    private func checkAtNextEnd() {
        nextCheck?.cancel()
        guard let end = timers.filter({ $0.paused == nil && $0.end > .now }).map(\.end).min() else { return }
        nextCheck = Task {
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow + 1.5))   // after the alarm or notification has fired
            if !Task.isCancelled { sync() }
        }
    }
}

// MARK: - Views

/// On Today and Routine while a step's timer is running.
struct StepTimerCard: View {
    @ObservedObject private var timers = StepTimers.shared

    var body: some View {
        if !timers.timers.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(timers.timers) { row($0) }
                if TimerAlarm.permission == .denied {
                    Button("Alarms are off for Splitday, so this ends with a normal notification. Turn them on in Settings to make it ring.") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .font(.caption)
                    .multilineTextAlignment(.leading)
                }
            }
            .card()
        }
    }

    private func row(_ timer: StepTimer) -> some View {
        let up = timer.isUp(at: .now)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(timer.title, systemImage: "timer").font(.subheadline.weight(.semibold)).lineLimit(2)
                Spacer()
                StepTimerClock(timer: timer).font(.title2.bold().monospacedDigit()).foregroundStyle(up ? Color.orange : Color.primary)
            }
            if !up {
                if let paused = timer.paused {
                    ProgressView(value: min(max(1 - paused / timer.seconds, 0), 1)).tint(.gray)
                } else {
                    ProgressView(timerInterval: timer.end.addingTimeInterval(-timer.seconds)...timer.end, countsDown: false) {} currentValueLabel: {}
                        .tint(.orange)
                }
            }
            HStack(spacing: 8) {
                Button { StepTimers.shared.finish(timer) } label: {
                    Label("Done", systemImage: "checkmark").foregroundStyle(up ? Color.green : Color.primary).frame(maxWidth: .infinity)
                }
                if !up {
                    Button {
                        if timer.paused == nil { StepTimers.shared.pause(timer) } else { StepTimers.shared.resume(timer) }
                    } label: {
                        Label(timer.paused == nil ? "Pause" : "Resume", systemImage: timer.paused == nil ? "pause.fill" : "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                }
                Button { StepTimers.shared.addTime(timer) } label: { Text("+5 min").frame(maxWidth: .infinity) }
                Button { StepTimers.shared.cancel(timer) } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Cancel the timer")
            }
            .buttonStyle(.quiet)
            .font(.subheadline)
            .lineLimit(1)
        }
    }
}

/// The time left, or "Time's up".
struct StepTimerClock: View {
    let timer: StepTimer

    var body: some View {
        if let paused = timer.paused {
            Text(MTTimerAttributes.clock(paused))
        } else if timer.isUp(at: .now) {
            Text("Time's up")
        } else {
            Text(timerInterval: min(Date.now, timer.end)...timer.end, countsDown: true)
        }
    }
}

/// Next to a step: starts its timer, then shows the time left (tap for pause, more time or cancel).
struct StepTimerButton: View {
    let task: RoutineTask
    let minutes: Int
    @ObservedObject private var timers = StepTimers.shared

    var body: some View {
        if let timer = timers.timer(for: task.id) {
            Menu {
                Button { timers.finish(timer) } label: { Label("Done", systemImage: "checkmark") }
                if timer.paused != nil {
                    Button { timers.resume(timer) } label: { Label("Resume", systemImage: "play.fill") }
                } else if !timer.isUp(at: .now) {
                    Button { timers.pause(timer) } label: { Label("Pause", systemImage: "pause.fill") }
                }
                Button { timers.addTime(timer) } label: { Label("5 more minutes", systemImage: "plus") }
                Button(role: .destructive) { timers.cancel(timer) } label: { Label("Cancel the timer", systemImage: "xmark") }
            } label: {
                StepTimerClock(timer: timer).font(.caption.monospacedDigit().bold()).frame(minWidth: 48)
            }
            .buttonStyle(.bordered)
            .tint(.orange)
            .accessibilityLabel("Timer running")
        } else {
            Button { timers.start(task, minutes: minutes) } label: {
                Label(minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes) min", systemImage: "timer").font(.caption.weight(.semibold))
            }
            .buttonStyle(.quiet)
            .controlSize(.small)
            .accessibilityLabel("Start a \(minutes)-minute timer")
        }
    }
}
