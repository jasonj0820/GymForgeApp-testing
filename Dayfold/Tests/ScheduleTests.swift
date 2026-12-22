import XCTest
@testable import DayfoldCore

final class ScheduleTests: XCTestCase {
    var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "Australia/Brisbane")!
        return result
    }
    func date(_ value: String) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: value)!
    }
    func task(_ days: Set<Int> = [1], retry: Int = 1, kind: RoutineKind = .weekly) -> RoutineTask {
        RoutineTask(title: "Test", routine: kind, weekdays: days, retryDays: retry, createdAt: date("2026-10-10 12:00"))
    }
    func row(_ task: RoutineTask, _ when: String, _ records: [String: DayfoldCompletion] = [:]) -> TaskOccurrence? {
        ScheduleEngine.occurrence(task, on: date(when), completions: records, calendar: calendar)
    }
    func completed(_ task: RoutineTask, due: String, at: String, done: Bool = true) -> DayfoldCompletion {
        let occurrence = date(due)
        let key = ScheduleEngine.key(task.id, occurrence, calendar: calendar)
        return DayfoldCompletion(id: key, taskID: task.id, occurrence: occurrence, done: done, changedAt: date(at))
    }
    func testSundayTaskNotDueBeforeFirstSunday() {
        XCTAssertNil(row(task(), "2026-10-10 12:00"))
    }
    func testSundayAppearsAndMondayCarriesSameOccurrence() {
        let task = task()
        let sunday = row(task, "2026-10-11 07:00")!
        let monday = row(task, "2026-10-12 07:00")!
        XCTAssertEqual(sunday.due, monday.due)
        XCTAssertFalse(sunday.overdue)
        XCTAssertTrue(monday.overdue)
        XCTAssertTrue(monday.retryToday)
    }
    func testTuesdayCompletionKeepsNextSunday() {
        let task = task()
        let completion = completed(task, due: "2026-10-11 00:00", at: "2026-10-13 07:00")
        let records = [completion.id: completion]
        XCTAssertTrue(row(task, "2026-10-14 07:00", records)!.done)
        let next = row(task, "2026-10-18 07:00", records)!
        XCTAssertFalse(next.done)
        XCTAssertEqual(next.due, date("2026-10-18 00:00"))
    }
    func testTwoDayRetry() {
        let task = task(retry: 2)
        XCTAssertTrue(row(task, "2026-10-11 07:00")!.retryToday)
        XCTAssertFalse(row(task, "2026-10-12 07:00")!.retryToday)
        XCTAssertTrue(row(task, "2026-10-13 07:00")!.retryToday)
    }
    func testMultipleMissedWeeksBecomeOneLatestOccurrence() {
        let task = task()
        let state = DayfoldSnapshot(configuration: DayfoldConfiguration(tasks: [task], routines: []))
        let rows = ScheduleEngine.rows(state, kind: .weekly, now: date("2026-11-02 07:00"), calendar: calendar)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.due, date("2026-11-01 00:00"))
    }
    func testDailyCompletionReturnsTomorrow() {
        let task = task(Set(1...7), kind: .daily)
        let completion = completed(task, due: "2026-10-11 00:00", at: "2026-10-11 22:00")
        XCTAssertTrue(row(task, "2026-10-11 22:00", [completion.id: completion])!.done)
        XCTAssertFalse(row(task, "2026-10-12 22:00", [completion.id: completion])!.done)
    }
    func testPausedAndEmptyScheduleAreHidden() {
        var task = task()
        task.enabled = false
        XCTAssertNil(row(task, "2026-10-11 07:00"))
        task.enabled = true; task.weekdays = []
        XCTAssertNil(row(task, "2026-10-11 07:00"))
    }
    func testUndoPropagatesAndStaleSyncCannotEraseIt() {
        let task = task()
        let done = completed(task, due: "2026-10-11 00:00", at: "2026-10-11 07:00")
        let undo = completed(task, due: "2026-10-11 00:00", at: "2026-10-11 07:01", done: false)
        let merged = ScheduleEngine.merge([done.id: done], [undo.id: undo])
        XCTAssertFalse(merged[done.id]!.done)
        XCTAssertEqual(ScheduleEngine.merge(merged, [done.id: done]), merged)
    }
    func testMergingIndependentOfflineCheckoffsPreservesBoth() {
        let taskA = task(); let taskB = task()
        let a = completed(taskA, due: "2026-10-11 00:00", at: "2026-10-11 07:00")
        let b = completed(taskB, due: "2026-10-11 00:00", at: "2026-10-11 07:02")
        XCTAssertEqual(ScheduleEngine.merge([a.id: a], [b.id: b]).count, 2)
    }
    func testSelectedWeekdaysAndStableOrder() {
        var a = task([2, 4, 6]); a.order = 1
        var b = task([2, 4, 6]); b.order = 0
        let state = DayfoldSnapshot(configuration: DayfoldConfiguration(tasks: [a, b], routines: []))
        let rows = ScheduleEngine.rows(state, kind: .weekly, now: date("2026-10-14 07:00"), calendar: calendar)
        XCTAssertEqual(rows.map(\.task.id), [b.id, a.id])
        XCTAssertEqual(rows[0].due, date("2026-10-14 00:00"))
    }
    func testCalendarDayRetryAcrossDST() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Australia/Sydney")!
        func d(_ day: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: 7))! }
        let task = RoutineTask(title: "DST", routine: .weekly, weekdays: [7], retryDays: 2, createdAt: d(3))
        XCTAssertFalse(ScheduleEngine.occurrence(task, on: d(4), completions: [:], calendar: cal)!.retryToday)
        XCTAssertTrue(ScheduleEngine.occurrence(task, on: d(5), completions: [:], calendar: cal)!.retryToday)
    }
    func monthly(_ day: Int, month: Int = 1, kind: RoutineKind = .monthly, retry: Int = 1) -> RoutineTask {
        RoutineTask(title: "M", routine: kind, monthDay: day, month: month, retryDays: retry, createdAt: date("2026-01-01 12:00"))
    }
    func testMonthlyDueOnDayAndCarriedUntilNext() {
        let task = monthly(15)
        XCTAssertEqual(row(task, "2026-10-14 08:00")!.due, date("2026-09-15 00:00"))
        let due = row(task, "2026-10-15 08:00")!
        XCTAssertEqual(due.due, date("2026-10-15 00:00"))
        XCTAssertFalse(due.overdue)
        XCTAssertTrue(row(task, "2026-10-20 08:00")!.overdue)
    }
    func testMonthly31stClampsToShortMonths() {
        let task = monthly(31)
        XCTAssertEqual(row(task, "2026-02-28 08:00")!.due, date("2026-02-28 00:00"))
        XCTAssertEqual(row(task, "2026-04-30 08:00")!.due, date("2026-04-30 00:00"))
        XCTAssertEqual(row(task, "2026-05-30 08:00")!.due, date("2026-04-30 00:00"))
        XCTAssertEqual(row(task, "2026-03-01 08:00")!.due, date("2026-02-28 00:00"))
    }
    func testMonthlyNotDueBeforeFirstDateAfterCreation() {
        var task = monthly(5)
        task.createdAt = date("2026-10-10 12:00")
        XCTAssertNil(row(task, "2026-10-20 08:00"))
        XCTAssertNotNil(row(task, "2026-11-05 08:00"))
    }
    func testYearlyLatestOccurrenceAndLeapDay() {
        let task = monthly(29, month: 2, kind: .yearly)
        XCTAssertNil(row(task, "2026-02-27 08:00"))
        XCTAssertEqual(row(task, "2026-10-21 08:00")!.due, date("2026-02-28 00:00"))
        XCTAssertEqual(row(task, "2028-03-01 08:00")!.due, date("2028-02-29 00:00"))
    }
    func testDailyIgnoresWeekdays() {
        var task = task(Set(1...7), kind: .daily)
        task.weekdays = []
        XCTAssertEqual(row(task, "2026-10-14 08:00")!.due, date("2026-10-14 00:00"))
    }
    func testLegacyV1FileDecodes() throws {
        let id = UUID()
        let json = """
        {"configuration":{"revision":0,"tasks":[
          {"id":"\(id.uuidString)","title":"Weigh","routine":"morning","weekdays":[1],"retryDays":1,"order":0,"createdAt":0,"enabled":true},
          {"id":"\(UUID().uuidString)","title":"Skin","routine":"bedtime","weekdays":[1,2,3,4,5,6,7],"retryDays":1,"order":0,"createdAt":0,"enabled":true}],
         "routines":[{"kind":"morning","remindersEnabled":true,"hour":7,"minute":0,"weekdayMinutes":{}}]},
         "completions":{}}
        """
        let snap = try JSONDecoder().decode(DayfoldSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snap.configuration.tasks.map(\.routine), [.weekly, .daily])
        XCTAssertEqual(snap.configuration.routines.first?.kind, .daily)
        let again = try JSONDecoder().decode(DayfoldSnapshot.self, from: JSONEncoder().encode(snap))
        XCTAssertEqual(again.configuration, snap.configuration)
    }
    func testStarterIncludesJawRoutine() {
        let tasks = DayfoldConfiguration.initial().tasks
        XCTAssertEqual(tasks.filter { $0.title.hasPrefix("Jaw") }.count, 4)
        XCTAssertEqual(Set(DayfoldConfiguration.initial().routines.map(\.kind)), Set(RoutineKind.allCases))
    }
    func testFollowUpsStopAt9pm() {
        XCTAssertEqual(ScheduleEngine.followUps(after: date("2026-10-26 08:00"), calendar: calendar),
                       [date("2026-10-26 09:00"), date("2026-10-26 11:00")])
        XCTAssertEqual(ScheduleEngine.followUps(after: date("2026-10-26 19:00"), calendar: calendar), [date("2026-10-26 20:00")])
        XCTAssertTrue(ScheduleEngine.followUps(after: date("2026-10-26 21:30"), calendar: calendar).isEmpty)
    }
    func testAbsOncePerWeekOnRestDay() {
        let tue = date("2026-10-27 09:00")
        XCTAssertNil(ScheduleEngine.absTask(completions: [:], restDay: false, now: tue, calendar: calendar))
        let shown = ScheduleEngine.absTask(completions: [:], restDay: true, now: tue, calendar: calendar)!
        XCTAssertNotNil(ScheduleEngine.occurrence(shown, on: tue, completions: [:], calendar: calendar))
        // Done on Tuesday: still listed (as done) on Thursday even though it's a gym day; gone next week.
        let key = ScheduleEngine.key(RoutineTask.absID, date("2026-10-27 00:00"), calendar: calendar)
        let done = [key: DayfoldCompletion(id: key, taskID: RoutineTask.absID, occurrence: date("2026-10-27 00:00"), done: true, changedAt: tue)]
        let thu = date("2026-10-29 09:00")
        let kept = ScheduleEngine.absTask(completions: done, restDay: false, now: thu, calendar: calendar)!
        XCTAssertTrue(ScheduleEngine.occurrence(kept, on: thu, completions: done, calendar: calendar)!.done)
        XCTAssertNil(ScheduleEngine.absTask(completions: done, restDay: false, now: date("2026-11-03 09:00"), calendar: calendar))
    }

    // MK24: streaks, skips, stats, next due, ready-made sets, old files.
    func testStreakSkipAndStats() {
        let daily = task(kind: .daily)
        var records: [String: DayfoldCompletion] = [:]
        for day in ["2026-10-10", "2026-10-11", "2026-10-12", "2026-10-14"] {
            let c = completed(daily, due: day + " 00:00", at: day + " 20:00")
            records[c.id] = c
        }
        let skipDue = date("2026-10-15 00:00")
        let skipKey = ScheduleEngine.key(daily.id, skipDue, calendar: calendar)
        records[skipKey] = DayfoldCompletion(id: skipKey, taskID: daily.id, occurrence: skipDue, done: false, changedAt: skipDue, skipped: true)
        let now = date("2026-10-16 12:00")
        let streak = ScheduleEngine.streak(daily, completions: records, now: now, calendar: calendar)
        XCTAssertEqual(streak.current, 1)   // the 14th; the skipped 15th and today (still due) don't break it
        XCTAssertEqual(streak.best, 3)
        var snapshot = DayfoldSnapshot(configuration: DayfoldConfiguration(tasks: [daily], routines: []))
        snapshot.completions = records
        let stats = ScheduleEngine.stats(snapshot, from: date("2026-10-10 00:00"), to: date("2026-10-17 00:00"), now: now, calendar: calendar)
        XCTAssertEqual(stats.done, 4)
        XCTAssertEqual(stats.due, 5)
        let paused = ScheduleEngine.streak(daily, completions: records, now: now,
                                           paused: { self.calendar.isDate($0, inSameDayAs: self.date("2026-10-13 00:00")) }, calendar: calendar)
        XCTAssertEqual(paused.current, 4)   // a sick day on the 13th no longer breaks it: 10, 11, 12, 14
    }
    func testNextDueAndReadyMade() {
        var monthly = task(kind: .monthly)
        monthly.monthDay = 20
        XCTAssertEqual(ScheduleEngine.nextDue(monthly, after: date("2026-10-16 12:00"), calendar: calendar), date("2026-10-20 00:00"))
        XCTAssertEqual(ScheduleEngine.readyMade("morning", startOrder: 5).map(\.order), [5, 6, 7, 8])
        XCTAssertTrue(ScheduleEngine.readyMade("sunday", startOrder: 0).first?.isWeighIn == true)
    }
    // MK28: the saved step timer, and minutes read from a step's title.
    func testStepTimer() {
        let start = date("2026-12-22 20:00")
        var timer = StepTimer(taskID: UUID(), title: "Retainer", minutes: 60, now: start)
        XCTAssertEqual(timer.left(at: start.addingTimeInterval(600)), 3000)
        timer.pause(at: start.addingTimeInterval(600))
        XCTAssertEqual(timer.left(at: start.addingTimeInterval(5000)), 3000)   // paused: time stands still
        XCTAssertFalse(timer.isUp(at: start.addingTimeInterval(5000)))
        timer.add(300, at: start.addingTimeInterval(5000))
        XCTAssertEqual(timer.left(at: start.addingTimeInterval(9000)), 3300)   // 5 more minutes, still paused
        timer.resume(at: start.addingTimeInterval(6000))
        XCTAssertEqual(timer.end, start.addingTimeInterval(9300))
        XCTAssertTrue(timer.isUp(at: start.addingTimeInterval(9300)))
        timer.again(300, at: start.addingTimeInterval(9400))   // "5 more min" once it's over counts from now
        timer.again(300, at: start.addingTimeInterval(9400))   // …and hearing about it twice changes nothing
        XCTAssertEqual(timer.left(at: start.addingTimeInterval(9400)), 300)
    }
    func testMinutesInTitle() {
        XCTAssertEqual(RoutineTask.minutes(inTitle: "Jaw · Chew on weaker side, 10 min (sugar-free gum)"), 10)
        XCTAssertEqual(RoutineTask.minutes(inTitle: "5 min of daylight outside"), 5)
        XCTAssertEqual(RoutineTask.minutes(inTitle: "Retainer · 1 hour"), 60)
        XCTAssertNil(RoutineTask.minutes(inTitle: "Jaw · Straight opening ×10, tongue on roof of mouth, in mirror"))
        XCTAssertNil(RoutineTask.minutes(inTitle: "Meal prep · 5 lunches × 50 g protein"))
    }
    func testOldTaskDecodesWithoutNewFields() throws {
        let json = #"{"id":"6A1F0000-0000-4000-8000-000000000999","title":"Weigh in","routine":"weekly","weekdays":[1],"monthDay":1,"month":1,"retryDays":1,"order":0,"createdAt":0,"enabled":true}"#
        let decoded = try JSONDecoder().decode(RoutineTask.self, from: Data(json.utf8))
        XCTAssertNil(decoded.action)
        XCTAssertTrue(decoded.isWeighIn)   // still found by its title
        XCTAssertFalse(decoded.atHome)
    }
}
