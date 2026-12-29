import Foundation

// MARK: - MK29: one lift on different kit

/// How a lift on other kit counts toward your usual one: 60 kg on the Smith machine = your usual 50 kg bench. Records and
/// the progress chart carry on from there instead of starting again.
public struct LiftLink: Codable, Hashable {
    /// The usual lift ("Bench Press").
    public var usualName: String
    /// The pair the conversion comes from: this much here is worth this much usually.
    public var hereKg: Double
    public var usualKg: Double

    public init(usualName: String, hereKg: Double, usualKg: Double) {
        self.usualName = usualName
        self.hereKg = hereKg
        self.usualKg = usualKg
    }

    public var ratio: Double { usualKg > 0 ? hereKg / usualKg : 1 }
    public var usualKey: String { ExerciseLog.key(for: usualName) }
}

/// Your own say over a link. nil: it's its own lift, linked to nothing.
public struct LiftLinkChoice: Codable, Hashable {
    public var link: LiftLink?
    public init(link: LiftLink?) { self.link = link }
}

public enum LiftLinks {
    /// The same movement on different kit, by library name. Kept narrow: a fly isn't a press.
    private static let sameMovement: [Set<String>] = [
        ["Barbell Bench Press", "Dumbbell Bench Press", "Machine Chest Press", "Smith Machine Bench Press", "Cable Chest Press"],
        ["Incline Barbell Press", "Incline Dumbbell Press", "Incline Machine Press", "Incline Smith Press"],
        ["Overhead Press", "Dumbbell Shoulder Press", "Machine Shoulder Press", "Smith Shoulder Press"],
        ["Cable Fly", "Pec Deck", "Dumbbell Fly"],
        ["Lat Pulldown", "Machine Pulldown"],
        ["Barbell Row", "Smith Row", "Dumbbell Row"],
        ["Seated Cable Row", "Machine Row", "Chest-Supported Row"],
        ["Lateral Raise", "Cable Lateral Raise", "Machine Lateral Raise"],
        ["Rear Delt Fly", "Reverse Pec Deck", "Cable Rear Delt Fly"],
        ["Barbell Curl", "Dumbbell Curl", "Cable Curl", "Preacher Curl"],
        ["Overhead Triceps Extension", "Dumbbell Overhead Extension"],
        ["Back Squat", "Smith Squat"],
        ["Seated Leg Curl", "Lying Leg Curl"],
        ["Standing Calf Raise", "Seated Calf Raise"]
    ]

    /// Outside this, the two aren't the same effort on other kit (or one of them was typed wrong): no automatic conversion.
    static let believable = 0.25...4.0

    static func sameLift(_ a: String, _ b: String) -> Bool {
        guard let one = ExerciseLibrary.profile(for: a)?.name, let two = ExerciseLibrary.profile(for: b)?.name else { return false }
        return one == two || sameMovement.contains { $0.contains(one) && $0.contains(two) }
    }

    /// Strength shown in one session: the average of its first three sets at the top weight, as if each stopped 2 short of
    /// failure when you rated them, so a careful first try doesn't make the new kit look heavier than it is.
    static func effort(_ log: ExerciseLog) -> Double? {
        let top = log.bestWeightKg
        let sets = log.counted.filter { abs($0.weightKg - top) < 0.001 && $0.reps > 0 }.prefix(3)
        guard top > 0, !sets.isEmpty else { return nil }
        return sets.reduce(0) { $0 + $1.weightKg * (1 + Double(max($1.reps + ($1.rir ?? 2) - 2, 1)) / 30) } / Double(sets.count)
    }

    /// This kit's kg for one usual kg. When the reps were about the same as usual (within a rep or so), it's simply the two
    /// weights: 60 here for a usual 50 makes 60 = 50, not 60 = 49.2.
    private static func ratio(_ here: Double, hereKg: Double, usual: [ExerciseLog]) -> Double? {
        let efforts = usual.compactMap(effort)
        guard !efforts.isEmpty, let last = usual.last?.bestWeightKg, last > 0 else { return nil }
        let measured = here / (efforts.reduce(0, +) / Double(efforts.count)), plain = hereKg / last
        let ratio = abs(measured / plain - 1) <= 0.05 ? plain : measured
        return believable.contains(ratio) ? ratio : nil
    }

    typealias Session = (date: Date, workout: UUID, log: ExerciseLog)

    private static func sessions(_ logs: [WorkoutLog]) -> [String: [Session]] {
        var result: [String: [Session]] = [:]
        for workout in logs.sorted(by: { $0.startedAt < $1.startedAt }) where !workout.skipsProgression {
            for log in workout.exercises where !log.isCardio && !log.isAssisted && log.variationKey.isEmpty && log.bestWeightKg > 0 {
                result[ExerciseLog.key(for: log.exerciseName), default: []].append((workout.startedAt, workout.id, log))
            }
        }
        return result
    }

    /// The lift this one takes over from: the same movement, 3+ sessions in the 4 months before `first`, and not done in
    /// the same workout as this one (then they're two lifts). The one you did most.
    private static func usual(for name: String, first: Date, workouts: Set<UUID>, in all: [String: [Session]]) -> (name: String, sessions: [Session])? {
        let key = ExerciseLog.key(for: name)
        return all.compactMap { other, list -> (name: String, sessions: [Session])? in
            guard other != key, let last = list.last, sameLift(name, last.log.exerciseName),
                  list.filter({ workouts.contains($0.workout) }).count <= 1 else { return nil }
            let before = list.filter { $0.date < first && $0.date > first.addingTimeInterval(-120 * 86_400) }
            return before.count >= 3 ? (name: last.log.exerciseName, sessions: before) : nil
        }.max { ($0.sessions.count, $0.sessions.last?.date ?? .distantPast, $1.name) < ($1.sessions.count, $1.sessions.last?.date ?? .distantPast, $0.name) }
    }

    /// The usual lift an exercise you haven't done before would count toward (nil: it's new to you, or it has its own history).
    public static func usualName(forNew exercise: ExerciseDefinition, logs: [WorkoutLog], now: Date = .now) -> String? {
        let all = sessions(logs)
        guard !exercise.isCardio, !exercise.isAssisted, all[exercise.historyKey] == nil else { return nil }
        return usual(for: exercise.loggedName, first: now, workouts: [], in: all)?.name
    }

    /// Every lift that carries on another one, by its history key. Worked out from the logs each time (nothing in them is
    /// changed): the first session on the new kit against your last three on the usual one. `choices` win.
    public static func find(logs: [WorkoutLog], choices: [String: LiftLinkChoice] = [:]) -> [String: LiftLink] {
        let all = sessions(logs)
        var links = choices.compactMapValues(\.link)
        for (key, list) in all where choices[key] == nil {
            guard let first = list.first, let here = effort(first.log),
                  let match = usual(for: first.log.exerciseName, first: first.date, workouts: Set(list.map(\.workout)), in: all) else { continue }
            guard let ratio = ratio(here, hereKg: first.log.bestWeightKg, usual: match.sessions.suffix(3).map(\.log)) else { continue }
            links[key] = LiftLink(usualName: match.name, hereKg: first.log.bestWeightKg, usualKg: first.log.bestWeightKg / ratio)
        }
        // Bench → dumbbells → Smith machine: all on the bench's scale.
        return links.mapValues { link in
            var link = link
            for _ in 0..<links.count {
                guard let next = links[link.usualKey], next.usualKey != link.usualKey else { break }
                link = LiftLink(usualName: next.usualName, hereKg: link.hereKg, usualKg: link.usualKg / next.ratio)
            }
            return link
        }
    }

    /// The first session at home of an exercise you know from the gym under the same name: the pair that makes the home
    /// machine's kg carry on from the usual ones. nil: about the same weights, or nothing to compare with.
    public static func homeEquivalent(for log: ExerciseLog, earlier: [WorkoutLog]) -> WeightEquivalent? {
        guard !log.isCardio, !log.isAssisted, log.counted.allSatisfy({ $0.actualWeightKg == nil }), let here = effort(log) else { return nil }
        let past = earlier.filter { !$0.skipsProgression }.sorted { $0.startedAt < $1.startedAt }
            .compactMap { workout in workout.exercises.first { $0.matches(log) }.map { (home: workout.atHome == true, log: $0) } }
        guard past.count >= 2, !past.contains(where: \.home),
              let ratio = ratio(here, hereKg: log.bestWeightKg, usual: past.suffix(3).map(\.log)), abs(ratio - 1) >= 0.1 else { return nil }
        return WeightEquivalent(usualKg: ActiveWorkoutState.usualKg(log.bestWeightKg, ratio: ratio), hereKg: log.bestWeightKg)
    }
}

public extension ExerciseLog {
    /// Rewritten as the usual lift, on its scale (`actualWeightKg` keeps the number on this kit).
    func asUsual(_ link: LiftLink) -> ExerciseLog {
        var copy = onScale(link.ratio)
        copy.exerciseName = link.usualName
        copy.exerciseID = id   // no longer this exercise: only the name matches
        copy.weightIncrementKgAtTime = weightIncrementKgAtTime / link.ratio
        return copy
    }

    /// Typed on kit where `ratio` kg is worth 1 usual kg: saved on the usual scale. Sets already converted stay.
    func onScale(_ ratio: Double) -> ExerciseLog {
        var copy = self
        for index in copy.sets.indices where copy.sets[index].actualWeightKg == nil && copy.sets[index].weightKg > 0 {
            copy.sets[index].actualWeightKg = copy.sets[index].weightKg
            copy.sets[index].weightKg = ActiveWorkoutState.usualKg(copy.sets[index].weightKg, ratio: ratio)
        }
        return copy
    }
}

public extension Array where Element == WorkoutLog {
    /// For charts and records: every linked lift as its usual one, so it's one line across a change of kit.
    func onUsualScale(_ links: [String: LiftLink]) -> [WorkoutLog] {
        guard !links.isEmpty else { return self }
        return map { workout in
            var copy = workout
            for index in copy.exercises.indices {
                if let link = links[ExerciseLog.key(for: copy.exercises[index].exerciseName)] {
                    copy.exercises[index] = copy.exercises[index].asUsual(link)
                }
            }
            return copy
        }
    }
}

// MARK: - MK29.3: one exercise in several routines

public extension ExerciseDefinition {
    /// What an exercise has in common everywhere: its weight step, rest, notes, cues and what its weight means. Sets and reps
    /// are each routine's own. `old`: take only what changed in `other` since then.
    mutating func takeSettings(of other: ExerciseDefinition, changedSince old: ExerciseDefinition? = nil) {
        func take<Value: Equatable>(_ field: WritableKeyPath<ExerciseDefinition, Value>) {
            if let old, old[keyPath: field] == other[keyPath: field] { return }
            self[keyPath: field] = other[keyPath: field]
        }
        take(\.weightIncrementKg)
        take(\.restSeconds)
        take(\.load)
        take(\.notes)
        take(\.formCues)
    }
}

public extension Array where Element == WorkoutRoutine {
    /// Every exercise, swap options too.
    private mutating func updateExercises(_ change: (inout ExerciseDefinition) -> Void) {
        for r in indices {
            for e in self[r].exercises.indices {
                change(&self[r].exercises[e].exercise)
                self[r].exercises[e].exercise.alternatives = self[r].exercises[e].exercise.alternatives?.map { option in
                    var option = option
                    change(&option)
                    return option
                }
            }
        }
    }

    /// A setting changed in one routine changes in the others that have the exercise. One that's new to a routine (or renamed
    /// to an exercise you have) starts with the settings you use. `old`: the routines before the change.
    mutating func shareSettings(since old: [WorkoutRoutine]) {
        let known = old.flatMap(\.allExercises)
        for exercise in flatMap(\.allExercises) {
            let key = exercise.historyKey
            if let was = known.first(where: { $0.id == exercise.id }), was.historyKey == key {
                guard was != exercise else { continue }
                updateExercises { if $0.historyKey == key { $0.takeSettings(of: exercise, changedSince: was) } }
            } else if let mine = known.first(where: { $0.historyKey == key }) {
                updateExercises { if $0.id == exercise.id { $0.takeSettings(of: mine) } }
            }
        }
    }

    /// Where the same exercise still has different settings: the ones from the routine you did it in last. Notes that differ stay.
    mutating func joinSettings(logs: [WorkoutLog]) {
        var last: [String: UUID] = [:]
        for log in logs.sorted(by: { $0.startedAt < $1.startedAt }).flatMap(\.exercises) { last[ExerciseLog.key(for: log.exerciseName)] = log.exerciseID }
        for (key, same) in Dictionary(grouping: flatMap(\.allExercises), by: \.historyKey) where same.count > 1 {
            var shared = same.first { $0.id == last[key] } ?? same[0]
            shared.notes = shared.notes ?? same.compactMap(\.notes).first
            shared.formCues = shared.formCues ?? same.compactMap(\.formCues).first
            updateExercises { exercise in
                guard exercise.historyKey == key else { return }
                let own = exercise
                exercise.takeSettings(of: shared)
                exercise.notes = own.notes ?? shared.notes
                exercise.formCues = own.formCues ?? shared.formCues
            }
        }
    }

    /// Renamed in two routines to the same exercise, with nothing logged under that name yet: what each has from before the
    /// rename counts for both, so one doesn't go on from last time while the other starts as new.
    mutating func joinHistory(logs: [WorkoutLog]) {
        let logged = Set(logs.flatMap(\.exercises).map { ExerciseLog.key(for: $0.exerciseName) })
        let ids = Dictionary(grouping: flatMap(\.allExercises), by: \.historyKey).mapValues { Set($0.map(\.id)) }
        updateExercises { exercise in
            var others = (ids[exercise.historyKey] ?? []).subtracting([exercise.id])
            if logged.contains(exercise.historyKey) { others.formIntersection(exercise.sameAs ?? []) }
            exercise.sameAs = others.isEmpty ? nil : others
        }
    }
}

// MARK: - MK29: "100 kg? You usually do 50"

/// A set far above what you usually do, asked about before it's logged.
public struct OutlierQuestion: Identifiable, Hashable {
    public let id = UUID()
    public let exercise: String
    /// As typed, on this machine's scale.
    public let weightKg: Double
    public let reps: Int
    public let usualKg: Double
    public let usualReps: Int
    public var rir: Int?

    public var title: String { "\(GFFormat.kg(weightKg)) kg × \(reps)?" }
    public var message: String { "You usually do about \(GFFormat.kg(usualKg)) kg × \(usualReps) on \(exercise). Is this an outlier?" }
}

public enum Outliers {
    /// The best of what you usually do when a set is far above it, nil when it's believable. Far above: over a third
    /// stronger than anything in `recent` (kit you haven't used before: 1.6×), and more than two weight steps up.
    public static func usual(weightKg: Double, reps: Int, exercise: ExerciseDefinition, recent: [ExerciseLog], newKit: Bool = false) -> WorkoutSetLog? {
        guard !exercise.isCardio, !exercise.isAssisted, weightKg > 0, reps > 0,
              let best = recent.compactMap(\.bestSet).max(by: { $0.estimatedOneRepMaxKg < $1.estimatedOneRepMaxKg }),
              best.estimatedOneRepMaxKg > 0 else { return nil }
        let typed = WorkoutSetLog(setNumber: 1, weightKg: weightKg, reps: reps).estimatedOneRepMaxKg
        let twoSteps = WorkoutSetLog(setNumber: 1, weightKg: best.weightKg + 2 * max(exercise.weightIncrementKg, 0), reps: best.reps).estimatedOneRepMaxKg
        return typed > max(best.estimatedOneRepMaxKg * (newKit ? 1.6 : 1.35), twoSteps) ? best : nil
    }
}
