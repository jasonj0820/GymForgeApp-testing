import Foundation

/// MK9.1: the coach's suggestions (accept / not now), training focus and the routine builder.
extension PhoneAppStore {
    private var activeDeclines: Set<String> {
        let cutoff = Date.now.addingTimeInterval(-28 * 86_400)
        return Set(extras.declinedProposals.filter { $0.value > cutoff }.map(\.key))
    }

    /// MK29: the routines the coach looks at: on the split, the ones it uses. An old "Chest Day" that "Chest 1" replaced
    /// isn't counted, judged or changed any more.
    var coachedRoutines: [WorkoutRoutine] {
        let used = splitDays
        return used.isEmpty ? routines : routines.filter { used[$0.id] != nil }
    }

    /// How often each comes round a week (nil: no split, so it goes by what you've been doing).
    private var perWeek: [UUID: Double]? {
        let used = splitDays
        return used.isEmpty ? nil : used.mapValues { Double($0.count) }
    }

    private var coachInputs: CoachInputs {
        let phase = phaseCoach
        return CoachInputs(priorities: extras.priorityMuscles, readinessLow: readiness?.level == .low, declined: activeDeclines,
                           nutritionPhase: nutritionPhase, painFlags: extras.painFlags, dayPlans: extras.dayPlans, cardio: cardioSessions,
                           perWeek: perWeek, missingSessions: attendance.missing, home: extras.trainingAtHome,
                           shortSleep: (phase.averageSleep ?? 8) < 6.5, foodNote: phase.foodNote)
    }

    /// MK29: sessions done and due over the last 4 weeks. Sick, travel, busy and break weeks, and nights out, aren't due.
    var attendance: Attendance {
        ConsistencyCalculator.attendance(logs: workoutLogs, weeklyGoal: weeklyGoal, breaks: extras.breaks.map(\.interval)) { weeklyGoal - goal(weekOf: $0) }
    }

    /// MK29: changes you accepted in the last 7 days.
    var recentChanges: [String] {
        let weekAgo = Date.now.addingTimeInterval(-7 * 86_400)
        return extras.suggestions.filter { $0.kind != .deload && $0.acceptedAt > weekAgo }.map(\.text)
    }

    /// MK29: the coach's one message right now (Today, Coach and the weekly review).
    var coachCall: CoachCall {
        CoachEngine.call(proposals: coachProposals, goal: thisWeekGoal, attendance: attendance, next: nextSessionLine,
                         recentChanges: recentChanges, goingUp: weekChanges.up.map(\.exercise), style: profile.coachStyle)
    }

    /// MK29: a session with the coach's brief: the same targets the workout will use, and what's different about today.
    /// `day`: when it isn't the split's own (the rest day's abs).
    func sessionPlan(_ routine: WorkoutRoutine, day: FixedSplit.Day? = nil, light: Bool = false) -> SessionPlan {
        let today = todays(routine, allSets: light)
        let day = day ?? today.day
        var notes = day?.notes ?? []
        let change = day?.isChanged == true ? notes.popLast() : nil
        if let back = CoachBrain.backWarning(for: today.routine, logs: workoutLogs) { notes.append(back) }
        notes += CluckCoach.reminders(for: ActiveWorkoutState(routine: today.routine), suggestions: extras.suggestions)
        var plan = SessionCoach.plan(for: today.routine, logs: workoutLogs, profile: profile, readiness: readiness, light: light,
                                     dayName: splitDays[routine.id] == nil ? nil : FixedSplit.slot(of: today.routine)?.dayName,
                                     change: change, shortRest: today.shortRest, notes: notes, equivalents: homeRatios)
        if today.shortRest != nil {
            plan.allSets = todays(routine, allSets: true).routine.exercises.filter { !$0.exercise.isCardio }.reduce(0) { $0 + $1.exercise.defaultSets }
        }
        return plan
    }

    /// MK29: that day's main lift and its weight, for the "time to train" nudge.
    func focusLine(on date: Date) -> String? {
        guard let routine = session(on: date) else { return nil }
        let lifts = SessionCoach.plan(for: routine, logs: workoutLogs, profile: profile, readiness: nil, equivalents: homeRatios, now: date)
            .exercises.filter { !$0.exercise.isCardio && $0.lastTime != nil }
        guard let main = lifts.first(where: \.goesUp) ?? lifts.first else { return nil }
        return main.goesUp ? "\(main.exercise.name) goes up to \(main.load)." : "\(main.exercise.name) at \(main.load): beat last time by a rep."
    }

    /// MK29: the week in the coach's words, for the weekly review.
    func checkIn(_ review: WeeklyReview) -> String {
        var coach = phaseCoach
        coach.now = min(review.weekEnd.addingTimeInterval(-1), .now)
        let missed = skipItems(weekOf: review.weekStart).map { "\($0.session) (\($0.day.formatted(.dateTime.weekday(.wide))))" }
        // A lift that's stuck isn't "stronger" for beating last month's best by a hair.
        let stuck = Set(plateaus.map(\.exercise.name))
        return CoachEngine.checkIn(sessions: review.sessions, goal: review.goal, missed: missed,
                                   liftsUp: coach.weeklyWins.liftsUp.filter { !stuck.contains($0) })
    }

    /// "Chest 2 on Friday"
    private var nextSessionLine: String? {
        if let today = sessionToday { return "\(today.name) today" }
        return nextSplitSession.map { "\($0.routine.name) on \($0.day.formatted(.dateTime.weekday(.wide)))" }
    }

    /// MK29: lifts that need attention: on a cut, real strength drops; otherwise the stuck ones, each with the coach's one answer.
    var plateaus: [PhaseCoach.Plateau] {
        if nutritionPhase == .cutting { return phaseCoach.strengthDrops }
        return CoachBrain.stuckLifts(routines: coachedRoutines, logs: workoutLogs, profile: profile, context: coachInputs).map { stall, answer in
            PhaseCoach.Plateau(id: stall.item.exercise.historyKey, exercise: stall.item.exercise, kind: .stalled,
                               headline: "No progress for \(stall.weeks) weeks (\(stall.sessions) sessions)", advice: [answer.reason], answer: answer)
        }
    }

    /// The one deload suggestion, when there is one.
    var deloadProposal: CoachProposal? { coachProposals.first { $0.change == .deload } }

    /// Suggested changes, most important first (nothing is changed until you accept).
    var coachProposals: [CoachProposal] {
        let all = CoachBrain.proposals(routines: coachedRoutines, logs: workoutLogs, profile: profile, context: coachInputs)
        let deloading = profile.isDeloadActive()
        // MK29: two changes a week is enough, so the rest wait (not pain or a deload).
        let settling = recentChanges.count >= CoachEngine.changesPerWeek
        // After a volume change is accepted, give it 3 weeks to show before suggesting more for that muscle.
        let volumeCutoff = Date.now.addingTimeInterval(-21 * 86_400)
        // Block ramps are weekly by design.
        let rampCutoff = Date.now.addingTimeInterval(-6 * 86_400)
        return all.filter { proposal in
            if settling, proposal.change != .deload, !proposal.id.hasPrefix("pain-") { return false }
            switch proposal.change {
            case .deload:
                return !deloading
            case .sets, .addExercise:
                if deloading { return false }
                if proposal.id.hasPrefix("pain-") { return true }
                if let muscle = proposal.muscle, let changed = extras.declinedProposals["volume-\(muscle.rawValue)"],
                   changed > (proposal.id.hasPrefix("ramp-") ? rampCutoff : volumeCutoff) {
                    return false
                }
                return true
            default:
                return true
            }
        }
    }

    var routineAudit: [CoachProposal] {
        let declined = activeDeclines
        return CoachBrain.audit(routines: coachedRoutines, profile: profile, logs: workoutLogs, perWeek: perWeek, home: extras.trainingAtHome)
            .filter { !declined.contains($0.id) }
    }

    var muscleStatus: [MuscleStatus] {
        CoachBrain.status(routines: coachedRoutines, logs: workoutLogs, perWeek: perWeek)
    }

    func declineProposal(_ proposal: CoachProposal) {
        extras.declinedProposals[proposal.id] = .now
        // Forget very old declines.
        let cutoff = Date.now.addingTimeInterval(-60 * 86_400)
        extras.declinedProposals = extras.declinedProposals.filter { $0.value > cutoff }
        saveExtras()
    }

    /// Applies a suggestion to your routine, and remembers it for the weekly review's follow-up.
    func acceptProposal(_ proposal: CoachProposal) {
        var exercise: ExerciseDefinition?
        func update(_ routineID: UUID, _ itemID: UUID, _ change: (inout RoutineExercise) -> Void) {
            guard let r = routines.firstIndex(where: { $0.id == routineID }),
                  let i = routines[r].exercises.firstIndex(where: { $0.id == itemID }) else { return }
            change(&routines[r].exercises[i])
            exercise = routines[r].exercises[i].exercise
        }
        var kind: CoachSuggestion.Kind = .other
        switch proposal.change {
        case .sets(let routineID, let itemID, let to):
            var increased = false
            update(routineID, itemID) { item in
                increased = to > item.exercise.defaultSets
                item.exercise.defaultSets = to
            }
            kind = increased ? .addSet : .other
        case .repRange(let routineID, let itemID, let min, let max):
            update(routineID, itemID) { item in
                item.exercise.repMin = min
                item.exercise.repMax = max
            }
        case .rest(let routineID, let itemID, let seconds):
            update(routineID, itemID) { $0.exercise.restSeconds = seconds }
        case .moveBefore(let routineID, let itemID, let beforeID):
            if let r = routines.firstIndex(where: { $0.id == routineID }),
               let from = routines[r].exercises.firstIndex(where: { $0.id == itemID }),
               let to = routines[r].exercises.firstIndex(where: { $0.id == beforeID }), from > to {
                // Superset links would no longer make sense after reordering.
                let moved = routines[r].exercises.remove(at: from)
                routines[r].exercises.insert(moved, at: to)
                for index in routines[r].exercises.indices {
                    routines[r].exercises[index].order = index
                    routines[r].exercises[index].isSupersetWithNext = false
                }
                exercise = moved.exercise
            }
        case .addExercise(let routineID, let name, let sets):
            if let r = routines.firstIndex(where: { $0.id == routineID }), let info = ExerciseLibrary.profile(named: name) {
                let definition = ExerciseDefinition(name: info.name, category: info.category, repMin: info.repMin, repMax: info.repMax,
                                                    defaultSets: sets, restSeconds: info.restSeconds, weightIncrementKg: info.increment)
                routines[r].exercises.append(RoutineExercise(exercise: definition, order: routines[r].exercises.count))
                exercise = definition
                kind = .addSet
            }
        case .swapExercise(let routineID, let itemID, let name):
            if let info = ExerciseLibrary.profile(named: name) {
                update(routineID, itemID) { item in
                    let old = item.exercise
                    var replacement = ExerciseDefinition(name: info.name, category: info.category, repMin: info.repMin, repMax: info.repMax,
                                                         defaultSets: old.defaultSets, restSeconds: info.restSeconds,
                                                         weightIncrementKg: info.increment)
                    // The old exercise stays one tap away as a swap option.
                    var options = (old.alternatives ?? []).filter { $0.name != info.name }
                    var previous = old
                    previous.alternatives = nil
                    options.insert(previous, at: 0)
                    replacement.alternatives = options
                    item.exercise = replacement
                }
            }
        case .deload:
            startDeloadWeek()
            kind = .deload
        case .info:
            extras.declinedProposals[proposal.id] = .now.addingTimeInterval(60 * 86_400)   // "got it": hide for a good while
            saveExtras()
            return
        }
        if let muscle = proposal.muscle {
            switch proposal.change {
            case .sets, .addExercise: extras.declinedProposals["volume-\(muscle.rawValue)"] = .now
            default: break
            }
        }
        persistAndSync()
        // Follow-up in the weekly review.
        let key = exercise?.historyKey ?? proposal.muscle.map { "muscle:\($0.category.rawValue)" }
        if !extras.suggestions.contains(where: { !$0.resolved && $0.text == proposal.title }) {
            var baselineSets: Double?
            var strength: Double?
            if let exercise {
                let recent = workoutLogs.history(for: exercise).suffix(3).map(\.log)
                if !recent.isEmpty {
                    baselineSets = Double(recent.reduce(0) { $0 + $1.sets.count }) / Double(recent.count)
                    strength = exercise.isAssisted ? recent.compactMap(\.leastAssistanceKg).min() : recent.map(\.estimatedOneRepMaxKg).max()
                }
            }
            extras.suggestions.append(CoachSuggestion(exerciseKey: key, exerciseName: exercise?.name ?? proposal.muscle?.title,
                                                      text: proposal.title, kind: kind,
                                                      baselineStrength: strength, baselineSets: baselineSets))
        }
        saveExtras()
    }

    /// MK10.1: the coach's short brief on a finished workout.
    func brief(for log: WorkoutLog) -> WorkoutBrief {
        let recentReadiness = Calendar.current.isDateInToday(log.startedAt) ? readiness : nil
        return WorkoutBriefBuilder.make(for: log, logs: workoutLogs, style: profile.coachStyle, targetRIR: log.targetRIR,
                                        readiness: recentReadiness, cardio: cardioSessions)
    }

    /// The block that just finished (during the deload and the week after).
    var blockReview: BlockReview? {
        CoachBrain.blockReview(profile: profile, logs: workoutLogs)
    }

    /// Starts a fixed-length coached block today: build weeks, then a deload, repeating.
    func startCoachedBlock(buildWeeks: Int) {
        var updated = profile
        updated.program = ProgramPlan.coachedBlock(focus: profile.focus, buildWeeks: buildWeeks)
        setProfile(updated)
    }

    /// MK15: stop the running block (history stays); then start a fresh one from today.
    func endProgram() {
        var updated = profile
        updated.program = nil
        setProfile(updated)
    }

    func setFocus(_ focus: TrainingFocus) {
        var updated = profile
        updated.focus = focus
        setProfile(updated)
    }

    /// Adds routines from the builder (your existing ones are kept).
    func addBuiltRoutines(_ built: [WorkoutRoutine]) {
        let existing = Set(routines.map(\.name))
        for var routine in built {
            if existing.contains(routine.name) { routine.name += " (new)" }
            routines.append(routine)
        }
        persistAndSync()
    }
}
