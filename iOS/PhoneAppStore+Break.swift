import Foundation

/// MK11.3: "Give me a break" and per-session exercise variations.
extension PhoneAppStore {
    var activeBreak: GymBreak? { extras.breaks.last { $0.isActive() } }

    /// First week back after a break: offer a light comeback session.
    var comebackSuggested: Bool { GymBreakRules.comeback(breaks: extras.breaks, logs: workoutLogs) }

    func breakRefusal(reason: GymBreak.Reason, count: Int, detail: String, lastDue: Date) -> String? {
        GymBreakRules.refusal(reason: reason, count: count, detail: detail, lastDue: lastDue, history: extras.breaks)
    }

    func startBreak(reason: GymBreak.Reason, count: Int, detail: String, mode: GymBreak.Mode, lastDue: Date) {
        guard breakRefusal(reason: reason, count: count, detail: detail, lastDue: lastDue) == nil else { return }
        extras.breaks.append(GymBreakRules.make(reason: reason, count: count, detail: detail, mode: mode, lastDue: lastDue))
        saveExtras()
        rescheduleReminders()
    }

    func endBreakEarly() {
        guard let index = extras.breaks.lastIndex(where: { $0.isActive() }) else { return }
        extras.breaks[index].endedEarly = .now
        saveExtras()
        rescheduleReminders()
    }

    /// Today's variation for an exercise in the workout in progress.
    func setVariation(_ text: String?, for item: RoutineExercise) {
        guard var state = activeWorkout else { return }
        state.setVariation(text, for: item.exercise.id)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
    }

    /// MK24.6: "Same weight": today's different grip aims at the usual way's weight (off: its own weight).
    func setSameWeight(_ on: Bool, for item: RoutineExercise) {
        guard var state = activeWorkout else { return }
        state.setSameWeight(on, for: item.exercise.id)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
    }

    /// MK24.6: the last session done the way today's plan aims from (today's grip, or the usual way).
    func previousLogToday(for exercise: ExerciseDefinition) -> ExerciseLog? {
        guard let state = activeWorkout else { return previousLog(for: exercise) }
        return state.previousLog(for: exercise, logs: workoutLogs)
    }

    /// MK24.6: what "Same weight" would aim at: today's first-set weight the usual way (0 with no history).
    func usualWeightKg(for item: RoutineExercise) -> Double {
        activeWorkout?.usualWeightKg(for: item, logs: workoutLogs) ?? 0
    }

    /// The variation noted the last time you did this exercise (any variation).
    func lastVariation(for exercise: ExerciseDefinition, before date: Date) -> String? {
        workoutLogs.filter { $0.startedAt < date }.sorted { $0.startedAt > $1.startedAt }
            .lazy.compactMap { $0.exercises.first { $0.matches(exercise) } }.first?.variation
    }
}

// MARK: - MK25.3 equivalent weights (home gym)

extension PhoneAppStore {
    /// The saved home-machine equivalent for an exercise.
    func equivalent(for exercise: ExerciseDefinition) -> WeightEquivalent? {
        extras.equivalents[exercise.historyKey]
    }

    /// Today's ratios: every saved equivalent while training at home, none at the gym.
    var homeRatios: [String: Double] {
        guard extras.trainingAtHome else { return [:] }
        return extras.equivalents.compactMapValues { $0.ratio > 0 ? $0.ratio : nil }
    }

    /// MK28: also decides whether there's a bag to pack and a gym to leave for.
    func setTrainingAtHome(_ on: Bool) {
        extras.trainingAtHome = on
        saveExtras()
        applyHomeRatios()
        DailyNudges.reschedule(store: self)
        dayfoldChanged()
    }

    /// Saving one means you're on that machine now, so training at home turns on.
    func saveEquivalent(usualKg: Double, hereKg: Double, for exercise: ExerciseDefinition) {
        guard usualKg > 0, hereKg > 0 else { return }
        extras.equivalents[exercise.historyKey] = WeightEquivalent(usualKg: usualKg, hereKg: hereKg)
        extras.trainingAtHome = true
        saveExtras()
        applyHomeRatios()
    }

    func removeEquivalent(for exercise: ExerciseDefinition) {
        extras.equivalents[exercise.historyKey] = nil
        saveExtras()
        applyHomeRatios()
    }

    /// Pushes the ratios into the running workout (and the watch).
    func applyHomeRatios() {
        guard var state = activeWorkout else { return }
        setKit(&state)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
    }

    /// What a workout needs to know about today's kit: home machines' equivalent weights, at home or not, linked lifts.
    func setKit(_ state: inout ActiveWorkoutState) {
        state.atHome = extras.trainingAtHome ? true : nil
        state.links = liftLinks.isEmpty ? nil : liftLinks
        state.setEquivalents(homeRatios)
    }
}
