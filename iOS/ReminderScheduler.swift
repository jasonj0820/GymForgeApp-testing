import Foundation
import UserNotifications

/// Local notifications: falling behind the weekly goal, too many days off, monthly report, rest finished.
@MainActor
enum ReminderScheduler {
    private static let reminderIDs = (0..<7).map { "gymforge.reminder.\($0)" }
    private static let reportID = "gymforge.report"
    private static let restID = "gymforge.rest"

    static func requestPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        default:
            guard !Demo.isOn else { return false }   // demo pictures: no system prompt
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        }
    }

    static func reschedule(profile: UserProfile, logs: [WorkoutLog], weeklyGoal: Int, now: Date = .now) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: reminderIDs + [reportID])
        guard profile.reminders else { return }

        let calendar = Calendar.current
        let hour = profile.reminderHour ?? 17
        let minute = profile.reminderMinute ?? 30
        let goal = max(weeklyGoal, 1)
        let lastWorkout = logs.map(\.startedAt).max()

        // Sergeant Cluck handles "you're behind" nags when he's on, so skip these.
        for offset in 0..<(profile.cluckEnabled ? 0 : 7) {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                  let fire = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                  fire > now,
                  let week = calendar.mondayFirst.dateInterval(of: .weekOfYear, for: day) else { continue }
            if logs.contains(where: { calendar.isDate($0.startedAt, inSameDayAs: day) }) { continue }

            let done = logs.filter { $0.startedAt >= week.start && $0.startedAt < fire }.count
            let remaining = goal - done
            guard remaining > 0 else { continue }
            let daysLeft = max(1, calendar.dateComponents([.day], from: day, to: week.end).day ?? 1)
            let daysOff = lastWorkout.map { calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: day).day ?? 0 } ?? 99
            guard remaining >= daysLeft || daysOff >= 2 else { continue }

            let content = UNMutableNotificationContent()
            content.title = remaining >= daysLeft ? "\(done)/\(goal) workouts this week" : "\(daysOff) days since your last workout"
            content.body = message(style: profile.coachStyle, done: done, goal: goal, remaining: remaining, daysLeft: daysLeft, daysOff: daysOff)
            content.sound = .default
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            center.add(UNNotificationRequest(identifier: reminderIDs[offset], content: content, trigger: trigger))
        }

        // Monthly report on the 1st at 9:00.
        if let thisMonth = calendar.dateInterval(of: .month, for: now),
           let fire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: thisMonth.end) {
            let formatter = DateFormatter()
            formatter.dateFormat = "LLLL"
            let content = UNMutableNotificationContent()
            content.title = "Your \(formatter.string(from: thisMonth.start)) report is ready"
            content.body = "Workouts, PRs, strength gained and body trends: Progress → Monthly report."
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            center.add(UNNotificationRequest(identifier: reportID, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
        }
    }

    static func message(style: CoachStyle, done: Int, goal: Int, remaining: Int, daysLeft: Int, daysOff: Int) -> String {
        let tight = remaining >= daysLeft
        switch style {
        case .pushMe:
            return tight ? "\(remaining) to go and \(daysLeft) day\(daysLeft == 1 ? "" : "s") left. No excuses — train today." : "\(daysOff) days off. Get back in today."
        case .motivating:
            return tight ? "One workout today keeps your week on track. You've got this!" : "A session today gets your momentum back."
        case .analytical:
            return "Week: \(done)/\(goal) (\(GFFormat.percent(Double(done) / Double(goal)))). \(remaining) needed in \(daysLeft) day\(daysLeft == 1 ? "" : "s")."
        case .supportive:
            return tight ? "Even a short session today counts. Be kind to yourself." : "Whenever you're ready, a light session is a great way back."
        case .heartbreak:
            return tight ? "Don't text her. Train. \(remaining) to go." : "\(daysOff) days off. She's not waiting for you — neither should your goals."
        case .hardTruth:
            return tight ? "\(remaining) sessions, \(daysLeft) day\(daysLeft == 1 ? "" : "s"). Excuses don't build anything. Go." : "\(daysOff) days off. Comfort is winning. Take it back today."
        }
    }

    /// iPhone notification when rest ends (only used when the Watch isn't there to buzz).
    static func scheduleRestEnd(at date: Date, nextExercise: String) {
        guard !(restAlarmSet && restAlarmEnd == date) else { return }   // the alarm says it
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [restID])
        let interval = date.timeIntervalSinceNow
        guard interval > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest finished"
        content.body = "Next: \(nextExercise)"
        // Locked iPhone: the chime / ding plays as the notification sound (the spoken part needs GymForge open).
        content.sound = RestSound.mode.fileName.map { UNNotificationSound(named: UNNotificationSoundName($0)) } ?? .default
        center.add(UNNotificationRequest(identifier: restID, content: content,
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)))
        if UserDefaults.standard.bool(forKey: restAlarmKey) { setRestAlarm(date, title: "Rest's over: \(nextExercise)") }
    }

    static func cancelRestEnd() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [restID])
        setRestAlarm(nil)
    }

    // MK28: rest can ring like an alarm instead (Settings → Sounds and workout; off unless you turn it on).
    static let restAlarmKey = "rest.alarm"
    private static let restAlarmID = UUID(uuidString: "5F117000-0000-4000-8000-0000000000A1")!
    private static var restAlarmEnd: Date?
    private static var restAlarmSet = false

    private static func setRestAlarm(_ end: Date?, title: String = "") {
        guard end != restAlarmEnd else { return }
        restAlarmEnd = end
        restAlarmSet = false
        // A moment after the sound inside the app, which takes the alarm away when the app is on screen.
        TimerAlarm.ring(restAlarmID, title: title, at: end?.addingTimeInterval(2)) {
            guard restAlarmEnd == end else { return }
            restAlarmSet = true
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [restID])
        }
    }
}

/// MK20.2: "Sunday weigh-in" at 9:00am every Sunday you haven't logged one yet (the next 4 Sundays,
/// replanned each time the app opens). Tapping it opens the weigh-in sheet.
/// MK20.7: 4 Sundays, not 8 — iOS only keeps 64 pending notifications per app and a long More Training
/// program can use 40 of them.
@MainActor
enum WeighInReminder {
    static let enabledKey = "weighin.remind"
    private static let planned = 4
    /// All 8 old slots are cleared so reminders planned by an earlier build don't linger.
    private static let ids = (0..<8).map { "gymforge.weighin.\($0)" }
    /// MK24 (144): 9:00 unless changed in Settings → Notifications.
    static var hour: Int { NotificationTimes.minutes(NotificationTimes.weighIn) / 60 }
    static var minute: Int { NotificationTimes.minutes(NotificationTimes.weighIn) % 60 }

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// MK23: set by the store. True when the routine has a Sunday weigh-in step and its reminder is on,
    /// in which case that reminder covers it and this one would be a second ping at the same time.
    @MainActor static var coveredByRoutine: () -> Bool = { false }

    @MainActor
    static func reschedule(weighIns: [WeighIn], now: Date = .now) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard enabled, !coveredByRoutine() else { return }
        let calendar = Calendar.current
        // MK24 (105): your weigh-in day, or every morning.
        let step = WeighIn.daily ? 1 : 7
        var next = WeighIn.daily ? calendar.startOfDay(for: now) : WeighIn.sunday(onOrBefore: now, calendar: calendar)
        var index = 0
        var tries = 0
        while index < planned, tries < 14 {
            tries += 1
            defer { next = calendar.date(byAdding: .day, value: step, to: next) ?? next.addingTimeInterval(Double(step) * 86_400) }
            guard let fire = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: next), fire > now,
                  !weighIns.contains(where: { calendar.isDate($0.date, inSameDayAs: next) }) else { continue }
            let content = UNMutableNotificationContent()
            content.title = WeighIn.daily ? "Morning weigh-in" : "\(WeighIn.dayName) weigh-in"
            content.body = WeighIn.daily ? "Before food, after the bathroom. The weekly average does the rest." : "Log your weight and body fat for the week."
            content.sound = .default
            content.userInfo = ["open": "weighin"]
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            center.add(UNNotificationRequest(identifier: ids[index], content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            index += 1
        }
    }
}
