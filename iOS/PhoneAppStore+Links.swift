import Foundation

/// MK29: one lift on different kit (60 kg on the Smith machine = your usual 50 kg bench), and the question about a
/// weight that looks wrong.
extension PhoneAppStore {
    /// Worked out once per change to the log or the links.
    struct ProgressData {
        var links: [String: LiftLink]
        var logs: [WorkoutLog]
        /// Exercises you haven't done yet → the usual lift they'd count toward.
        var newKit: [String: String?] = [:]
    }

    var progressData: ProgressData {
        if let progressCache { return progressCache }
        let links = LiftLinks.find(logs: workoutLogs, choices: extras.liftLinks)
        let data = ProgressData(links: links, logs: workoutLogs.onUsualScale(links))
        progressCache = data
        return data
    }

    /// Which lifts carry on another one, by history key.
    var liftLinks: [String: LiftLink] { progressData.links }

    /// The log for charts and reports: every linked lift as its usual one, on its scale.
    var progressLogs: [WorkoutLog] { progressData.logs }

    /// The lift an exercise's progress is shown under (Smith bench → bench).
    func usualLift(_ exercise: ExerciseDefinition) -> ExerciseDefinition {
        guard let link = liftLinks[exercise.historyKey] else { return exercise }
        if let own = progressExercises.first(where: { $0.historyKey == link.usualKey }) { return own }
        return ExerciseDefinition(name: link.usualName, category: exercise.category, repMin: exercise.repMin, repMax: exercise.repMax,
                                  weightIncrementKg: exercise.weightIncrementKg)
    }

    /// The other kit that counts toward a lift, most recent first.
    func otherKit(for exercise: ExerciseDefinition) -> [(exercise: ExerciseDefinition, link: LiftLink)] {
        let links = liftLinks.filter { $0.value.usualKey == exercise.historyKey }
        guard !links.isEmpty else { return [] }
        return progressExercises.compactMap { other in links[other.historyKey].map { (other, $0) } }
            .sorted { lastDone($0.exercise) > lastDone($1.exercise) }
    }

    /// The kit you're on now for a lift: whichever you did last.
    func currentKit(for exercise: ExerciseDefinition) -> ExerciseDefinition {
        guard let other = otherKit(for: exercise).first?.exercise, lastDone(other) > lastDone(exercise) else { return exercise }
        return other
    }

    /// By name: an exercise you renamed for the new kit has the same ID as before.
    private func lastDone(_ exercise: ExerciseDefinition) -> Date {
        workoutLogs.filter { $0.exercises.contains { ExerciseLog.key(for: $0.exerciseName) == exercise.historyKey } }.map(\.startedAt).max() ?? .distantPast
    }

    /// The usual lift an exercise you've never done would count toward.
    func newKitFor(_ exercise: ExerciseDefinition) -> String? {
        if let known = progressData.newKit[exercise.historyKey] { return known }
        let usual = LiftLinks.usualName(forNew: exercise, logs: workoutLogs)
        progressCache?.newKit[exercise.historyKey] = .some(usual)
        return usual
    }

    /// Your own say over a link (nil: back to working it out). Records are checked again.
    func setLiftLink(_ choice: LiftLinkChoice?, for exercise: ExerciseDefinition) {
        extras.liftLinks[exercise.historyKey] = choice
        workoutLogs = withRecords(workoutLogs)
        saveExtras()
        applyHomeRatios()
    }

    /// Every set's record flag worked out again, across linked lifts.
    func withRecords(_ logs: [WorkoutLog]) -> [WorkoutLog] {
        logs.recomputingPRs(links: LiftLinks.find(logs: logs, choices: extras.liftLinks))
    }

    /// A finished workout done at home: a lift you know from the gym under the same name has its weights saved on your
    /// usual scale. The first time, the session itself says what this machine's kg are worth.
    func withHomeWeights(_ log: WorkoutLog) -> WorkoutLog {
        guard log.atHome == true else { return log }
        var log = log
        let earlier = workoutLogs.filter { $0.id != log.id && $0.startedAt < log.startedAt }
        for index in log.exercises.indices where !log.exercises[index].isCardio && !log.exercises[index].isAssisted {
            let key = ExerciseLog.key(for: log.exercises[index].exerciseName)
            if extras.equivalents[key] == nil { extras.equivalents[key] = LiftLinks.homeEquivalent(for: log.exercises[index], earlier: earlier) }
            if let saved = extras.equivalents[key], saved.ratio > 0 { log.exercises[index] = log.exercises[index].onScale(saved.ratio) }
        }
        return log
    }

    /// "60 kg here counts as your usual 50 kg", for the lifts whose first session on other kit this was.
    func newConversions(in log: WorkoutLog) -> [(exercise: ExerciseDefinition, text: String)] {
        log.exercises.compactMap { done in
            let key = ExerciseLog.key(for: done.exerciseName)
            guard let exercise = progressExercises.first(where: { $0.historyKey == key }) else { return nil }
            let before = workoutLogs.filter { $0.startedAt < log.startedAt && $0.id != log.id }
            if let link = liftLinks[key], before.history(for: exercise).isEmpty {
                return (exercise, "\(GFFormat.kg(link.hereKg)) kg here counts as your usual \(shown(link.usualKg)) kg \(link.usualName).")
            }
            if let saved = extras.equivalents[key], log.atHome == true, done.sets.contains(where: { $0.actualWeightKg != nil }),
               !before.contains(where: { $0.atHome == true && $0.exercises.contains { $0.matches(exercise) } }) {
                return (exercise, "\(GFFormat.kg(saved.hereKg)) kg on this machine counts as your usual \(shown(saved.usualKg)) kg.")
            }
            return nil
        }
    }

    private func shown(_ kg: Double) -> String { GFFormat.kg((kg * 10).rounded() / 10) }

    // MARK: "100 kg? You usually do 50"

    /// The question to ask before logging a set far above what you usually do (nil: it's believable).
    func outlierQuestion(weightKg: Double, reps: Int, rir: Int?, item: RoutineExercise, in state: ActiveWorkoutState) -> OutlierQuestion? {
        var exercise = item.exercise
        guard !exercise.isCardio, weightKg > 0 else { return nil }
        var name = exercise.name
        // A machine with a saved equivalent: compared on the usual scale, asked about in its own kg.
        let ratio = state.equivalentRatio(for: exercise) ?? 1
        exercise.weightIncrementKg /= ratio
        var recent = workoutLogs.history(for: exercise).suffix(5).map(\.log)
        var newKit = state.atHome == true && ratio == 1
            && !workoutLogs.contains { $0.atHome == true && $0.exercises.contains { $0.matches(exercise) } }
        if recent.isEmpty, let usual = newKitFor(exercise) {
            recent = workoutLogs.history(for: ExerciseDefinition(name: usual, category: exercise.category)).suffix(5).map(\.log)
            name = usual
            newKit = true
        }
        // Said yes to a weight earlier today: the next set at it isn't news.
        let today = state.sets(for: item).filter { $0.outlier != true }
        if !today.isEmpty {
            recent.append(ExerciseLog(exerciseID: exercise.id, exerciseName: exercise.loggedName, repMinAtTime: exercise.repMin,
                                      repMaxAtTime: exercise.repMax, weightIncrementKgAtTime: exercise.weightIncrementKg, sets: today,
                                      category: exercise.category))
        }
        guard let usual = Outliers.usual(weightKg: weightKg / ratio, reps: reps, exercise: exercise, recent: recent, newKit: newKit) else { return nil }
        return OutlierQuestion(exercise: name, weightKg: weightKg, reps: reps,
                               usualKg: ratio == 1 ? usual.weightKg
                                   : ActiveWorkoutState.hereKg(usual.weightKg, ratio: ratio, step: item.exercise.weightIncrementKg),
                               usualReps: usual.reps, rir: rir)
    }

    /// For the pictures of demo mode: the last two weeks' chest presses done on a Smith machine.
    func demoOtherKit() {
        let since = Date.now.addingTimeInterval(-14 * 86_400)
        guard Demo.isOn, let smith = SeedData.homeChest1.exercises.first?.exercise else { return }
        workoutLogs = withRecords(workoutLogs.map { workout in
            var workout = workout
            for index in workout.exercises.indices where workout.startedAt > since && workout.exercises[index].exerciseName == "Chest Press" {
                workout.exercises[index].exerciseName = smith.name
                workout.exercises[index].exerciseID = smith.id
                for set in workout.exercises[index].sets.indices {
                    workout.exercises[index].sets[set].weightKg = (workout.exercises[index].sets[set].weightKg * 1.2 / 5).rounded() * 5
                }
            }
            return workout
        })
    }

    /// Your answer: it counts, or it's kept in the log but left out of records, progress and next time's targets.
    func answerOutlier(_ question: OutlierQuestion, outlier: Bool) {
        completeSetOnPhone(weightKg: question.weightKg, reps: question.reps, rir: question.rir, checked: true, outlier: outlier)
    }
}
