import SwiftUI
#if canImport(AlarmKit)
import AlarmKit
#endif

/// MK28: rings like the Clock app's timer, through silent mode and Focus, until it's stopped (AlarmKit, iOS 26.1).
/// Where that isn't possible (an older iOS, or alarms turned off for Splitday) it says no, and the timer ends with a
/// notification instead.
@MainActor
enum TimerAlarm {
    enum State { case counting, paused, ringing }
    enum Permission { case allowed, denied, notAsked, needsUpdate }

    /// "5 more min" on a ringing timer.
    static let again: TimeInterval = 5 * 60
    /// iOS sometimes rings late on an iPhone that's been locked for a while. The backup notification comes this long
    /// after a timer's end and wakes it.
    static let backup: TimeInterval = 10

    static var permission: Permission {
        #if canImport(AlarmKit)
        if #available(iOS 26.1, *) {
            switch AlarmManager.shared.authorizationState {
            case .authorized: return .allowed
            case .denied: return .denied
            default: return .notAsked
            }
        }
        #endif
        return .needsUpdate
    }

    /// Asks the first time.
    static func allowed() async -> Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.1, *), !Demo.isOn {
            return (try? await AlarmManager.shared.requestAuthorization()) == .authorized
        }
        #endif
        return false
    }

    /// A countdown that rings when it's over, with a card on the Lock Screen and in the Dynamic Island meanwhile.
    static func start(_ id: UUID, title: String, until end: Date) async -> Bool {
        guard await allowed(), end.timeIntervalSinceNow > 1 else { return false }
        #if canImport(AlarmKit)
        if #available(iOS 26.1, *) {
            func button(_ text: LocalizedStringResource, _ icon: String) -> AlarmButton {
                AlarmButton(text: text, textColor: .white, systemImageName: icon)
            }
            let presentation = AlarmPresentation(
                alert: AlarmPresentation.Alert(title: "\(title): time's up", secondaryButton: button("5 more min", "plus"),
                                               secondaryButtonBehavior: .countdown),
                countdown: AlarmPresentation.Countdown(title: "\(title)", pauseButton: button("Pause", "pause.fill")),
                paused: AlarmPresentation.Paused(title: "\(title)", resumeButton: button("Resume", "play.fill")))
            return await schedule(id, AlarmManager.AlarmConfiguration(
                countdownDuration: Alarm.CountdownDuration(preAlert: end.timeIntervalSinceNow, postAlert: again),
                attributes: AlarmAttributes(presentation: presentation, metadata: TimerAlarmMetadata(title: title), tintColor: .orange),
                stopIntent: TimerAlarmIntent(.done, id), secondaryIntent: TimerAlarmIntent(.again, id)))
        }
        #endif
        return false
    }

    private static var lastRing: Task<Void, Never>?

    /// Just rings at a set time (the rest timer, More Training); nil takes it away. Handled in order, so changing it
    /// twice in a row can't leave the older one behind.
    static func ring(_ id: UUID, title: String = "Timer", at date: Date?) {
        #if canImport(AlarmKit)
        guard #available(iOS 26.1, *), !Demo.isOn else { return }
        let previous = lastRing
        lastRing = Task {
            await previous?.value
            cancel(id)
            guard let date, await allowed(), date.timeIntervalSinceNow > 1 else { return }
            let presentation = AlarmPresentation(alert: AlarmPresentation.Alert(title: "\(title)"))
            _ = await schedule(id, AlarmManager.AlarmConfiguration(
                schedule: .fixed(date),
                attributes: AlarmAttributes(presentation: presentation, metadata: TimerAlarmMetadata(title: title), tintColor: .orange),
                stopIntent: TimerAlarmIntent(.done, id)))
        }
        #endif
    }

    /// Every `ring` so far has been handed to iOS. An alarm's button waits for this: iOS may suspend the app right after.
    static func settled() async { await lastRing?.value }

    static func pause(_ id: UUID) {
        #if canImport(AlarmKit)
        if #available(iOS 26.1, *) { try? AlarmManager.shared.pause(id: id) }
        #endif
    }

    /// false: there's no such alarm any more.
    static func resume(_ id: UUID) -> Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.1, *) { return (try? AlarmManager.shared.resume(id: id)) != nil }
        #endif
        return false
    }

    /// "5 more min" on a ringing alarm, from inside the app. false: it isn't ringing.
    static func ringAgain(_ id: UUID) -> Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.1, *) { return (try? AlarmManager.shared.countdown(id: id)) != nil }
        #endif
        return false
    }

    /// Ringing or not.
    static func cancel(_ id: UUID) {
        #if canImport(AlarmKit)
        if #available(iOS 26.1, *) {
            try? AlarmManager.shared.stop(id: id)
            try? AlarmManager.shared.cancel(id: id)
        }
        #endif
    }

    /// What iOS says about every alarm of ours that isn't finished (none where there are no alarms). nil: it couldn't say.
    static func states() -> [UUID: State]? {
        #if canImport(AlarmKit)
        if #available(iOS 26.1, *), !Demo.isOn {
            guard let alarms = try? AlarmManager.shared.alarms else { return nil }
            return Dictionary(alarms.map { alarm -> (UUID, State) in
                switch alarm.state {
                case .alerting: return (alarm.id, .ringing)
                case .paused: return (alarm.id, .paused)
                default: return (alarm.id, .counting)
                }
            }, uniquingKeysWith: { first, _ in first })
        }
        #endif
        return [:]
    }

    /// Calls back whenever one starts, stops, pauses or rings. Once, at launch.
    static func observe(_ changed: @escaping @MainActor () -> Void) {
        #if canImport(AlarmKit)
        guard #available(iOS 26.1, *), !Demo.isOn else { return }
        Task { @MainActor in
            for await _ in AlarmManager.shared.alarmUpdates { changed() }
        }
        #endif
    }

    #if canImport(AlarmKit)
    @available(iOS 26.1, *)
    private static func schedule(_ id: UUID, _ configuration: AlarmManager.AlarmConfiguration<TimerAlarmMetadata>) async -> Bool {
        do {
            _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
            AlarmTest.log("set \(id.uuidString.suffix(2))")
            return true
        } catch {
            AlarmTest.log("couldn't set \(id.uuidString.suffix(2)): \(error)")
            AppLog.error("Timer", "The alarm couldn't be set, so the timer ends with a notification: \(error.localizedDescription)")
            return false
        }
    }
    #endif
}
