import Foundation

/// MK9: week planning, workout corrections, accepted coaching, time budget and the weekly review.
extension PhoneAppStore {

    // MARK: Week planning

    /// This week's goal after sick / travel days (each one takes a session off), or a break's goal (MK11.3).
    var thisWeekGoal: Int { goal(weekOf: .now) }

    func goal(weekOf date: Date) -> Int {
        let goal = GymBreakRules.breakInWeek(of: date, breaks: extras.breaks)?.weekGoal(normal: weeklyGoal) ?? weeklyGoal
        // MK24: a busy week (exams, deadlines) takes sessions off too. MK24.4: so does a session skipped for a night out.
        return max(goal - extras.excusedDays(inWeekOf: date) - (busyWeek(of: date)?.fewer ?? 0) - skippedSessions(weekOf: date), 0)
    }

    enum DayChoice: Hashable {
        case unplanned, rest, ill, travel
        case routine(UUID)
    }

    func dayChoice(on date: Date) -> DayChoice {
        if let plan = extras.dayPlan(on: date) {
            switch plan.kind {
            case .ill: return .ill
            case .travel: return .travel
            case .workout:
                if plan.cardio == nil, let id = plan.routineID { return .routine(id) }
            }
        }
        return extras.isRestDay(date) ? .rest : .unplanned
    }

    /// Plans one day (rest days use the existing rest-day list, so the Today row and Cluck see them). A workout keeps
    /// that day's planned run or basketball; anything else clears it.
    func setDay(_ date: Date, to choice: DayChoice) {
        let cal = Calendar.current
        let day = cal.startOfDay(for: date)
        var keepsCardio = false
        if case .routine = choice { keepsCardio = true }
        extras.dayPlans.removeAll { cal.isDate($0.day, inSameDayAs: day) && !(keepsCardio && $0.cardio != nil) }
        extras.restDays.removeAll { cal.isDate($0, inSameDayAs: day) }
        extras.plannedRestDays.removeAll { cal.isDate($0, inSameDayAs: day) }
        switch choice {
        case .unplanned:
            break
        case .rest:
            extras.restDays.append(day)
            // Planned ahead (not on the day itself): Sergeant Cluck is chill about it.
            if day > cal.startOfDay(for: .now) { extras.plannedRestDays.append(day) }
        case .ill:
            extras.dayPlans.append(DayPlan(day: day, kind: .ill))
        case .travel:
            extras.dayPlans.append(DayPlan(day: day, kind: .travel))
        case .routine(let id):
            let name = routines.first { $0.id == id }?.name
            extras.dayPlans.append(DayPlan(day: day, kind: .workout, routineID: id, routineName: name))
        }
        // Keep the list small: plans older than ~3 months are no longer needed.
        if let old = cal.date(byAdding: .day, value: -100, to: .now) {
            extras.dayPlans.removeAll { $0.day < old }
            extras.plannedRestDays.removeAll { $0 < old }
        }
        dayChanged()
    }

    /// MK28: what's already scheduled follows a changed day straight away: the brief, the training nudge, tonight's
    /// reminders, and the routine (paused when you're sick or travelling). It used to wait until the app was next
    /// opened, so "Time to head to the gym" still came on a day you'd marked as rest.
    private func dayChanged() {
        saveExtras()
        DailyNudges.reschedule(store: self)
        refreshSleep()
        dayfold?.refresh()
        RoutineStepReminders.reschedule(store: self)
        RoutineWidgetFeed.publish(store: self)
        NotificationBudget.enforceSoon()
    }

    /// MK28: a run or basketball on top of that day's session; nil takes it off. A rest, sick or travel day becomes an
    /// open one.
    func setCardio(_ kind: ActivityKind?, on date: Date) {
        let day = Calendar.current.startOfDay(for: date)
        if extras.isRestDay(day) || extras.isExcused(day) { setDay(day, to: .unplanned) }
        extras.dayPlans.removeAll { $0.cardio != nil && Calendar.current.isDate($0.day, inSameDayAs: day) }
        if let kind {
            extras.dayPlans.append(DayPlan(day: day, kind: .workout, routineID: kind == .run ? CardioIDs.run : CardioIDs.basketball,
                                           routineName: kind == .run ? "Run" : "Basketball"))
        }
        dayChanged()
    }

    /// Clears what you planned for the rest of the week containing `date`, nights out included.
    func clearWeekPlan(containing date: Date) {
        guard let week = Calendar.current.mondayFirst.dateInterval(of: .weekOfYear, for: date) else { return }
        // Days already gone stay as they were (clearing shouldn't change this week's goal after the fact).
        let from = max(week.start, Calendar.current.startOfDay(for: .now))
        func cleared(_ day: Date) -> Bool { day >= from && day < week.end }
        extras.dayPlans.removeAll { cleared($0.day) }
        extras.restDays.removeAll(where: cleared)
        extras.plannedRestDays.removeAll(where: cleared)
        extras.sessionMoves.removeAll { cleared($0.day) }
        dayChanged()
    }

    // MARK: MK10 — planning helpers

    /// The weekdays you usually train (1 = Sunday … 7 = Saturday), as many as your weekly goal.
    func usualTrainingWeekdays(calendar: Calendar = .current) -> Set<Int> {
        let goal = Swift.min(Swift.max(weeklyGoal, 1), 7)
        let since = Date.now.addingTimeInterval(-56 * 86_400)
        var counts: [Int: Int] = [:]
        for log in workoutLogs where log.startedAt >= since && log.routineID != CardioIDs.run && log.routineID != CardioIDs.basketball {
            counts[calendar.component(.weekday, from: log.startedAt), default: 0] += 1
        }
        if counts.count >= goal {
            return Set(counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(goal).map(\.key))
        }
        // No history yet: spread them out (Mon = 2).
        let spread: [Int: [Int]] = [1: [2], 2: [3, 6], 3: [2, 4, 6], 4: [2, 3, 5, 6], 5: [2, 3, 4, 5, 6],
                                    6: [2, 3, 4, 5, 6, 7], 7: [1, 2, 3, 4, 5, 6, 7]]
        return Set(spread[goal] ?? [2, 4, 6])
    }

    // MARK: MK20 — fixed-day split (Shared/Planning.swift → FixedSplit)

    /// On by default; Settings → Weekly split turns it off (back to rotating routines).
    var fixedSplitOn: Bool {
        get { UserDefaults.standard.object(forKey: "split.fixed") as? Bool ?? true }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "split.fixed") }
    }

    /// MK27.1: by day — "Chest 1" / "Back 1" early in the week, "Chest 2" / "Back 2" from Thursday.
    func splitRoutine(_ slot: FixedSplit.Slot, on date: Date = .now) -> WorkoutRoutine? {
        FixedSplit.routine(slot, on: date, from: routines)
    }

    /// What you trained, as split slots (basketball and runs don't count).
    var splitDone: [(date: Date, slot: FixedSplit.Slot)] {
        workoutLogs.compactMap { log in
            if log.routineID == FixedSplit.microChestID { return (log.startedAt, .chest) }
            guard let routine = routines.first(where: { $0.id == log.routineID }), let slot = FixedSplit.slot(of: routine) else { return nil }
            return (log.startedAt, slot)
        }
    }

    /// The split's day, from what you've trained, moved and planned this week; nil while it's off.
    func splitDay(on date: Date) -> FixedSplit.Day? {
        guard fixedSplitOn else { return nil }
        let shortNight = Calendar.current.isDateInToday(date) && (dayAfterBigNight || readiness?.isShort == true)
        return FixedSplit.day(date, done: splitDone, moves: extras.sessionMoves, now: .now, basketball: basketballDays, rested: !shortNight)
    }

    /// MK28: what's on that day. Today, Plan week, the week row, the nudges, bedtime and the routine all ask this.
    func dayOn(_ date: Date) -> DayOn { extras.dayOn(date, split: splitDay(on: date), routines: routines) }

    /// The name of that day's session ("Chest 2", "Run"); nil on days without one.
    func plannedSessionName(on date: Date) -> String? {
        switch dayOn(date) {
        case .run: return "Run"
        case .basketball: return "Basketball"
        case .gym(let slot, let id, _): return routines.first { $0.id == id }?.name ?? slot?.title ?? "Gym session"
        case .sick, .travel, .rest, .open: return nil
        }
    }

    /// Everything planned that day: the session, and a run or basketball on top of it.
    func plannedNames(on date: Date) -> [String] {
        let session = plannedSessionName(on: date)
        let cardio = extras.cardioPlanned(on: date).map { $0 == .run ? "Run" : "Basketball" }
        return [session, cardio == session ? nil : cardio].compactMap { $0 }
    }

    /// MK25.2: days with basketball planned (Plan week), from a week back to a week ahead.
    var basketballDays: [Date] {
        let today = Calendar.current.startOfDay(for: .now)
        return (-7...8).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }.filter { extras.cardioPlanned(on: $0) == .basketball }
    }

    /// The days this week the split uses each routine on.
    var splitDays: [UUID: [Date]] {
        guard fixedSplitOn else { return [:] }
        let cal = Calendar.current
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: cal.monday(of: .now)) }
        return days.reduce(into: [:]) { result, day in
            guard let slot = FixedSplit.plannedSlot(weekday: cal.component(.weekday, from: day)), let id = splitRoutine(slot, on: day)?.id else { return }
            result[id, default: []].append(day)
        }
    }

    /// The next gym day after today on the split.
    var nextSplitSession: (day: Date, routine: WorkoutRoutine)? {
        guard fixedSplitOn else { return nil }
        let today = Calendar.current.startOfDay(for: .now)
        for offset in 1...7 {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: today), case .gym(_, let id, _) = dayOn(day),
                  let routine = routines.first(where: { $0.id == id }) else { continue }
            return (day, routine)
        }
        return nil
    }

    var sessionToday: WorkoutRoutine? { session(on: .now) }

    /// The next three days' sessions, for the Watch. MK29.2: today's as you'll do it, with the coach's opening line.
    /// shortcut: another routine started on the Watch keeps all its sets, give the Watch the readiness if that matters.
    var nextSessions: [PlannedSession] {
        let today = Calendar.current.startOfDay(for: .now)
        return (0..<3).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }.compactMap { day in
            guard let routine = session(on: day) else { return nil }
            guard day == today else { return PlannedSession(day: day, routine: routine) }
            return PlannedSession(day: day, routine: asToday(routine), brief: sessionPlan(routine).brief.first)
        }
    }

    /// A day's gym session, ready to start: the split's, adjusted for the week, or the one you picked.
    /// nil once you've trained, and on days without one.
    func session(on date: Date) -> WorkoutRoutine? {
        guard case .gym(let slot, let id, let chosen) = dayOn(date), !trainedOn(date),
              var routine = routines.first(where: { $0.id == id && !$0.exercises.isEmpty }) else { return nil }
        if chosen { return routine }
        guard let slot, let day = splitDay(on: date) else { return FixedSplit.lighter(routine) }   // rotating routines: moved here for a night out
        if day.compensate { routine = FixedSplit.compensated(routine, slot: slot) }
        if day.beforeBasketball { routine = FixedSplit.easierBeforeBasketball(routine) }   // MK25.2
        else if day.lighter { routine = FixedSplit.lighter(routine) }   // MK24.4/24.5: moved for a night out, one set less per muscle
        routine = FixedSplit.withAbs(routine, slot: slot)   // MK27: chest and back days end with one abs exercise
        // MK25: Saturday and Sunday are the longer sessions, finished with a 10–20 min run.
        if [1, 7].contains(Calendar.current.component(.weekday, from: date)) { routine = FixedSplit.withWeekendRun(routine) }
        return routine
    }

    /// MK28: today's session keeps its abs, make-up sets or weekend run wherever you open or start it from (only the
    /// button on Today used to add them). Any other routine stays as it is.
    /// MK29.2: on too little rest, either has one set less for every muscle, unless the day changed it already.
    func asToday(_ routine: WorkoutRoutine) -> WorkoutRoutine { todays(routine).routine }

    /// `asToday`, with what the coach's brief says about it: the split's day, and what rest is short when that took sets off.
    /// `allSets`: the full session anyway.
    func todays(_ routine: WorkoutRoutine, allSets: Bool = false) -> (routine: WorkoutRoutine, day: FixedSplit.Day?, shortRest: String?) {
        let session = sessionToday.flatMap { $0.id == routine.id ? $0 : nil }
        let day = session == nil ? nil : sessionNote(dayOn(.now))
        let full = session ?? routines.first { $0.id == routine.id } ?? routine
        guard !allSets, day?.isChanged != true, !profile.isDeloadActive(), let short = shortRest(full) else { return (full, day, nil) }
        let less = FixedSplit.lighter(full, because: "not enough rest")
        guard less != full else { return (full, day, nil) }   // cardio, or one set of each
        return (less, day, short)
    }

    private func shortRest(_ routine: WorkoutRoutine) -> String? {
        if dayAfterBigNight { return "big night out last night" }
        return CoachBrain.shortRest(for: routine, logs: workoutLogs, cardio: cardioSessions, readiness: readiness)
    }

    // MARK: MK24.4 — "Going out?": skip a day's session, or move it to a free day this week

    /// The day's own session was skipped or moved away.
    func goingOut(on date: Date) -> SessionMove? {
        extras.sessionMoves.last { Calendar.current.isDate($0.day, inSameDayAs: date) }
    }

    /// Another day's session moved onto this one.
    func movedIn(on date: Date) -> SessionMove? {
        extras.sessionMoves.last { $0.movedTo.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false }
    }

    /// Sessions skipped for a night out that week (each takes one off the week's goal, like a sick day).
    private func skippedSessions(weekOf date: Date) -> Int {
        guard let week = Calendar.current.mondayFirst.dateInterval(of: .weekOfYear, for: date) else { return 0 }
        return extras.sessionMoves.filter { $0.skipped && $0.day >= week.start && $0.day < week.end && !extras.isExcused($0.day) }.count
    }

    /// The gym session on a day, as a split slot and the routine (nil: no gym session that day).
    func plannedSession(on date: Date) -> (slot: FixedSplit.Slot?, routineID: UUID?)? {
        switch dayOn(date) {
        case .gym(let slot, let id, _): return (slot, id)
        case .open where Calendar.current.isDateInToday(date): return suggestedRoutine.map { (nil, $0.id) }   // rotating: today's suggestion
        default: return nil
        }
    }

    /// "Going out?" is offered on a day from today on that still has its gym session to do.
    func canGoOut(on date: Date) -> Bool {
        let cal = Calendar.current
        guard cal.startOfDay(for: date) >= cal.startOfDay(for: .now), goingOut(on: date) == nil, movedIn(on: date) == nil,
              !trainedOn(date) else { return false }
        return plannedSession(on: date) != nil
    }

    /// Free days this week the session on `date` can move to, from today, Sunday at the latest.
    func goingOutTargets(for date: Date) -> [Date] {
        let cal = Calendar.current
        if fixedSplitOn {
            return FixedSplit.moveTargets(for: date, now: .now, done: splitDone, moves: extras.sessionMoves, calendar: cal)
        }
        // Rotating routines: days this week with nothing planned (or only rest) and nothing trained.
        let source = cal.startOfDay(for: date)
        let monday = cal.monday(of: source)   // MK26: weeks run Monday to Sunday
        let start = max(cal.startOfDay(for: .now), monday)
        return (0...6).compactMap { cal.date(byAdding: .day, value: $0, to: monday) }.filter { day in
            guard day >= start, !cal.isDate(day, inSameDayAs: source), movedIn(on: day) == nil, !extras.isExcused(day),
                  !workoutLogs.contains(where: { $0.countsAsTraining && cal.isDate($0.startedAt, inSameDayAs: day) }) else { return false }
            if goingOut(on: day) != nil { return false }   // MK24.5: another night out
            switch dayChoice(on: day) {
            case .unplanned, .rest: return true
            default: return false
            }
        }
    }

    func skipSession(on date: Date) {
        guard let session = plannedSession(on: date) else { return }
        let day = Calendar.current.startOfDay(for: date)
        extras.sessionMoves.removeAll { Calendar.current.isDate($0.day, inSameDayAs: day) }
        extras.sessionMoves.append(SessionMove(day: day, slot: session.slot, routineID: session.routineID))
        markGoingOut(day)
    }

    func moveSession(from date: Date, to target: Date) {
        guard let session = plannedSession(on: date) else { return }
        let cal = Calendar.current
        let day = cal.startOfDay(for: date), to = cal.startOfDay(for: target)
        extras.sessionMoves.removeAll { cal.isDate($0.day, inSameDayAs: day) }
        extras.sessionMoves.append(SessionMove(day: day, movedTo: to, slot: session.slot, routineID: session.routineID))
        if let id = session.routineID { setDay(to, to: .routine(id)) }   // Plan week and Sergeant Cluck see it there
        markGoingOut(day)
    }

    /// Puts the session back on its own day (and frees the day it had moved to).
    func undoGoingOut(_ move: SessionMove) {
        extras.sessionMoves.removeAll { $0 == move }
        setDay(move.day, to: move.routineID.map { DayChoice.routine($0) } ?? .unplanned)
        if let target = move.movedTo { setDay(target, to: goingOut(on: target) != nil ? .rest : .unplanned) }
        objectWillChange.send()
        dayChanged()
    }

    // MARK: MK24.5 — plan a night out ahead

    /// The session you'd miss on a night out, and what Splitday suggests doing with it.
    struct NightOutPlan {
        var night: Date
        var title: String
        /// Free days it can move to (that week, Sunday at the latest).
        var targets: [Date]
        var advice: NightOutAdvice
        /// The moved session, muscle by muscle: one set less for every muscle.
        var changes: [FixedSplit.SetChange]
    }

    func nightOutPlan(for date: Date) -> NightOutPlan? {
        guard canGoOut(on: date), let session = plannedSession(on: date) else { return nil }
        let targets = goingOutTargets(for: date)
        let advice = fixedSplitOn ? FixedSplit.nightOutAdvice(for: date, targets: targets)
                                  : NightOutAdvice.closest(for: date, targets: targets)
        let routine = routines.first { $0.id == session.routineID }
        return NightOutPlan(night: Calendar.current.startOfDay(for: date),
                            title: routine?.name ?? session.slot?.title ?? "Your session",
                            targets: targets, advice: advice,
                            changes: routine.map { FixedSplit.lighterChanges($0) } ?? [])
    }

    /// What's on a day, in a few words, for the night-out planner's list.
    func nightOutLine(on date: Date) -> String {
        let cal = Calendar.current
        if let move = goingOut(on: date) {
            return move.movedTo.map { "Going out · session moved to \($0.formatted(.dateTime.weekday(.wide)))" } ?? "Going out · session skipped"
        }
        if let moved = movedIn(on: date) { return "\(moved.day.formatted(.dateTime.weekday(.wide)))'s session, moved here" }
        if let log = workoutLogs.last(where: { $0.countsAsTraining && cal.isDate($0.startedAt, inSameDayAs: date) }) {
            return "Done: \(log.routineName)"
        }
        switch dayOn(date) {
        case .sick: return "Sick day"
        case .travel: return "Travel day"
        case .run: return "Run · no gym session"
        case .basketball: return "Basketball · no gym session"
        case .rest: return "Rest day · nothing to move"
        case .gym: return plannedSessionName(on: date) ?? "Gym session"
        case .open: return cal.isDateInToday(date) ? suggestedRoutine?.name ?? "Nothing planned" : "Nothing planned"
        }
    }

    /// Nights out already planned from today on (the days whose session was skipped or moved).
    var upcomingNightsOut: [SessionMove] {
        let today = Calendar.current.startOfDay(for: .now)
        return extras.sessionMoves.filter { $0.day >= today }.sorted { $0.day < $1.day }
    }

    /// The day becomes a planned rest day, even when it's today: Sergeant Cluck stays at ease.
    private func markGoingOut(_ day: Date) {
        let cal = Calendar.current
        setDay(day, to: .rest)
        if !extras.plannedRestDays.contains(where: { cal.isDate($0, inSameDayAs: day) }) { extras.plannedRestDays.append(day) }
        if let old = cal.date(byAdding: .day, value: -60, to: .now) { extras.sessionMoves.removeAll { $0.day < old } }
        objectWillChange.send()
        dayChanged()
    }

    /// Rotating routines (the split sets its own days): fills the open days with your routines in order on training
    /// days, continuing from the last one you did, and rest on the others if you want. Days already planned, and days
    /// gone, are left alone.
    func autoPlan(days: [Date], trainingWeekdays: Set<Int>, restOthers: Bool, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: .now)
        let rotation = routines.filter { !$0.exercises.isEmpty && $0.exercises.contains { !$0.exercise.isCardio } }
        var next = 0
        if let last = workoutLogs.filter({ log in rotation.contains { $0.id == log.routineID } }).max(by: { $0.startedAt < $1.startedAt }),
           let index = rotation.firstIndex(where: { $0.id == last.routineID }) {
            next = index + 1
        }
        for day in days.sorted() where calendar.startOfDay(for: day) >= today && dayChoice(on: day) == .unplanned {
            if trainingWeekdays.contains(calendar.component(.weekday, from: day)), !rotation.isEmpty {
                setDay(day, to: .routine(rotation[next % rotation.count].id))
                next += 1
            } else if restOthers {
                setDay(day, to: .rest)
            }
        }
    }

    /// Same plan as the week before, on the same weekdays (open days from today on only).
    func copyPreviousWeek(into days: [Date], calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: .now)
        for day in days where calendar.startOfDay(for: day) >= today && dayChoice(on: day) == .unplanned {
            guard let before = calendar.date(byAdding: .day, value: -7, to: day) else { continue }
            let choice = dayChoice(on: before)
            if case .routine(let id) = choice, !routines.contains(where: { $0.id == id }) { continue }
            if choice != .unplanned { setDay(day, to: choice) }
            if let cardio = extras.cardioPlanned(on: before) { setCardio(cardio, on: day) }
        }
    }

    /// Nothing planned for the rest of this week yet.
    var weekNeedsPlan: Bool {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        guard let week = cal.mondayFirst.dateInterval(of: .weekOfYear, for: .now) else { return false }
        let left = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: today) }.filter { $0 < week.end }
        return left.count >= 2 && left.allSatisfy { dayChoice(on: $0) == .unplanned && extras.cardioPlanned(on: $0) == nil }
    }

    func startTravelWorkout() async {
        await startWorkout(TravelWorkout.routine)
    }

    // MARK: Workout corrections

    /// Saves an edited past workout (or a missed one logged by hand) and re-checks every PR.
    func saveCorrectedWorkout(_ log: WorkoutLog) {
        var logs = workoutLogs
        if let index = logs.firstIndex(where: { $0.id == log.id }) {
            logs[index] = log
        } else if log.isManual == true {
            logs.append(log)
        } else {
            return   // it was deleted meanwhile: don't bring it back
        }
        logs.removeAll { $0.exercises.allSatisfy(\.sets.isEmpty) }
        logs.sort { $0.startedAt < $1.startedAt }
        workoutLogs = withRecords(logs)
        persistAndSync()
        rescheduleReminders()
    }

    /// Every exercise you could add to a corrected workout (routines, swaps and anything logged before).
    var correctionExercises: [ExerciseDefinition] { progressExercises }

    // MARK: Accepted coaching suggestions

    func isAccepted(_ text: String, exerciseKey: String?) -> Bool {
        extras.suggestions.contains { !$0.resolved && $0.text == text && $0.exerciseKey == exerciseKey }
    }

    /// "I'll do that": remembered and followed up in the weekly review.
    func acceptSuggestion(_ text: String, exercise: ExerciseDefinition?) {
        let key = exercise?.historyKey
        guard !isAccepted(text, exerciseKey: key) else { return }
        var strength: Double?
        var sets: Double?
        if let exercise {
            let recent = workoutLogs.history(for: exercise).suffix(3).map(\.log)
            if !recent.isEmpty {
                strength = exercise.isAssisted ? recent.compactMap(\.leastAssistanceKg).min()
                                               : recent.map(\.estimatedOneRepMaxKg).max()
                sets = Double(recent.reduce(0) { $0 + $1.sets.count }) / Double(recent.count)
            }
        }
        extras.suggestions.append(CoachSuggestion(exerciseKey: key, exerciseName: exercise?.name, text: text,
                                                  kind: CoachSuggestion.kind(for: text),
                                                  baselineStrength: strength, baselineSets: sets))
        saveExtras()
    }

    func resolveSuggestion(_ id: UUID) {
        guard let index = extras.suggestions.firstIndex(where: { $0.id == id }) else { return }
        extras.suggestions[index].resolved = true
        saveExtras()
    }

    func togglePriorityMuscle(_ muscle: ExerciseCategory) {
        if extras.priorityMuscles.contains(muscle) {
            extras.priorityMuscles.removeAll { $0 == muscle }
        } else {
            extras.priorityMuscles.append(muscle)
        }
        saveExtras()
    }

    // MARK: Time budget

    /// How important each exercise is when time is short: big compound lifts, weak / priority muscles,
    /// muscles behind on this week's sets, and earlier exercises come first. Cardio goes first.
    func budgetPriority(for state: ActiveWorkoutState) -> (RoutineExercise) -> Double {
        let weak = Set(muscleStatus.filter { $0.low > 0 && $0.current < $0.low }.map(\.muscle.category))
        let priorities = Set(extras.priorityMuscles)
        let start = Calendar.current.mondayFirst.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let thisWeek = MuscleVolume.sets(logs: workoutLogs, from: start, to: .now, categoryLookup: categoryLookup)
        let count = Double(max(state.routine.exercises.count, 1))
        var position: [UUID: Int] = [:]
        for (index, item) in state.routine.exercises.enumerated() { position[item.id] = index }
        return { item in
            let exercise = item.exercise
            var score = 0.0
            if TimeBudget.isCompound(exercise.name) { score += 3 }
            if weak.contains(exercise.category) || priorities.contains(exercise.category) { score += 2 }
            if Double(thisWeek[exercise.category] ?? 0) < WeeklyReviewBuilder.targetRange(exercise.category).low { score += 1 }
            if exercise.isCardio { score -= 10 }   // MK10.2: optional — always cut first
            score += (1 - Double(position[item.id] ?? 0) / count) * 0.5
            return score
        }
    }

    /// What a time budget would cut, for the preview before you start.
    func timeBudgetPreview(_ routine: WorkoutRoutine, minutes: Int?, light: Bool = false) -> (minutes: Int, cuts: [String]) {
        let state = ActiveWorkoutState.start(routine: routine, profile: profile, light: light)
        guard let minutes else { return (TimeBudget.estimateMinutes(state), []) }
        let result = TimeBudget.fit(state, minutes: minutes, priority: budgetPriority(for: state))
        return (TimeBudget.estimateMinutes(result.state), result.cuts)
    }

    // MARK: Weekly review

    struct WeeklyReview {
        let weekStart: Date
        let weekEnd: Date
        let sessions: Int
        let goal: Int
        let excusedDays: Int
        let planned: Int
        let plannedDone: Int
        let prs: Int
        let muscles: [MuscleWeek]
        let priorities: [ExerciseCategory]
        let followUps: [SuggestionFollowUp]
    }

    /// The week to review: on Sunday it's this week (MK26: weeks run Monday to Sunday), on other days last week.
    func reviewWeekStart(offset: Int = 0) -> Date {
        let cal = Calendar.current
        let now = Date()
        let base = cal.mondayFirst.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let isSunday = cal.component(.weekday, from: now) == 1
        let start = isSunday ? base : (cal.date(byAdding: .weekOfYear, value: -1, to: base) ?? base)
        return cal.date(byAdding: .weekOfYear, value: offset, to: start) ?? start
    }

    func weeklyReview(weekStart: Date) -> WeeklyReview {
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart
        let logs = workoutLogs.filter { $0.startedAt >= weekStart && $0.startedAt < end }
        let excused = extras.excusedDays(inWeekOf: weekStart)
        // Days with a gym session planned (the split's too), up to today, from when this split started.
        let planned = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: weekStart) }
            .filter { $0 >= skipTrackingSince && $0 <= .now && plannedTrainingDay($0) }
        let followUps = extras.suggestions.filter { !$0.resolved && $0.acceptedAt < end }
            .map { WeeklyReviewBuilder.followUp($0, logs: workoutLogs, now: min(end, .now)) }
        return WeeklyReview(
            weekStart: weekStart, weekEnd: end,
            // MK29: gym sessions against that week's own goal, as everywhere else (runs and games counted as sessions here).
            sessions: logs.filter(\.countsAsTraining).count, goal: goal(weekOf: weekStart), excusedDays: excused,
            planned: planned.count, plannedDone: planned.filter(trainedOn).count,
            prs: logs.reduce(0) { $0 + $1.prCount },
            muscles: WeeklyReviewBuilder.muscles(logs: workoutLogs, from: weekStart, to: end, lookup: categoryLookup),
            priorities: extras.priorityMuscles,
            followUps: followUps
        )
    }

    /// Sunday from 6pm until Tuesday night (MK26: the week ends Sunday): the review card shows on Today.
    var weeklyReviewDue: Bool {
        let cal = Calendar.current
        let now = Date()
        let weekday = cal.component(.weekday, from: now)
        let hour = cal.component(.hour, from: now)
        return (weekday == 1 && hour >= 18) || weekday == 2 || weekday == 3
    }
}

// MARK: - MK24.7: lock-in period

extension PhoneAppStore {
    /// The lock-in running now, or one that ended and whose summary hasn't been seen yet.
    var lockIn: LockIn? { extras.lockIns.last { !$0.reviewed } }

    func startLockIn(end: Date, proteinG: Double, calories: Double?, sleepHours: Double) {
        for index in extras.lockIns.indices { extras.lockIns[index].reviewed = true }   // one at a time
        extras.lockIns.append(LockIn(start: .now, end: end, proteinG: proteinG, calories: calories, sleepHours: sleepHours))
        saveExtras()
        refreshCluck()
    }

    /// Ends it after yesterday. Returns false when there's nothing to sum up (ended on day 1): it's dropped.
    @discardableResult
    func endLockInNow() -> Bool {
        guard let index = extras.lockIns.lastIndex(where: { !$0.reviewed }) else { return false }
        let cal = Calendar.current
        let yesterday = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: .now)) ?? .now
        let hasDays = yesterday >= extras.lockIns[index].start
        if hasDays { extras.lockIns[index].end = yesterday } else { extras.lockIns.remove(at: index) }
        saveExtras()
        refreshCluck()
        return hasDays
    }

    /// The summary was seen: it moves to history.
    func finishLockIn() {
        guard let index = extras.lockIns.lastIndex(where: { !$0.reviewed }), extras.lockIns[index].isOver() else { return }
        extras.lockIns[index].reviewed = true
        saveExtras()
    }

    /// Every day so far (up to today, or the last day), with what it had.
    func lockInRecords(_ lock: LockIn) -> [(input: LockIn.DayInput, day: LockIn.Day)] {
        let cal = Calendar.current
        let last = min(lock.end, cal.startOfDay(for: .now))
        var records: [(input: LockIn.DayInput, day: LockIn.Day)] = []
        var date = lock.start
        while date <= last {
            let input = lockInInput(date)
            records.append((input, lock.mark(input)))
            date = cal.date(byAdding: .day, value: 1, to: date) ?? last.addingTimeInterval(86_400)
        }
        return records
    }

    func lockInDay(_ lock: LockIn, on date: Date = .now) -> LockIn.Day { lock.mark(lockInInput(date)) }

    private func lockInInput(_ date: Date) -> LockIn.DayInput {
        let cal = Calendar.current
        let food = extras.nutrition(on: date)
        let trained = workoutLogs.contains { $0.countsAsTraining && cal.isDate($0.startedAt, inSameDayAs: date) }
        return LockIn.DayInput(date: cal.startOfDay(for: date), isToday: cal.isDateInToday(date), trained: trained,
                               trainingDay: plannedTrainingDay(date), excused: extras.isExcused(date),
                               nightOut: lockInNightOut(on: date), proteinG: food?.proteinG ?? 0, calories: food?.calories,
                               sleepHours: sleepNightsAll.last { cal.isDate($0.date, inSameDayAs: date) }?.hoursAsleep)
    }

    /// A gym session was planned that day. Not a make-up day (Thursday's legs after a missed Wednesday: one miss, not
    /// two), and not a day with a run or basketball planned.
    func plannedTrainingDay(_ date: Date) -> Bool {
        guard case .gym(_, _, let chosen) = dayOn(date), extras.cardioPlanned(on: date) == nil else { return false }
        return chosen || movedIn(on: date) != nil
            || FixedSplit.plannedSlot(weekday: Calendar.current.component(.weekday, from: date)) != nil
    }

    /// The week's first night out is the allowed one; any more are misses.
    private func lockInNightOut(on date: Date) -> LockIn.DayInput.NightOut? {
        guard goingOut(on: date) != nil else { return nil }
        let monday = Calendar.current.monday(of: date)
        let nights = extras.sessionMoves.map(\.day).filter { $0 >= monday && $0 < monday.addingTimeInterval(7 * 86_400 + 3_600) }.sorted()
        let index = nights.firstIndex { Calendar.current.isDate($0, inSameDayAs: date) } ?? 0
        return index < LockIn.nightsOutPerWeek ? .pass : .over
    }

    /// For the night-out planner.
    func lockInNightOutNote(for night: Date) -> String? {
        guard let lock = lockIn, !lock.isOver(), lock.contains(night) else { return nil }
        let monday = Calendar.current.monday(of: night)
        let others = extras.sessionMoves.filter {
            $0.day >= monday && $0.day < monday.addingTimeInterval(7 * 86_400 + 3_600) && !Calendar.current.isDate($0.day, inSameDayAs: night)
        }
        return others.count < LockIn.nightsOutPerWeek ? "Lock-in: this is your one night out this week."
            : "Lock-in: you've already planned this week's night out, so this one is marked as a miss."
    }

    /// Each lock-in week (Monday to Sunday, only the days inside the lock-in): sessions and the weekly targets.
    func lockInWeeks(_ lock: LockIn) -> [LockIn.Week] {
        let cal = Calendar.current
        var weeks: [LockIn.Week] = []
        var weekStart = cal.monday(of: lock.start)
        let last = min(lock.end, cal.startOfDay(for: .now))
        while weekStart <= last {
            let next = cal.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart.addingTimeInterval(7 * 86_400)
            let from = max(weekStart, lock.start), to = min(next, lock.end.addingTimeInterval(86_400))
            weeks.append(LockIn.Week(start: weekStart,
                                     sessions: workoutLogs.filter { $0.countsAsTraining && $0.startedAt >= from && $0.startedAt < to }.count,
                                     moreTraining: moreTrainingDays(from: from, to: to),
                                     abs: absDone(from: from, to: to), cardio: cardioDone(from: from, to: to),
                                     partial: weekStart < lock.start || next.addingTimeInterval(-86_400) > lock.end))
            weekStart = next
        }
        return weeks
    }

    /// MK25: days with a More training session (the dates the section keeps outside its vault).
    func moreTrainingDays(from: Date, to: Date) -> Int {
        let days = (UserDefaults.standard.array(forKey: MTVault.daysKey) as? [Double] ?? []).map { Date(timeIntervalSince1970: $0) }
        return days.filter { $0 >= Calendar.current.startOfDay(for: from) && $0 < to }.count
    }

    /// MK25: an abs session: the abs routine, any workout that's mostly abs (3+ sets, at least half its lifting sets),
    /// or the daily routine's weekly "Abs" step ticked.
    func absDone(from: Date, to: Date) -> Bool {
        if dayfold?.snapshot.completions.values.contains(where: {
            $0.taskID == RoutineTask.absID && $0.done && $0.occurrence >= Calendar.current.startOfDay(for: from) && $0.occurrence < to
        }) == true { return true }
        let logs = workoutLogs.filter { $0.startedAt >= from && $0.startedAt < to }
        // MK27: the abs exercise at the end of chest and back days adds up: 6+ sets in the week count too.
        let coreSets = logs.reduce(0) { $0 + $1.exercises.filter { !$0.isCardio && $0.category == .core }.reduce(0) { $0 + $1.sets.count } }
        if coreSets >= 6 { return true }
        return logs.contains { log in
            if log.routineID == FixedSplit.absSessionID { return true }
            let lifting = log.exercises.filter { !$0.isCardio }
            let core = lifting.filter { $0.category == .core }.reduce(0) { $0 + $1.sets.count }
            return core >= 3 && core * 2 >= lifting.reduce(0) { $0 + $1.sets.count }
        }
    }

    func absDone(inWeekOf date: Date) -> Bool {
        let monday = Calendar.current.monday(of: date)
        return absDone(from: monday, to: monday.addingTimeInterval(7 * 86_400 + 3_600))
    }

    /// MK25: cardio: a run or basketball session, or a cardio exercise in a workout (the weekend run), 10+ min;
    /// or basketball logged (a game, drills or shots).
    func cardioDone(from: Date, to: Date) -> Bool {
        let inRange = workoutLogs.filter { $0.startedAt >= from && $0.startedAt < to }
        if inRange.contains(where: { log in
            (log.routineID == CardioIDs.run || log.routineID == CardioIDs.basketball) && log.duration >= 600
                || log.exercises.contains { $0.isCardio && $0.totalDurationSeconds >= 600 }
        }) { return true }
        let cal = Calendar.current
        var day = cal.startOfDay(for: from)
        while day < to, day <= .now {
            if basketballLogged(on: day) { return true }
            day = cal.date(byAdding: .day, value: 1, to: day) ?? to
        }
        return false
    }

    /// Behind on sessions that day (today, or later this week assuming no training before then), or, on Saturday and
    /// Sunday (MK26: the week's last two days), still missing More training, abs or cardio (MK25): the push line.
    func lockInPush(on date: Date) -> String? {
        guard let lock = lockIn, !lock.isOver(), lock.contains(date) else { return nil }
        let cal = Calendar.current
        let day = cal.startOfDay(for: date)
        guard !extras.isExcused(day), goingOut(on: day) == nil else { return nil }
        let weekStart = cal.monday(of: day)
        let sunday = cal.date(byAdding: .day, value: 6, to: weekStart) ?? day
        let training = workoutLogs.filter { $0.countsAsTraining && $0.startedAt <= .now }
        var lines: [String] = []
        if !training.contains(where: { cal.isDate($0.startedAt, inSameDayAs: day) }) {
            let sessions = training.filter { $0.startedAt >= weekStart && $0.startedAt < day }.count
            let lastWeek = training.filter { $0.startedAt >= weekStart.addingTimeInterval(-7 * 86_400) && $0.startedAt < weekStart }.count
            var daysLeft = 0
            var cursor = day
            while cursor <= sunday {
                if !extras.isExcused(cursor), goingOut(on: cursor) == nil { daysLeft += 1 }
                cursor = cal.date(byAdding: .day, value: 1, to: cursor) ?? sunday.addingTimeInterval(86_400)
            }
            if LockIn.behind(sessions: sessions, daysLeft: daysLeft, lastWeek: lastWeek) {
                lines.append(LockIn.pushLine(sessions: sessions, daysLeft: daysLeft, lastWeek: lastWeek))
            }
        }
        let weekday = cal.component(.weekday, from: day)
        if weekday == 7 || weekday == 1 {
            let end = min(weekStart.addingTimeInterval(7 * 86_400), Date.now.addingTimeInterval(1))
            let week = LockIn.Week(start: weekStart, sessions: 0, moreTraining: moreTrainingDays(from: weekStart, to: end),
                                   abs: absDone(from: weekStart, to: end), cardio: cardioDone(from: weekStart, to: end), partial: false)
            let missing = LockIn.stillToDo(week, daysLeft: weekday == 1 ? 1 : 2)
            if !missing.isEmpty {
                lines.append("Still to do this week: \(missing.joined(separator: ", ")). " + (weekday == 1 ? "Last day." : "Two days left."))
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}

extension PhoneAppStore {
    /// Screenshots only: a lock-in on day 10 of 28.
    func demoLockIn() {
        guard Demo.isOn, lockIn == nil, let start = Calendar.current.date(byAdding: .day, value: -9, to: .now) else { return }
        extras.lockIns.append(LockIn(start: start, end: start.addingTimeInterval(27 * 86_400), proteinG: 160, calories: 2800, sleepHours: 8.5))
    }

    /// Screenshots only: the morning after a short night (MK29.2).
    func demoShortNight(sore: Bool = false) {
        guard Demo.isOn else { return }
        saveCheckIn(ReadinessCheckIn(date: .now, sleepHours: 4.6, soreness: sore ? 3 : 1, energy: 2))
    }

    /// Screenshots only: one pulldown on Back Day and Back 1, typed two ways, only done on Back Day (MK29.3).
    func demoSamePulldown() {
        guard Demo.isOn else { return }
        if !routines.contains(where: { $0.name == "Back 1" }) { routines.append(SeedData.homeBack1) }
        for (routine, name) in [("Back Day", "Smith machine lat pulldown"), ("Back 1", "Smith Machine Lat Pull Down")] {
            guard let r = routines.firstIndex(where: { $0.name == routine }) else { return }
            routines[r].exercises[0].exercise.name = name
            persistAndSync()
        }
        guard let r = routines.firstIndex(where: { $0.name == "Back Day" }) else { return }
        routines[r].exercises[0].exercise.weightIncrementKg = 5
        updateNote(exerciseID: routines[r].exercises[0].exercise.id, text: "Pin 7, knees under the pad.")
    }
}

// MARK: - MK26: why a session was skipped, and the end-of-week verdict

extension PhoneAppStore {
    /// Skips are asked about from the day MK26 first ran (earlier weeks ran on the Sunday split).
    static let skipTrackingKey = "skips.since"

    var skipTrackingSince: Date {
        if let since = UserDefaults.standard.object(forKey: Self.skipTrackingKey) as? Date { return since }
        let today = Calendar.current.startOfDay(for: .now)
        UserDefaults.standard.set(today, forKey: Self.skipTrackingKey)
        return today
    }

    func trainedOn(_ date: Date) -> Bool {
        workoutLogs.contains { $0.countsAsTraining && Calendar.current.isDate($0.startedAt, inSameDayAs: date) }
    }

    /// Today has a planned session still to do: "Rest today" asks why first.
    var trainingDayToday: Bool { plannedTrainingDay(.now) && !trainedOn(.now) }

    /// The week's skipped sessions: a day before today with a planned session that didn't happen, a session skipped
    /// for a night out, or a day (today included) you said you're skipping. A session done after all isn't a skip;
    /// sick and travel days and moved sessions aren't either.
    func skipItems(weekOf date: Date) -> [SkipItem] {
        let cal = Calendar.current
        let monday = cal.monday(of: date)
        let today = cal.startOfDay(for: .now)
        let since = skipTrackingSince
        return (0..<7).compactMap { offset -> SkipItem? in
            guard let day = cal.date(byAdding: .day, value: offset, to: monday), day >= since, day <= today,
                  !trainedOn(day), !extras.isExcused(day) else { return nil }
            if let move = goingOut(on: day) {
                guard move.skipped else { return nil }
                let title = move.slot?.title ?? move.routineID.flatMap { id in routines.first { $0.id == id }?.name } ?? "Gym session"
                return SkipItem(day: day, session: title, reason: "Night out", nightOut: true)
            }
            if let given = extras.skipReason(on: day) { return SkipItem(day: day, session: given.session, reason: given.reason) }
            guard day < today, plannedTrainingDay(day) else { return nil }
            return SkipItem(day: day, session: plannedSessionName(on: day) ?? "Gym session", reason: nil)
        }
    }

    /// The oldest missed session in the last 7 days with no reason yet: Today asks about it.
    var unansweredSkip: SkipItem? {
        let cal = Calendar.current
        let weekAgo = cal.date(byAdding: .day, value: -7, to: cal.startOfDay(for: .now)) ?? .now
        return (skipItems(weekOf: weekAgo) + skipItems(weekOf: .now)).first { $0.reason == nil && $0.day >= weekAgo }
    }

    func recordSkipReason(_ reason: String, on date: Date, session: String? = nil) {
        let cal = Calendar.current
        let day = cal.startOfDay(for: date)
        let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = session ?? plannedSessionName(on: day) ?? "Gym session"
        extras.skipReasons.removeAll { cal.isDate($0.day, inSameDayAs: day) }
        extras.skipReasons.append(SkipReason(day: day, session: title, reason: text.isEmpty ? SkipJudge.noReason : text))
        if let old = cal.date(byAdding: .day, value: -120, to: day) { extras.skipReasons.removeAll { $0.day < old } }
        objectWillChange.send()
        saveExtras()
    }

    /// "Rest today". With a session planned, why comes first (kept for Sunday's verdict). Sergeant Cluck lets the week's
    /// first one go (his snooze) and nags about any more.
    func restToday(reason: String?) {
        if let reason { recordSkipReason(reason, on: .now) }
        setDay(.now, to: .rest)
        if reason != nil { snoozeCluckToday() }
    }

    func skipVerdict(weekOf date: Date) -> SkipVerdict? {
        let monday = Calendar.current.monday(of: date)
        return extras.skipVerdicts.last { Calendar.current.isDate($0.weekStart, inSameDayAs: monday) }
    }

    /// Judges the week's skips, Apple Intelligence when the iPhone has it (the rules otherwise, or when its answer
    /// can't be read), and keeps the verdict. Same skips and reasons as last time: the kept one, not judged again.
    func judgeSkips(weekOf date: Date) async -> SkipVerdict? {
        let items = skipItems(weekOf: date)
        guard !items.isEmpty else { return nil }
        let key = SkipJudge.key(items)
        if let kept = skipVerdict(weekOf: date), kept.key == key { return kept }
        let monday = Calendar.current.monday(of: date)
        let verdict: SkipVerdict
        if let answer = await SkipVerdictAI.judge(items), let read = SkipJudge.parse(answer, items: items) {
            verdict = SkipVerdict(weekStart: monday, calls: read.calls, summary: read.summary, byAppleIntelligence: true, key: key)
        } else {
            let calls = SkipJudge.judgeByRules(items)
            verdict = SkipVerdict(weekStart: monday, calls: calls, summary: SkipJudge.summary(calls), byAppleIntelligence: false, key: key)
        }
        // The week's skips may have changed while the model was thinking.
        guard SkipJudge.key(skipItems(weekOf: date)) == key else { return verdict }
        extras.skipVerdicts.removeAll { Calendar.current.isDate($0.weekStart, inSameDayAs: monday) }
        extras.skipVerdicts.append(verdict)
        if extras.skipVerdicts.count > 26 { extras.skipVerdicts.removeFirst(extras.skipVerdicts.count - 26) }
        objectWillChange.send()
        saveExtras()
        return verdict
    }
}
