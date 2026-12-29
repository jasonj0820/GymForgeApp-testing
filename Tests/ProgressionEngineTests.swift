import Foundation

// Run on a Mac:  ./Scripts/run_checks.sh
@main
struct GymForgeChecks {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
        print("ok  \(message)")
    }

    static func log(_ exercise: ExerciseDefinition, _ sets: [(Double, Int)]) -> ExerciseLog {
        ExerciseLog(
            exerciseID: exercise.id, exerciseName: exercise.name,
            repMinAtTime: exercise.repMin, repMaxAtTime: exercise.repMax,
            weightIncrementKgAtTime: exercise.weightIncrementKg,
            sets: sets.enumerated().map { WorkoutSetLog(setNumber: $0.offset + 1, weightKg: $0.element.0, reps: $0.element.1) }
        )
    }

    static func main() {
        let press = ExerciseDefinition(name: "Incline Press", category: .chest, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 120, weightIncrementKg: 2.5)

        check(ProgressionEngine.recommendation(for: press, previous: log(press, [(80, 12), (80, 12), (80, 12)])).action == .increaseWeight(suggestedKg: 82.5),
              "3x12 at 80 kg -> try 82.5 kg")
        check(ProgressionEngine.recommendation(for: press, previous: log(press, [(80, 12), (80, 11), (80, 9)])).action == .keepWeight(targetTotalReps: 33),
              "12/11/9 -> keep weight, beat 32 total reps")
        check(ProgressionEngine.recommendation(for: press, previous: log(press, [(80, 12), (80, 12)])).action == .keepWeight(targetTotalReps: 25),
              "only 2 of 3 planned sets -> don't increase yet")
        check(ProgressionEngine.recommendation(for: press, previous: log(press, [(81, 12), (81, 12), (81, 12)])).action == .increaseWeight(suggestedKg: 83.5),
              "odd starting weight still adds exactly one increment")

        let raise = ExerciseDefinition(name: "Lateral Raise", category: .shoulders, repMin: 12, repMax: 20, defaultSets: 3, restSeconds: 60, weightIncrementKg: 1)
        check(ProgressionEngine.recommendation(for: raise, previous: log(raise, [(10, 20), (10, 20), (10, 20)])).action == .increaseWeight(suggestedKg: 11),
              "12-20 exercise uses its own top of range")

        let lastTime = log(press, [(80, 10), (80, 9), (80, 8)])
        let today = log(press, [(80, 10), (80, 10), (80, 9)])
        check(ProgressionEngine.compare(current: today, previous: lastTime).kind == .improved,
              "10/9/8 -> 10/10/9 counts as progress")

        // Live workout flow
        let routine = WorkoutRoutine(name: "Test", exercises: [RoutineExercise(exercise: press, order: 0), RoutineExercise(exercise: raise, order: 1)])
        var state = ActiveWorkoutState(routine: routine)
        check(state.completeSet(weightKg: 80, reps: 10, targetWeightKg: nil, targetReps: nil) == .rest(seconds: 120), "set 1 starts the exercise's rest timer")
        _ = state.completeSet(weightKg: 80, reps: 10, targetWeightKg: nil, targetReps: nil)
        _ = state.completeSet(weightKg: 80, reps: 9, targetWeightKg: nil, targetReps: nil)
        check(state.exerciseIndex == 1 && state.setIndex == 0, "after 3 sets it moves to the next exercise")
        for _ in 0..<2 { _ = state.completeSet(weightKg: 10, reps: 15, targetWeightKg: nil, targetReps: nil) }
        check(state.completeSet(weightKg: 10, reps: 15, targetWeightKg: nil, targetReps: nil) == .allDone && state.isComplete, "last set reports all done")
        check(state.makeLog().totalSets == 6, "workout log keeps every set")
        check(state.revision == 6, "each change bumps the sync revision")

        // Consistency
        let calendar = Calendar.current
        let now = Date()
        var logs: [WorkoutLog] = []
        for week in 1...4 {
            for day in 0..<3 {
                let date = calendar.date(byAdding: .day, value: -(7 * week) + day, to: now)!
                logs.append(WorkoutLog(routineID: routine.id, routineName: "Test", startedAt: date, endedAt: date.addingTimeInterval(3600), exercises: [log(press, [(80, 10)])]))
            }
        }
        let stats = ConsistencyCalculator.stats(logs: logs, weeklyGoal: 5, now: now)
        check(stats.averagePerWeek < 4.5, "3 sessions/week detected against a 5-day goal")
        // MK29: attendance decides whether the coach changes the training or pushes showing up.
        let missed29 = ConsistencyCalculator.attendance(logs: logs, weeklyGoal: 5, now: now)
        check(missed29.due >= 15 && missed29.missing, "3 of 5 sessions a week: missing sessions — got \(missed29)")
        check(!ConsistencyCalculator.attendance(logs: logs, weeklyGoal: 5, now: now, off: { _ in 2 }).missing
              && !ConsistencyCalculator.attendance(logs: [], weeklyGoal: 5, now: now).missing,
              "…not when two days a week were sick or travel days, and not before there's any history")

        // Supersets: A1 → A2 without rest, rest after the pair
        let curl = ExerciseDefinition(name: "Curl", category: .biceps, repMin: 10, repMax: 15, defaultSets: 2, restSeconds: 60, weightIncrementKg: 1)
        let pushdown = ExerciseDefinition(name: "Pushdown", category: .triceps, repMin: 10, repMax: 15, defaultSets: 2, restSeconds: 60, weightIncrementKg: 2.5)
        let arms = WorkoutRoutine(name: "Arms", exercises: [
            RoutineExercise(exercise: curl, order: 0, supersetWithNext: true),
            RoutineExercise(exercise: pushdown, order: 1)
        ])
        var ss = ActiveWorkoutState(routine: arms)
        check(ss.supersetLabel(for: 0) == "A1" && ss.supersetLabel(for: 1) == "A2", "superset labels A1/A2")
        check(ss.completeSet(weightKg: 15, reps: 12, targetWeightKg: nil, targetReps: nil) == .supersetNext && ss.exerciseIndex == 1, "A1 goes straight to A2")
        check(ss.completeSet(weightKg: 30, reps: 12, targetWeightKg: nil, targetReps: nil) == .rest(seconds: 60) && ss.exerciseIndex == 0, "rest after A2, back to A1")

        // Swap: Chest Press → Bench Press is logged separately
        let bench = ExerciseDefinition(name: "Bench Press", category: .chest, repMin: 6, repMax: 10, defaultSets: 2, restSeconds: 120, weightIncrementKg: 2.5)
        let chestPress = ExerciseDefinition(name: "Chest Press", category: .chest, repMin: 8, repMax: 12, defaultSets: 2, restSeconds: 120, weightIncrementKg: 2.5, alternatives: [bench])
        var sw = ActiveWorkoutState(routine: WorkoutRoutine(name: "Chest", exercises: [RoutineExercise(exercise: chestPress, order: 0)]))
        _ = sw.completeSet(weightKg: 70, reps: 10, targetWeightKg: nil, targetReps: nil)
        check(sw.swapOptions(for: sw.routine.exercises[0]).map(\.name) == ["Bench Press"], "swap options come from presets")
        sw.swapExercise(at: 0, to: bench)
        _ = sw.completeSet(weightKg: 60, reps: 8, targetWeightKg: nil, targetReps: nil)
        let swLog = sw.makeLog()
        check(swLog.exercises.map(\.exerciseName) == ["Chest Press", "Bench Press"], "both exercises saved with their own sets")
        check(swLog.exercises.last?.swappedFromName == "Chest Press", "swap is recorded")

        // PR detection
        let historyLog = WorkoutLog(routineID: routine.id, routineName: "Test", startedAt: now.addingTimeInterval(-86_400 * 3),
                                    endedAt: now.addingTimeInterval(-86_400 * 3 + 3600), exercises: [log(press, [(80, 10), (80, 9)])])
        var prState = ActiveWorkoutState(routine: routine)
        _ = prState.completeSet(weightKg: 82.5, reps: 8, targetWeightKg: nil, targetReps: nil, history: [historyLog])
        check(prState.lastPR?.kind == .heaviestWeight, "heavier than ever = PR")
        var noPR = ActiveWorkoutState(routine: routine)
        _ = noPR.completeSet(weightKg: 80, reps: 9, targetWeightKg: nil, targetReps: nil, history: [historyLog])
        check(noPR.lastPR == nil, "matching last time isn't a PR")

        // Program phases & deload
        check(ProgramPhase.adjust(press, for: .strength).repMin == 5 && ProgramPhase.adjust(press, for: .strength).repMax == 8, "strength block: 8–12 → 5–8")
        check(ProgramPhase.deloadWeight(80, increment: 2.5) == 72.5, "deload ≈ 90% rounded to increment")
        check(ProgressionEngine.recommendation(for: ProgramPhase.adjust(press, for: .strength),
                                               previous: log(press, [(80, 12), (80, 12), (80, 12)])).action == .increaseWeight(suggestedKg: 90),
              "8–12 → 5–8 block re-aims from strength: 80 kg × 12 → ~90 kg")
        var profile = UserProfile()
        profile.deloadUntil = now.addingTimeInterval(86_400)
        let deloadState = ActiveWorkoutState.start(routine: routine, profile: profile)
        check(deloadState.deload && deloadState.routine.exercises[0].exercise.defaultSets == 2, "deload drops a set")
        let plan = ProgramPlan(name: "P", blocks: [ProgramBlock(phase: .hypertrophy, weeks: 2), ProgramBlock(phase: .strength, weeks: 1)],
                               startDate: now.addingTimeInterval(-15 * 86_400))
        check(plan.position(at: now)?.block.phase == .strength, "program position follows the calendar")

        // Strong import
        let csv = """
        "Workout #";"Date";"Workout Name";"Duration (sec)";"Exercise Name";"Set Order";"Weight (kg)";"Reps";"RPE";"Distance (meters)";"Seconds";"Notes";"Workout Notes"
        "1";"2025-04-29 12:00:00";"Chest";"3600";"Bench Press (Barbell)";"W";"40.0";"10";"";"";"";"";""
        "1";"2025-04-29 12:00:00";"Chest";"3600";"Bench Press (Barbell)";"1";"100.0";"10";"";"";"";"";""
        "1";"2025-04-29 12:00:00";"Chest";"3600";"Treadmill";"1";"0";"0";"";"2000";"900";"";""
        """
        if let parsed = try? StrongImporter.parse(csv) {
            check(parsed.rows.count == 2 && parsed.detectedUnit == .kg, "Strong CSV parsed, warm-up skipped")
            let built = StrongImporter.buildWorkouts(from: parsed, unit: .kg, mapping: ["Bench Press (Barbell)": bench], existing: [])
            check(built.workouts.count == 1 && built.workouts[0].exercises[0].exerciseName == "Bench Press", "mapped to your exercise")
            check(built.workouts[0].exercises[1].isCardio && built.workouts[0].exercises[1].totalDistanceKm == 2, "cardio row imported with distance")
            let again = StrongImporter.buildWorkouts(from: parsed, unit: .kg, mapping: [:], existing: built.workouts)
            check(again.workouts.isEmpty && again.duplicatesSkipped == 1, "re-import skips duplicates")
        } else {
            check(false, "Strong CSV parsed")
        }

        // Readiness
        let startOfToday = Calendar.current.startOfDay(for: now)
        let rested = ReadinessEngine.evaluate(sleep: [SleepNight(date: startOfToday, hoursAsleep: 4.5)], restingHR: [], hrv: [], now: now)
        check(rested?.level == .moderate || rested?.level == .low, "short sleep lowers readiness")

        // Monthly report + milestones
        let report = MonthlyReportBuilder.build(month: now, logs: logs + [historyLog], weeklyGoal: 3, style: .analytical, now: now)
        check(report.title.isEmpty == false, "monthly report builds")
        // MK28: a month in progress is compared with the same days of the one before, and only gym sessions count.
        do {
            func session(_ month: Int, _ day: Int, routine: UUID = UUID()) -> WorkoutLog {
                let date = Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: 18))!
                return WorkoutLog(routineID: routine, routineName: "Chest", startedAt: date, endedAt: date.addingTimeInterval(3600),
                                  exercises: [ExerciseLog(exerciseID: UUID(), exerciseName: "Bench Press", repMinAtTime: 8, repMaxAtTime: 12,
                                                          weightIncrementKgAtTime: 2.5, sets: [WorkoutSetLog(setNumber: 1, weightKg: 60, reps: 10)])])
            }
            let logs = [session(3, 2), session(3, 5), session(3, 20), session(3, 25), session(4, 2), session(4, 6), session(4, 7, routine: CardioIDs.run)]
            func april(asOf day: Int, _ month: Int) -> MonthlyReport {
                let now = Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: 22))!
                let inApril = Calendar.current.date(from: DateComponents(year: 2026, month: 4, day: 10))!
                return MonthlyReportBuilder.build(month: inApril, logs: logs, weeklyGoal: 3, style: .analytical, now: now)
            }
            let partial = april(asOf: 10, 4), whole = april(asOf: 5, 5)
            check(partial.inProgress && partial.workouts == 2 && partial.previousWorkouts == 2, "10 April: against 1–10 March, and the run isn't a gym session")
            check(!whole.inProgress && whole.previousWorkouts == 4, "a finished month: against the whole one before")
        }
        // MK25.1 recap: fat and lean mass from body weight × body fat %.
        let march = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 15))!
        let marchStart = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 8))!
        let marchEnd = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 8))!
        let bodyReport = MonthlyReportBuilder.build(month: march, logs: [], weeklyGoal: 3, style: .analytical,
                                                    bodyWeight: [BodyMetricPoint(metric: .bodyWeight, date: marchStart, value: 80),
                                                                 BodyMetricPoint(metric: .bodyWeight, date: marchEnd, value: 81)],
                                                    bodyFat: [BodyMetricPoint(metric: .bodyFatPercentage, date: marchStart, value: 20),
                                                              BodyMetricPoint(metric: .bodyFatPercentage, date: marchEnd, value: 19)],
                                                    now: march.addingTimeInterval(30 * 86_400))
        check(abs((bodyReport.fatMassChange ?? 0) + 0.61) < 0.01 && abs((bodyReport.leanMassChange ?? 0) - 1.61) < 0.01,
              "80 kg at 20% → 81 kg at 19%: fat −0.61 kg, lean +1.61 kg — got \(bodyReport.fatMassChange ?? -99), \(bodyReport.leanMassChange ?? -99)")
        let milestones = Milestones.compute(logs: logs, weeklyGoal: 3, upTo: now)
        check(milestones.achieved.contains { $0.id == "w10" }, "10-workout milestone reached")

        // Skip an exercise and come back to it
        var skip = ActiveWorkoutState(routine: routine)
        skip.skipExercise(at: 0)
        check(skip.exerciseIndex == 1 && skip.isFinished(skip.routine.exercises[0]), "skip moves on and counts as done")
        skip.jump(toExercise: 0)
        check(!skip.isSkipped(skip.routine.exercises[0]) && skip.exerciseIndex == 0, "tapping a skipped exercise brings it back")

        // MK28: today's abs exercise isn't in any routine; the Watch still gets its last session.
        do {
            let withAbs = FixedSplit.withAbs(SeedData.homeSplitRoutines[0], slot: .chest)
            let raise = withAbs.exercises.last!.exercise
            let log = WorkoutLog(routineID: UUID(), routineName: "Chest 1", startedAt: now, endedAt: now, exercises: [
                ExerciseLog(exerciseID: raise.id, exerciseName: raise.name, repMinAtTime: 10, repMaxAtTime: 15, weightIncrementKgAtTime: 0,
                            sets: [WorkoutSetLog(setNumber: 1, weightKg: 0, reps: 12)])])
            var snapshot = AppSnapshot(routines: SeedData.homeSplitRoutines, workoutLogs: [log], weeklyGoal: 5)
            check(snapshot.trimmedForWatch().workoutLogs.isEmpty, "an exercise in no routine isn't sent")
            snapshot.sessions = [PlannedSession(day: now, routine: withAbs)]
            let sent = snapshot.trimmedForWatch()
            check(sent.workoutLogs.count == 1 && sent.sessions?.first?.routine.exercises.last?.exercise.name == raise.name,
                  "today's session goes to the Watch with its abs and their last session")
        }

        // Watch sync codec
        if let packed = try? SyncCodec.pack(.snapshot, AppSnapshot(routines: SeedData.starterRoutines, workoutLogs: logs, weeklyGoal: 4)),
           let unpacked = try? SyncCodec.unpack(packed), let snap = try? unpacked.decode(AppSnapshot.self) {
            check(snap.routines.count == SeedData.starterRoutines.count && unpacked.type == .snapshot, "compressed sync payload round-trips")
        } else {
            check(false, "compressed sync payload round-trips")
        }

        // Assisted pull-ups: weight is assistance, so progress = LESS weight
        let assisted = ExerciseDefinition(name: "Assisted Pull-up", category: .back, repMin: 6, repMax: 10, defaultSets: 3, restSeconds: 120, weightIncrementKg: 2.5)
        check(assisted.isAssisted, "assisted exercise detected by name")
        check(ProgressionEngine.recommendation(for: assisted, previous: log(assisted, [(30, 10), (30, 10), (30, 10)])).action == .increaseWeight(suggestedKg: 27.5),
              "assisted 3x10 at 30 kg -> 27.5 kg assistance (harder)")
        check(ProgressionEngine.recommendation(for: assisted, previous: log(assisted, [(30, 5), (30, 4), (30, 4)])).action == .reduceWeight(suggestedKg: 32.5),
              "assisted all below 6 reps -> more assistance")
        check(log(assisted, [(30, 8)]).estimatedOneRepMaxKg == 0, "assisted kept out of 1RM analytics")
        let assistedRoutine = WorkoutRoutine(name: "Back", exercises: [RoutineExercise(exercise: assisted, order: 0)])
        let past = WorkoutLog(routineID: assistedRoutine.id, routineName: "Back", startedAt: .now.addingTimeInterval(-86_400),
                              endedAt: .now.addingTimeInterval(-82_800), exercises: [log(assisted, [(30, 8), (30, 8), (30, 7)])])
        var assistedState = ActiveWorkoutState(routine: assistedRoutine)
        _ = assistedState.completeSet(weightKg: 27.5, reps: 7, targetWeightKg: nil, targetReps: nil, history: [past])
        check(assistedState.lastPR?.kind == .leastAssistance, "less assistance than ever = PR")
        var noAssistPR = ActiveWorkoutState(routine: assistedRoutine)
        _ = noAssistPR.completeSet(weightKg: 35, reps: 10, targetWeightKg: nil, targetReps: nil, history: [past])
        check(noAssistPR.lastPR == nil, "more assistance is never a PR")

        // Editing / deleting logged sets and changing the plan mid-workout
        var editState = ActiveWorkoutState(routine: assistedRoutine)
        _ = editState.completeSet(weightKg: 30, reps: 8, targetWeightKg: nil, targetReps: nil, history: [past])
        _ = editState.completeSet(weightKg: 30, reps: 8, targetWeightKg: nil, targetReps: nil, history: [past])
        let firstID = editState.sets(for: editState.routine.exercises[0])[0].id
        editState.editSet(id: firstID, weightKg: 25, reps: 7, rir: 1, history: [past])
        check(editState.sets(for: editState.routine.exercises[0])[0].isPR == true && editState.lastPR?.id == firstID,
              "editing a set to less assistance makes it a PR")
        editState.editSet(id: firstID, weightKg: 32.5, reps: 7, rir: 1, history: [past])
        check(editState.sets(for: editState.routine.exercises[0])[0].isPR == nil && editState.lastPR == nil,
              "editing a PR set back down removes the PR")
        editState.deleteSet(id: firstID, history: [past])
        let remaining = editState.sets(for: editState.routine.exercises[0])
        check(remaining.count == 1 && remaining[0].setNumber == 1, "deleting a set renumbers the rest")
        editState.setPlannedSets(1, at: 0)
        check(editState.routine.exercises[0].exercise.defaultSets == 1 && editState.isComplete, "dropping to 1 planned set finishes the exercise")
        editState.setPlannedSets(0, at: 0)
        check(editState.routine.exercises[0].exercise.defaultSets == 1, "planned sets never below what's logged")
        let newOption = assisted.makeAlternative(named: "Band Pull-up")
        editState.addSwapOption(newOption, at: 0)
        check(editState.swapOptions(for: editState.routine.exercises[0]).contains { $0.id == newOption.id }, "new swap option is offered")
        editState.swapExercise(at: 0, to: newOption)
        check(editState.swapOptions(for: editState.routine.exercises[0]).contains { $0.id == assisted.id }, "can swap back after using the new option")

        // iPhone and Watch both log a set at the same moment: the merge keeps both
        var phoneCopy = ActiveWorkoutState(routine: assistedRoutine)
        _ = phoneCopy.completeSet(weightKg: 30, reps: 8, targetWeightKg: nil, targetReps: nil, history: [past])
        var watchCopy = phoneCopy
        _ = phoneCopy.completeSet(weightKg: 30, reps: 8, targetWeightKg: nil, targetReps: nil, history: [past], now: .now.addingTimeInterval(60))
        _ = watchCopy.completeSet(weightKg: 32.5, reps: 7, targetWeightKg: nil, targetReps: nil, history: [past], now: .now.addingTimeInterval(61))
        let mergedCopy = phoneCopy.merged(with: watchCopy)
        let mergedSets = mergedCopy.sets(for: mergedCopy.routine.exercises[0])
        check(mergedSets.count == 3 && mergedSets.map(\.setNumber) == [1, 2, 3]
              && mergedCopy.revision > max(phoneCopy.revision, watchCopy.revision),
              "simultaneous sets on both devices are both kept")

        // MK9: per-set targets (same weight every set) and re-aiming after a set
        let last1098 = log(press, [(80, 10), (80, 9), (80, 8)])
        let keepPlan = ProgressionEngine.setPlan(for: press, previous: last1098, recent: [last1098])
        check(keepPlan.targets.map(\.reps) == [10, 10, 9] && keepPlan.targets.allSatisfy { $0.weightKg == 80 },
              "10/9/8 at 80 kg → plan 80 kg × 10/10/9")
        let topped = log(press, [(80, 12), (80, 12), (80, 12)])
        let upPlan = ProgressionEngine.setPlan(for: press, previous: topped, recent: [topped])
        check(upPlan.targets.allSatisfy { $0.weightKg == 82.5 && $0.reps == 8 }, "3×12 → 82.5 kg × 8 on every set")
        let shortSet = [WorkoutSetLog(setNumber: 1, weightKg: 80, reps: 7)]
        let lighter = keepPlan.adjusted(afterSet: 0, done: shortSet, exercise: press)
        check(lighter.targets[1].weightKg == 80 && lighter.suggestedWeightKg == 77.5 && lighter.adjustment != nil,
              "set 1 below the range → suggests one step lighter (MK10: you choose)")
        let twoShort = [WorkoutSetLog(setNumber: 1, weightKg: 80, reps: 8)]
        let fewer = keepPlan.adjusted(afterSet: 0, done: twoShort, exercise: press)
        check(fewer.targets[1].weightKg == 80 && fewer.targets[1].reps == 9 && fewer.targets[2].reps == 8,
              "set 1 two short → same weight, a rep less on the rest")

        // MK9: time budget trims sets before skipping exercises
        let budgetRoutine = WorkoutRoutine(name: "B", exercises: (0..<3).map { index in
            RoutineExercise(exercise: ExerciseDefinition(name: "Lift \(index)", category: .chest, defaultSets: 3, restSeconds: 120), order: index)
        })
        let budgetState = ActiveWorkoutState(routine: budgetRoutine)
        check(TimeBudget.estimateMinutes(budgetState) == 23, "3 exercises × 3 sets ≈ 23 min")
        let rank: (RoutineExercise) -> Double = { item in Double(3 - (budgetRoutine.exercises.firstIndex { $0.id == item.id } ?? 0)) }
        let trimmed = TimeBudget.fit(budgetState, minutes: 18, priority: rank).state
        check(trimmed.routine.exercises.map(\.exercise.defaultSets) == [3, 2, 2] && (trimmed.skippedItems ?? []).isEmpty,
              "18 min: sets come off the least important exercises first")
        let tight = TimeBudget.fit(budgetState, minutes: 5, priority: rank).state
        check(tight.isSkipped(tight.routine.exercises[2]) && !tight.isSkipped(tight.routine.exercises[0]),
              "5 min: only then is the least important exercise skipped")

        // MK9: corrected history re-checks PRs
        let day1 = WorkoutLog(routineID: routine.id, routineName: "P", startedAt: .now.addingTimeInterval(-7 * 86_400),
                              endedAt: .now.addingTimeInterval(-7 * 86_400 + 3600), exercises: [log(press, [(80, 8)])])
        let day2 = WorkoutLog(routineID: routine.id, routineName: "P", startedAt: .now.addingTimeInterval(-86_400),
                              endedAt: .now.addingTimeInterval(-86_400 + 3600), exercises: [log(press, [(85, 5)])])
        let fixed = [day2, day1].recomputingPRs()
        check(fixed[0].exercises[0].sets[0].isPR == true && fixed[1].exercises[0].sets[0].isPR == nil,
              "after a correction, 85 kg is a PR over the earlier 80 kg (first session never is)")

        // MK9.1: exercise library matching
        check(ExerciseLibrary.profile(for: "Incline DB Press")?.name == "Incline Dumbbell Press", "library: Incline DB Press")
        check(ExerciseLibrary.profile(for: "Lat Pulldown (Hammer Strength)")?.name == "Lat Pulldown", "library ignores the machine name")
        check(ExerciseLibrary.profile(for: "Leg Press Calf Raise")?.name == "Standing Calf Raise", "library: longest match wins")
        check(ExerciseLibrary.profile(for: "Assisted Pull-up")?.name == "Assisted Pull-up", "library: assisted pull-up")
        check(ExerciseLibrary.profile(for: "Dumbbell Shoulder Press")?.name == "Dumbbell Shoulder Press", "library: DB shoulder press")
        check(ExerciseLibrary.muscles(for: "Bench Press", category: .chest)[.triceps] == 0.5, "bench counts triceps as half a set")

        // MK9.1: autoregulation — every set had 3+ reps left → go up now
        let easySets = (1...3).map { WorkoutSetLog(setNumber: $0, weightKg: 80, reps: 10, rir: 3) }
        let easy = ExerciseLog(exerciseID: press.id, exerciseName: press.name, repMinAtTime: 8, repMaxAtTime: 12,
                               weightIncrementKgAtTime: 2.5, sets: easySets)
        check(ProgressionEngine.recommendation(for: press, previous: easy).action == .increaseWeight(suggestedKg: 82.5),
              "3 × 10 with 3+ reps left → 82.5 kg")

        // MK9.1: routine check and builder
        let libBench = ExerciseDefinition(name: "Barbell Bench Press", category: .chest, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 60)
        let auditRoutine = WorkoutRoutine(name: "Push", exercises: [RoutineExercise(exercise: libBench, order: 0)])
        let findings = CoachBrain.audit(routines: [auditRoutine], profile: UserProfile())
        check(findings.contains { if case .rest = $0.change { return true } else { return false } }, "audit: 60 s rest on bench is too short")
        check(findings.contains { $0.muscle == .hamstrings }, "audit: no hamstring work flagged")
        let built = RoutineBuilder.build(RoutineBuildRequest(daysPerWeek: 4, minutes: 60, focus: .size, priorities: []))
        check(built.count == 4 && built.allSatisfy { TimeBudget.estimateMinutes(ActiveWorkoutState(routine: $0)) <= 60 },
              "builder: 4 routines that fit 60 min")

        // MK9.1: run stats
        var run = CardioSession(id: UUID(), kind: .run, indoor: false, startedAt: .now, endedAt: .now, activeSeconds: 1780,
                                distanceKm: 6, splits: [300, 300, 300, 300, 300, 280])
        run.averageHeartRate = 150
        check(RunStats.best1k([run])?.seconds == 280 && RunStats.best5k([run])?.seconds == 1480, "best 1 km / 5 km from splits")
        check(CardioFormat.pace(312) == "5:12" && run.workoutLog.exercises.first?.isCardio == true, "pace format and run counts as cardio")

        // MARK: MK10 test bench — simulated training histories through the coach

        let day10: TimeInterval = 86_400
        let now10 = Calendar.current.startOfDay(for: .now).addingTimeInterval(12 * 3600)
        func def(_ name: String, _ category: ExerciseCategory, sets: Int, step: Double = 2.5) -> ExerciseDefinition {
            let info = ExerciseLibrary.profile(named: name)
            return ExerciseDefinition(name: name, category: category, repMin: info?.repMin ?? 8, repMax: info?.repMax ?? 12,
                                      defaultSets: sets, restSeconds: info?.restSeconds ?? 120, weightIncrementKg: step)
        }
        func session(_ routine: WorkoutRoutine, _ date: Date, _ loads: [String: (Double, Int)], rir: Int? = nil) -> WorkoutLog {
            let exercises = routine.exercises.compactMap { item -> ExerciseLog? in
                guard let load = loads[item.exercise.name] else { return nil }
                let sets = (1...item.exercise.defaultSets).map {
                    WorkoutSetLog(setNumber: $0, weightKg: load.0, reps: load.1, completedAt: date, rir: rir)
                }
                return ExerciseLog(exerciseID: item.exercise.id, exerciseName: item.exercise.name, repMinAtTime: item.exercise.repMin,
                                   repMaxAtTime: item.exercise.repMax, weightIncrementKgAtTime: item.exercise.weightIncrementKg,
                                   sets: sets, category: item.exercise.category)
            }
            return WorkoutLog(routineID: routine.id, routineName: routine.name, startedAt: date, endedAt: date.addingTimeInterval(3600),
                              exercises: exercises)
        }

        // Stalled intermediate: 6 weeks, 2 sessions a week, chest volume very high, nothing moving.
        let benchDef = def("Barbell Bench Press", .chest, sets: 4)
        let lateralDef = def("Lateral Raise", .shoulders, sets: 5, step: 1)
        let push = WorkoutRoutine(name: "Push", exercises: [
            RoutineExercise(exercise: benchDef, order: 0),
            RoutineExercise(exercise: def("Incline Dumbbell Press", .chest, sets: 4), order: 1),
            RoutineExercise(exercise: def("Cable Fly", .chest, sets: 4), order: 2),
            RoutineExercise(exercise: def("Machine Chest Press", .chest, sets: 4), order: 3),
            RoutineExercise(exercise: lateralDef, order: 4)])
        var stuckLogs: [WorkoutLog] = []
        for index in 0..<12 {
            let date = now10.addingTimeInterval(-Double(42 - index * 3 - 1) * day10)
            let bench = index == 0 ? 95.0 : 100.0
            stuckLogs.append(session(push, date, ["Barbell Bench Press": (bench, 8), "Incline Dumbbell Press": (30, 10),
                                                  "Cable Fly": (20, 12), "Machine Chest Press": (60, 10), "Lateral Raise": (10, 15)]))
        }
        let benchID = push.exercises[0].id
        let lateralID = push.exercises[4].id
        let stallsFound = CoachBrain.stalls(routines: [push], logs: stuckLogs, now: now10)
        check(stallsFound.contains { $0.item.id == benchID && $0.weeks >= 3 }, "bench at 100 kg for 5+ weeks is a stall")
        let stuckIdeas = CoachBrain.proposals(routines: [push], logs: stuckLogs, profile: UserProfile(), context: CoachInputs(now: now10))
        check(stuckIdeas.contains { $0.id == "stall-\(benchID)-less" }, "stalled bench on ~32 chest sets a week → cut a set, not add one")
        check(stuckIdeas.contains { $0.id == "stall-\(lateralID)-swap" }, "stalled lateral raise (accessory) → swap it")
        check(!stuckIdeas.contains { proposal in
            if case let .sets(_, itemID, to) = proposal.change { return itemID == benchID && to > benchDef.defaultSets } else { return false }
        }, "never suggests more bench sets while chest volume is too high")

        // Same history on a cut: holding strength is fine.
        let cutIdeas = CoachBrain.proposals(routines: [push], logs: stuckLogs, profile: UserProfile(),
                                            context: CoachInputs(nutritionPhase: .cutting, now: now10))
        check(cutIdeas.contains { $0.id.hasPrefix("stall-cut") && $0.reason.contains("Barbell Bench Press") && $0.change == .info },
              "on a cut, plateaus are one 'hold steady' card, not changes")
        check(!cutIdeas.contains { if case .addExercise = $0.change { return true } else { return false } }, "no added exercises on a cut")

        // Grinding to failure: recovery comes first.
        let failLogs = stuckLogs.map { workout -> WorkoutLog in
            var copy = workout
            for e in copy.exercises.indices { for s in copy.exercises[e].sets.indices { copy.exercises[e].sets[s].rir = 0 } }
            return copy
        }
        let failIdeas = CoachBrain.proposals(routines: [push], logs: failLogs, profile: UserProfile(), context: CoachInputs(now: now10))
        check(failIdeas.contains { $0.id.hasPrefix("stall-recovery") && $0.reason.contains("Barbell Bench Press") },
              "every set to failure → one 'recover first' card")

        // Beginner adding weight every session: no stalls.
        var growingLogs: [WorkoutLog] = []
        for index in 0..<12 {
            let date = now10.addingTimeInterval(-Double(42 - index * 3 - 1) * day10)
            growingLogs.append(session(push, date, ["Barbell Bench Press": (60 + Double(index) * 2.5, 8), "Lateral Raise": (6 + Double(index), 12)]))
        }
        check(CoachBrain.stalls(routines: [push], logs: growingLogs, now: now10).isEmpty, "steady progress is never called a stall")

        // Pain: a sore shoulder on bench → gentler machine swap.
        let benchOnly = WorkoutRoutine(name: "Chest", exercises: [RoutineExercise(exercise: benchDef, order: 0)])
        let pain = PainFlag(exercise: benchDef, area: .shoulder, severity: 2)
        let painIdeas = CoachBrain.painProposals(routines: [benchOnly], flags: [pain])
        check(painIdeas.contains { proposal in
            if case let .swapExercise(_, _, name) = proposal.change { return name == "Machine Chest Press" } else { return false }
        },
              "shoulder pain on bench → Machine Chest Press while it heals")

        // Hard sets: 4+ reps left counts half.
        check(WorkoutSetLog(setNumber: 1, weightKg: 50, reps: 10, rir: 4).hardSetValue == 0.5
              && WorkoutSetLog(setNumber: 1, weightKg: 50, reps: 10, rir: 1).hardSetValue == 1, "easy sets count as half a hard set")

        // Blocks: effort 3 → 2 → 1 → 1 then a deload at 4+.
        func profileStarted(_ daysAgo: Int) -> UserProfile {
            var profile = UserProfile()
            profile.program = ProgramPlan.coachedBlock(focus: .size, buildWeeks: 4, start: now10.addingTimeInterval(-Double(daysAgo) * day10))
            return profile
        }
        check([0, 8, 15, 22, 29].map { EffortTarget.reps(profile: profileStarted($0), at: now10) } == [3, 2, 1, 1, 4],
              "block effort targets: 3, 2, 1, 1 reps left, then deload")
        check(EffortTarget.reps(profile: UserProfile(), at: now10) == 2, "no block: 2 reps left")

        // Block review during the deload week.
        let blockProfile = profileStarted(30)
        let blockStart = Calendar.current.startOfDay(for: now10.addingTimeInterval(-30 * day10))
        var blockLogs: [WorkoutLog] = []
        for index in 0..<8 {
            blockLogs.append(session(benchOnly, blockStart.addingTimeInterval(Double(index) * 3.5 * day10 + 3600),
                                     ["Barbell Bench Press": (100 + Double(index) * 1.25, 8)]))
        }
        let review = CoachBrain.blockReview(profile: blockProfile, logs: blockLogs, now: now10)
        check(review?.lifts.first { $0.name == "Barbell Bench Press" }.map { $0.percent > 3 } ?? false, "block review: bench up over the block")

        // First set short: suggest a lighter weight, don't change it.
        let short = SetPlan(targets: Array(repeating: SetTarget(weightKg: 100, reps: 8, rir: 2), count: 3), reason: "")
            .adjusted(afterSet: 0, done: [WorkoutSetLog(setNumber: 1, weightKg: 100, reps: 5)], exercise: benchDef)
        check(short.suggestedWeightKg == 97.5 && short.targets[1].weightKg == 100 && short.targets[1].rir == 2,
              "set 1 was 5 of 8 → suggest 97.5 kg, plan stays at 100 kg")

        // Basketball last night + leg day today.
        let legs = WorkoutRoutine(name: "Legs", exercises: [RoutineExercise(exercise: def("Back Squat", .legs, sets: 4), order: 0)])
        var game = CardioSession(id: UUID(), kind: .basketball, indoor: true, startedAt: now10.addingTimeInterval(-20 * 3600),
                                 endedAt: now10.addingTimeInterval(-18.5 * 3600), activeSeconds: 90 * 60)
        game.effort = 8
        check(game.sessionLoad == 720, "session load = effort 8 × 90 min")
        check(CoachBrain.shortRest(for: legs, logs: [], cardio: [game], readiness: nil, now: now10) == "your hard basketball in the last day is still in your legs",
              "hard basketball yesterday → a set less on leg day")
        check(CoachBrain.shortRest(for: benchOnly, logs: [], cardio: [game], readiness: nil, now: now10) == nil, "…but not before an upper-body day")

        // Consistency: 4-day routines, training once a week for 7 weeks.
        let fourDays = (1...4).map { WorkoutRoutine(name: "Day \($0)", exercises: [RoutineExercise(exercise: benchDef, order: 0)]) }
        let rare = (0..<7).map { session(fourDays[0], now10.addingTimeInterval(-Double(48 - $0 * 7) * day10), ["Barbell Bench Press": (100 + Double($0) * 2.5, 8)]) }
        check(CoachBrain.consistency(routines: fourDays, logs: rare, plans: [], now: now10).contains { $0.id.hasPrefix("fit-split") },
              "4 routines but training once a week → suggest a split that fits")

        // MARK: MK10.1 — set-by-set comparison, coach's brief, heart rate

        let curlDef = ExerciseDefinition(name: "Cable Curl", category: .biceps, repMin: 8, repMax: 12, defaultSets: 3, restSeconds: 75, weightIncrementKg: 2.5)
        let last888 = log(curlDef, [(20, 8), (20, 8), (20, 8)])
        let today996 = [(20.0, 9), (20.0, 9), (20.0, 6)].enumerated().map { WorkoutSetLog(setNumber: $0.offset + 1, weightKg: $0.element.0, reps: $0.element.1) }
        let lopsided = SetComparison.advice(current: today996, previous: last888, repMin: 8, repMax: 12, assisted: false) ?? ""
        check(lopsided.contains("Same total (24)") && lopsided.contains("9·8·8"), "9·9·6 vs 8·8·8 → same total, ran out on set 3, aim 9·8·8")
        check(SetComparison.evenTargets(total: 25, sets: 3) == [9, 8, 8], "25 reps over 3 sets → 9·8·8")
        let upAll = [(20.0, 9), (20.0, 9), (20.0, 9)].enumerated().map { WorkoutSetLog(setNumber: $0.offset + 1, weightKg: $0.element.0, reps: $0.element.1) }
        check(SetComparison.advice(current: upAll, previous: last888, repMin: 8, repMax: 12, assisted: false)?.hasPrefix("Up on every set") == true,
              "9·9·9 vs 8·8·8 → up on every set")
        check(SetComparison.arrow(set: today996[2], index: 2, previous: last888)?.arrow == .down, "set 3: 6 vs 8 ↓")
        let lopsidedLog = log(curlDef, [(20, 9), (20, 9), (20, 6)])
        let evenPlan = ProgressionEngine.setPlan(for: curlDef, previous: lopsidedLog, recent: [lopsidedLog])
        check(evenPlan.targets.map(\.reps) == [9, 8, 8] && evenPlan.targets.allSatisfy { $0.weightKg == 20 },
              "after 9·9·6 the next plan evens out: 20 kg × 9·8·8")

        let routineID101 = UUID()
        let start101 = now10.addingTimeInterval(-2 * 3600)
        var lastWeek = WorkoutLog(routineID: routineID101, routineName: "Arms", startedAt: start101.addingTimeInterval(-7 * day10),
                                  endedAt: start101.addingTimeInterval(-7 * day10 + 3000), exercises: [last888])
        lastWeek.maxHeartRateBPM = 150
        var older = lastWeek
        older.id = UUID()
        older.startedAt = start101.addingTimeInterval(-14 * day10)
        older.maxHeartRateBPM = 154
        var strongSets = upAll
        strongSets[0].isPR = true
        var todayLog = WorkoutLog(routineID: routineID101, routineName: "Arms", startedAt: start101, endedAt: start101.addingTimeInterval(3000),
                                  exercises: [ExerciseLog(exerciseID: curlDef.id, exerciseName: curlDef.name, repMinAtTime: 8, repMaxAtTime: 12,
                                                          weightIncrementKgAtTime: 2.5, sets: strongSets)])
        todayLog.maxHeartRateBPM = 171
        todayLog.heartRateSeries = (0..<30).map { HeartRatePoint(t: $0 * 10, bpm: 110 + $0 * 2) }
        let brief = WorkoutBriefBuilder.make(for: todayLog, logs: [older, lastWeek, todayLog], style: .analytical)
        check(brief.rating == "Strong session" || brief.rating == "Solid session", "up on every set + a PR → a good rating (\(brief.rating))")
        check(brief.lines.first?.contains("PR") == true, "brief leads with what went well")
        let hr = HeartRateAnalysis.summary(for: todayLog, logs: [older, lastWeek, todayLog], maxHeartRate: 190)
        check(hr.peak == 171 && hr.usualPeak == 152, "peak 171 vs usual 152 for this routine")

        // MK10.2: runs and basketball don't count as sessions
        let runLog = CardioSession(id: UUID(), kind: .run, indoor: false, startedAt: now10, endedAt: now10.addingTimeInterval(1800),
                                   activeSeconds: 1800, distanceKm: 5).workoutLog
        let liftLog = session(benchOnly, now10.addingTimeInterval(-3600), ["Barbell Bench Press": (100, 8)])
        check(!runLog.countsAsTraining && liftLog.countsAsTraining, "a run is an extra; a lifting session counts")
        check(ConsistencyCalculator.stats(logs: [runLog, liftLog], weeklyGoal: 4, now: now10).thisWeekCount == 1,
              "weekly goal counts only the lifting session")

        // MK11: sleep schedule and consistency
        let cal11 = Calendar.current
        let evening11 = cal11.startOfDay(for: now10.addingTimeInterval(-86_400))
        var schedule11 = SleepSchedule.standard
        schedule11.bedtime[cal11.component(.weekday, from: evening11)] = 30   // 00:30 after midnight
        check(schedule11.bedtime(forNightOf: evening11) == evening11.addingTimeInterval(24.5 * 3600), "after-midnight bedtime lands on the next day")
        let onTime = SleepNight(date: cal11.startOfDay(for: now10), hoursAsleep: 6.5,
                                start: evening11.addingTimeInterval(24.75 * 3600), end: evening11.addingTimeInterval(31.1 * 3600))
        let report11 = SleepAnalysis.report(nights: [onTime], schedule: schedule11, now: now10)
        check(report11.lastNight?.bedMinutesOff == 15 && report11.lastNight?.wakeMinutesOff == 6 && report11.onScheduleStreak == 1,
              "bed 00:45 vs 00:30 (+15), up 07:06 vs 07:00 (+6): on schedule")
        let late = SleepNight(date: cal11.startOfDay(for: now10), hoursAsleep: 5,
                              start: evening11.addingTimeInterval(26 * 3600), end: evening11.addingTimeInterval(31 * 3600))
        check(SleepAnalysis.report(nights: [late], schedule: schedule11, now: now10).lateNights7 == 1, "bed at 02:00 vs 00:30 is a late night")

        // MK11.1: like-for-like comparisons
        let press11 = ExerciseDefinition(name: "Bench Press", category: .chest, repMin: 6, repMax: 10, defaultSets: 3, restSeconds: 120, weightIncrementKg: 2.5)
        let base11 = log(press11, [(80, 8), (80, 8), (80, 8)])
        check(ProgressionEngine.compare(current: log(press11, [(80, 8), (80, 8)]), previous: base11).kind == .matched,
              "two of three sets at the same reps is not a decline (fewer sets ≠ weaker)")
        check(ProgressionEngine.compare(current: log(press11, [(80, 8), (80, 8), (80, 8), (80, 6)]), previous: base11).kind == .matched,
              "an extra set is not 'improved'")
        check(ProgressionEngine.compare(current: log(press11, [(80, 8), (80, 8), (80, 7)]), previous: base11).kind == .matched,
              "one rep down is within noise")
        check(ProgressionEngine.compare(current: log(press11, [(80, 8), (80, 7), (80, 6)]), previous: base11).kind == .declined,
              "three reps down on matching sets is a decline")
        var easier = log(press11, [(80, 8), (80, 8), (80, 8)])
        var harder = base11
        for i in 0..<3 { easier.sets[i].rir = 3; harder.sets[i].rir = 1 }
        check(ProgressionEngine.compare(current: easier, previous: harder).kind == .improved,
              "same reps with more left in the tank counts as progress")
        check(ProgressionEngine.compare(current: harder, previous: easier).kind == .matched,
              "same reps but closer to failure is noted, not called progress")
        check(ProgressionEngine.compare(current: log(press11, [(75, 10), (75, 10), (75, 9)]), previous: base11).kind == .matched,
              "lighter for more reps at a similar est. 1RM is 'similar strength', not a decline")
        var newRange = log(press11, [(85, 5), (85, 5), (85, 5)])
        newRange.repMinAtTime = 4
        newRange.repMaxAtTime = 6
        check(ProgressionEngine.compare(current: newRange, previous: base11).kind == .matched,
              "a new rep range is judged on est. 1RM (85×5 ≈ 80×8)")
        let drop11 = log(press11, [(80, 5), (80, 5), (80, 5)])
        check(ProgressionEngine.compare(current: drop11, previous: base11, context: [.unusualFatigue]).kind == .matched,
              "a drop on a run-down day isn't called a decline")

        // MK11.1: session context keeps odd days out of 'last time'
        let normal11 = WorkoutLog(routineID: UUID(), routineName: "Push", startedAt: now10.addingTimeInterval(-3 * day10),
                                  endedAt: now10.addingTimeInterval(-3 * day10 + 3600), exercises: [base11])
        var tired11 = WorkoutLog(routineID: UUID(), routineName: "Push", startedAt: now10.addingTimeInterval(-day10),
                                 endedAt: now10.addingTimeInterval(-day10 + 3600), exercises: [drop11])
        tired11.sessionTags = [.unusualFatigue]
        check([normal11, tired11].previousLog(for: press11)?.sets.first?.reps == 8, "a run-down session isn't used as last time")
        var short11 = tired11
        short11.sessionTags = [.limitedTime]
        check(!short11.skipsProgression && short11.isAtypical, "short on time still counts as last time, but not for plateaus")
        var state11 = ActiveWorkoutState(routine: WorkoutRoutine(name: "Push", exercises: [RoutineExercise(exercise: press11, order: 0)]))
        state11.toggleTag(.equipmentUnavailable)
        check(state11.makeLog().sessionTags == [.equipmentUnavailable],
              "tags on the live workout are saved with it")

        // MK11.1: separate goals
        let run11 = CardioSession(id: UUID(), kind: .run, indoor: false, startedAt: now10, endedAt: now10.addingTimeInterval(1800),
                                  activeSeconds: 1800, distanceKm: 5)
        let goals11 = TrainingGoalTracker.progress(goals: TrainingGoals(runsPerWeek: 2, runKmPerWeek: 15), liftGoal: 4,
                                                   logs: [liftLog, runLog], cardio: [run11], now: now10)
        check(goals11.first { $0.kind == .lifting }?.done == 1 && goals11.first { $0.kind == .runs }?.done == 1
              && goals11.first { $0.kind == .runKm }?.done == 5 && !goals11.contains { $0.kind == .basketball },
              "lifting, runs and km tracked separately; no basketball row without games or a goal")

        // MK11.1: Cluck as coach. MK29: a line after every set.
        let agreed11 = CluckCoach.reminders(for: state11, suggestions: [CoachSuggestion(exerciseKey: press11.historyKey, exerciseName: press11.name,
                                                                                        text: "Drop to 3 sets", kind: .other)])
        check(agreed11 == ["You agreed: Drop to 3 sets"], "today's exercises bring back the plan you accepted for them")
        let twoLifts = WorkoutRoutine(name: "Test", exercises: [RoutineExercise(exercise: press, order: 0), RoutineExercise(exercise: raise, order: 1)])
        let lastWeek29 = WorkoutLog(routineID: twoLifts.id, routineName: "Test", startedAt: now10.addingTimeInterval(-7 * day10),
                                    endedAt: now10.addingTimeInterval(-7 * day10 + 3600), exercises: [log(press, [(80, 9), (80, 9), (80, 8)])])
        var live29 = ActiveWorkoutState(routine: twoLifts, startedAt: now10)
        live29.targetRIR = 2
        func said(_ reps: Int, rir: Int? = nil) -> String {
            _ = live29.completeSet(weightKg: 80, reps: reps, rir: rir, targetWeightKg: 80, targetReps: 9, now: now10.addingTimeInterval(Double(live29.totalCompletedSets + 1) * 60))
            return CluckCoach.afterSet(state: live29, logs: [lastWeek29]) ?? ""
        }
        check(said(10) == "1 more than last time. Next: 80 kg × 10, ~2 reps left.", "after a set: against last time, then the next target")
        check(said(9, rir: 0).hasPrefix("Same as last time. Set 2 was to failure"), "…or what to change when it went differently")
        check(said(8) == "Same as last time. Next: Lateral Raise, 12 reps, ~2 reps left.", "…and the next exercise once this one's done — got \(CluckCoach.afterSet(state: live29, logs: [lastWeek29]) ?? "")")

        // MK11.2: bedtime nags
        check(BedtimeNag.offsets.first == 10 && BedtimeNag.offsets.last == 60 && BedtimeNag.offsets.contains(35),
              "nags every 10 min, every 5 after 30 min late, stop at an hour")
        check(BedtimeNag.message(minutesLate: 20).body.contains("20 minutes past your bedtime"), "the nag says how late you are")

        // MK11.3: variations only compare with the same variation
        var wide13 = log(press11, [(70, 8)])
        wide13.variation = "Wide grip"
        check(!wide13.matches(base11) && wide13.matches(wide13), "wide grip isn't compared with the usual grip")
        var state13 = ActiveWorkoutState(routine: WorkoutRoutine(name: "Push", exercises: [RoutineExercise(exercise: press11, order: 0)]))
        state13.setVariation(" Narrow grip ", for: press11.id)
        _ = state13.completeSet(weightKg: 70, reps: 8, targetWeightKg: nil, targetReps: nil)
        check(state13.makeLog().exercises.first?.variation == "Narrow grip", "today's variation is saved with the exercise")

        // MK11.3: Give me a break is hard to trigger
        let due13 = now10.addingTimeInterval(5 * day10)
        check(GymBreakRules.refusal(reason: .deadlines, count: 1, detail: "CIVL report", lastDue: due13, history: [], now: now10) != nil,
              "one assignment isn't a break")
        check(GymBreakRules.refusal(reason: .deadlines, count: 2, detail: "CIVL report + exam", lastDue: due13, history: [], now: now10) == nil,
              "two assignments due within 2 weeks is")
        check(GymBreakRules.refusal(reason: .deadlines, count: 2, detail: "CIVL report + exam", lastDue: now10.addingTimeInterval(20 * day10), history: [], now: now10) != nil,
              "a break is 14 days at most")
        let break13 = GymBreakRules.make(reason: .deadlines, count: 2, detail: "CIVL report + exam", mode: .maintenance,
                                         lastDue: now10.addingTimeInterval(-10 * day10), now: now10.addingTimeInterval(-20 * day10))
        check(GymBreakRules.refusal(reason: .deadlines, count: 3, detail: "More exams", lastDue: due13, history: [break13], now: now10) != nil,
              "only one break every 6 weeks")
        check(break13.weekGoal(normal: 5) == 2, "maintenance mode drops the goal to 2")
        check(GymBreakRules.comeback(breaks: [break13], logs: [], now: now10.addingTimeInterval(-7 * day10)),
              "first week back after a 10-day break offers a comeback session")
        var cluck13 = CluckSnapshot(goal: 2, workoutDates: [], snoozedDay: nil, coachStyle: "pushMe", enabled: true, updatedAt: now10)
        cluck13.breakUntil = now10.addingTimeInterval(day10)
        check(CluckEngine.evaluate(cluck13, at: now10).mood == .empathetic, "on a break Cluck stands down")
        // MK24.2: a travel day isn't a sick day.
        var trip = CluckSnapshot(goal: 4, workoutDates: [], snoozedDay: nil, coachStyle: "pushMe", enabled: true, updatedAt: now10)
        trip.excusedDays = [now10]
        trip.travelDays = [now10]
        let tripState = CluckEngine.evaluate(trip, at: now10)
        check(tripState.mood == .chill && tripState.travelling && tripState.title == "Safe travels"
              && ["trip", "road", "Travelling"].contains { CluckEngine.line(tripState, at: now10).contains($0) },
              "travel day: at ease, with travel lines")
        var sick = trip
        sick.travelDays = nil
        let sickState = CluckEngine.evaluate(sick, at: now10)
        check(sickState.mood == .empathetic && !sickState.travelling, "sick day: still the get-better lines")

        // MK12: bedtime streak (nights in a row in bed by bedtime)
        let cal12 = Calendar.current
        let tonight12 = cal12.startOfDay(for: now10)
        func night12(_ back: Int) -> Date { cal12.date(byAdding: .day, value: -back, to: tonight12)! }
        check(BedtimeNag.streak(log: [night12(1): -3, night12(2): 0, night12(3): 12, night12(4): -1], today: tonight12) == 2,
              "streak counts back from last night and stops at a late night")
        check(BedtimeNag.streak(log: [night12(0): -5, night12(1): -3], today: tonight12) == 2, "tonight counts once logged")
        check(BedtimeNag.streak(log: [night12(2): -3], today: tonight12) == 0, "a skipped night breaks the streak")
        check(BedtimeNag.windowBefore == 10 * 60, "wind-down starts 10 minutes before bed")

        // MK14: protein nags only while behind pace
        check(ProteinNag.behind(eaten: 0, target: 160).count == 3, "nothing eaten: all three checkpoints nag")
        check(ProteinNag.behind(eaten: 60, target: 160).count == 2, "60 of 160 g clears the midday checkpoint (56 g)")
        check(ProteinNag.behind(eaten: 140, target: 160).isEmpty, "on pace for the evening: no nags")
        check(ProteinNag.behind(eaten: 0, target: 0).isEmpty, "no target (no body weight): no nags")
        check(ProteinNag.message(eaten: 100, target: 160, at: ProteinNag.checkpoints[2]).title.contains("60 g SHORT"), "evening nag says how short")

        // MK15: nightly recap
        let recap15 = DailyRecap.make(proteinG: 120, target: 165, creatine: false, trained: true, stepsDone: 5, stepsTotal: 6, gymTomorrow: "Push", missed: "Chest 2")
        check(recap15.title == "🪖 Day recap: 0 of 3 on target", "recap counts protein, creatine and Dayfold")
        check(recap15.advice.first?.contains("45 g short") == true, "recap says how much protein was missing")
        check(recap15.advice.count == 3, "recap keeps advice to 3 lines")
        check(DailyRecap.make(proteinG: 0, target: nil, creatine: true, trained: false, stepsDone: 0, stepsTotal: 0, gymTomorrow: nil, missed: "Chest 2")
              .lines.contains("Chest 2 ✗"), "a planned session that didn't happen isn't called a rest day")
        check(DailyRecap.make(proteinG: 160, target: 165, creatine: true, trained: false, stepsDone: 2, stepsTotal: 2, gymTomorrow: nil).title
              == "🪖 Day recap: everything on target", "within 5% of target counts as hit")

        // MK16: meal prep and quotes
        check(MealPrep.title(target: 165) == "Meal prep · 5 lunches × 50 g protein", "meal prep lunches carry ~30% of the day's protein")
        check(MealPrep.title(target: nil) == "Meal prep · 5 protein lunches", "no target: still a meal-prep step")
        var cal16 = Calendar(identifier: .gregorian)
        cal16.timeZone = TimeZone(identifier: "Australia/Brisbane")!
        func at16(_ day: Int, _ hour: Int) -> Date { cal16.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))! }
        check(QuotePicker.slot(at: at16(26, 13), calendar: cal16) == QuotePicker.slot(at: at16(26, 8), calendar: cal16) + 1, "13:00 is the next quote after 8:00")
        check(QuotePicker.slot(at: at16(27, 6), calendar: cal16) == QuotePicker.slot(at: at16(26, 20), calendar: cal16), "before 8 am keeps last night's quote")
        check(QuotePicker.nextSlotStart(after: at16(26, 19), calendar: cal16) == at16(27, 8), "after 18:00 the next change is 8 am")
        let pool16 = QuotePicker.pool(topics: [.gym, .rest], tough: false)
        check(!pool16.isEmpty && pool16.allSatisfy { [.gym, .rest].contains($0.topic) && !$0.tough }, "only chosen topics, calm lines only")
        // MK19.3: topics have different sizes now, so they take turns while both still have quotes left.
        let shared16 = 2 * min(pool16.filter { $0.topic == .gym }.count, pool16.filter { $0.topic == .rest }.count)
        check(zip(pool16.prefix(shared16), pool16.prefix(shared16).dropFirst()).allSatisfy { $0.topic != $1.topic }, "topics take turns")
        check(Set((0..<pool16.count).map { QuotePicker.quote(slot: $0, offset: 0, topics: [.gym, .rest], tough: false).text }).count == pool16.count,
              "no repeats until the pool runs out")
        check(QuotePicker.pool(topics: [.gym], tough: true).contains { $0.tough }, "Tough adds Sergeant Cluck's lines")
        // MK29.1
        check(Set(QuoteLibrary.all.map(\.text)).count == QuoteLibrary.all.count, "no quote is in the library twice")
        CluckStore.defaults.set(["gym"], forKey: "quotes.topics")
        CluckStore.defaults.removeObject(forKey: "quotes.knowsForHer")
        check(QuoteSettings.topics == [.gym, .forHer], "topics picked before \"for her\" existed get it")
        QuoteSettings.topics = [.gym]
        check(QuoteSettings.topics == [.gym], "…and turning it off sticks")
        for key in ["quotes.topics", "quotes.knowsForHer"] { CluckStore.defaults.removeObject(forKey: key) }

        // MK20: fixed-day split
        do {
            let cal = Calendar(identifier: .gregorian)
            // MK26: a known Monday, 2 Nov 2026 (weeks start on Monday).
            let sun = cal.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9))!
            func day(_ offset: Int, hour: Int = 9) -> Date { cal.date(byAdding: .hour, value: offset * 24 + hour - 9, to: sun)! }
            func plan(_ offset: Int, _ done: [(Int, FixedSplit.Slot)]) -> FixedSplit.Day {
                FixedSplit.day(day(offset, hour: 7), done: done.map { (day($0.0, hour: 18), $0.1) }, calendar: cal)
            }
            check(cal.component(.weekday, from: sun) == 2, "split fixture starts on a Monday")
            // MK27: six days.
            check(plan(0, []).kind == .train(.chest) && plan(1, []).kind == .train(.back) && plan(2, []).kind == .train(.legs)
                  && plan(3, [(2, .legs)]).kind == .rest && plan(4, [(0, .chest)]).kind == .train(.chest)
                  && plan(5, [(1, .back)]).kind == .train(.back) && plan(6, []).kind == .train(.legsLight),
                  "Mon chest · Tue back · Wed legs · Thu rest · Fri chest · Sat back · Sun light legs")
            check(plan(1, []).kind == .train(.back), "missed Monday isn't shifted: Tuesday is still back")
            check(plan(3, [(0, .chest), (1, .back)]).kind == .train(.legs), "Wednesday missed → legs move to Thursday")
            check(plan(6, [(6, .legsLight)]).kind == .train(.legsLight) && plan(6, [(2, .legs)]).kind == .train(.legsLight),
                  "light legs on Sunday whether or not Wednesday's heavy legs were done")
            check(plan(5, [(0, .chest), (2, .legs)]).compensate, "Tuesday back missed → Saturday back gets the extra sets")
            let fri = plan(4, [(1, .back), (2, .legs)])
            check(fri.kind == .train(.chest) && fri.compensate, "Monday chest missed → Friday chest compensates")
            check(!plan(4, [(0, .chest)]).compensate, "Monday chest done → normal Friday chest")
            check(plan(3, [(0, .chest), (2, .legs), (3, .chest)]).kind == .train(.chest) && plan(4, [(0, .chest), (2, .legs), (3, .chest)]).kind == .rest,
                  "chest done Thursday → Friday's the rest day")
            check(!plan(6, []).notes.contains { $0.contains("abs") } && plan(0, []).notes.contains { $0.contains("abs") },
                  "chest and back days say they end with abs; light legs doesn't")

            let chest = SeedData.chestRoutine, back = SeedData.backRoutine
            check(FixedSplit.slot(of: chest) == .chest && FixedSplit.slot(of: back) == .back && FixedSplit.slot(of: SeedData.legRoutine) == .legs
                  && FixedSplit.slot(of: SeedData.lightLegRoutine) == .legsLight,
                  "routines map to slots by their exercises; a legs routine named light is Sunday's")
            // MK27.1: home gym — Chest 1 / Back 1 early in the week, Chest 2 / Back 2 from Thursday.
            check(SeedData.homeSplitRoutines.map { FixedSplit.slot(of: $0) } == [.chest, .back, .chest, .back],
                  "Chest 1/2 are chest, Back 1/2 are back (Chest 2's shoulder work doesn't tip it)")
            let mine = [SeedData.chestRoutine, SeedData.backRoutine] + SeedData.homeSplitRoutines
            func pick(_ slot: FixedSplit.Slot, _ offset: Int) -> String? { FixedSplit.routine(slot, on: day(offset), from: mine, calendar: cal)?.name }
            check(pick(.chest, 0) == "Chest 1" && pick(.back, 1) == "Back 1" && pick(.chest, 4) == "Chest 2" && pick(.back, 5) == "Back 2"
                  && pick(.chest, 3) == "Chest 2",
                  "Mon Chest 1, Tue Back 1, Fri Chest 2, Sat Back 2; Thursday's swap is Friday's Chest 2 (old Chest Day / Back Day ignored)")
            check(FixedSplit.routine(.chest, on: day(4), from: [SeedData.chestRoutine], calendar: cal)?.name == "Chest Day",
                  "no numbered routines: the one chest routine, as before")
            let sets = SeedData.homeSplitRoutines.flatMap(\.exercises).reduce(into: [ExerciseCategory: Int]()) { $0[$1.exercise.category, default: 0] += $1.exercise.defaultSets }
            check(sets[.chest] == 14 && sets[.back] == 14 && sets[.biceps] == 8 && sets[.triceps] == 6,
                  "the agreed week: 14 chest, 14 back, 8 biceps, 6 triceps — got \(sets)")

            // MK27: one abs exercise at the end of chest and back days, before any cardio; not twice, not on legs.
            let chestAbs = FixedSplit.withAbs(FixedSplit.withWeekendRun(chest), slot: .chest)
            check(chestAbs.exercises.map(\.exercise.name).suffix(2) == ["Hanging Leg Raise", "Treadmill Run"],
                  "chest: hanging leg raise, then the run — got \(chestAbs.exercises.map(\.exercise.name))")
            check(FixedSplit.withAbs(back, slot: .back).exercises.last?.exercise.name == "Cable Crunch"
                  && FixedSplit.withAbs(chestAbs, slot: .chest).exercises.count == chestAbs.exercises.count
                  && FixedSplit.withAbs(SeedData.legRoutine, slot: .legs).exercises.count == SeedData.legRoutine.exercises.count,
                  "back: cable crunch; never added twice; legs untouched")
            let boosted = FixedSplit.compensated(chest, slot: .chest)
            check(boosted.exercises.prefix(2).allSatisfy { $0.exercise.defaultSets == 4 } && boosted.exercises[2].exercise.defaultSets == 3
                  && boosted.exercises.allSatisfy { $0.exercise.notes?.contains("0 RIR") == true || $0.exercise.isCardio },
                  "compensation: +1 set on the first two presses, last sets to failure")
        }

        // MK17 logic review — 1: bodyweight at the top of its range progresses the movement, not "+2.5 kg"
        let pushup = ExerciseDefinition(name: "Push-up", category: .chest, repMin: 10, repMax: 20, defaultSets: 3, restSeconds: 60, weightIncrementKg: 0)
        let pushTop = log(pushup, [(0, 20), (0, 20), (0, 20)])
        let pushAdvice = ProgressionEngine.recommendation(for: pushup, previous: pushTop)
        check(pushAdvice.action == .keepWeight(targetTotalReps: 60) && pushAdvice.title == "Top of the range",
              "3 × 20 push-ups → harder variation / slower reps, never '+2.5 kg'")
        let pushPlan = ProgressionEngine.setPlan(for: pushup, previous: pushTop, recent: [pushTop])
        check(pushPlan.targets.allSatisfy { $0.weightKg == 0 && $0.reps == 20 } && pushPlan.reason.contains("hold it there"),
              "bodyweight set plan holds 20 reps at bodyweight")
        check(ProgressionEngine.recommendation(for: pushup, previous: log(pushup, [(0, 15), (0, 14), (0, 12)])).title == "Keep bodyweight",
              "mid-range bodyweight says 'Keep bodyweight', not 'Keep 0 kg'")
        check(ProgressionEngine.recommendation(for: press, previous: log(press, [(80, 12), (80, 12), (80, 12)])).action == .increaseWeight(suggestedKg: 82.5),
              "loaded lifts still add an increment at the top of the range")

        // 2 + 3: body advice follows the goal
        check(CoachEngine.bodyInsight(goal: .loseFat, strength: .flat, weightTrend: 0.3, fatTrend: 0.4)?.title == "Weight is trending up",
              "gaining (and fatter) on a Lose Fat goal is called out as such, not 'lean gain too fast'")
        check(CoachEngine.bodyInsight(goal: .buildMuscle, strength: .flat, weightTrend: 0.7, fatTrend: nil)?.title == "Weight gain may be too fast",
              "gaining 0.7 kg/week on a bulk is too fast")
        check(CoachEngine.bodyInsight(goal: .buildMuscle, strength: .flat, weightTrend: -0.3, fatTrend: nil)?.title == "Losing weight on a muscle-building goal",
              "losing weight while trying to build muscle is a problem, not 'still progress'")
        check(CoachEngine.bodyInsight(goal: .loseFat, strength: .flat, weightTrend: -0.3, fatTrend: nil)?.title == "Holding strength while losing weight",
              "losing weight on a cut with steady strength is still good news")

        // 4: strength trend skips deload / tagged sessions and keeps variations apart
        func benchLog(_ date: Date, _ kg: Double, _ variation: String? = nil) -> WorkoutLog {
            var lift = log(benchDef, [(kg, 8)])
            lift.variation = variation
            return WorkoutLog(routineID: push.id, routineName: "Push", startedAt: date, endedAt: date.addingTimeInterval(3600), exercises: [lift])
        }
        var trendLogs = [benchLog(now10.addingTimeInterval(-30 * day10), 100), benchLog(now10.addingTimeInterval(-3 * day10), 104)]
        var deloadDay = benchLog(now10.addingTimeInterval(-1 * day10), 85)
        deloadDay.isDeload = true
        trendLogs.append(deloadDay)
        check(StrengthAnalyzer.trend(logs: trendLogs, now: now10) == .up, "a deload session doesn't turn a rising lift into 'strength down'")
        trendLogs.append(benchLog(now10.addingTimeInterval(-20 * day10), 90, "Paused"))
        trendLogs.append(benchLog(now10.addingTimeInterval(-2 * day10), 92, "Paused"))
        check(StrengthAnalyzer.trend(logs: trendLogs, now: now10) == .up, "lighter paused bench is its own lift, not a drop in bench")

        // 5: breaks stay out of adherence and averages, and a week with no target has no 'X to go'
        let breakNow = Calendar.current.dateInterval(of: .weekOfYear, for: now10)!.start.addingTimeInterval(3 * day10)
        var breakLogs: [WorkoutLog] = []
        for week in [1, 4, 5, 6, 7, 8] {
            for d in 0..<3 {
                let date = breakNow.addingTimeInterval(-Double(7 * week - d) * day10)
                breakLogs.append(WorkoutLog(routineID: routine.id, routineName: "Test", startedAt: date, endedAt: date.addingTimeInterval(3600), exercises: [log(press, [(80, 10)])]))
            }
        }
        let breakWeeks = DateInterval(start: breakNow.addingTimeInterval(-3 * 7 * day10 - 3 * day10), end: breakNow.addingTimeInterval(-1 * 7 * day10 - 3 * day10))
        let withBreak = ConsistencyCalculator.stats(logs: breakLogs, weeklyGoal: 3, now: breakNow, breaks: [breakWeeks])
        let noBreak = ConsistencyCalculator.stats(logs: breakLogs, weeklyGoal: 3, now: breakNow)
        check(withBreak.last4WeeksAdherence == 1 && noBreak.last4WeeksAdherence < 0.6, "two break weeks don't count as missed sessions")
        check(withBreak.averagePerWeek == 3, "the weekly average leaves break weeks out")
        var offWeek = withBreak
        offWeek.weeklyGoal = 0
        check(CoachEngine.consistencyInsight(offWeek, style: .pushMe).title == "No target this week", "full break / sick week: no 'X to go'")

        // 8: a planned variation isn't a stall, and today's targets come from the same variation
        var variationLogs: [WorkoutLog] = []
        for index in 0..<4 { variationLogs.append(benchLog(now10.addingTimeInterval(-Double(60 - index * 7) * day10), 100 + Double(index) * 2.5)) }
        for index in 0..<6 { variationLogs.append(benchLog(now10.addingTimeInterval(-Double(32 - index * 6) * day10), 85 + Double(index) * 1.25, "Paused")) }
        let benchRoutine = WorkoutRoutine(name: "Bench", exercises: [RoutineExercise(exercise: benchDef, order: 0)])
        check(CoachBrain.stalls(routines: [benchRoutine], logs: variationLogs, now: now10).isEmpty,
              "a rising paused-bench block isn't called a bench stall")
        var flatPaused = variationLogs
        for index in 0..<6 { flatPaused[4 + index] = benchLog(now10.addingTimeInterval(-Double(32 - index * 6) * day10), 85, "Paused") }
        check(!CoachBrain.stalls(routines: [benchRoutine], logs: flatPaused, now: now10).isEmpty, "a paused bench that really is stuck is still a stall")
        let usual = benchLog(now10.addingTimeInterval(-6 * day10), 100)
        var usualTop = usual
        usualTop.exercises[0].sets = (1...4).map { WorkoutSetLog(setNumber: $0, weightKg: 100, reps: 12) }
        let wideDay = benchLog(now10.addingTimeInterval(-2 * day10), 80, "Wide grip")
        let todayBench = ActiveWorkoutState(routine: benchRoutine)
        let usualPlan = todayBench.setPlan(for: benchRoutine.exercises[0], logs: [usualTop, wideDay])
        check(usualPlan.targets.first?.weightKg == 102.5, "normal bench today aims off the last normal session, not the lighter wide-grip day")

        // MK24.6: a different grip keeps its own weight; "Same weight" aims at the usual way's weight for today.
        let benchItem = benchRoutine.exercises[0]
        var wideToday = ActiveWorkoutState(routine: benchRoutine)
        wideToday.setVariation("Wide grip", for: benchDef.id)
        let wideTarget = wideToday.setPlan(for: benchItem, logs: [usualTop, wideDay]).targets.first?.weightKg ?? 0
        check(wideTarget >= 80 && wideTarget < 90, "wide grip aims off its own 80 kg, not the usual 100 — got \(wideTarget)")
        var neutralToday = ActiveWorkoutState(routine: benchRoutine)
        neutralToday.setVariation("Neutral grip", for: benchDef.id)
        let neutralPlan = neutralToday.setPlan(for: benchItem, logs: [usualTop, wideDay])
        check(neutralPlan.targets.allSatisfy { $0.weightKg == 0 } && neutralPlan.reason.contains("own weight")
              && neutralToday.previousLog(for: benchDef, logs: [usualTop, wideDay]) == nil,
              "first time with a grip: no weight borrowed from another grip")
        check(neutralToday.usualWeightKg(for: benchItem, logs: [usualTop, wideDay]) == 102.5, "Same weight would aim at the usual 102.5")
        neutralToday.setSameWeight(true, for: benchDef.id)
        let samePlan = neutralToday.setPlan(for: benchItem, logs: [usualTop, wideDay])
        check(samePlan.targets.first?.weightKg == 102.5 && samePlan.reason.hasPrefix("Neutral grip today, at your usual weight"),
              "Same weight on: neutral grip aims at the usual bench weight")
        check(neutralToday.prefill(for: benchItem, logs: [usualTop, wideDay]).weightKg == 102.5, "…and that's what's pre-filled")
        _ = neutralToday.completeSet(weightKg: 102.5, reps: 8, targetWeightKg: nil, targetReps: nil)
        check(neutralToday.makeLog().exercises.first?.variation == "Neutral grip", "the set is saved under its own grip, so next time it has its own weight")
        neutralToday.setVariation("Wide grip", for: benchDef.id)
        check(neutralToday.sameWeight == nil, "switching to another grip starts from that grip's own weight again")
        var usualToday = ActiveWorkoutState(routine: benchRoutine)
        usualToday.setSameWeight(true, for: benchDef.id)
        check(usualToday.setPlan(for: benchItem, logs: [usualTop, wideDay]).targets.first?.weightKg == 102.5,
              "the usual way is unchanged with or without Same weight")
        let oldWide = benchLog(now10.addingTimeInterval(-20 * day10), 80, "Wide grip")
        let gripWatchCopy = AppSnapshot(routines: [benchRoutine], workoutLogs: [oldWide, benchLog(now10.addingTimeInterval(-10 * day10), 100),
                                                                            benchLog(now10.addingTimeInterval(-3 * day10), 100)],
                                    weeklyGoal: 3).trimmedForWatch()
        check(gripWatchCopy.workoutLogs.contains { $0.id == oldWide.id }, "the Watch keeps each grip's last session too")

        // MK25.3: equivalent weight on a home machine: targets in this machine's kg, sets saved on the usual scale.
        let homeRatio = WeightEquivalent(usualKg: 39, hereKg: 32).ratio
        check(homeRatio == 32.0 / 39 && WeightEquivalent(usualKg: 0, hereKg: 32).ratio == 0, "39 kg usually = 32 kg here")
        check(ActiveWorkoutState.hereKg(39, ratio: homeRatio, step: 2.5) == 32.5 && ActiveWorkoutState.usualKg(32, ratio: homeRatio) == 39,
              "39 usual shows as 32.5 here (2.5 kg steps); 32 here is saved as 39")
        var home = ActiveWorkoutState(routine: benchRoutine)
        home.setEquivalents([benchDef.historyKey: homeRatio])
        let homePlan = home.setPlan(for: benchItem, logs: [usualTop, wideDay])
        check(homePlan.targets.first?.weightKg == 85 && homePlan.reason.hasPrefix("Equivalent machine"),
              "usual 102.5 → 85 on the home machine — got \(homePlan.targets.first?.weightKg ?? 0)")
        check(home.prefill(for: benchItem, logs: [usualTop, wideDay]).weightKg == 85, "…and 85 is pre-filled")
        _ = home.completeSet(weightKg: 85, reps: 8, targetWeightKg: 85, targetReps: 8)
        let homeSet = home.sets(for: benchItem).first
        check(homeSet?.weightKg == 103.6 && homeSet?.actualWeightKg == 85 && homeSet?.targetWeightKg == 103.6,
              "85 here is saved as 103.6 usual, with the machine's 85 kept")
        check(homeSet?.summaryText.hasPrefix("85 kg × 8 (≈ 103.6 usual)") == true, "the logged set reads in the machine's kg")
        let nextHome = home.setPlan(for: benchItem, logs: [usualTop, wideDay]).target(at: 1)?.weightKg ?? 0
        check(nextHome >= 82.5 && nextHome <= 87.5, "the next set is still aimed in the machine's kg — got \(nextHome)")
        if let id = homeSet?.id { home.editSet(id: id, weightKg: 87.5, reps: 8, rir: nil, history: []) }
        let editedHome = home.sets(for: benchItem).first
        check(editedHome?.actualWeightKg == 87.5 && editedHome?.weightKg == 106.6, "editing a home set uses the machine's kg")
        check(home.makeLog().exercises.first?.bestWeightKg == 106.6, "the saved workout tracks the usual scale, so charts carry on")
        home.setEquivalents([:])
        check(home.equivalents == nil && home.equivalentRatio(for: benchDef) == nil, "back at the gym: usual weights")
        let assistedDef = def("Assisted Pull-up", .back, sets: 3)
        var assistedHome = ActiveWorkoutState(routine: benchRoutine)
        assistedHome.setEquivalents([assistedDef.historyKey: homeRatio])
        check(assistedDef.isAssisted && assistedHome.equivalentRatio(for: assistedDef) == nil, "assisted lifts never use an equivalent")

        // MK24.7: lock-in period — marked day by day, never reset; behind on sessions → push to get to the gym.
        let lockIn = LockIn(start: now10, end: now10.addingTimeInterval(27 * day10), proteinG: 160, calories: 2800, sleepHours: 8.5)
        let perfectDay = lockIn.mark(.init(date: now10, isToday: false, trained: true, trainingDay: true,
                                           proteinG: 165, calories: 2750, sleepHours: 8.6))
        check(perfectDay.perfect && !perfectDay.missed, "a day with the session, 165 g, 2750 kcal and 8.6 h is perfect")
        let badDay = lockIn.mark(.init(date: now10, isToday: false, trained: false, trainingDay: true,
                                       proteinG: 120, calories: 3200, sleepHours: 7))
        check(badDay.marks == [.miss, .partial, .miss, .miss] && badDay.proteinPercent == 75,
              "skipped session, over calories, short sleep: missed; 120 of 160 g protein: 75%, not a fail")
        // MK26.1: protein as a percentage of the target.
        let shortProtein = lockIn.mark(.init(date: now10, isToday: false, trained: true, trainingDay: true,
                                             proteinG: 159.4, calories: 2800, sleepHours: 9))
        check(shortProtein.proteinPercent == 99 && !shortProtein.missed && !shortProtein.perfect,
              "159.4 g of 160: 99% (rounded down), not a missed day, not perfect either")
        check(LockIn.proteinAchieved([perfectDay, badDay]) == 87, "achieved: 100% (165 g counts as 100) and 75% → 87%")
        check(LockIn.proteinAchieved([lockIn.mark(.init(date: now10, isToday: true, trained: false, trainingDay: true, proteinG: 40))]) == nil,
              "today alone isn't finished yet")
        let restDay = lockIn.mark(.init(date: now10, isToday: false, trained: false, trainingDay: false, proteinG: 160, calories: 2600))
        check(restDay.gym == .off && restDay.calories == .hit && restDay.sleep == .noData && !restDay.missed,
              "rest day: gym doesn't count; 2600 is within 10%; no sleep data isn't a miss")
        let openDay = lockIn.mark(.init(date: now10, isToday: true, trained: false, trainingDay: true, proteinG: 90, calories: 1500))
        check(openDay.marks == [.pending, .pending, .pending, .pending], "today stays open until it's over")
        check(lockIn.mark(.init(date: now10, isToday: true, trained: false, trainingDay: true, calories: 3300)).calories == .miss,
              "already over the calories today: a miss straight away")
        check(lockIn.mark(.init(date: now10, isToday: false, trained: false, trainingDay: true, nightOut: .pass)).gym == .off
              && lockIn.mark(.init(date: now10, isToday: false, trained: false, trainingDay: true, nightOut: .over)).gym == .miss,
              "the week's night out doesn't count; a second one is a miss")
        let noCalories = LockIn(start: now10, end: now10, proteinG: 160, calories: nil, sleepHours: 8)
        check(noCalories.mark(.init(date: now10, isToday: false, trained: true, trainingDay: true, proteinG: 170, sleepHours: 8)).perfect,
              "no calorie target: calories aren't tracked")
        check(lockIn.totalDays() == 28 && lockIn.dayNumber(now10.addingTimeInterval(9 * day10)) == 10, "day 10 of 28")
        check(!LockIn.behind(sessions: 0, daysLeft: 6, lastWeek: 5), "Monday after a good week: no push")
        check(LockIn.behind(sessions: 0, daysLeft: 6, lastWeek: 3), "Monday after a week under 4: push from the start")
        check(LockIn.behind(sessions: 0, daysLeft: 5, lastWeek: nil), "Monday missed: push on Tuesday")
        check(!LockIn.behind(sessions: 3, daysLeft: 3, lastWeek: 3) && LockIn.behind(sessions: 3, daysLeft: 1, lastWeek: nil),
              "3 done on Friday: fine; 3 done on Sunday: get the 4th")
        check(!LockIn.behind(sessions: 4, daysLeft: 1, lastWeek: 2), "4 done: no push")
        // MK25: weekly targets — More training 5 days, an abs session, cardio.
        let shortWeek = LockIn.Week(start: now10, sessions: 4, moreTraining: 3, abs: false, cardio: true, partial: false)
        check(!shortWeek.allMet && shortWeek.gymMet && !shortWeek.moreTrainingMet, "4 sessions but 3 More training and no abs: week not met")
        check(LockIn.stillToDo(shortWeek, daysLeft: 2) == ["More training 3 of 5", "abs"], "Saturday: More training (still reachable) and abs")
        check(LockIn.stillToDo(shortWeek, daysLeft: 1) == ["abs"], "Sunday: 5 More training is out of reach, so just abs")
        check(LockIn.Week(start: now10, sessions: 5, moreTraining: 6, abs: true, cardio: true, partial: false).allMet, "everything done: week met")


        // MK20.9: the plan's "Last time" line only quotes sets that happened, and only says "to failure" when one was
        var legPress = ExerciseDefinition(name: "Leg Press", category: .legs, repMin: 8, repMax: 12, defaultSets: 5, restSeconds: 120, weightIncrementKg: 2.5)
        var rampDay = log(legPress, [(90, 12), (106, 12), (106, 12)])
        for index in rampDay.sets.indices { rampDay.sets[index].rir = 2 }
        let fivePlan = ProgressionEngine.setPlan(for: legPress, previous: rampDay, recent: [rampDay])
        check(fivePlan.targets.count == 5 && fivePlan.targets.allSatisfy { $0.weightKg == 106 && $0.reps == 12 },
              "2 top sets of 12 at 106, 5 sets today → 106 kg × 12 on all 5")
        check(fivePlan.reason.contains("Last time: 12/12 at") && !fivePlan.reason.contains("12/12/12")
              && !fivePlan.reason.contains("failure") && fivePlan.reason.contains("Hit 12 on 3 today"),
              "…and the reason quotes the 2 real sets, no invented sets, no 'to failure'")
        legPress.defaultSets = 3
        var failDay = log(legPress, [(106, 12), (106, 12), (106, 12)])
        failDay.sets[2].rir = 0
        // MK29: the coach itself asks for a last set to failure on make-up days, so one doesn't hold the weight back.
        check(ProgressionEngine.recommendation(for: legPress, previous: failDay).action == .increaseWeight(suggestedKg: 108.5),
              "3×12 with the last set to failure still earns the next weight")
        legPress.defaultSets = 4
        check(ProgressionEngine.recommendation(for: legPress, previous: failDay).action == .increaseWeight(suggestedKg: 108.5),
              "three sets at the top prove it, even with four planned today")
        let short3 = log(legPress, [(100, 10), (100, 9), (100, 8)])
        let fourPlan = ProgressionEngine.setPlan(for: legPress, previous: short3, recent: [short3])
        check(fourPlan.targets.count == 4 && fourPlan.reason.contains("Last time: 10/9/8 at") && !fourPlan.reason.contains("more rep"),
              "an added 4th set isn't counted as part of last time")

        // MK29: big steps (Smith machine: +5 kg at a time)
        let press29 = SeedData.homeChest2.exercises[2].exercise   // shoulder press, 6–10 reps
        check([45.0, 40, 30, 20].map { ProgressionEngine.topReps(for: press29, at: $0) } == [10, 10, 11, 14],
              "a bigger jump for the weight needs a few more reps first")
        check(ProgressionEngine.topReps(for: SeedData.homeChest1.exercises[2].exercise, at: 5) == 25
              && ProgressionEngine.topReps(for: press, at: 80) == 12, "…never more than 5 over the range, and a normal step changes nothing")
        let tens = log(press29, [(20, 10), (20, 10), (20, 10)])
        let tensPlan = ProgressionEngine.setPlan(for: press29, previous: tens, recent: [tens])
        check(tensPlan.targets.map(\.reps) == [10, 11, 11] && tensPlan.targets.allSatisfy { $0.weightKg == 20 } && tensPlan.reason.contains("14 reps on every set"),
              "20 kg × 10 on every set: not 25 kg yet, more reps first, and it says why")
        let earned = log(press29, [(20, 14), (20, 14), (20, 14)])
        let earnedPlan = ProgressionEngine.setPlan(for: press29, previous: earned, recent: [earned])
        check(earnedPlan.targets.map(\.weightKg) == [25, 25, 25] && earnedPlan.targets.map(\.reps) == [6, 6, 6], "14s at 20 kg earn 25 kg, aiming at what they're worth there")
        check(ProgressionEngine.recommendation(for: press29, previous: log(press29, [(25, 5), (25, 5), (25, 4)])).action == .keepWeight(targetTotalReps: 15),
              "a big step isn't undone for one rep")
        let tooHeavy = log(press29, [(25, 4), (25, 4), (25, 3)])
        let backPlan = ProgressionEngine.setPlan(for: press29, previous: tooHeavy, recent: [tooHeavy])
        check(backPlan.targets.map(\.weightKg) == [20, 20, 20] && backPlan.targets[0].reps == 12,
              "really too heavy: back to 20 kg, aiming at what that weight is worth, not at the bottom of the range")

        // MK29: back after a trip
        func daysAgo(_ days: Double, _ exercise: ExerciseDefinition, _ sets: [(Double, Int)]) -> ExerciseLog {
            var old = log(exercise, sets)
            for index in old.sets.indices { old.sets[index].completedAt = Date.now.addingTimeInterval(-days * 86_400) }
            return old
        }
        let twoWeeks = daysAgo(16, press, [(80, 12), (80, 12), (80, 12)])
        check(ProgressionEngine.setPlan(for: press, previous: twoWeeks, recent: [twoWeeks]).targets.map(\.reps) == [12, 12, 12]
              && ProgressionEngine.setPlan(for: press, previous: twoWeeks, recent: [twoWeeks]).targets[0].weightKg == 80,
              "16 days off: last time's numbers once before going up")
        check(ProgressionEngine.recommendation(for: press, previous: daysAgo(30, press, [(80, 12), (80, 12), (80, 12)])).action == .reduceWeight(suggestedKg: 72.5),
              "a month off: about 10% lighter")
        check(ProgressionEngine.recommendation(for: press, previous: daysAgo(9, press, [(80, 12), (80, 12), (80, 12)])).action == .increaseWeight(suggestedKg: 82.5),
              "9 days off changes nothing")

        // MK29: effort within the session
        let ratedPlan = SetPlan(targets: (0..<3).map { _ in SetTarget(weightKg: 80, reps: 9, rir: 2) }, reason: "")
        let easySet = ratedPlan.adjusted(afterSet: 0, done: [WorkoutSetLog(setNumber: 1, weightKg: 80, reps: 9, rir: 4)], exercise: press)
        check(easySet.suggestedWeightKg == 82.5 && easySet.targets[1].weightKg == 80, "9 reps with 4+ left: the next set can go up, your choice")
        let hardSet = ratedPlan.adjusted(afterSet: 0, done: [WorkoutSetLog(setNumber: 1, weightKg: 80, reps: 9, rir: 0)], exercise: press)
        check(hardSet.targets.map(\.reps) == [9, 8, 8] && hardSet.suggestedWeightKg == nil, "a first set to failure: one rep fewer on the rest")
        var sickLog = WorkoutLog(routineID: routine.id, routineName: "Test", startedAt: now10, endedAt: now10.addingTimeInterval(3600), exercises: [])
        sickLog.sessionTags = [.sick]
        check(sickLog.skipsProgression && SessionTag.explaining(sickLog.tagSet) == .sick, "a 'feeling sick' day is excused and doesn't drive progression")

        // MK29: one lift on different kit. "Usually bench is 50, and I'm doing 60 on the Smith machine."
        let bench29 = ExerciseDefinition(name: "Bench Press", category: .chest, repMin: 6, repMax: 10, defaultSets: 3, weightIncrementKg: 2.5)
        let smith29 = ExerciseDefinition(name: "Smith Machine Bench Press", category: .chest, repMin: 6, repMax: 10, defaultSets: 3, weightIncrementKg: 5)
        func day29(_ daysAgo: Double, _ exercises: [ExerciseLog], home: Bool? = nil) -> WorkoutLog {
            let date = now10.addingTimeInterval(-daysAgo * day10)
            var copy = WorkoutLog(routineID: UUID(), routineName: "Chest", startedAt: date, endedAt: date.addingTimeInterval(3600), exercises: exercises)
            copy.atHome = home
            return copy
        }
        func three(_ exercise: ExerciseDefinition, _ kg: Double, _ reps: Int = 10) -> ExerciseLog { log(exercise, [(kg, reps), (kg, reps), (kg, reps)]) }
        let gymBench = [28.0, 21, 14].map { day29($0, [three(bench29, 50)]) }
        let firstSmith = day29(7, [three(smith29, 60)])
        check(LiftLinks.usualName(forNew: smith29, logs: gymBench, now: now10) == "Bench Press", "a new Smith bench is recognised as your bench")
        let links29 = LiftLinks.find(logs: gymBench + [firstSmith])
        check(links29[smith29.historyKey]?.usualName == "Bench Press" && abs((links29[smith29.historyKey]?.usualKg ?? 0) - 50) < 0.001 && links29.count == 1,
              "60 kg on the Smith = your usual 50 kg — got \(links29)")
        let almost = LiftLinks.find(logs: gymBench + [day29(7, [log(smith29, [(60, 10), (60, 10), (60, 9)])])])
        check(abs((almost[smith29.historyKey]?.usualKg ?? 0) - 50) < 0.001, "…a rep more or less still makes it 60 = 50")
        let lessReps = LiftLinks.find(logs: gymBench + [day29(7, [three(smith29, 60, 6)])])
        check(abs((lessReps[smith29.historyKey]?.ratio ?? 0) - 1.08) < 0.001, "60 × 6 against 50 × 10: worth less than 50 for 10 — got \(lessReps[smith29.historyKey]?.ratio ?? 0)")
        var onSmith = ActiveWorkoutState(routine: WorkoutRoutine(name: "Chest 1", exercises: [RoutineExercise(exercise: smith29, order: 0)]), startedAt: now10)
        onSmith.links = links29
        _ = onSmith.completeSet(weightKg: 60, reps: 10, targetWeightKg: 60, targetReps: 10, history: gymBench + [firstSmith])
        check(onSmith.lastPR == nil, "60 again: level with your usual 50, no record")
        _ = onSmith.completeSet(weightKg: 65, reps: 10, targetWeightKg: 60, targetReps: 10, history: gymBench + [firstSmith])
        check(onSmith.lastPR?.kind == .heaviestWeight && onSmith.lastPR?.detail.contains("54.2 kg on Bench Press") == true,
              "65 on the Smith: a new record, 54.2 kg on your bench — got \(onSmith.lastPR?.detail ?? "none")")
        let secondSmith = day29(0, [three(smith29, 65)])
        let oneLine = (gymBench + [firstSmith, secondSmith]).onUsualScale(links29).history(for: bench29)
        check(oneLine.map { $0.log.bestWeightKg } == [50, 50, 50, 50, 54.2], "Progress: one line across both, 50 · 50 · 50 · 50 · 54.2 — got \(oneLine.map { $0.log.bestWeightKg })")
        let flagged = (gymBench + [firstSmith, secondSmith]).recomputingPRs(links: links29)
        check(!flagged[3].exercises[0].hasPR && flagged[4].exercises[0].hasPR, "saved the same way: the first Smith day sets the scale, 65 is the record")
        let stronger = [day29(60, [three(bench29, 60)])] + gymBench
        check(!(stronger + [firstSmith, secondSmith]).recomputingPRs(links: LiftLinks.find(logs: stronger + [firstSmith])).last!.exercises[0].hasPR,
              "you once benched 60: 65 on the Smith (54 kg) isn't a record")
        let together = [28.0, 21, 14, 7].map { day29($0, [three(bench29, 50), three(smith29, 60)]) }
        check(LiftLinks.find(logs: together).isEmpty, "both in the same workout: two lifts, not one")
        check(LiftLinks.find(logs: gymBench + [firstSmith], choices: [smith29.historyKey: LiftLinkChoice(link: nil)]).isEmpty, "your say wins: kept apart")
        let fly29 = ExerciseDefinition(name: "Cable Fly", category: .chest)
        check(LiftLinks.usualName(forNew: fly29, logs: gymBench, now: now10) == nil, "a fly isn't a press")

        // MK29: the same exercise on the home machine (Lat Pulldown 45 at the gym, 32 at home)
        let pull29 = ExerciseDefinition(name: "Lat Pulldown", category: .back, repMin: 8, repMax: 12, defaultSets: 3, weightIncrementKg: 2.5)
        let gymPull = [21.0, 14, 7].map { day29($0, [three(pull29, 45)]) }
        check(LiftLinks.homeEquivalent(for: three(pull29, 32), earlier: gymPull) == WeightEquivalent(usualKg: 45, hereKg: 32), "first home session: 32 kg here = 45 kg usual")
        check(LiftLinks.homeEquivalent(for: three(pull29, 47.5), earlier: gymPull) == nil
              && LiftLinks.homeEquivalent(for: three(pull29, 32), earlier: gymPull + [day29(3, [three(pull29, 32)], home: true)]) == nil,
              "about the same weights, or been here before: no conversion")
        let saved29 = three(pull29, 32).onScale(32.0 / 45)
        check(saved29.sets.allSatisfy { $0.weightKg == 45 && $0.actualWeightKg == 32 } && saved29.onScale(2) == saved29, "saved on the usual scale, once")
        var atHome29 = ActiveWorkoutState(routine: WorkoutRoutine(name: "Back 1", exercises: [RoutineExercise(exercise: pull29, order: 0)]), startedAt: now10)
        atHome29.atHome = true
        _ = atHome29.completeSet(weightKg: 60, reps: 10, targetWeightKg: 45, targetReps: 10, history: gymPull)
        check(atHome29.lastPR == nil, "a bigger number on a machine you've never used isn't a record yet")
        var nextTime29 = ActiveWorkoutState(routine: atHome29.routine, startedAt: now10)
        nextTime29.setEquivalents([pull29.historyKey: 32.5 / 45])
        let stepUp29 = nextTime29.setPlan(for: nextTime29.routine.exercises[0], logs: [day29(7, [three(pull29, 45, 12)])])
        check(stepUp29.targets.first?.weightKg == 35, "32.5 kg here earned the next step: 35, this machine's own 2.5 kg — got \(stepUp29.targets.first?.weightKg ?? 0)")

        // MK29: "usually I do 50 but log 100"
        let recent29 = [three(bench29, 50)]
        func asks(_ kg: Double, _ reps: Int, _ exercise: ExerciseDefinition, _ recent: [ExerciseLog], newKit: Bool = false) -> Bool {
            Outliers.usual(weightKg: kg, reps: reps, exercise: exercise, recent: recent, newKit: newKit) != nil
        }
        check(asks(100, 10, bench29, recent29) && asks(100, 1, bench29, recent29) && asks(50, 100, bench29, recent29), "100 kg, or 100 reps, against a usual 50 × 10: it asks")
        check(!asks(60, 10, bench29, recent29) && !asks(65, 8, bench29, recent29) && !asks(50, 12, bench29, recent29) && !asks(20, 10, bench29, recent29),
              "60, 65 or a light set: it doesn't")
        check(!asks(7.5, 15, SeedData.homeChest1.exercises[2].exercise, [log(SeedData.homeChest1.exercises[2].exercise, [(5, 15)])]),
              "one step up on a small weight is a big jump, not an outlier")
        check(!asks(75, 10, smith29, recent29, newKit: true) && asks(100, 10, smith29, recent29, newKit: true), "new kit gets more room before it asks")
        var odd = three(bench29, 50)
        odd.sets[1].weightKg = 100
        odd.sets[1].outlier = true
        let oddDay = day29(7, [odd])
        check(odd.bestWeightKg == 50 && [oddDay].previousLog(for: bench29)?.sets.count == 2 && [oddDay].personalBests(for: bench29).heaviestWeightKg == 50
              && [oddDay].recomputingPRs()[0].prCount == 0, "an outlier stays in the log and out of records, charts and last time")
        var live100 = ActiveWorkoutState(routine: WorkoutRoutine(name: "Chest", exercises: [RoutineExercise(exercise: bench29, order: 0)]), startedAt: now10)
        _ = live100.completeSet(weightKg: 100, reps: 10, outlier: true, targetWeightKg: 50, targetReps: 10, history: [day29(7, [three(bench29, 50)])])
        check(live100.lastPR == nil && live100.setPlan(for: live100.routine.exercises[0], logs: [day29(7, [three(bench29, 50)])]).target(at: 1)?.weightKg != 100,
              "…and the next set isn't planned from it")

        // MK29: one coach. The real home split, trained as planned for 6 weeks.
        let split29 = SeedData.homeSplitRoutines + [SeedData.legRoutine, SeedData.lightLegRoutine]
        let schedule29 = Dictionary(uniqueKeysWithValues: split29.map { ($0.id, 1.0) })
        func trained(_ routine: WorkoutRoutine, _ daysAgo: Double, reps: Int = 10, rir: Int? = 2) -> WorkoutLog {
            let date = now10.addingTimeInterval(-daysAgo * day10)
            return WorkoutLog(routineID: routine.id, routineName: routine.name, startedAt: date, endedAt: date.addingTimeInterval(3600), exercises: routine.exercises.compactMap { item in
                guard !item.exercise.isCardio else { return nil }
                let sets = (1...item.exercise.defaultSets).map { WorkoutSetLog(setNumber: $0, weightKg: 40, reps: reps, completedAt: date, rir: rir) }
                return ExerciseLog(exerciseID: item.exercise.id, exerciseName: item.exercise.name, repMinAtTime: item.exercise.repMin, repMaxAtTime: item.exercise.repMax,
                                   weightIncrementKgAtTime: item.exercise.weightIncrementKg, sets: sets, category: item.exercise.category)
            })
        }
        let fullWeeks = (0..<6).flatMap { week in split29.enumerated().map { trained($1, Double(week * 7 + $0 + 1), reps: 13 - week) } }
        func ideas(_ logs: [WorkoutLog], _ context: CoachInputs) -> [CoachProposal] {
            CoachBrain.proposals(routines: split29, logs: logs, profile: UserProfile(), context: context)
        }
        var home29 = CoachInputs(perWeek: schedule29, home: true, now: now10)
        let fine = ideas(fullWeeks, home29)
        check(fine.map(\.title) == ["Calf Raise (Leg Day): 3 → 4 sets"], "the home split, trained as planned: one idea, not eleven — got \(fine.map(\.title))")
        // Half the sessions missed: the plan has the sets, so the answer isn't more sets.
        let halfWeeks = fullWeeks.filter { log in Int(now10.timeIntervalSince(log.startedAt) / day10) % 2 == 0 }
        check(!ideas(halfWeeks, home29).contains { $0.reason.contains("Chest") || $0.reason.contains("Lats") }, "few sets because sessions were missed isn't a gap in the plan")
        home29.missingSessions = true
        check(ideas(halfWeeks, home29).allSatisfy { $0.change == .info }, "missing sessions: nothing about the training changes")
        let missedCall = CoachEngine.call(proposals: ideas(halfWeeks, home29), goal: 5, attendance: Attendance(done: 9, due: 20), next: "Chest 2 on Friday",
                                          recentChanges: [], goingUp: [], style: .motivating)
        check(missedCall.kind == .showUp && missedCall.message.contains("9 of 20") && missedCall.message.contains("Chest 2 on Friday"), "…the coach says show up, and when")
        home29.missingSessions = false
        // What to say first.
        func says(_ proposals: [CoachProposal], goal: Int = 5, done: Int = 18, changes: [String] = []) -> CoachCall.Kind {
            CoachEngine.call(proposals: proposals, goal: goal, attendance: Attendance(done: done, due: 20), next: nil, recentChanges: changes, goingUp: ["Bench"], style: .analytical).kind
        }
        let hurts = CoachBrain.painProposals(routines: [SeedData.homeChest1], flags: [PainFlag(exercise: SeedData.homeChest1.exercises[0].exercise, area: .shoulder, severity: 2)], home: true)
        check(hurts.count == 1 && hurts[0].title.hasPrefix("Leave out Smith"), "sore on the Smith bench, nothing to swap to at home: leave it out — got \(hurts.map(\.title))")
        let restWeek = CoachProposal(id: "deload", title: "", reason: "", change: .deload, priority: 95)
        check(says(fine + [restWeek] + hurts, done: 5) == .protect && says(fine + [restWeek], done: 5) == .deload && says(fine, goal: 0, done: 5) == .rest
              && says(fine, done: 5) == .showUp && says(fine, changes: ["a", "b"]) == .settle && says(fine) == .change && says([]) == .keepGoing,
              "one message at a time: pain, deload, a week off, showing up, settling in, a change, carry on")
        // One deload rule: performance slipping plus a second sign.
        func deload29(regressing: Int = 0, stuck: Int = 0, failure: Double = 0, logs: [WorkoutLog] = [], _ change: (inout CoachInputs) -> Void = { _ in }) -> Bool {
            var context = home29
            change(&context)
            return CoachBrain.deloadReason(logs: logs, regressing: regressing, stuck: stuck, failure: failure, profile: UserProfile(), context: context) != nil
        }
        var lightDays = fullWeeks.prefix(3).map { $0 }
        for index in lightDays.indices { lightDays[index].isDeload = true }
        check(!deload29(regressing: 3) && !deload29(failure: 0.6) { $0.readinessLow = true } && deload29(regressing: 3, failure: 0.6)
              && deload29(stuck: 3) { $0.shortSleep = true } && !deload29(regressing: 3, failure: 0.6, logs: lightDays) && deload29(regressing: 3, failure: 0.6, logs: [lightDays[0]]),
              "deload: weaker and tired, not one of the two, and not again within 4 weeks")
        // Reps going up on the later sets is progress.
        let creeping = [[10, 8, 8], [10, 9, 8], [10, 9, 9], [10, 10, 9], [10, 10, 10], [10, 10, 10]].enumerated().map { index, reps in
            day29(Double(40 - index * 7), [log(bench29, reps.map { (50, $0) })])
        }
        let benchDay29 = WorkoutRoutine(name: "Chest", exercises: [RoutineExercise(exercise: bench29, order: 0)])
        check(CoachBrain.stalls(routines: [benchDay29], logs: creeping, now: now10).isEmpty, "10/8/8 to 10/10/10 at one weight isn't a plateau")
        // At home: only what a Smith machine, cables, a bench and a pull-up bar can do.
        let onSmithToo: Set<String> = ["Romanian Deadlift", "Hip Thrust", "Standing Calf Raise", "Bulgarian Split Squat", "Step-Up", "Single-Leg Romanian Deadlift",
                                       "Hammer Curl"]   // with the rope, as in your home split
        func doable(_ name: String) -> Bool {
            guard let info = ExerciseLibrary.profile(named: name) else { return false }
            return [.cable, .bodyweight].contains(info.equipment) || name.contains("Smith") || onSmithToo.contains(name)
        }
        check(Muscle.allCases.allSatisfy { CoachBrain.suggestedExercise(for: $0, home: true).map { doable($0.name) } == true }, "every exercise suggested at home can be done there")
        for days in 2...6 {
            let built = RoutineBuilder.build(RoutineBuildRequest(daysPerWeek: days, minutes: 90, focus: .size, priorities: [], home: true))
            let names = built.map { $0.exercises.map(\.exercise.name) }
            check(names.allSatisfy { $0.allSatisfy(doable) && Set($0).count == $0.count && $0.count >= 3 }, "a \(days)-day plan for home uses home kit, nothing twice — got \(names)")
        }
        // The brief before a session.
        var coachProfile = UserProfile()
        coachProfile.coachStyle = .analytical
        let chestDay = FixedSplit.compensated(SeedData.homeChest1, slot: .chest)
        let lastChest = trained(SeedData.homeChest1, 7, reps: 10)
        let brief29 = SessionCoach.plan(for: chestDay, logs: [lastChest], profile: coachProfile, readiness: nil, notes: ["Monday's chest was missed."], now: now10)
        check(brief29.brief[0] == "Chest 1. All 16 sets today."
              && brief29.brief[1] == "Smith Machine Bench Press: Every working set hit the top of the range. Load 45 kg, target 6+ reps."
              && brief29.brief.contains { $0.hasPrefix("Also going up: Incline Smith Press 45 kg") } && brief29.brief.contains("Monday's chest was missed.")
              && brief29.brief.last == "Stop each set with ~2 reps left.", "the brief: the day, the main lift and why, what else goes up, what's different today, how hard — got \(brief29.brief)")
        let chestState = ActiveWorkoutState.start(routine: chestDay, profile: nil, now: now10)
        check(chestState.setPlan(for: chestState.routine.exercises[0], logs: [lastChest]).targets.map(\.rir) == [2, 2, 2, 2, 0], "a make-up day's last set is planned to failure, not only noted")
        let lightDayState = ActiveWorkoutState.start(routine: chestDay, profile: nil, light: true, now: now10)
        check(lightDayState.setPlan(for: lightDayState.routine.exercises[0], logs: [lastChest]).targets.last?.rir == 4, "…but not on a light day")
        let awayBrief = SessionCoach.plan(for: SeedData.homeChest1, logs: [trained(SeedData.homeChest1, 24)], profile: coachProfile, readiness: nil, now: now10)
        check(awayBrief.brief[1].contains("3 weeks since you last did this") && !awayBrief.exercises[0].goesUp, "back from a trip: the brief says so, and starts lighter — got \(awayBrief.brief)")
        let absBrief = SessionCoach.plan(for: FixedSplit.absSession, logs: [], profile: coachProfile, readiness: nil, now: now10)
        check(!absBrief.brief[1].contains("weight"), "no weight to find for a hanging leg raise — got \(absBrief.brief)")

        // MK29.2: how the brief starts: what day it is, had enough rest or not, and what that changes.
        let morning29 = Calendar.current.startOfDay(for: now10)
        func slept(_ hours: Double, hr: Double = 50) -> Readiness? {
            let resting = (3..<10).map { BodyMetricPoint(metric: .restingHeartRate, date: now10.addingTimeInterval(-Double($0) * day10), value: 50) }
            return ReadinessEngine.evaluate(sleep: [SleepNight(date: morning29, hoursAsleep: hours)],
                                            restingHR: resting + [BodyMetricPoint(metric: .restingHeartRate, date: morning29, value: hr)], hrv: [], now: now10)
        }
        func short29(_ readiness: Readiness?, _ logs: [WorkoutLog] = []) -> String? {
            CoachBrain.shortRest(for: SeedData.homeChest1, logs: logs, readiness: readiness, now: now10)
        }
        check(short29(slept(4.6)) == "only 4.6 h sleep" && short29(slept(5.9)) == "short sleep (5.9 h)" && short29(slept(6.1)) == nil && short29(nil) == nil,
              "under 6 h sleep is too little rest; no data isn't")
        check(short29(slept(6.5, hr: 58)) == "slightly short sleep (6.5 h), resting HR 8 bpm above normal"
              && slept(8, hr: 58)?.concerns == ["Resting HR 8 bpm above normal"], "a good night is never the reason to hold back")
        check(ReadinessCheckIn(date: now10, sleepHours: 8, soreness: 3, energy: 1).readiness.reasons.prefix(2) == ["Very sore", "Low energy"], "…nor in a check-in")
        check(short29(slept(8), [trained(SeedData.homeChest1, 1)])?.hasPrefix("chest") == true && short29(slept(8), [trained(SeedData.homeChest1, 3)]) == nil,
              "the same muscles yesterday: not rested; three days ago: fine")
        func opening(_ readiness: Readiness?, light: Bool = false, change: String? = nil, shortRest: String? = nil) -> String {
            SessionCoach.plan(for: SeedData.homeChest1, logs: [], profile: coachProfile, readiness: readiness, light: light, dayName: "Chest day",
                              change: change, shortRest: shortRest, now: now10).brief[0]
        }
        check(opening(slept(4.6), shortRest: "only 4.6 h sleep") == "Chest day. Not enough rest: only 4.6 h sleep. One set less for every muscle. Weights as planned."
              && opening(slept(7.6)) == "Chest day. 7.6 h sleep, so all 14 sets today." && opening(nil) == "Chest day. All 14 sets today."
              && opening(nil, light: true).hasPrefix("Chest day. Light on purpose") && opening(nil, change: "Basketball tomorrow.") == "Chest day. Basketball tomorrow.",
              "the opening line — got \(opening(slept(4.6), shortRest: "only 4.6 h sleep")), \(opening(slept(7.6)))")
        check(FixedSplit.lighter(SeedData.homeChest1, because: "not enough rest").exercises.last?.exercise.notes == "One set less today (triceps): not enough rest.",
              "the exercise says why it has a set less")
        check(CoachEngine.checkIn(sessions: 3, goal: 5, missed: ["Legs (Wednesday)"], liftsUp: ["Bench Press"]) == "3 of 5 sessions. Missed: Legs (Wednesday). Stronger on Bench Press.",
              "the week in two sentences")

        // MK24 (33): the fixed-day split, day by day. MK26: the week of Mon 9 Nov 2026, Brisbane; `at(8)` is that Monday
        // (each day number is one less than the date, so the MK25 checks keep their numbers after the split moved a day).
        var bne = Calendar(identifier: .gregorian)
        bne.timeZone = TimeZone(identifier: "Australia/Brisbane")!
        let brisbane = bne
        func at(_ day: Int, _ hour: Int = 18, _ minute: Int = 0) -> Date {
            brisbane.date(from: DateComponents(year: 2026, month: 11, day: day + 1, hour: hour, minute: minute))!
        }
        func split(_ day: Int, _ done: [(date: Date, slot: FixedSplit.Slot)]) -> FixedSplit.Day {
            FixedSplit.day(at(day, 12, 0), done: done, calendar: brisbane)
        }
        check(split(8, []).kind == .train(.chest) && split(9, []).kind == .train(.back) && split(10, []).kind == .train(.legs),
              "Mon chest, Tue back, Wed legs")
        check(split(11, [(at(10), .legs)]).kind == .rest, "Thursday is a buffer once legs are done")
        check(split(11, []).kind == .train(.legs), "Wednesday missed → legs on Thursday")
        check(split(12, [(at(8), .chest)]).kind == .train(.chest) && split(13, [(at(9), .back)]).kind == .train(.back)
              && split(14, [(at(10), .legs)]).kind == .train(.legsLight),
              "MK27: Friday chest (no basketball question), Saturday back, Sunday light legs")

        // MK28: one answer to "what's on that day?" — your own choice beats the split, everywhere.
        do {
            let chest = SeedData.homeSplitRoutines.first { $0.name == "Chest 1" }!
            let legs = SeedData.legRoutine
            let all = SeedData.homeSplitRoutines + [legs, SeedData.lightLegRoutine]
            func on(_ day: Int, _ extras: GymExtras = GymExtras(), split: Bool = true, done: [(date: Date, slot: FixedSplit.Slot)] = []) -> DayOn {
                let today = split ? FixedSplit.day(at(day, 12, 0), done: done, moves: extras.sessionMoves, calendar: brisbane) : nil
                return extras.dayOn(at(day, 12, 0), split: today, routines: all, calendar: brisbane)
            }
            check(on(8) == .gym(slot: .chest, routineID: chest.id, chosen: false), "nothing picked: Monday is the split's Chest 1")
            check(on(11, done: [(at(10), .legs)]) == .rest(chosen: false) && on(8, split: false) == .open,
                  "Thursday is the split's rest day; without the split an unplanned day is open")
            let chest2 = all.first { $0.name == "Chest 2" }!, back2 = all.first { $0.name == "Back 2" }!, back1 = all.first { $0.name == "Back 1" }!
            func plan(_ day: Int, _ kind: DayPlanKind, _ id: UUID? = nil) -> DayPlan { DayPlan(day: at(day, 0, 0), kind: kind, routineID: id) }
            var own = GymExtras()
            own.dayPlans = [plan(8, .workout, legs.id), plan(9, .workout, CardioIDs.run), plan(10, .ill),
                            plan(11, .workout, CardioIDs.basketball), plan(12, .workout, UUID()), plan(13, .workout, back2.id)]
            own.restDays = [at(14, 0, 0)]
            check(on(8, own) == .gym(slot: .legs, routineID: legs.id, chosen: true), "legs picked for Monday: legs, not the split's chest")
            check(on(9, own) == .gym(slot: .back, routineID: back1.id, chosen: false) && own.cardioPlanned(on: at(9), calendar: brisbane) == .run,
                  "a planned run is an extra: Tuesday's back session stays")
            check(on(11, own, done: [(at(10), .legs)]) == .basketball && on(9, own, split: false) == .run,
                  "…and it's the day's plan when there's no gym session")
            own.dayPlans.append(plan(8, .workout, CardioIDs.basketball))
            check(on(8, own) == .gym(slot: .legs, routineID: legs.id, chosen: true) && own.cardioPlanned(on: at(8), calendar: brisbane) == .basketball,
                  "your own workout and basketball on the same day: both are kept")
            check(on(10, own) == .sick && on(14, own) == .rest(chosen: true), "a sick day and a rest day you marked win over the split")
            check(on(12, own) == .gym(slot: .chest, routineID: chest2.id, chosen: false), "a deleted routine's plan falls back to the split")
            check(on(13, own) == .gym(slot: .back, routineID: back2.id, chosen: false),
                  "picking what the split has anyway keeps the split's session (its abs, extra sets and run)")
            var out = GymExtras()
            out.sessionMoves = [SessionMove(day: at(12, 0, 0), movedTo: at(11, 0, 0), slot: .chest, routineID: chest2.id)]
            out.restDays = [at(12, 0, 0)]
            out.dayPlans = [plan(11, .workout, chest2.id)]
            check(on(11, out, done: [(at(10), .legs)]) == .gym(slot: .chest, routineID: chest2.id, chosen: false)
                  && on(11, out, split: false) == .gym(slot: .chest, routineID: chest2.id, chosen: false)
                  && on(12, out) == .rest(chosen: true), "a session moved for a night out: on its new day, rest on the night")
            out.dayPlans = [plan(11, .workout, legs.id)]
            check(on(11, out, done: [(at(10), .legs)]) == .gym(slot: .legs, routineID: legs.id, chosen: true),
                  "another workout picked on the day it moved to wins")
            out.sessionMoves = [SessionMove(day: at(8, 0, 0), movedTo: at(11, 0, 0), slot: .chest, routineID: chest.id)]
            out.dayPlans = [plan(11, .workout, chest.id)]
            check(on(11, out, done: [(at(10), .legs)]) == .gym(slot: .chest, routineID: chest.id, chosen: false),
                  "Monday's Chest 1 moved to Thursday is still the moved (lighter) session, not a pick of yours over Chest 2")
        }

        // MK24.4: "Going out?" — skip a day's session or move it (week of Mon 9 Nov).
        func dayStart(_ day: Int) -> Date { brisbane.startOfDay(for: at(day)) }
        func planned(_ day: Int, _ done: [(date: Date, slot: FixedSplit.Slot)], _ moves: [SessionMove]) -> FixedSplit.Day {
            FixedSplit.day(at(day, 12, 0), done: done, moves: moves, calendar: brisbane)
        }
        let outFriday = [SessionMove(day: dayStart(12), movedTo: dayStart(11), slot: .chest)]
        let movedThu = planned(11, [(at(10), .legs)], outFriday)
        check(movedThu.kind == .train(.chest) && movedThu.lighter && movedThu.title.contains("from Fri"),
              "going out Friday → Thursday does Friday's chest, lighter")
        let outFri = planned(12, [(at(11), .chest)], outFriday)
        check(outFri.kind == .rest && outFri.title.contains("Thu"), "…and Friday is a night off (no basketball question)")
        let skipTuesday = [SessionMove(day: dayStart(9), slot: .back)]
        check(planned(9, [], skipTuesday).kind == .rest, "a skipped day is rest")
        check(planned(13, [(at(8), .chest)], skipTuesday).compensate, "Tuesday skipped → Saturday's back gets the extra sets")
        let mondayMorning = at(8, 8, 0)   // MK26: the week's first morning, Monday's
        check(FixedSplit.moveTargets(for: at(13), now: mondayMorning, done: [], moves: [], calendar: brisbane) == [dayStart(11)],
              "MK27: Saturday's session can go to Thursday, the one free day")
        check(FixedSplit.moveTargets(for: at(14), now: mondayMorning, done: [], moves: [], calendar: brisbane) == [dayStart(11)],
              "Sunday's can go earlier too")
        check(FixedSplit.moveTargets(for: at(13), now: mondayMorning, done: [], moves: skipTuesday, calendar: brisbane) == [dayStart(11)],
              "a night out (Tuesday skipped) doesn't take another day's session")
        check(FixedSplit.moveTargets(for: at(13), now: mondayMorning, done: [], moves: outFriday, calendar: brisbane).isEmpty,
              "Thursday holds Friday's chest: nowhere left for Saturday's")
        check(FixedSplit.moveTargets(for: at(13), now: at(11, 8, 0), done: [(at(8), .chest), (at(9), .back)], moves: [], calendar: brisbane).isEmpty,
              "Wednesday's legs missed → Thursday holds legs; nothing else is free")
        check(FixedSplit.moveTargets(for: at(14), now: at(11, 19, 0), done: [(at(10), .legs), (at(11, 17, 0), .chest)], moves: [], calendar: brisbane).isEmpty,
              "already trained today → today can't take another session")
        // MK24.5: one set less for every muscle, off that muscle's last exercise.
        let lightChest = FixedSplit.lighter(SeedData.chestRoutine)
        let chestSets = lightChest.exercises.map(\.exercise.defaultSets)
        check(chestSets == [3, 3, 2, 2, 2],
              "lighter: chest loses one set (off Cable Fly, the presses keep theirs), side delts one, triceps one — got \(chestSets)")
        let changes = FixedSplit.lighterChanges(SeedData.chestRoutine).map { "\($0.muscle) \($0.before)→\($0.after)" }
        check(changes == ["Chest 9→8", "Side delts 3→2", "Triceps 3→2"], "the plan shows it muscle by muscle — got \(changes)")
        let fourSets = WorkoutRoutine(name: "Chest", exercises: [
            RoutineExercise(exercise: ExerciseDefinition(name: "Bench Press", category: .chest, repMin: 6, repMax: 10, defaultSets: 4,
                                                         restSeconds: 150, weightIncrementKg: 2.5,
                                                         alternatives: [ExerciseDefinition(name: "Incline Bench Press", category: .chest, repMin: 8,
                                                                                           repMax: 12, defaultSets: 4, restSeconds: 120, weightIncrementKg: 2.5)]),
                            order: 0),
            RoutineExercise(exercise: ExerciseDefinition(name: "Lateral Raise", category: .shoulders, repMin: 12, repMax: 20, defaultSets: 4,
                                                         restSeconds: 60, weightIncrementKg: 1), order: 1),
            RoutineExercise(exercise: ExerciseDefinition(name: "Incline Treadmill Walk", category: .cardio, repMin: 1, repMax: 1, defaultSets: 1,
                                                         restSeconds: 0, weightIncrementKg: 0, targetMinutes: 10), order: 2)
        ])
        let lightFour = FixedSplit.lighter(fourSets)
        check(lightFour.exercises.map(\.exercise.defaultSets) == [3, 3, 1] && lightFour.exercises[0].exercise.alternatives?.first?.defaultSets == 3,
              "4 sets → 3 for a muscle with one exercise (its swap too); cardio untouched")
        check(FixedSplit.mainMuscle(of: SeedData.chestRoutine.exercises[3].exercise) == .sideDelts
              && FixedSplit.mainMuscle(of: fourSets.exercises[2].exercise) == nil, "lateral raises are side delts; cardio has no muscle")

        // MK24.5: planning a night out ahead — what Splitday suggests.
        func advice(_ day: Int, _ targets: [Date]) -> NightOutAdvice.Action {
            FixedSplit.nightOutAdvice(for: dayStart(day), targets: targets, calendar: brisbane).action
        }
        check(advice(12, [dayStart(11)]) == .move(dayStart(11)), "going out Friday → move chest to Thursday")
        check(advice(13, [dayStart(11)]) == .move(dayStart(11)), "going out Saturday → back to Thursday")
        check(advice(10, [dayStart(11)]) == .move(dayStart(11)), "going out Wednesday → legs to Thursday (the make-up day)")
        check(advice(8, [dayStart(11)]) == .skip && advice(9, [dayStart(11)]) == .skip,
              "Monday's chest / Tuesday's back: skip, Friday / Saturday make up for it")
        check(advice(14, [dayStart(11)]) == .skip, "going out Sunday: the light legs are just skipped")
        check(advice(12, []) == .skip, "nowhere free → skip")
        check(advice(13, [dayStart(9), dayStart(12)]) == .move(dayStart(12)), "no Thursday free → the closest day before")
        check(advice(13, FixedSplit.moveTargets(for: at(13), now: mondayMorning, done: [], moves: outFriday, calendar: brisbane)) == .skip,
              "out Friday (chest on Thursday) and Saturday: Saturday's back is skipped")
        check(NightOutAdvice.closest(for: dayStart(10), targets: [dayStart(12), dayStart(13)], calendar: brisbane).action == .move(dayStart(12)),
              "nothing free before → the first free day after")
        let thursdayAhead = FixedSplit.day(at(11, 12, 0), done: [], now: mondayMorning, calendar: brisbane)
        check(thursdayAhead.kind == .rest, "looking ahead from Monday, Thursday is a buffer (Wednesday's legs are still to come)")
        let skipWednesday = [SessionMove(day: dayStart(10), slot: .legs)]
        check(planned(11, [(at(8), .chest), (at(9), .back)], skipWednesday).kind == .rest,
              "Wednesday's legs skipped for a night out → no make-up on Thursday")
        check(FixedSplit.moveTargets(for: at(13), now: at(11, 8, 0), done: [(at(8), .chest), (at(9), .back)], moves: skipWednesday,
                                     calendar: brisbane) == [dayStart(11)],
              "…so Thursday is free for Saturday's back")
        let absRoutine = FixedSplit.absSession
        check(absRoutine.id == FixedSplit.absSessionID && FixedSplit.slot(of: absRoutine) == nil && absRoutine.exercises.allSatisfy { $0.exercise.category == .core },
              "the abs session: abs only, not a split slot")
        let absLog = WorkoutLog(routineID: FixedSplit.absSessionID, routineName: absRoutine.name, startedAt: at(12, 10, 0),
                                endedAt: at(12, 10, 30), exercises: [log(absRoutine.exercises[0].exercise, [(0, 12)])])
        check(!absLog.countsAsTraining, "…and it doesn't count toward the week's gym sessions")
        let weekendChest = FixedSplit.withWeekendRun(SeedData.chestRoutine)
        check(weekendChest.exercises.last?.exercise.isCardio == true && weekendChest.exercises.last?.exercise.targetMinutes == 15
              && FixedSplit.withWeekendRun(weekendChest).exercises.count == weekendChest.exercises.count,
              "weekend: a 15-min run at the end, added once")
        check(split(13, []).notes.contains { $0.contains("10–20 min run") } && split(14, [(at(9), .back)]).notes.contains { $0.contains("run") }
              && !split(8, []).notes.contains { $0.contains("run") }, "Saturday and Sunday say to finish with a run, Monday doesn't")
        // Cluck works in the phone's own calendar, so this one uses today (midday) rather than the Brisbane week.
        let noonToday = Calendar.current.startOfDay(for: .now).addingTimeInterval(12 * 3600)
        var nightOut = CluckSnapshot(goal: 5, workoutDates: [], snoozedDay: nil, coachStyle: "pushMe", enabled: true, updatedAt: noonToday)
        nightOut.goingOutDays = [Calendar.current.startOfDay(for: noonToday)]
        nightOut.skippedDays = [Calendar.current.startOfDay(for: noonToday)]
        let nightState = CluckEngine.evaluate(nightOut, at: noonToday)
        check(nightState.mood == .chill && nightState.goingOut && nightState.goal == 4 && nightState.title == "Night off",
              "going out: Cluck at ease, one session off the goal")
        let fridayChest = split(12, [(at(9), .back), (at(10), .legs)])
        check(fridayChest.kind == .train(.chest) && fridayChest.compensate, "Monday missed → Friday chest with an extra set")
        let saturdayBack = split(13, [(at(8), .chest), (at(10), .legs)])
        check(saturdayBack.kind == .train(.back) && saturdayBack.compensate, "Tuesday missed → Saturday back with an extra set")
        let shortNight = FixedSplit.day(at(12, 12, 0), done: [(at(9), .back), (at(10), .legs)], rested: false, calendar: brisbane)
        check(shortNight.kind == .train(.chest) && !shortNight.isChanged && shortNight.notes == ["One abs exercise to finish."],
              "…but not after a short night: no make-up set, and nothing says there is one")
        check(split(15, [(at(8), .chest), (at(9), .back), (at(10), .legs)]).kind == .train(.chest), "a new week starts clean on Monday")
        // MK25.2: basketball planned later today or tomorrow → no legs, an easier session.
        func hoops(_ day: Int, _ done: [(Date, FixedSplit.Slot)], _ basketball: [Int]) -> FixedSplit.Day {
            FixedSplit.day(at(day, 12, 0), done: done, basketball: basketball.map(dayStart), calendar: brisbane)
        }
        check(hoops(10, [(at(8), .chest), (at(9), .back)], [11]).kind == .rest, "basketball Thursday → no legs on Wednesday")
        check(hoops(11, [(at(8), .chest), (at(9), .back)], [12]).kind == .rest, "…nor Thursday's make-up the day before Friday's basketball")
        let preHoops = hoops(9, [(at(8), .chest)], [10])
        check(preHoops.kind == .train(.back) && preHoops.beforeBasketball && preHoops.notes.contains { $0.contains("tomorrow") },
              "basketball Wednesday → Tuesday's back is the easier session")
        let sameDay = hoops(13, [], [13])
        check(sameDay.beforeBasketball && !sameDay.compensate && !sameDay.notes.contains { $0.contains("+1 set") } && sameDay.notes.last?.contains("later today") == true,
              "gym before basketball the same day: easier, and no extra compensation set")
        check(!hoops(9, [(at(8), .chest)], [12]).beforeBasketball, "basketball later in the week doesn't change Tuesday")
        check(hoops(10, [(at(8), .chest), (at(9), .back), (at(10, 7, 0), .legs)], [11]).kind == .train(.legs),
              "legs already done this morning stay done")
        check(hoops(14, [(at(10), .legs)], [15]).kind == .rest, "MK27: basketball Monday → no light legs on Sunday either")
        let easyChest = FixedSplit.easierBeforeBasketball(SeedData.chestRoutine)
        check(easyChest.exercises.map(\.exercise.name) == ["Incline Machine Press", "Chest Press", "Cable Fly"]
              && easyChest.exercises.map(\.exercise.defaultSets) == [3, 3, 2],
              "before basketball: no lateral raises or pushdowns, one set less for chest")

        // MK24 (20): day boundaries. A late session counts on the day it was done, in your time zone.
        check(split(11, [(at(10, 23, 30), .legs)]).kind == .rest, "legs at 11:30 pm Wednesday still count for Wednesday")
        var perth = Calendar(identifier: .gregorian)
        perth.timeZone = TimeZone(identifier: "Australia/Perth")!
        check(FixedSplit.day(at(11, 12, 0), done: [(at(10, 23, 30), .legs)], calendar: perth).kind == .rest,
              "flying west to Perth: Wednesday's late legs are still Wednesday")
        var auckland = Calendar(identifier: .gregorian)
        auckland.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        // 11:30 pm Brisbane = 2:30 am Thursday in Auckland: legs moved to Thursday, and already done today.
        let east = FixedSplit.day(at(11, 12, 0), done: [(at(10, 23, 30), .legs)], calendar: auckland)
        check(east.kind == .train(.legs), "flying east to Auckland: the session lands on Thursday (it's shown as done there)")
        check(ConsistencyCalculator.stats(logs: [], weeklyGoal: 4, breaks: []).weeklyGoal == 4, "no history keeps the goal")

        // MK24 C: usual start time and heavy-week words.
        check(UsualTime.median([]) == nil, "no sessions → no usual time")
        check(UsualTime.median([1050, 1060, 1065, 600, 1070]) == 1060, "median ignores one early outlier")
        check(BusyWords.isHeavy("COMP2041 Exam") && BusyWords.isHeavy("Assignment 2 due"), "exams and assignments are heavy")
        check(!BusyWords.isHeavy("Lecture") && !BusyWords.isHeavy("Testing day out") , "lectures (and 'testing') aren't")

        // MK24 D: machine taken, reorder what's left, finish time, say the set.
        let row = ExerciseDefinition(name: "Row", category: .back, repMin: 8, repMax: 12, defaultSets: 2, restSeconds: 90, weightIncrementKg: 2.5)
        let fly = ExerciseDefinition(name: "Fly", category: .chest, repMin: 10, repMax: 15, defaultSets: 2, restSeconds: 60, weightIncrementKg: 2.5)
        let four = WorkoutRoutine(name: "Four", exercises: [
            RoutineExercise(exercise: press, order: 0), RoutineExercise(exercise: curl, order: 1, supersetWithNext: true),
            RoutineExercise(exercise: pushdown, order: 2), RoutineExercise(exercise: row, order: 3)])
        var mt = ActiveWorkoutState(routine: four)
        check(mt.machineTaken() && mt.routine.exercises.map(\.exercise.name) == ["Curl", "Pushdown", "Incline Press", "Row"]
              && mt.currentItem?.exercise.name == "Curl", "machine taken: the superset comes up, the press goes after it")
        check(mt.machineTaken() && mt.routine.exercises.map(\.exercise.name) == ["Incline Press", "Curl", "Pushdown", "Row"]
              && mt.routine.exercises[1].isSupersetWithNext && !mt.routine.exercises[2].isSupersetWithNext,
              "a superset moves as a pair and stays linked")
        var last = ActiveWorkoutState(routine: WorkoutRoutine(name: "One", exercises: [RoutineExercise(exercise: fly, order: 0)]))
        check(!last.machineTaken(), "machine taken with nothing else left does nothing")
        var ro = ActiveWorkoutState(routine: four)
        _ = ro.completeSet(weightKg: 80, reps: 10, targetWeightKg: nil, targetReps: nil)
        _ = ro.completeSet(weightKg: 80, reps: 10, targetWeightKg: nil, targetReps: nil)
        _ = ro.completeSet(weightKg: 80, reps: 10, targetWeightKg: nil, targetReps: nil)
        let rowID = ro.routine.exercises[3].id, curlID = ro.routine.exercises[1].id
        ro.reorderRemaining([rowID, curlID])
        check(ro.routine.exercises.map(\.exercise.name) == ["Incline Press", "Row", "Curl", "Pushdown"] && ro.currentItem?.exercise.name == "Row",
              "reorder: done stays first, the new first comes up")
        check(ro.setsLeft == 6 && ro.routine.exercises.map(\.order) == [0, 1, 2, 3], "sets left after reordering; order renumbered")
        check(FinishEstimate.secondsPerSet(elapsed: 900, setsDone: 6, previous: nil) == 150, "pace from this session")
        check(FinishEstimate.secondsPerSet(elapsed: 60, setsDone: 1, previous: (3600, 20)) == 180, "pace from last time early on")
        check(FinishEstimate.secondsPerSet(elapsed: 10, setsDone: 5, previous: nil) == 60, "pace never under a minute")
        check(SpokenSet.parse("80 for 10") == .init(weightKg: 80, reps: 10), "80 for 10")
        check(SpokenSet.parse("eighty kilos ten reps") == .init(weightKg: 80, reps: 10), "eighty kilos ten reps")
        check(SpokenSet.parse("22.5kg x 12") == .init(weightKg: 22.5, reps: 12), "22.5kg x 12")
        check(SpokenSet.parse("one hundred and two point five for eight") == .init(weightKg: 102.5, reps: 8), "102.5 in words")
        check(SpokenSet.parse("10 reps at 60") == .init(weightKg: 60, reps: 10), "reps first")
        check(SpokenSet.parse("8 at 100 kg") == .init(weightKg: 100, reps: 8), "kg after the second number")
        check(SpokenSet.parse("twelve") == .init(weightKg: nil, reps: 12), "a lone number is reps")
        check(SpokenSet.parse("bodyweight 15") == .init(weightKg: 0, reps: 15, bodyweight: true), "bodyweight")
        check(SpokenSet.parse("twenty five for twelve") == .init(weightKg: 25, reps: 12), "twenty five")
        check(SpokenSet.parse("hello") == nil, "no numbers → nothing")
        check(SpokenSet.parse("80 4 10") == .init(weightKg: 80, reps: 10), "\"for\" heard as 4")
        check(SpokenSet.parse("62.5 kg 4 8") == .init(weightKg: 62.5, reps: 8), "\"for\" heard as 4, after kg")
        check(SpokenSet.parse("100 4") == .init(weightKg: 100, reps: 4), "two numbers: 4 is still 4 reps")

        // MK24 E: goal dates and accessory rotation.
        let day0 = Date(timeIntervalSince1970: 1_790_000_000)
        let climbing = (0..<6).map { (date: day0.addingTimeInterval(Double($0) * 7 * 86_400), value: 80 + Double($0) * 2.5) }
        let nowE = day0.addingTimeInterval(5 * 7 * 86_400)
        if case .onTrack(let when, let rate) = GoalProjection.project(climbing, target: 100, now: nowE) {
            let weeks = when.timeIntervalSince(nowE) / (7 * 86_400)
            check(abs(rate - 2.5) < 0.01 && abs(weeks - 3) < 0.05, "2.5 kg a week from 92.5 → 100 kg in 3 weeks")
        } else { check(false, "climbing lift should be on track") }
        check(GoalProjection.project(climbing, target: 85, now: nowE) == .reached(climbing[2].date), "already lifted it")
        let stuck = (0..<6).map { (date: day0.addingTimeInterval(Double($0) * 7 * 86_400), value: 80.0) }
        check(GoalProjection.project(stuck, target: 100, now: nowE) == .flat(perWeek: 0), "flat lift has no date")
        check(GoalProjection.project(Array(climbing.prefix(2)), target: 100, now: nowE) == .tooFew, "two sessions is too few")
        let lateral = ExerciseDefinition(name: "Lateral Raise", category: .shoulders, repMin: 12, repMax: 20, defaultSets: 3, restSeconds: 60,
                                         weightIncrementKg: 1, alternatives: [
            ExerciseDefinition(name: "Cable Lateral", category: .shoulders, repMin: 12, repMax: 20, defaultSets: 3, restSeconds: 60, weightIncrementKg: 1),
            ExerciseDefinition(name: "Machine Lateral", category: .shoulders, repMin: 12, repMax: 20, defaultSets: 3, restSeconds: 60, weightIncrementKg: 1)])
        let benchWithSwap = ExerciseDefinition(name: "Bench", category: .chest, repMin: 6, repMax: 10, defaultSets: 3, restSeconds: 120,
                                               weightIncrementKg: 2.5, alternatives: [chestPress])
        let pushDay = WorkoutRoutine(name: "Push", exercises: [RoutineExercise(exercise: benchWithSwap, order: 0), RoutineExercise(exercise: lateral, order: 1)])
        let rotation = AccessoryRotation.plan([pushDay])
        check(rotation.count == 1 && rotation[0].to.name == "Machine Lateral", "rotation moves the raise to its last option, not the bench")

        // MK24 F: compare periods, year in review, chart markers.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "Australia/Brisbane")!
        gregorian.firstWeekday = 2
        func yearSession(_ d: Date, _ w: Double) -> WorkoutLog {
            WorkoutLog(routineID: routine.id, routineName: "Test", startedAt: d, endedAt: d.addingTimeInterval(3600), exercises: [log(press, [(w, 10), (w, 9)])])
        }
        let jan5 = gregorian.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 17))!   // a Monday
        let yearLogs = (0..<10).map { yearSession(jan5.addingTimeInterval(Double($0) * 7 * 86_400), 80 + Double($0)) }
            + [yearSession(jan5.addingTimeInterval(2 * 86_400), 80)]   // two sessions in week 1
        let periodA = PeriodStats.make(yearLogs, from: jan5, to: jan5.addingTimeInterval(28 * 86_400))
        let periodB = PeriodStats.make(yearLogs, from: jan5.addingTimeInterval(28 * 86_400), to: jan5.addingTimeInterval(56 * 86_400))
        check(periodA.sessions == 5 && periodB.sessions == 4 && periodA.sets == 10, "period counts")
        let change = PeriodStats.liftChanges(periodA, periodB).first
        check(change?.from == 83 && change?.to == 87, "heaviest set 83 → 87 kg between periods")
        let yearReview = YearReview.make(yearLogs, year: 2026, calendar: gregorian)
        check(yearReview.sessions == 11 && yearReview.bestWeek == 2 && yearReview.longestStreakWeeks == 10, "year: sessions, best week, 10-week streak")
        check(yearReview.mostImproved.first?.to == 89 && yearReview.busiestMonth == 1, "year: most improved lift and busiest month")
        check(YearReview.make(yearLogs, year: 2026, weekGoal: 2, calendar: gregorian).longestStreakWeeks == 1, "streak with a 2-a-week bar")
        let pts = [(date: jan5, value: 80.0), (date: jan5.addingTimeInterval(86_400), value: 82.5), (date: jan5.addingTimeInterval(2 * 86_400), value: 82.5)]
        check(LiftMarkers.weightIncreases(pts) == [jan5.addingTimeInterval(86_400)], "marker where the weight went up")
        let ranges = [(date: jan5, low: 8, high: 12), (date: jan5.addingTimeInterval(86_400), low: 6, high: 10)]
        check(LiftMarkers.repRangeChanges(ranges).map(\.text) == ["6–10"], "marker where the rep range changed")

        // MK24 G1: meals, recipes, shopping list, labels, food guesses.
        check(Meal.at(gregorian.date(bySettingHour: 7, minute: 30, second: 0, of: jan5)!, calendar: gregorian) == .breakfast
              && Meal.at(gregorian.date(bySettingHour: 18, minute: 0, second: 0, of: jan5)!, calendar: gregorian) == .dinner, "meal from the time")
        let chilli = Recipe(name: "Chilli", servings: 4, ingredients: [
            Ingredient(name: "Beef mince", amount: "500 g", proteinG: 100, calories: 1250, cost: 9),
            Ingredient(name: "Beans", amount: "1 tin", proteinG: 20, calories: 350, cost: 1)])
        check(chilli.proteinPerServe == 30 && chilli.costPerServe == 2.5, "per serve: 30 g protein, $2.50")
        let bowl = Recipe(name: "Bowl", servings: 2, ingredients: [Ingredient(name: "beef mince", amount: "250 g")])
        let shop = ShoppingList.make([PrepItem(recipeID: chilli.id, batches: 2), PrepItem(recipeID: bowl.id)], recipes: [chilli, bowl])
        check(shop.count == 2 && ShoppingList.total(shop.first { $0.id == "beef mince" }?.amounts ?? []) == "1250 g",
              "shopping list merges the same ingredient across recipes and batches")
        let label = LabelParser.parse(["Servings per package: 8", "Serving size: 30g", "Energy 485kJ 1620kJ", "Protein 4.2g 14.0g", "Fat, total 2.1g 7.0g"])
        check(label.proteinPerServe == 4.2 && label.proteinPer100 == 14 && label.kcalPerServe == 116 && label.servingGrams == 30, "nutrition panel")
        check(LabelParser.parse(["Energy 1,250kJ (299 Cal) 1,560kJ (373 Cal)"]).kcalPerServe == 299, "kJ with Cal in brackets")
        check(FoodEstimate.parse("Chicken breast | 31 g | 165 kcal\nnonsense\n- Rice | 4 | 205").map(\.name) == ["Chicken breast", "Rice"], "model answer lines")
        let guessed = FoodEstimate.guess("200g chicken and rice, 3 eggs")
        check(guessed.count == 3 && guessed[0].proteinG == 62 && guessed[2].proteinG == 19, "table guess with grams and counts")
        let worded = FoodEstimate.guess("200 grams of chicken and 2 cups of rice")
        check(worded.count == 2 && worded[0].proteinG == 62 && worded[1].proteinG == 9, "\"grams of\" and \"cups of\"")

        // MK24 G2: water, caffeine, weekly averages, goal weight.
        check(WaterMath.target(weightKg: 80, training: true) == 3250 && WaterMath.target(weightKg: nil, training: false) == 3000, "water target")
        let coffee = CaffeineEntry(date: jan5, mg: 200)
        check(abs(CaffeineMath.remaining([coffee], at: jan5.addingTimeInterval(5 * 3600)) - 100) < 0.01, "half the caffeine left after 5 hours")
        check(CaffeineMath.cutoff(bedtime: jan5.addingTimeInterval(22 * 3600)) == jan5.addingTimeInterval(14 * 3600), "cut-off 8 h before bed")
        let jan4 = jan5   // MK26: weeks start on Monday (jan5 is one)
        let nutritionDays = (0..<14).map { NutritionDay(day: jan4.addingTimeInterval(Double($0) * 86_400), proteinG: 150, calories: 2500) }
        let weighs = (0..<14).map { (date: jan4.addingTimeInterval(Double($0) * 86_400 + 3600), kg: 80 - Double($0) * 0.1) }
        let averages = WeeklyAverages.make(nutrition: nutritionDays, weights: weighs, weeks: 2,
                                           now: jan4.addingTimeInterval(13 * 86_400), calendar: gregorian)
        check(averages.count == 2 && averages[0].calories == 2500 && abs((averages[0].weightChange ?? 0) + 0.7) < 0.001,
              "weekly averages: 2500 kcal, 0.7 kg down week on week")
        let falling = (0..<8).map { (date: jan5.addingTimeInterval(Double($0) * 3 * 86_400), kg: 85 - Double($0) * 0.15) }
        let trendNow = jan5.addingTimeInterval(21 * 86_400)
        check(abs((WeightGoalMath.trend(falling, now: trendNow) ?? 0) + 0.35) < 0.01, "weight trend −0.35 kg a week")
        if case .needs(let perWeek, _) = WeightGoalMath.status(goal: GoalWeight(kg: 80, by: trendNow.addingTimeInterval(10 * 7 * 86_400)),
                                                             current: 84, weights: falling, now: trendNow) {
            check(abs(perWeek + 0.4) < 0.001, "4 kg in 10 weeks needs −0.4 kg a week")
        } else { check(false, "goal weight should need a rate") }
        check(WeightGoalMath.status(goal: GoalWeight(kg: 80, by: nil, startKg: 76), current: 80.6, weights: [], now: trendNow) == .reached,
              "a bulk that goes past its goal has reached it")
        check(WeightGoalMath.status(goal: GoalWeight(kg: 80, by: nil, startKg: 84), current: 79.2, weights: [], now: trendNow) == .reached,
              "a cut that goes past its goal has reached it")

        // MK24 I: court zones, game averages, intervals, sleep debt.
        check(CourtZone.of(x: 0, y: 2) == .paint && CourtZone.of(x: 7, y: 1) == .corner3
              && CourtZone.of(x: 0, y: 9) == .aboveBreak3 && CourtZone.of(x: 4, y: 4) == .midRange, "court zones")
        let zoneStats = ShotStats.byZone([Shot(x: 0, y: 2, made: true), Shot(x: 0, y: 2.5, made: false), Shot(x: 0, y: 9, made: true)])
        check(zoneStats.first { $0.zone == .paint }.map { $0.made == 1 && $0.attempts == 2 } == true, "paint 1 of 2")
        var g1 = GameStats(), g2 = GameStats()
        g1.points = 10; g1.fgMade = 4; g1.fgAttempts = 10; g2.points = 20; g2.fgMade = 8; g2.fgAttempts = 10
        let avg = GameAverages.make([g1, g2])
        check(avg?.points == 15 && avg?.fgPercent == 60 && avg?.ftPercent == nil, "game averages")
        let intervals = IntervalPlan(workSeconds: 30, restSeconds: 15, rounds: 3)
        check(intervals.totalSeconds == 120, "3 × 30 s with 15 s between = 2 min")
        let rest40 = intervals.phase(at: 40)
        check(rest40?.round == 1 && rest40?.working == false && rest40?.left == 5, "40 s in: resting before round 2")
        let work50 = intervals.phase(at: 50)
        check(work50?.round == 2 && work50?.working == true, "50 s in: round 2")
        check(intervals.phase(at: 120) == nil, "finished at 2 min")
        let sched = SleepSchedule(bedtime: Dictionary(uniqueKeysWithValues: (1...7).map { ($0, 23 * 60) }),
                                  wake: Dictionary(uniqueKeysWithValues: (1...7).map { ($0, 7 * 60) }))
        check(SleepMath.need(sched) == 8 && SleepMath.need(nil) == 8, "sleep need from the schedule")
        let nightsNow = jan5.addingTimeInterval(10 * 86_400)
        let nights: [SleepNight] = (0..<7).map { (i: Int) -> SleepNight in
            let day: Date = nightsNow.addingTimeInterval(-Double(i) * 86_400)
            let late: TimeInterval = Double(i % 2) * 3600
            return SleepNight(date: day, hoursAsleep: 7, start: day.addingTimeInterval(late - 8 * 3600))
        }
        check(SleepMath.debt(nights, need: 8, now: nightsNow).hours == 7, "an hour short for 7 nights = 7 h debt")
        check(abs((SleepMath.bedtimeSpread(nights, now: nightsNow) ?? 0) - 29.69) < 0.5, "bedtime spread about half an hour")

        // MK24.2: last night from Health's sleep samples (Shortcuts sends start and end times).
        let wake = jan5.addingTimeInterval(30 * 86_400 + 6.5 * 3600)   // 6:30 am
        func beforeWake(_ hours: Double) -> Date { wake.addingTimeInterval(-hours * 3600) }
        // Watch stages 11:00 pm – 6:30 am with a 20-minute awake gap, plus the iPhone's overlapping copy of one stage.
        let stageStarts = [beforeWake(7.5), beforeWake(4.0), beforeWake(2.0), beforeWake(3.5)]
        let stageEnds = [beforeWake(4.33), beforeWake(2.0), beforeWake(0), beforeWake(2.5)]
        let lastNight = SleepMath.night(starts: stageStarts, ends: stageEnds, now: wake.addingTimeInterval(120), calendar: gregorian)
        check(lastNight.map { abs($0.hoursAsleep - 7.17) < 0.02 } == true, "overlapping samples count once, the awake gap doesn't count")
        check(lastNight?.start == beforeWake(7.5) && lastNight?.end == wake && lastNight?.date == gregorian.startOfDay(for: wake),
              "the night runs from the first sample to the last, dated the morning you woke")
        let napStarts = stageStarts + [wake.addingTimeInterval(7 * 3600)]
        let napEnds = stageEnds + [wake.addingTimeInterval(7.75 * 3600)]
        check(SleepMath.night(starts: napStarts, ends: napEnds, now: wake.addingTimeInterval(9 * 3600), calendar: gregorian)?.start == beforeWake(7.5),
              "an afternoon nap doesn't replace last night")
        check(SleepMath.night(starts: [beforeWake(1)], ends: [beforeWake(0)], now: wake, calendar: gregorian) == nil, "an hour isn't a night")
        check(SleepMath.night(starts: [beforeWake(2)], ends: [beforeWake(3)], now: wake, calendar: gregorian) == nil, "ends before it starts: ignored")

        // MK24 J: streak freezes, badges, quiet hours.
        let freeze = StreakFreeze.run([.hit, .hit, .hit, .hit, .miss, .hit, .pause, .hit])
        check(freeze.streak == 6 && freeze.banked == 0 && freeze.used == 1, "4 goal weeks earn a freeze that covers the next miss")
        check(StreakFreeze.run([.hit, .miss, .hit]).streak == 1, "no freeze yet: a miss resets")
        let badges = BadgeBook.badges(.init(sessions: 30, bestStreakWeeks: 4, prs: 0, volumeTonnes: 12, routineSteps: 0, proteinDaysInARow: 0))
        check(badges.filter(\.earned).map(\.id) == ["sessions.10", "sessions.25", "streak.4", "volume.10"], "badges earned")
        let proteinDays = (0..<5).map { NutritionDay(day: jan5.addingTimeInterval(-Double($0) * 86_400), proteinG: $0 == 0 ? 50 : 160) }
        check(BadgeBook.proteinRun(proteinDays, target: 150, now: jan5, calendar: gregorian) == 4, "protein run starts yesterday when today isn't hit yet")
        let night = QuietWindow(start: 22 * 60 + 30, end: 6 * 60 + 30)
        let work = QuietWindow(start: 9 * 60, end: 17 * 60, weekdays: [2, 3, 4, 5, 6])
        func at(_ h: Int, _ m: Int, dayOffset: Double = 0) -> Date {
            gregorian.date(bySettingHour: h, minute: m, second: 0, of: jan5.addingTimeInterval(dayOffset * 86_400))!
        }
        check(night.contains(at(23, 0), calendar: gregorian) && night.contains(at(5, 0), calendar: gregorian)
              && !night.contains(at(12, 0), calendar: gregorian), "overnight quiet hours")
        check(work.contains(at(10, 0), calendar: gregorian) && !work.contains(at(10, 0, dayOffset: 5), calendar: gregorian), "work hours on weekdays only")
        check(QuietWindow.firstFree(after: at(23, 0), windows: [night], calendar: gregorian) == at(6, 30, dayOffset: 1), "moved to the end of quiet hours")

        // MK26: skip reasons, judged at the end of the week.
        func skipped(_ offset: Double, _ reason: String?, out: Bool = false) -> SkipItem {
            SkipItem(day: jan5.addingTimeInterval(offset * 86_400), session: "Chest + side delts", reason: reason, nightOut: out)
        }
        let skips = [skipped(0, "Sick with the flu"), skipped(1, "couldn’t be bothered"), skipped(2, nil), skipped(3, nil, out: true),
                     skipped(4, nil, out: true), skipped(5, "Still at work, late shift"), skipped(6, "chill day")]
        let ruled = SkipJudge.judgeByRules(skips).map(\.fair)
        check(ruled == [true, false, false, true, false, true, true],
              "rules: sick fair, can't be bothered (curly ’) lacking, no reason lacking, 1st night out fair, 2nd lacking, work fair, 'chill' isn't 'ill' — got \(ruled)")
        let modelAnswer = """
        1 | fair | Flu is a real reason.
        **2 | lacking | Excuses.**
        3 | maybe | ?
        verdict | Two out of three ain't good enough.
        """
        if let read = SkipJudge.parse(modelAnswer, items: Array(skips.prefix(3))) {
            check(read.calls.map(\.fair) == [true, false, false] && read.calls[1].why == "Excuses" && read.summary.hasPrefix("Two out of three"),
                  "the model's lines are read (markdown stripped); an unreadable one falls back to the rules")
        } else { check(false, "the model's answer should be readable") }
        check(SkipJudge.parse("Sure! Here's my verdict.", items: skips).map { _ in true } == nil, "nothing readable → nil (the rules judge instead)")
        let verdictWeek = SkipVerdict(weekStart: jan5, calls: SkipJudge.judgeByRules(Array(skips.prefix(2))), summary: "", byAppleIntelligence: false, key: "")
        check(verdictWeek.headline == "Mixed: 1 of 2 fair" && SkipJudge.key(skips) != SkipJudge.key(Array(skips.prefix(6))),
              "headline, and a new skip changes the key")

        // MK26: Sergeant Cluck angry after two days without More training.
        func mtDay(_ offset: Double) -> Date { gregorian.startOfDay(for: jan5.addingTimeInterval(offset * 86_400)) }
        let mtNow = jan5.addingTimeInterval(10 * 86_400 + 3600)   // day 10, 6pm
        check(MoreTrainingWatch.daysMissed(days: [mtDay(7)], holds: [], at: mtNow, calendar: gregorian) == 2,
              "last session 3 days ago: 2 days missed → angry")
        check(MoreTrainingWatch.daysMissed(days: [mtDay(8)], holds: [], at: mtNow, calendar: gregorian) == nil,
              "last session the day before yesterday: not yet")
        check(MoreTrainingWatch.daysMissed(days: [mtDay(4), mtDay(10)], holds: [], at: mtNow, calendar: gregorian) == nil, "done today: calm")
        check(MoreTrainingWatch.daysMissed(days: [mtDay(4)], holds: [mtDay(9)], at: mtNow, calendar: gregorian) == nil,
              "a rest day (or the safety check saying rest) in the last two days: calm")
        check(MoreTrainingWatch.daysMissed(days: [mtDay(4)], holds: [], at: mtNow, calendar: gregorian) == 5, "5 days missed")
        check(MoreTrainingWatch.daysMissed(days: [], holds: [], at: mtNow, calendar: gregorian) == nil, "never used: nothing to say")

        // MK28.2: what "Export everything" takes from Settings.
        let kept = ["split.fixed", "brief.minutes", "weighin.weekday", "gymforge.sleep.bedLog", "streak.best", "time.cluck.1", "quotes.topics", "home.lat"]
        let left = ["autobackup.folderBookmark", "safetycopy.lastBuild", "mt.alarm.times", "dayfold.timers", "gymforge.lastBackup",
                    "gymforge.sleepStartedAt", "healthbridge.last", "whatsnew.seenBuild", "com.apple.keyboard", "AppleLanguages", "_private"]
        check(kept.allSatisfy(BackupSettings.keep) && !left.contains(where: BackupSettings.keep), "your settings go in the backup, this install's own don't")
        check(BackupSettings.isShared("time.cluck.1") && BackupSettings.isShared("quotes.topics") && !BackupSettings.isShared("split.fixed"),
              "the widgets' settings go back where the widgets read them")
        var whole = AppSnapshot(routines: [], workoutLogs: [], weeklyGoal: 5)
        let old = try? JSONEncoder.gymForge.encode(whole)
        whole.dailyRoutine = Data("steps".utf8)
        let whole2 = (try? JSONEncoder.gymForge.encode(whole)).flatMap { try? JSONDecoder.gymForge.decode(AppSnapshot.self, from: $0) }
        check(whole2?.dailyRoutine == whole.dailyRoutine, "a backup brings the daily routine back")
        check(old.flatMap { try? JSONDecoder.gymForge.decode(AppSnapshot.self, from: $0) }.map { $0.dailyRoutine == nil } == true, "older backups still open")

        // MK29: Apple Health is read directly, so a weigh-in saved from it is there twice.
        func weight(_ kg: Double, _ seconds: Double) -> BodyMetricPoint {
            BodyMetricPoint(metric: .bodyWeight, date: jan5.addingTimeInterval(seconds), value: kg)
        }
        let live = [weight(78.35, 0), weight(78.1, 7 * 86_400)]
        check([weight(78.35, 0)].without(live).isEmpty, "a weigh-in saved from a Health reading counts once")
        check([weight(78.9, 0), weight(78.35, 86_400)].without(live).count == 2, "another weight, or the same one another day, is its own reading")

        // MK29.3: the same exercise in two routines is one, however it's typed.
        let typed293 = ["Smith machine lat pulldown", "smith machine lat pull down ", "Smith Machine Lat Pull-Downs", "Smith Lat Pulldown",
                        "Lat Pulldown Smith Machine", "Lat Pulldown (Smith machine)", "Lat pulldown on smith machine", "Smith machine pulldown"]
        check(Set(typed293.map(ExerciseLog.key)).count == 1, "one pulldown, eight ways to type it — got \(Set(typed293.map(ExerciseLog.key)))")
        let apart293 = [typed293[0], "Lat Pulldown", "Machine Pulldown", "Wide Grip Lat Pulldown", "Straight-Arm Pulldown", "Assisted Pull-up", "Pull-up",
                        "Cable Fly (Low to High)", "Cable Fly (High to Low)", "Incline Smith Press", "Smith Press", "", "💪", "🏋️"]
        check(Set(apart293.map(ExerciseLog.key)).count == apart293.count, "other lifts stay their own")
        let all293 = ExerciseLibrary.all.map(\.name)
        check(Set(all293.map(ExerciseLog.key)).count == all293.count, "no two library exercises become one")
        check((typed293 + apart293 + all293 + ["Push-ups", "Up-right row", "Down dog"]).map(ExerciseLog.key).allSatisfy { ExerciseLog.key(for: $0) == $0 },
              "a saved name key reads back as itself")
        check(ExerciseLog.variationKey(for: " Wide grip") == "wide grip" && ExerciseLog.variationKey(for: "3-1-1") != ExerciseLog.variationKey(for: "1-1-3")
              && ExerciseLog.variationKey(for: nil).isEmpty, "grips and tempos still count as typed")

        // Last time in one is last time in the other.
        func pulldown293(_ name: String, sets: Int = 3) -> ExerciseDefinition {
            ExerciseDefinition(name: name, category: .back, repMin: 8, repMax: 12, defaultSets: sets, restSeconds: 120, weightIncrementKg: 2.5)
        }
        func routine293(_ name: String, _ exercise: ExerciseDefinition) -> WorkoutRoutine {
            WorkoutRoutine(name: name, exercises: [RoutineExercise(exercise: exercise, order: 0)])
        }
        func session293(_ exercise: ExerciseDefinition, as name: String? = nil, _ kg: Double, daysAgo: Double) -> WorkoutLog {
            var done = log(exercise, [(kg, 10), (kg, 10), (kg, 9)])
            done.exerciseName = name ?? exercise.name
            let date = now.addingTimeInterval(-daysAgo * 86_400)
            return WorkoutLog(routineID: UUID(), routineName: "Back", startedAt: date, endedAt: date.addingTimeInterval(3600), exercises: [done])
        }
        let day293 = pulldown293("Smith machine lat pulldown"), back1 = pulldown293("Smith Machine Lat Pull Down", sets: 4)
        let done293 = [session293(day293, 45, daysAgo: 2)]
        let next293 = ActiveWorkoutState(routine: routine293("Back 1", back1))
        check(next293.setPlan(for: next293.routine.exercises[0], logs: done293).targets.map(\.weightKg) == [45, 45, 45, 45],
              "45 kg on Back Day is Back 1's last time, on its own 4 sets")
        check(done293.personalBests(for: back1).heaviestWeightKg == 45, "…and its record to beat")

        // 3 sets there and 4 here (or the other way round): never "beat 42 reps" on three sets.
        func coach293(_ reps: [Int], on sets: Int, light: Bool = false) -> ExercisePreview? {
            let here = pulldown293("Smith Lat Pulldown", sets: sets)
            var done = session293(day293, 45, daysAgo: 2)
            done.exercises[0].sets = reps.enumerated().map { WorkoutSetLog(setNumber: $0.offset + 1, weightKg: 45, reps: $0.element) }
            var profile = UserProfile()
            profile.coachStyle = .motivating
            return SessionCoach.plan(for: routine293("Back 1", here), logs: [done], profile: profile, readiness: nil, light: light, now: now).exercises.first
        }
        check(coach293([12, 11, 10, 9], on: 3)?.coaching.first == "Same 45 kg as last time, on 3 sets instead of 4."
              && coach293([12, 11, 10, 9], on: 3)?.targetDetail == nil, "fewer sets than last time: no total to beat")
        check(coach293([12, 11, 10], on: 3)?.coaching.first == "Stay at 45 kg and beat 33 total reps — one extra rep is progress.", "same sets: the total to beat")
        check(coach293([12, 10, 7], on: 4)?.setPlanText?.contains("12 · 10 · 8 · 8") == true,
              "a 4th set never aims above the 3rd — got \(coach293([12, 10, 7], on: 4)?.setPlanText ?? "nil")")
        check(coach293([12, 12, 12], on: 3, light: true)?.coaching.isEmpty == true, "a light session isn't \"time to move up\"")
        let four293 = log(day293, [(45, 12), (45, 11), (45, 10), (45, 9)])
        check(ProgressionEngine.recommendation(for: day293, previous: four293).action == .keepWeight(targetTotalReps: 34), "3 sets after 4: beat the first 3")

        // Both renamed from "Lat Pulldown", nothing logged under the new name yet: the one with history shares it.
        var renamed293 = [routine293("Back Day", day293), routine293("Back 1", back1)]
        let old293 = [session293(day293, as: "Lat Pulldown", 45, daysAgo: 2)]
        check(old293.previousLog(for: back1) == nil, "(before: one goes on from 45 kg, the other is new)")
        renamed293.joinHistory(logs: old293)
        check(old293.previousLog(for: renamed293[1].exercises[0].exercise)?.bestWeightKg == 45
              && old293.previousLog(for: renamed293[0].exercises[0].exercise)?.bestWeightKg == 45, "renamed in both: both go on from 45 kg")
        renamed293.joinHistory(logs: old293 + [session293(back1, 50, daysAgo: 1)])
        check(renamed293[1].exercises[0].exercise.sameAs == [day293.id], "…and still do after the first session under the new name")
        renamed293[0].exercises[0].exercise.name = "Seated Cable Row"
        renamed293.joinHistory(logs: old293 + [session293(back1, 50, daysAgo: 1)])
        check(renamed293[1].exercises[0].exercise.sameAs == nil, "renamed to another exercise: no longer shared")
        // An exercise with sessions under its name doesn't take in what the other was before.
        var clean293 = [routine293("Chest 1", day293), routine293("Chest 2", back1)]
        clean293.joinHistory(logs: old293 + [session293(back1, 30, daysAgo: 5)])
        check(clean293[1].exercises[0].exercise.sameAs == nil, "a lift with its own sessions stays clean")

        // Settings: a change goes to the others, and only what changed.
        var shared293 = [routine293("Back Day", day293), routine293("Back 1", back1)]
        shared293[1].exercises[0].exercise.notes = "Elbows down."
        let before293 = shared293
        shared293[0].exercises[0].exercise.weightIncrementKg = 5
        shared293[0].exercises[0].exercise.restSeconds = 150
        shared293[0].exercises[0].exercise.defaultSets = 2
        shared293[0].exercises[0].exercise.repMax = 10
        shared293.shareSettings(since: before293)
        let other293 = shared293[1].exercises[0].exercise
        check(other293.weightIncrementKg == 5 && other293.restSeconds == 150, "a new weight step and rest go to the other routine")
        check(other293.defaultSets == 4 && other293.repMax == 12 && other293.notes == "Elbows down." && other293.id == back1.id && other293.name == back1.name,
              "its sets, reps, name and note stay")
        let noted293 = shared293
        shared293[0].exercises[0].exercise.notes = "Pin 7"
        shared293.shareSettings(since: noted293)
        check(shared293[1].exercises[0].exercise.notes == "Pin 7", "a new note too")
        let without293 = shared293
        shared293.append(routine293("Back 2", pulldown293("Smith Lat Pulldown")))
        shared293.shareSettings(since: without293)
        check(shared293[2].exercises[0].exercise.weightIncrementKg == 5 && shared293[2].exercises[0].exercise.notes == "Pin 7", "added to a third: set up as you have it")
        let settled293 = shared293
        shared293.shareSettings(since: settled293)
        check(shared293 == settled293, "nothing changed: nothing to share")
        // The first time: from the one done last; a note is filled in, never replaced.
        var first293 = [routine293("Back Day", day293), routine293("Back 1", back1), routine293("Back 2", pulldown293("Smith Lat Pulldown"))]
        first293[0].exercises[0].exercise.notes = "Pin 7"
        first293[1].exercises[0].exercise.restSeconds = 90
        first293[2].exercises[0].exercise.notes = "Slow"
        first293.joinSettings(logs: [session293(day293, 45, daysAgo: 4), session293(back1, 45, daysAgo: 1)])
        check(first293.map { $0.exercises[0].exercise.restSeconds } == [90, 90, 90], "the rest from the routine done last")
        check(first293.map { $0.exercises[0].exercise.notes } == ["Pin 7", "Pin 7", "Slow"], "notes: filled in where there's none, never replaced")

        // What was saved under the old spelling moves along.
        var extras293 = GymExtras()
        extras293.liftGoals = ["smith machine lat pulldown": 60]
        extras293.equivalents = ["bench press": WeightEquivalent(usualKg: 39, hereKg: 32)]
        extras293.liftLinks = ["smith machine lat pull down": LiftLinkChoice(link: LiftLink(usualName: "Smith Lat Pulldown", hereKg: 50, usualKg: 45)),
                               "smith machine bench press": LiftLinkChoice(link: LiftLink(usualName: "Bench Press", hereKg: 60, usualKg: 50))]
        extras293.suggestions = [CoachSuggestion(exerciseKey: "muscle:chest", text: "", kind: .addSet), CoachSuggestion(exerciseKey: "seated cable row", text: "", kind: .other)]
        let moved293 = (try? JSONEncoder.gymForge.encode(extras293)).flatMap { try? JSONDecoder.gymForge.decode(GymExtras.self, from: $0) }
        check(moved293?.liftGoals[day293.historyKey] == 60 && moved293?.equivalents[ExerciseLog.key(for: "Bench Press")] != nil, "goals and equivalent weights are found again")
        check(moved293.map { Array($0.liftLinks.keys) } == [ExerciseLog.key(for: "Smith Bench Press")], "links too; two spellings linked to each other are simply one lift")
        check(moved293?.suggestions.map(\.exerciseKey) == ["muscle:chest", ExerciseLog.key(for: "Seated Cable Row")], "and the coach's suggestions")

        print("PASS: all GymForge checks")
    }
}
