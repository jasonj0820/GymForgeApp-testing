import Foundation

// MK9: equipment, per-set targets, time budget, week planning, coach follow-ups, weekly review,
// and history corrections. Shared by iPhone, Watch and the checks.

// MARK: - Equipment

/// How the number you type relates to the load on that machine.
public enum LoadConvention: String, Codable, CaseIterable, Identifiable {
    case total, perSide, perHand, stackLevel
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .total: return "Total weight"
        case .perSide: return "Per side (plate-loaded)"
        case .perHand: return "Per hand (dumbbells)"
        case .stackLevel: return "Pin-stack level"
        }
    }

    /// Short unit shown after a number.
    public var unit: String {
        switch self {
        case .total: return "kg"
        case .perSide: return "kg/side"
        case .perHand: return "kg each"
        case .stackLevel: return "lvl"
        }
    }

    /// From the typed number to total kg moved (0 = unknown, kept out of volume totals).
    public var volumeMultiplier: Double {
        switch self {
        case .total: return 1
        case .perSide, .perHand: return 2
        case .stackLevel: return 0
        }
    }

    /// "80 kg", "20 kg/side", "level 7".
    public func format(_ value: Double) -> String {
        self == .stackLevel ? "level \(GFFormat.kg(value))" : "\(GFFormat.kg(value)) \(unit)"
    }
}

public extension ExerciseDefinition {
    /// The machine / brand, if set ("Hammer Strength").
    var equipmentName: String? {
        let trimmed = (equipment ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Name used in history, so each machine keeps its own history: "Chest Press (Hammer Strength)".
    var loggedName: String { equipmentName.map { "\(name) (\($0))" } ?? name }

    var loadConvention: LoadConvention { load ?? .total }

    /// Push-ups etc.: no weight to type (a weight step of 0 marks it).
    var isBodyweight: Bool { !isCardio && weightIncrementKg <= 0 }

    func formatLoad(_ value: Double) -> String {
        if isBodyweight && value <= 0 { return "bodyweight" }
        return (isAssisted ? "\(GFFormat.kg(value)) kg assist" : loadConvention.format(value))
    }
}

public extension WorkoutSetLog {
    /// Like `summaryText`, with the machine's unit ("20 kg/side × 8", "level 7 × 10").
    func summary(load: LoadConvention?) -> String {
        guard let load, load != .total, !isCardio else { return summaryText }
        let effort = rir.map { $0 >= 3 ? " · 3+ left" : " · \($0) left" } ?? ""
        return "\(load.format(weightKg)) × \(reps)" + effort
    }
}

public extension ExerciseLog {
    func summary(_ set: WorkoutSetLog) -> String { set.summary(load: load) }
}

// MARK: - Per-set targets

public struct SetTarget: Hashable {
    public var weightKg: Double
    public var reps: Int
    /// MK10: reps to leave in the tank (nil = no target).
    public var rir: Int?
    public init(weightKg: Double, reps: Int, rir: Int? = nil) {
        self.weightKg = weightKg
        self.reps = reps
        self.rir = rir
    }
}

/// Today's target for every set (same weight on every set), with the reason in plain words.
public struct SetPlan: Hashable {
    public var targets: [SetTarget]
    public var reason: String
    /// Set when a set went clearly better or worse than planned and the rest were re-aimed.
    public var adjustment: String?
    /// MK10: a lighter (or more assisted) weight suggested after a set fell short, or (MK29) a heavier one after a set
    /// that was far too easy — you choose.
    public var suggestedWeightKg: Double?

    public init(targets: [SetTarget], reason: String, adjustment: String? = nil) {
        self.targets = targets
        self.reason = reason
        self.adjustment = adjustment
    }

    /// Target for set `index` (extra sets beyond the plan reuse the last one).
    public func target(at index: Int) -> SetTarget? {
        guard !targets.isEmpty else { return nil }
        return targets[Swift.min(Swift.max(index, 0), targets.count - 1)]
    }

    /// "80 kg × 10 · 10 · 9"
    public func compactText(for exercise: ExerciseDefinition) -> String {
        guard let first = targets.first else { return "" }
        let reps = targets.map { "\($0.reps)" }.joined(separator: " · ")
        let sameWeight = targets.allSatisfy { abs($0.weightKg - first.weightKg) < 0.001 }
        if first.weightKg <= 0 && !exercise.isBodyweight { return "Find your weight · reps \(reps)" }
        if sameWeight { return "\(exercise.formatLoad(first.weightKg)) × \(reps)" }
        return targets.map { "\(exercise.formatLoad($0.weightKg)) × \($0.reps)" }.joined(separator: ", ")
    }

    /// Re-aims the sets after set `index` from how that set actually went.
    public func adjusted(afterSet index: Int, done: [WorkoutSetLog], exercise: ExerciseDefinition) -> SetPlan {
        guard !exercise.isCardio, index >= 0, index < done.count, index + 1 < targets.count, done[index].outlier != true,
              let planned = target(at: index) else { return self }
        let actual = done[index]
        var result = self
        let step = exercise.weightIncrementKg > 0 ? exercise.weightIncrementKg : 2.5
        let weight = actual.weightKg   // carry what you're really using today
        let top = ProgressionEngine.topReps(for: exercise, at: weight)
        var reps = Array(targets[(index + 1)...]).map(\.reps)
        let deficit = planned.reps - actual.reps
        let aimLeft = planned.rir ?? 2
        var note = adjustment
        result.suggestedWeightKg = nil

        if planned.weightKg > 0, abs(actual.weightKg - planned.weightKg) > 0.001 {
            note = "Using \(exercise.formatLoad(weight)) from set \(index + 1) for the rest."
        }
        if deficit >= 2 {
            if actual.reps < exercise.repMin, !exercise.isBodyweight {
                // Suggest, don't change: you decide whether to drop the weight.
                let lighter = exercise.isAssisted ? weight + step : Swift.max(0, weight - step)
                result.suggestedWeightKg = lighter
                note = "Set \(index + 1) was \(actual.reps) (aim \(planned.reps)). "
                    + (exercise.isAssisted ? "Suggest more assistance" : "Suggest one step lighter")
                    + " — \(exercise.formatLoad(lighter)) — to keep the rest in \(exercise.repMin)–\(exercise.repMax). Or keep the weight."
            } else {
                reps = reps.map { Swift.max(exercise.repMin, $0 - (deficit - 1)) }
                note = "Set \(index + 1) was \(deficit) short — same weight, aim "
                    + reps.map { "\($0)" }.joined(separator: " · ") + " on the rest."
            }
        } else if let left = actual.rir, left >= 4, aimLeft <= 2, deficit <= 0 {
            // MK29: rated "4+ left" when the plan was ~2: too light, and there's no need to wait a week to fix that.
            if exercise.weightIncrementKg > 0, weight > 0, !exercise.isAssisted, actual.reps + left >= top {
                result.suggestedWeightKg = weight + step
                note = "Set \(index + 1) had 4+ reps left: too light today. Go up to \(exercise.formatLoad(weight + step)) for the next one, or keep the weight and do more reps."
            } else {
                reps = reps.map { Swift.max($0, Swift.min(top, actual.reps + 2)) }
                note = "Set \(index + 1) had 4+ reps left: do more on the rest, aim " + reps.map { "\($0)" }.joined(separator: " · ") + "."
            }
        } else if actual.rir == 0, aimLeft >= 2 {
            reps = reps.map { Swift.max(exercise.repMin, Swift.min($0, actual.reps - 1)) }
            note = "Set \(index + 1) was to failure, too early for that. Same weight, stop with 1–2 left: aim "
                + reps.map { "\($0)" }.joined(separator: " · ") + "."
        } else if deficit <= -2 {
            reps = reps.map { Swift.min(top, $0 + 1) }
            note = "Strong set \(index + 1) — one more rep on the rest."
        }
        for (offset, value) in reps.enumerated() {
            result.targets[index + 1 + offset].weightKg = weight
            result.targets[index + 1 + offset].reps = value
        }
        result.adjustment = note
        return result
    }
}

public extension ProgressionEngine {
    /// Reps usually lost from one set to the next at the same weight (recent sessions, 0–3, default 1).
    static func typicalDropPerSet(_ logs: [ExerciseLog]) -> Double {
        var drops: [Double] = []
        for log in logs.suffix(4) {
            let top = log.isAssisted ? (log.leastAssistanceKg ?? 0) : log.bestWeightKg
            let working = log.sets.filter { abs($0.weightKg - top) < 0.001 && $0.reps > 0 }
            guard working.count >= 2, let first = working.first?.reps, let last = working.last?.reps else { continue }
            drops.append(Double(first - last) / Double(working.count - 1))
        }
        guard !drops.isEmpty else { return 1 }
        return Swift.min(Swift.max(drops.reduce(0, +) / Double(drops.count), 0), 3)
    }

    /// Same weight on every set; reps per set from last time and how much you usually drop off.
    static func setPlan(for exercise: ExerciseDefinition, previous: ExerciseLog?, recent: [ExerciseLog], now: Date = .now) -> SetPlan {
        let advice = Self.recommendation(for: exercise, previous: previous, now: now)
        guard !exercise.isCardio else { return SetPlan(targets: [], reason: advice.message) }
        let count = Swift.max(exercise.defaultSets, 1)
        let drop = typicalDropPerSet(recent)
        let range = "\(exercise.repMin)–\(exercise.repMax)"

        /// A new weight: reps from `first`, a little lower each set.
        func ladder(_ weight: Double, first: Int) -> [SetTarget] {
            (0..<count).map { index in
                SetTarget(weightKg: weight, reps: Swift.max(exercise.repMin, first - Int((drop * Double(index)).rounded())))
            }
        }
        let restart = Swift.min(exercise.repMax, exercise.repMin + Int((drop * Double(count - 1)).rounded()))
        /// MK29: what last time's best set is worth at another weight (Epley), inside the range.
        func expected(at weight: Double) -> Int {
            guard !exercise.isAssisted, let best = previous?.estimatedOneRepMaxKg, best > 0, weight > 0 else { return restart }
            return Swift.min(Swift.max(Int((30 * (best / weight - 1)).rounded(.down)), exercise.repMin), topReps(for: exercise, at: weight))
        }
        func joined(_ values: [Int]) -> String { values.map { "\($0)" }.joined(separator: "/") }
        let dropNote = drop >= 0.5 ? " Your sets usually drop about \(Int(drop.rounded())) rep\(Int(drop.rounded()) == 1 ? "" : "s") each, so later sets aim a little lower." : ""

        // Bodyweight (no weight to add): at the top of the range, stay there rather than "add 2.5 kg".
        if exercise.isBodyweight, (previous?.bestWeightKg ?? 0) <= 0, advice.title == "Top of the range" {
            return SetPlan(targets: (0..<count).map { _ in SetTarget(weightKg: 0, reps: exercise.repMax) },
                           reason: "You hit \(exercise.repMax) on every set — hold it there, slow the reps down, or move to a harder variation.")
        }

        switch advice.action {
        case .noHistory, .cardio:
            let targets = (0..<count).map { _ in SetTarget(weightKg: 0, reps: exercise.repMin) }
            let text = exercise.isBodyweight
                ? "First time: do \(range) good reps on every set."
                : "First time: find a weight you can do \(range) times with good form, then keep it for every set."
            return SetPlan(targets: targets, reason: text)

        case .increaseWeight(let kg):
            let was = previous.map { exercise.isAssisted ? ($0.leastAssistanceKg ?? 0) : $0.bestWeightKg } ?? 0
            let text: String
            if advice.title == "New rep range" {
                text = advice.message + dropNote
            } else if advice.title == "Felt easy — go up" {
                text = "Every set had 3+ reps left last time, so it goes up to \(exercise.formatLoad(kg)) (was \(exercise.formatLoad(was))).\(dropNote)"
            } else if exercise.isAssisted {
                text = "You hit \(exercise.repMax) on every set last time, so less help: \(exercise.formatLoad(kg)) (was \(exercise.formatLoad(was))). Reps restart near \(exercise.repMin) and build back up.\(dropNote)"
            } else {
                text = "You hit \(topReps(for: exercise, at: was)) on every set last time, so it goes up to \(exercise.formatLoad(kg)) (was \(exercise.formatLoad(was))). Reps restart near \(exercise.repMin) and build back up.\(dropNote)"
            }
            return SetPlan(targets: ladder(kg, first: Swift.min(restart, expected(at: kg))), reason: text)

        case .reduceWeight(let kg):
            let back = advice.title == backAfterBreak
            let text = back || advice.title == "New rep range"
                ? advice.message + dropNote
                : (exercise.isAssisted
                   ? "Every set fell short of \(exercise.repMin) last time, so more help today: \(exercise.formatLoad(kg)). Build back into \(range).\(dropNote)"
                   : "Every set fell short of \(exercise.repMin) last time, so a step lighter: \(exercise.formatLoad(kg)). Build back into \(range).\(dropNote)")
            return SetPlan(targets: ladder(kg, first: back ? restart : expected(at: kg)), reason: text)

        case .keepWeight:
            guard let previous, !previous.sets.isEmpty else { return SetPlan(targets: ladder(0, first: restart), reason: advice.message) }
            let weight = exercise.isAssisted ? (previous.leastAssistanceKg ?? previous.bestWeightKg) : previous.bestWeightKg
            let top = topReps(for: exercise, at: weight)
            var reps = previous.sets.filter { abs($0.weightKg - weight) < 0.001 && $0.reps > 0 }.map(\.reps)
            if reps.isEmpty { reps = [exercise.repMin] }
            // MK20.9: what you really did at this weight. "Last time" is quoted from this, never from the
            // made-up sets added below when today has more sets than you did at that weight.
            let last = Array(reps.prefix(count))
            let padded = reps.count < count
            while reps.count < count {
                let before = reps.last ?? exercise.repMin
                reps.append(Swift.min(before, Swift.max(exercise.repMin, before - Int(drop.rounded()))))   // MK29.3: never more than the set before
            }
            reps = Array(reps.prefix(count))
            if advice.title == repeatLastTime {
                return SetPlan(targets: reps.map { SetTarget(weightKg: weight, reps: Swift.min($0, top)) }, reason: advice.message)
            }
            var added = 0
            // MK10.1: last time was lopsided (e.g. 9·9·6) — even the sets out with one more rep in total.
            // (Only judged on sets you actually did.)
            if !padded, reps.count >= 2, let first = reps.first, let lastReps = reps.last, first - lastReps >= 3,
               reps.allSatisfy({ $0 < top }) {
                let total = reps.reduce(0, +) + 1
                let even = SetComparison.evenTargets(total: total, sets: reps.count)
                    .map { Swift.min(top, Swift.max(exercise.repMin, $0)) }
                return SetPlan(targets: even.map { SetTarget(weightKg: weight, reps: $0) },
                               reason: "Last time: \(joined(last)) at \(exercise.formatLoad(weight)) — the last set dropped off. Even it out: aim \(joined(even)), one more rep overall. Rest a little longer before the last set.")
            }
            if reps.allSatisfy({ $0 >= top }) {
                reps = reps.map { _ in top }
            } else {
                // Two more reps in total: one on each of the weakest sets.
                let order = reps.indices.sorted { reps[$0] < reps[$1] || (reps[$0] == reps[$1] && $0 > $1) }
                for index in order where added < 2 && reps[index] < top {
                    reps[index] += 1
                    added += 1
                }
            }
            let targets = reps.map { SetTarget(weightKg: weight, reps: $0) }
            let text: String
            let load = exercise.formatLoad(weight)
            // MK29: at the top of the range, but the next step is a big one for this weight.
            let bigStep = top > exercise.repMax && (last.max() ?? 0) >= exercise.repMax
                ? " The next step is a big one (\(exercise.formatLoad(weight + exercise.weightIncrementKg))), so it goes up at \(top) reps on every set." : ""
            if added == 0 {
                // MK20.9: top of the range, but on too few sets at this weight (a lighter first set, or one skipped).
                text = "Last time: \(joined(last)) at \(load) — top of the range on \(last.count) set\(last.count == 1 ? "" : "s") at that weight. "
                    + "Hit \(top) on \(Swift.min(count, 3)) today and it goes up."
            } else if padded {
                text = "Last time: \(joined(last)) at \(load). Same weight on all \(count) sets today, aim \(joined(reps)).\(bigStep)\(dropNote)"
            } else {
                text = "Last time: \(joined(last)) at \(load). Same weight on every set, aim \(joined(reps)) — \(added) more rep\(added == 1 ? "" : "s") than last time.\(bigStep)\(dropNote)"
            }
            return SetPlan(targets: targets, reason: text)
        }
    }
}

public extension ActiveWorkoutState {
    /// MK24.6: the way today's plan aims from: today's variation (grip, stance…), or the usual way ("") when
    /// "Same weight" is on for that exercise.
    func plannedWay(for exercise: ExerciseDefinition) -> String {
        sameWeight?.contains(exercise.id) == true ? "" : ExerciseLog.variationKey(for: variations?[exercise.id])
    }

    /// MK24.6: the last session done that way. A different grip keeps its own weight, so it never borrows another
    /// grip's session (first time with it: no weight yet; "Same weight" is one tap). The usual way still falls back
    /// to the last session of any variation.
    func previousLog(for exercise: ExerciseDefinition, logs: [WorkoutLog]) -> ExerciseLog? {
        let way = plannedWay(for: exercise)
        return logs.previousLog(where: { $0.matches(exercise) && $0.variationKey == way }, before: startedAt)
            ?? (way.isEmpty ? logs.previousLog(for: exercise, before: startedAt) : nil)
    }

    /// MK24.6: today's first-set weight the usual way (what "Same weight" would aim at), 0 with no history.
    func usualWeightKg(for item: RoutineExercise, logs: [WorkoutLog]) -> Double {
        var usual = self
        usual.setSameWeight(true, for: item.exercise.id)
        return usual.setPlan(for: item, logs: logs).targets.first?.weightKg ?? 0
    }

    /// Today's per-set plan for an exercise, re-aimed after any set that went clearly better or worse.
    func setPlan(for item: RoutineExercise, logs: [WorkoutLog]) -> SetPlan {
        var exercise = item.exercise
        // MK29: on an equivalent machine the steps are that machine's own (2.5 kg there can be 3 kg on your usual scale).
        if let ratio = equivalentRatio(for: exercise) { exercise.weightIncrementKg /= ratio }
        // MK17: aim from the last session done the same way as today (wide grip vs wide grip).
        // MK24.6: only that way: a different grip keeps its own weight, unless "Same weight" is on.
        let way = plannedWay(for: exercise)
        let previous = previousLog(for: exercise, logs: logs)
        let earlier = logs.history(for: exercise).filter { $0.date < startedAt }.map(\.log)
        let sameWay = earlier.filter { $0.variationKey == way }
        let recent = sameWay.isEmpty && way.isEmpty ? earlier : sameWay
        var plan = ProgressionEngine.setPlan(for: exercise, previous: previous, recent: Array(recent.suffix(4)), now: startedAt)
        if let grip = variations?[exercise.id], !exercise.isCardio {
            if way.isEmpty {
                plan.reason = "\(grip) today, at your usual weight. " + plan.reason
            } else if previous == nil {
                plan.reason = "First time \(grip.lowercased()): it keeps its own weight. Find one you can do "
                    + "\(exercise.repMin)–\(exercise.repMax) times with good form, or tap Same weight for your usual."
            }
        }
        // MK10: effort target for every working set (isolation: the last set goes one rep closer).
        if let rir = targetRIR ?? (deload ? 4 : nil), !exercise.isCardio, !plan.targets.isEmpty {
            let isolation = ExerciseLibrary.profile(for: exercise.name)?.kind == .isolation
            for index in plan.targets.indices {
                let last = index == plan.targets.count - 1
                plan.targets[index].rir = (isolation && last && rir > 0 && rir < 4) ? rir - 1 : rir
                if last, exercise.lastSetToFailure == true, rir < 4 { plan.targets[index].rir = 0 }
            }
        }
        if deload, !exercise.isCardio {
            let step = exercise.weightIncrementKg > 0 ? exercise.weightIncrementKg : 2.5
            plan.targets = plan.targets.map { target in
                guard target.weightKg > 0 else { return target }
                var light = target
                light.weightKg = exercise.isAssisted
                    ? ((target.weightKg * 1.1) / step).rounded(.up) * step   // lighter session = MORE help
                    : ProgramPhase.deloadWeight(target.weightKg, increment: exercise.weightIncrementKg)
                return light
            }
            plan.reason = "Light session: about 10% easier and one less set — it won't affect progression. " + plan.reason
        }
        let done = sets(for: item)
        for index in done.indices {
            plan = plan.adjusted(afterSet: index, done: done, exercise: exercise)
        }
        // MK25.3: planned on your usual scale, shown in this machine's kg.
        if let ratio = equivalentRatio(for: exercise) {
            let step = item.exercise.weightIncrementKg
            for index in plan.targets.indices {
                plan.targets[index].weightKg = Self.hereKg(plan.targets[index].weightKg, ratio: ratio, step: step)
            }
            plan.suggestedWeightKg = plan.suggestedWeightKg.map { Self.hereKg($0, ratio: ratio, step: step) }
            plan.reason = "Equivalent machine: weights shown in this machine's kg. " + plan.reason
        }
        return plan
    }
}

// MARK: - Time budget

public enum TimeBudget {
    /// Big multi-joint lifts get kept first.
    public static func isCompound(_ name: String) -> Bool {
        let n = name.lowercased()
        let words = ["bench", "press", "squat", "deadlift", "rdl", "row", "pull-up", "pull up", "pulldown",
                     "chin", "dip", "lunge", "hip thrust", "split squat", "clean", "push-up", "push up"]
        return words.contains { n.contains($0) } && !n.contains("leg extension") && !n.contains("curl")
    }

    /// Seconds for one superset group (or a single exercise) with the given set counts.
    static func seconds(for items: [RoutineExercise], sets: [Int]) -> Double {
        var total = 0.0
        for (item, count) in zip(items, sets) where item.exercise.isCardio {
            total += count > 0 ? Double(item.exercise.cardioMinutes * 60 + 60) : 0
        }
        let lifts = zip(items, sets).filter { !$0.0.exercise.isCardio && $0.1 > 0 }
        guard !lifts.isEmpty else { return total }
        let rounds = lifts.map(\.1).max() ?? 0
        let rest = Double(lifts.last?.0.exercise.restSeconds ?? 90)
        for round in 0..<rounds {
            total += Double(lifts.filter { $0.1 > round }.count) * 45
            if round < rounds - 1 { total += rest }
        }
        return total + Double(lifts.count) * 75   // set-up / walking between machines
    }

    private static func groups(_ state: ActiveWorkoutState) -> [[Int]] {
        var result: [[Int]] = []
        var index = 0
        while index < state.routine.exercises.count {
            let group = state.supersetGroup(of: index)
            result.append(group)
            index = (group.last ?? index) + 1
        }
        return result
    }

    /// Estimated minutes for what's planned (skipped exercises excluded).
    public static func estimateMinutes(_ state: ActiveWorkoutState) -> Int {
        var total = 0.0
        for group in groups(state) {
            let items = group.map { state.routine.exercises[$0] }
            let counts = items.map { state.isSkipped($0) ? 0 : $0.exercise.defaultSets }
            total += seconds(for: items, sets: counts)
        }
        return Swift.max(Int((total / 60).rounded()), 1)
    }

    /// Trims the plan to fit `minutes`: sets come off the least important exercises first (down to 2,
    /// then 1), and only then are whole exercises skipped. Superset partners are trimmed and dropped together.
    public static func fit(_ state: ActiveWorkoutState, minutes: Int,
                           priority: (RoutineExercise) -> Double) -> (state: ActiveWorkoutState, cuts: [String]) {
        var result = state
        let budget = Double(minutes) * 60
        let allGroups = groups(state).filter { group in !group.allSatisfy { state.isSkipped(state.routine.exercises[$0]) } }
        guard !allGroups.isEmpty else { return (state, []) }

        var counts: [Int: Int] = [:]
        for group in allGroups { for index in group { counts[index] = state.routine.exercises[index].exercise.defaultSets } }
        var dropped = Set<Int>()   // group positions in allGroups

        func total() -> Double {
            allGroups.enumerated().reduce(0.0) { sum, entry in
                guard !dropped.contains(entry.offset) else { return sum }
                let items = entry.element.map { state.routine.exercises[$0] }
                return sum + seconds(for: items, sets: entry.element.map { counts[$0] ?? 0 })
            }
        }
        let groupPriority: [Double] = allGroups.map { group in
            group.map { priority(state.routine.exercises[$0]) }.max() ?? 0
        }
        // Least important first.
        let order = allGroups.indices.sorted { groupPriority[$0] < groupPriority[$1] || (groupPriority[$0] == groupPriority[$1] && $0 > $1) }

        for minimum in [2, 1] {
            var changed = true
            while total() > budget && changed {
                changed = false
                for position in order where !dropped.contains(position) {
                    let lifts = allGroups[position].filter { !state.routine.exercises[$0].exercise.isCardio && (counts[$0] ?? 0) > minimum }
                    guard !lifts.isEmpty else { continue }
                    for index in lifts { counts[index] = (counts[index] ?? 1) - 1 }
                    changed = true
                    break
                }
            }
        }
        // Still over: skip whole exercises (never the most important one).
        for position in order.dropLast() where total() > budget {
            dropped.insert(position)
        }

        var cuts: [String] = []
        for (position, group) in allGroups.enumerated() {
            for index in group {
                let item = state.routine.exercises[index]
                if dropped.contains(position) {
                    var skipped = result.skippedItems ?? []
                    if !skipped.contains(item.id) { skipped.append(item.id) }
                    result.skippedItems = skipped
                    cuts.append("\(item.exercise.name): skipped")
                } else if let newCount = counts[index], newCount < item.exercise.defaultSets {
                    result.routine.exercises[index].exercise.defaultSets = newCount
                    cuts.append("\(item.exercise.name): \(item.exercise.defaultSets) → \(newCount) set\(newCount == 1 ? "" : "s")")
                }
            }
        }
        if let current = result.currentItem, result.isSkipped(current),
           let next = result.nextUnfinishedIndex(after: result.exerciseIndex) {
            result.exerciseIndex = next
            result.setIndex = 0
        }
        result.revision += 1
        return (result, cuts)
    }
}

// MARK: - Week planning

public enum DayPlanKind: String, Codable, CaseIterable, Identifiable {
    case workout, ill, travel
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .workout: return "Workout"
        case .ill: return "Sick"
        case .travel: return "Travel"
        }
    }
    /// Sick and travel days lower the week's goal and stand Sergeant Cluck down.
    public var isExcused: Bool { self != .workout }
}

/// One planned day (rest days use the existing rest-day list).
public struct DayPlan: Codable, Equatable, Identifiable {
    public var day: Date
    public var kind: DayPlanKind
    public var routineID: UUID?
    public var routineName: String?
    public var id: Date { day }

    public init(day: Date, kind: DayPlanKind, routineID: UUID? = nil, routineName: String? = nil) {
        self.day = day
        self.kind = kind
        self.routineID = routineID
        self.routineName = routineName
    }

    public var cardio: ActivityKind? {
        routineID == CardioIDs.run ? .run : routineID == CardioIDs.basketball ? .basketball : nil
    }
}

public extension GymExtras {
    /// The day's plan: sick, travel or a workout. MK28: a run or basketball sits next to it instead of replacing it.
    func dayPlan(on date: Date, calendar: Calendar = .current) -> DayPlan? {
        let plans = dayPlans.filter { calendar.isDate($0.day, inSameDayAs: date) }
        return plans.last { $0.cardio == nil } ?? plans.last
    }

    /// The run or basketball planned that day (Plan week), done or not.
    func cardioPlanned(on date: Date, calendar: Calendar = .current) -> ActivityKind? {
        dayPlans.last { $0.cardio != nil && calendar.isDate($0.day, inSameDayAs: date) }?.cardio
    }

    func isExcused(_ date: Date, calendar: Calendar = .current) -> Bool {
        dayPlan(on: date, calendar: calendar)?.kind.isExcused ?? false
    }

    /// Sick / travel days in the week containing `date`.
    func excusedDays(inWeekOf date: Date, calendar: Calendar = .current) -> Int {
        guard let week = calendar.mondayFirst.dateInterval(of: .weekOfYear, for: date) else { return 0 }
        return dayPlans.filter { $0.kind.isExcused && $0.day >= week.start && $0.day < week.end }.count
    }
}

// MARK: - MK28: one answer to "what's on that day?"

/// What a day holds. Today, Plan week, the week row, the morning brief, bedtime, the skip question and the routine
/// all ask `GymExtras.dayOn`. Before MK28 eight functions each worked it out their own way and disagreed: a rest day
/// or a workout picked for the day never reached Today, and the split never reached Plan week.
public enum DayOn: Equatable {
    case sick, travel
    /// `chosen`: you marked it (or you're going out); otherwise it's the split's rest day.
    case rest(chosen: Bool)
    case run, basketball
    /// `chosen`: a workout you picked instead of the split's own session.
    case gym(slot: FixedSplit.Slot?, routineID: UUID?, chosen: Bool)
    /// Rotating routines, with nothing planned.
    case open

    /// You changed this day; it isn't what the split (or an open day) has.
    public var isYourChoice: Bool {
        switch self {
        case .sick, .travel, .rest(chosen: true), .gym(_, _, chosen: true): return true
        default: return false
        }
    }
}

public extension GymExtras {
    /// Your own choice for the day (rest, sick, another workout) wins; then a session moved here; then the split.
    /// A planned run or basketball is an extra: a gym session on the split stays (easier before basketball).
    /// `split`: the split's day, nil when it's off.
    func dayOn(_ date: Date, split: FixedSplit.Day?, routines: [WorkoutRoutine], calendar: Calendar = .current) -> DayOn {
        if isRestDay(date, calendar: calendar) { return .rest(chosen: true) }
        let plan = dayPlan(on: date, calendar: calendar)
        if plan?.kind == .ill { return .sick }
        if plan?.kind == .travel { return .travel }
        let moved = sessionMoves.last { $0.movedTo.map { calendar.isDate($0, inSameDayAs: date) } ?? false }
        let cardio = cardioPlanned(on: date, calendar: calendar)
        // Picking what the day has anyway isn't a change: it keeps the split's extras (abs, make-up sets, weekend run).
        var own = routines.first { $0.id == moved?.routineID }?.id
        if own == nil, case .train(let slot)? = split?.kind { own = FixedSplit.routine(slot, on: date, from: routines, calendar: calendar)?.id }
        if let id = plan?.routineID, id != own, let routine = routines.first(where: { $0.id == id && !$0.exercises.isEmpty }) {
            return .gym(slot: FixedSplit.slot(of: routine), routineID: id, chosen: true)
        }
        if case .train(let slot)? = split?.kind { return .gym(slot: slot, routineID: own, chosen: false) }
        if split == nil, let moved { return .gym(slot: moved.slot, routineID: moved.routineID, chosen: false) }
        switch cardio {
        case .run?: return .run
        case .basketball?: return .basketball
        default: return split == nil ? .open : .rest(chosen: false)
        }
    }
}

/// A short no-equipment session for travel days (hotel room, no gym).
public enum TravelWorkout {
    private static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "6A1F0000-0000-4000-8000-%012d", n)) ?? UUID() }

    public static var routine: WorkoutRoutine {
        func bodyweight(_ n: Int, _ name: String, _ category: ExerciseCategory, _ low: Int, _ high: Int) -> RoutineExercise {
            RoutineExercise(id: id(100 + n),
                            exercise: ExerciseDefinition(id: id(n), name: name, category: category, repMin: low, repMax: high,
                                                         defaultSets: 3, restSeconds: 60, weightIncrementKg: 0),
                            order: n)
        }
        return WorkoutRoutine(id: id(0), name: "Hotel Workout", exercises: [
            bodyweight(1, "Push-up", .chest, 10, 25),
            bodyweight(2, "Bodyweight Squat", .legs, 15, 30),
            bodyweight(3, "Pike Push-up", .shoulders, 6, 15),
            bodyweight(4, "Reverse Lunge", .legs, 10, 20),
            bodyweight(5, "Glute Bridge", .legs, 15, 30),
            bodyweight(6, "Plank (seconds)", .core, 30, 60)
        ])
    }
}

// MARK: - Accepted coaching suggestions

public struct CoachSuggestion: Identifiable, Codable, Equatable {
    public enum Kind: String, Codable { case addSet, swap, deload, other }

    public var id: UUID
    public var acceptedAt: Date
    public var exerciseKey: String?
    public var exerciseName: String?
    public var text: String
    public var kind: Kind
    /// Best estimated 1RM (or least assistance) and sets per session when it was accepted.
    public var baselineStrength: Double?
    public var baselineSets: Double?
    public var resolved: Bool

    public init(id: UUID = UUID(), acceptedAt: Date = .now, exerciseKey: String? = nil, exerciseName: String? = nil,
                text: String, kind: Kind, baselineStrength: Double? = nil, baselineSets: Double? = nil) {
        self.id = id
        self.acceptedAt = acceptedAt
        self.exerciseKey = exerciseKey
        self.exerciseName = exerciseName
        self.text = text
        self.kind = kind
        self.baselineStrength = baselineStrength
        self.baselineSets = baselineSets
        self.resolved = false
    }

    public static func kind(for text: String) -> Kind {
        let lower = text.lowercased()
        if lower.contains("deload") || lower.contains("light session") { return .deload }
        if lower.contains("swap") || lower.contains("switch to") || lower.contains("variation") { return .swap }
        if lower.contains("set") && (lower.contains("add") || lower.contains("extra")) { return .addSet }
        return .other
    }
}

// MARK: - Weekly review

public struct MuscleWeek: Identifiable, Equatable {
    public let id: ExerciseCategory
    public let direct: Double
    public let secondary: Double
    public let low: Double
    public let high: Double
    /// Direct sets plus half of the secondary ones.
    public var effective: Double { direct + secondary * 0.5 }
    public var status: String {
        if effective < low { return "Low" }
        if effective > high { return "High" }
        return "On target"
    }
}

public struct SuggestionFollowUp: Identifiable, Equatable {
    public let suggestion: CoachSuggestion
    public let done: Bool
    public let status: String
    public var id: UUID { suggestion.id }
}

public enum WeeklyReviewBuilder {
    /// Muscles that also work hard in an exercise (counted as half a set each).
    public static func secondaryMuscles(name: String, category: ExerciseCategory) -> [ExerciseCategory] {
        let n = name.lowercased()
        let isPress = n.contains("press") || n.contains("push-up") || n.contains("push up") || n.contains("dip")
        switch category {
        case .chest:
            return isPress || n.contains("bench") ? [.triceps, .shoulders] : []
        case .back:
            if n.contains("deadlift") || n.contains("rdl") { return [.legs] }
            return (n.contains("row") || n.contains("pull") || n.contains("chin")) ? [.biceps] : []
        case .shoulders:
            return (n.contains("press") || n.contains("military") || n.contains("arnold")) ? [.triceps] : []
        case .legs:
            if n.contains("deadlift") || n.contains("rdl") || n.contains("good morning") { return [.back] }
            return (n.contains("squat") || n.contains("lunge") || n.contains("leg press")) ? [.core] : []
        case .triceps:
            return (n.contains("close grip") || n.contains("dip")) ? [.chest] : []
        default:
            return []
        }
    }

    public static func targetRange(_ muscle: ExerciseCategory) -> (low: Double, high: Double) {
        switch muscle {
        case .chest, .back, .shoulders, .legs: return (10, 20)
        case .biceps, .triceps: return (6, 14)
        default: return (4, 12)
        }
    }

    public static func muscles(logs: [WorkoutLog], from start: Date, to end: Date,
                               lookup: [String: ExerciseCategory]) -> [MuscleWeek] {
        var direct: [ExerciseCategory: Double] = [:]
        var secondary: [ExerciseCategory: Double] = [:]
        for workout in logs where workout.startedAt >= start && workout.startedAt < end {
            for exercise in workout.exercises where !exercise.isCardio {
                let category = exercise.category ?? lookup[ExerciseLog.key(for: exercise.exerciseName)]
                    ?? ExerciseCategory.guess(from: exercise.exerciseName)
                guard category != .cardio, category != .other else { continue }
                let count = Double(exercise.sets.count)
                if let profile = ExerciseLibrary.profile(for: exercise.exerciseName), !profile.muscles.isEmpty {
                    // From the exercise library: biggest share per muscle group (1 = direct, 0.5 = secondary).
                    var share: [ExerciseCategory: Double] = [:]
                    for (muscle, value) in profile.muscles { share[muscle.category] = Swift.max(share[muscle.category] ?? 0, value) }
                    for (group, value) in share {
                        if value >= 1 { direct[group, default: 0] += count } else { secondary[group, default: 0] += count }
                    }
                } else {
                    direct[category, default: 0] += count
                    for other in secondaryMuscles(name: exercise.exerciseName, category: category) {
                        secondary[other, default: 0] += count
                    }
                }
            }
        }
        return ExerciseCategory.muscleGroups.map { muscle in
            let range = targetRange(muscle)
            return MuscleWeek(id: muscle, direct: direct[muscle] ?? 0, secondary: secondary[muscle] ?? 0,
                              low: range.low, high: range.high)
        }
    }

    /// Did you act on an accepted suggestion, and is it working?
    public static func followUp(_ suggestion: CoachSuggestion, logs: [WorkoutLog], now: Date = .now) -> SuggestionFollowUp {
        let since = logs.filter { $0.startedAt >= suggestion.acceptedAt && $0.startedAt <= now }
        let weeks = Swift.max(1, Int(now.timeIntervalSince(suggestion.acceptedAt) / (7 * 86_400)))
        let key = suggestion.exerciseKey

        // A weak-point tip ("muscle:chest"): weekly sets for that muscle since, vs before.
        if let key, key.hasPrefix("muscle:"), let muscle = ExerciseCategory(rawValue: String(key.dropFirst(7))) {
            let sets = since.flatMap(\.exercises).filter { ($0.category ?? ExerciseCategory.guess(from: $0.exerciseName)) == muscle }
                .reduce(0) { $0 + $1.sets.count }
            let elapsedWeeks = Swift.max(1, now.timeIntervalSince(suggestion.acceptedAt) / (7 * 86_400))
            let perWeek = Double(sets) / elapsedWeeks
            let base = suggestion.baselineSets ?? 0
            let done = perWeek >= base + 1.5
            return SuggestionFollowUp(suggestion: suggestion, done: done,
                                      status: String(format: "Accepted %d week%@ ago — %@: %.0f sets/week (was %.0f).",
                                                     weeks, weeks == 1 ? "" : "s", muscle.title, perWeek, base))
        }
        let matching = since.compactMap { workout in workout.exercises.first { key != nil && ExerciseLog.key(for: $0.exerciseName) == key } }
        let ageText = "Accepted \(weeks) week\(weeks == 1 ? "" : "s") ago"

        switch suggestion.kind {
        case .deload:
            let done = since.contains { $0.isDeload == true }
            return SuggestionFollowUp(suggestion: suggestion, done: done,
                                      status: done ? "\(ageText) — light session done." : "\(ageText) — no light session yet.")
        case .swap:
            let name = suggestion.exerciseName ?? ""
            let swapped = since.flatMap(\.exercises).contains { $0.swappedFromName == name }
                || (!since.isEmpty && matching.isEmpty)
            return SuggestionFollowUp(suggestion: suggestion, done: swapped,
                                      status: swapped ? "\(ageText) — you've switched it up." : "\(ageText) — still doing the same exercise.")
        case .addSet:
            guard !matching.isEmpty else {
                return SuggestionFollowUp(suggestion: suggestion, done: false, status: "\(ageText) — not trained since.")
            }
            let average = Double(matching.reduce(0) { $0 + $1.sets.count }) / Double(matching.count)
            let base = suggestion.baselineSets ?? 0
            let done = average > base + 0.5
            return SuggestionFollowUp(suggestion: suggestion, done: done,
                                      status: String(format: "%@ — %.1f sets/session (was %.1f).", ageText, average, base))
        case .other:
            guard !matching.isEmpty else {
                return SuggestionFollowUp(suggestion: suggestion, done: false, status: "\(ageText) — not trained since.")
            }
            if let base = suggestion.baselineStrength, base > 0 {
                let assisted = matching.first?.isAssisted ?? false
                let current = assisted ? (matching.compactMap(\.leastAssistanceKg).min() ?? base)
                                       : (matching.map(\.estimatedOneRepMaxKg).max() ?? base)
                let change = assisted ? (base - current) / base * 100 : (current / base - 1) * 100
                return SuggestionFollowUp(suggestion: suggestion, done: true,
                                          status: String(format: "%@ — %d session%@ since, strength %+.0f%%.", ageText,
                                                         matching.count, matching.count == 1 ? "" : "s", change))
            }
            return SuggestionFollowUp(suggestion: suggestion, done: true,
                                      status: "\(ageText) — \(matching.count) session\(matching.count == 1 ? "" : "s") since.")
        }
    }
}

// MARK: - History corrections

/// Running bests per exercise while re-marking PRs (top level: Swift doesn't allow a type
/// nested inside a function of a generic extension).
struct PRBests {
    var heaviest = 0.0
    var e1rm = 0.0
    var leastAssist: Double?
    var hasHistory = false
}

public extension Array where Element == WorkoutLog {
    /// Re-marks every set's PR flag from scratch, oldest first — after editing a past workout
    /// or adding a missed one. Same rules as during a workout (deload sessions never set PRs).
    /// MK29: a linked lift (Smith bench) shares its usual lift's records (bench), on that scale. Its first session set the
    /// conversion, so nothing in it is a record.
    func recomputingPRs(links: [String: LiftLink] = [:]) -> [WorkoutLog] {
        var bests: [String: PRBests] = [:]
        var converted = Set<String>()
        var updated: [UUID: WorkoutLog] = [:]
        // Same exercise under a new name (e.g. a machine was added): keep one history, like the live check.
        var aliases: [UUID: String] = [:]
        for var workout in self.sorted(by: { $0.startedAt < $1.startedAt }) {
            for e in workout.exercises.indices {
                var exercise = workout.exercises[e]
                let own = aliases[exercise.exerciseID] ?? ExerciseLog.key(for: exercise.exerciseName)
                aliases[exercise.exerciseID] = own
                let link = links[own]
                let key = link?.usualKey ?? own
                let scale = link?.ratio ?? 1
                let setsScale = link != nil && converted.insert(own).inserted
                var best = bests[key] ?? PRBests()
                let deload = workout.isDeload == true
                for s in exercise.sets.indices {
                    let set = exercise.sets[s]
                    var pr = false
                    if exercise.isCardio || set.outlier == true {
                        pr = false
                    } else if exercise.isAssisted {
                        if set.reps >= exercise.repMinAtTime {
                            if !deload, let least = best.leastAssist, set.weightKg < least - 0.001 { pr = true }
                            best.leastAssist = Swift.min(best.leastAssist ?? set.weightKg, set.weightKg)
                        }
                    } else if set.reps > 0, set.weightKg > 0 {
                        let weight = set.weightKg / scale, strength = set.estimatedOneRepMaxKg / scale
                        if !deload, !setsScale, best.hasHistory, weight > best.heaviest + 0.001 || strength > best.e1rm + 0.001 {
                            pr = true
                        }
                        best.heaviest = Swift.max(best.heaviest, weight)
                        best.e1rm = Swift.max(best.e1rm, strength)
                    }
                    exercise.sets[s].isPR = pr ? true : nil
                }
                if !exercise.sets.isEmpty { best.hasHistory = true }
                bests[key] = best
                workout.exercises[e] = exercise
            }
            updated[workout.id] = workout
        }
        return self.map { updated[$0.id] ?? $0 }
    }
}

// MARK: - MK24.4: "Going out?"

/// A day's session skipped for a night out, or moved to another day the same week (Sunday at the latest).
public struct SessionMove: Codable, Equatable {
    /// The day the session was on (start of day).
    public var day: Date
    /// The day it moved to; nil = skipped (taken off that week's goal).
    public var movedTo: Date?
    /// Fixed split: what it trains, so the new day knows what to do.
    public var slot: FixedSplit.Slot?
    /// The routine, so Plan week shows it and Undo can put it back.
    public var routineID: UUID?

    public init(day: Date, movedTo: Date? = nil, slot: FixedSplit.Slot? = nil, routineID: UUID? = nil) {
        self.day = day
        self.movedTo = movedTo
        self.slot = slot
        self.routineID = routineID
    }

    public var skipped: Bool { movedTo == nil }
}

/// MK24.5: the suggestion for a session you'd miss on a night out.
public struct NightOutAdvice: Equatable {
    public enum Action: Equatable {
        case move(Date)
        case skip
    }
    public var action: Action
    public var why: String

    public init(action: Action, why: String) {
        self.action = action
        self.why = why
    }

    /// The closest free day before the night, else the first one after it; nowhere free: skip.
    public static func closest(for date: Date, targets: [Date], calendar: Calendar = .current) -> NightOutAdvice {
        let night = calendar.startOfDay(for: date)
        func name(_ day: Date) -> String {
            calendar.isDateInToday(day) ? "Today" : calendar.weekdaySymbols[calendar.component(.weekday, from: day) - 1]
        }
        if let before = targets.filter({ $0 < night }).max() {
            return NightOutAdvice(action: .move(before), why: "\(name(before)) is the closest free day before the night out.")
        }
        if let after = targets.filter({ $0 > night }).min() {
            return NightOutAdvice(action: .move(after), why: "\(name(after)) is the first free day after it, and Sunday's the latest.")
        }
        return NightOutAdvice(action: .skip, why: "There's no free day left that week (Sunday is the latest, so Monday stays fresh). "
                              + "Skipping takes it off the week's goal.")
    }
}

// MARK: - MK20: fixed-day split

/// MK27 (six days, home gym): Mon chest + side delts · Tue back + rear delts · Wed heavy legs · Thu rest (legs if
/// Wednesday was missed, or Friday's chest, then Friday off) · Fri chest · Sat back · Sun light legs (single-leg,
/// ankle, no jumping). Chest and back days end with one abs exercise; the weekend sessions with a 10–20 min run.
/// Missed Mon/Tue sessions are skipped, never shifted: Friday / Saturday get the extra set.
public enum FixedSplit {
    public enum Slot: String, Codable, CaseIterable {
        /// MK27: `legsLight` is Sunday's single-leg and ankle day (a legs routine with "light" in its name).
        case chest, back, legs, legsLight
        public var title: String {
            switch self {
            case .chest: return "Chest + side delts"
            case .back: return "Back + rear delts"
            case .legs: return "Legs"
            case .legsLight: return "Legs (light)"
            }
        }
        /// MK29.2: how your coach says it.
        public var dayName: String {
            switch self {
            case .chest: return "Chest day"
            case .back: return "Back day"
            case .legs: return "Leg day"
            case .legsLight: return "Light leg day"
            }
        }
        public var isLegs: Bool { self == .legs || self == .legsLight }
    }
    public struct Day: Equatable {
        public enum Kind: Equatable { case train(Slot), rest }
        public var kind: Kind
        public var title: String
        public var notes: [String] = []
        /// The muscle's other session this week was missed: +1 set on the main lifts, last sets to failure.
        public var compensate = false
        /// MK24.4: a session moved onto a rest day ("Going out?"): one set fewer on every exercise.
        public var lighter = false
        /// MK25.2: basketball is planned later today or tomorrow: an easier session, light on arms and shoulders.
        public var beforeBasketball = false
        /// MK29.2: not the usual session; the last of `notes` says how and why.
        public var isChanged: Bool { compensate || lighter || beforeBasketball }
    }

    /// Friday's 25-min micro chest session, offered up to MK24. Old ones in your history still count as chest.
    public static let microChestID = UUID(uuidString: "5F117000-0000-4000-8000-000000000001")!

    /// Which slot a routine trains: the category most of its exercises belong to (MK27: a legs routine named
    /// "… light …" is Sunday's light legs).
    public static func slot(of routine: WorkoutRoutine) -> Slot? {
        if routine.id == microChestID { return .chest }
        let slot = categorySlot(of: routine)
        return slot == .legs && routine.name.lowercased().contains("light") ? .legsLight : slot
    }

    /// MK27.1: the routine for a slot on a day. With numbered routines ("Chest 1", "Chest 2"), the week's first chest /
    /// back day (Mon / Tue) gets 1 and the later one (Thursday on: Fri / Sat, or a session moved to Thursday) gets 2.
    /// No match: the first routine for the slot, as before.
    public static func routine(_ slot: Slot, on date: Date, from routines: [WorkoutRoutine], calendar: Calendar = .current) -> WorkoutRoutine? {
        let matching = routines.filter { !$0.exercises.isEmpty && self.slot(of: $0) == slot }
        let number = splitDay(date, calendar: calendar) >= 4 ? "2" : "1"
        return matching.first { $0.name.trimmingCharacters(in: .whitespaces).hasSuffix(" " + number) } ?? matching.first
    }

    private static func categorySlot(of routine: WorkoutRoutine) -> Slot? {
        var counts: [Slot: Int] = [:]
        for item in routine.exercises {
            switch item.exercise.category {
            case .chest: counts[.chest, default: 0] += 1
            case .back: counts[.back, default: 0] += 1
            case .legs, .calves: counts[.legs, default: 0] += 1
            default: break
            }
        }
        return counts.max { $0.value == $1.value ? $0.key.rawValue > $1.key.rawValue : $0.value < $1.value }?.key
    }

    /// The slot planned for a weekday (1 = Sunday … 7 = Saturday). MK27: Mon chest, Tue back, Wed legs, Fri chest,
    /// Sat back, Sun light legs; Thursday (rest, or the legs make-up) has none.
    public static func plannedSlot(weekday: Int) -> Slot? {
        [2: .chest, 3: .back, 4: .legs, 6: .chest, 7: .back, 1: .legsLight][weekday]
    }

    /// MK26: the day's place in Splitday's week: 1 = Monday … 7 = Sunday.
    static func splitDay(_ date: Date, calendar: Calendar) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7 + 1
    }

    /// The day's plan from what you've trained this week (MK26: Monday-start week).
    /// MK24.4: `moves` are "Going out?" changes: a session skipped or moved to another day.
    /// MK24.5: `now` when looking at a day ahead: a Thursday before Wednesday is over stays a buffer day
    /// (Wednesday's legs are still to come), instead of reading as "Wednesday missed" (MK26 days).
    /// MK25.2: `basketball` is the days basketball is planned (Plan week). With basketball later that day or the
    /// next day, no legs, heavy or light (that day becomes rest; Thursday can still pick Wednesday's up) and any other session
    /// is the easier one (`easierBeforeBasketball`), without the extra compensation set.
    /// MK29.2: `rested` off (a short night), no compensation set either.
    public static func day(_ date: Date, done: [(date: Date, slot: Slot)], moves: [SessionMove] = [],
                           now: Date? = nil, basketball: [Date] = [], rested: Bool = true, calendar: Calendar = .current) -> Day {
        let today = calendar.startOfDay(for: date)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let hoops = basketball.first { calendar.isDate($0, inSameDayAs: today) || calendar.isDate($0, inSameDayAs: tomorrow) }
        var day = plannedDay(date, done: done, moves: moves, now: now, makeUp: rested && hoops == nil, calendar: calendar)
        guard case .train(let slot) = day.kind, let hoops else { return day }
        let when = calendar.isDate(hoops, inSameDayAs: today) ? "later today" : "tomorrow"
        if slot.isLegs, !done.contains(where: { $0.slot == slot && calendar.isDate($0.date, inSameDayAs: today) }) {
            return Day(kind: .rest, title: "No legs before basketball",
                       notes: ["Basketball \(when), so no leg day today: legs stay fresh for the court."])
        }
        day.beforeBasketball = true
        return day.with("Basketball \(when): an easier session, no arm or shoulder isolation work and one set less for every muscle.")
    }

    static func plannedDay(_ date: Date, done: [(date: Date, slot: Slot)], moves: [SessionMove],
                           now: Date?, makeUp: Bool, calendar: Calendar) -> Day {
        let today = calendar.startOfDay(for: date)
        let weekday = splitDay(date, calendar: calendar)   // MK26: 1 = Monday … 7 = Sunday
        func name(_ day: Date) -> String { calendar.weekdaySymbols[calendar.component(.weekday, from: day) - 1] }
        if let move = moves.last(where: { calendar.isDate($0.day, inSameDayAs: today) }) {
            if let target = move.movedTo {
                return Day(kind: .rest, title: "Going out: moved to \(name(target))",
                           notes: ["Today's session is on \(name(target)) instead, one set less for every muscle. Enjoy the night."])
            }
            return Day(kind: .rest, title: "Going out: no gym today",
                       notes: ["Skipped for a night out and taken off this week's goal. The rest of the week stays as planned."])
        }
        if let incoming = moves.last(where: { $0.movedTo.map { calendar.isDate($0, inSameDayAs: today) } ?? false }),
           let slot = incoming.slot {
            var day = Day(kind: .train(slot), title: "\(slot.title) (from \(name(incoming.day)))",
                          notes: ["Moved from \(name(incoming.day)) because you're going out. Lighter: one set less for every muscle, "
                                  + "off its last exercise, so the main lifts keep their sets."])
            day.lighter = true
            return day
        }
        let monday = calendar.date(byAdding: .day, value: 1 - weekday, to: today) ?? today
        let week = done.filter { $0.date >= monday && $0.date < today.addingTimeInterval(86_400) }
        func did(_ slot: Slot, before: Date = today) -> Bool { week.contains { $0.slot == slot && $0.date < before } }
        func didToday(_ slot: Slot) -> Bool { week.contains { $0.slot == slot && calendar.isDate($0.date, inSameDayAs: today) } }
        let thursday = calendar.date(byAdding: .day, value: 3, to: monday) ?? today
        let chestOnThursday = week.contains { $0.slot == .chest && calendar.isDate($0.date, inSameDayAs: thursday) }
        let weekend = "Weekend: a longer session, finished with a 10–20 min run."

        switch weekday {
        case 1:
            // MK29: no list of exercises here: it named ones you'd long replaced. The coach's brief reads the routine itself.
            return Day(kind: .train(.chest), title: "Chest + side delts", notes: ["One abs exercise to finish."])
        case 2:
            return Day(kind: .train(.back), title: "Back + rear delts", notes: ["One abs exercise to finish."])
        case 3:
            return Day(kind: .train(.legs), title: "Legs (heavy)", notes: ["The week's strength day for legs. Sunday is the light one."])
        case 4:
            let wednesday = calendar.date(byAdding: .day, value: 2, to: monday) ?? today
            // Wednesday's legs skipped (or moved) for a night out: no make-up, Thursday stays a rest day.
            if !did(.legs), let out = moves.last(where: { calendar.isDate($0.day, inSameDayAs: wednesday) }) {
                return Day(kind: .rest, title: "Rest day",
                           notes: [out.movedTo.map { "Wednesday's legs moved to \(name($0)). Rest today." }
                                   ?? "Wednesday's legs were skipped for a night out, so no make-up today. Rest."])
            }
            // Looking ahead from Wednesday or earlier: the legs are still to come.
            let legsStillToCome = now.map { calendar.startOfDay(for: $0) <= wednesday } ?? false
            guard did(.legs) || legsStillToCome else {
                return Day(kind: .train(.legs), title: "Legs (moved from Wednesday)", notes: ["Wednesday was missed, so legs move here."])
            }
            if didToday(.chest) { return Day(kind: .train(.chest), title: "Chest + side delts", notes: ["Friday's chest, done today: Friday's your rest day."]) }
            return Day(kind: .rest, title: "Rest day", notes: ["Rest, or do Friday's chest today and take Friday off instead."])
        case 5:
            if chestOnThursday {
                return Day(kind: .rest, title: "Rest day", notes: ["Chest was done Thursday, so today's your rest day."])
            }
            let missedMonday = makeUp && !did(.chest)
            return Day(kind: .train(.chest), title: "Chest + side delts", notes: ["One abs exercise to finish."], compensate: missedMonday)
                .with(missedMonday ? "Monday's chest was missed: +1 set on the main presses, last set of each exercise to failure (0 RIR)." : nil)
        case 6:
            let missedTuesday = makeUp && !did(.back)
            var day = Day(kind: .train(.back), title: "Back + rear delts", notes: [weekend, "One abs exercise to finish."], compensate: missedTuesday)
            if missedTuesday { day = day.with("Tuesday's back was missed: +1 set on the main pulls, last set of each exercise to failure (0 RIR).") }
            return day
        default:
            return Day(kind: .train(.legsLight), title: "Legs (light)",
                       notes: ["Single-leg strength and ankle stability, barefoot. Up fast, down slow. No jumping.", weekend])
        }
    }

    /// MK24.4: the days this week a session can move to: from today on, Sunday at the latest (MK26: the week runs
    /// Monday to Sunday), and free — no session of their own (MK27: Thursday, once Wednesday's legs are done or
    /// still to come). Not a day that already holds a moved session, or one you've already trained on.
    /// MK24.5: nor another night out: a day whose own session was skipped or moved is a night out too.
    public static func moveTargets(for day: Date, now: Date, done: [(date: Date, slot: Slot)], moves: [SessionMove],
                                   calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        let source = calendar.startOfDay(for: day)
        let monday = calendar.monday(of: source)
        guard let sunday = calendar.date(byAdding: .day, value: 6, to: monday) else { return [] }
        var targets: [Date] = []
        var cursor = max(today, monday)
        while cursor <= sunday {
            let candidate = cursor
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? sunday.addingTimeInterval(86_400)
            guard !calendar.isDate(candidate, inSameDayAs: source),
                  !moves.contains(where: { $0.movedTo.map { calendar.isDate($0, inSameDayAs: candidate) } ?? false }),
                  !done.contains(where: { calendar.isDate($0.date, inSameDayAs: candidate) }) else { continue }
            if moves.contains(where: { calendar.isDate($0.day, inSameDayAs: candidate) }) {
                continue   // MK24.5: going out that night too
            }
            let weekday = calendar.component(.weekday, from: candidate)
            guard plannedSlot(weekday: weekday) == nil else { continue }
            if weekday == 5 {
                // Thursday holds Wednesday's legs if they were missed (known once Wednesday is over).
                let wednesday = calendar.date(byAdding: .day, value: -1, to: candidate) ?? candidate
                let legsDone = done.contains { $0.slot == .legs && $0.date >= monday && $0.date < candidate }
                let wednesdayOut = moves.contains { calendar.isDate($0.day, inSameDayAs: wednesday) }   // MK24.5
                if wednesday < today && !legsDone && !wednesdayOut { continue }
            }
            targets.append(candidate)
        }
        return targets
    }

    /// MK24.5: a session moved for a night out: one set less for every muscle it trains (chest, side delts,
    /// triceps…), taken off the last exercise for that muscle that has 2+ sets, so the main lifts keep their sets
    /// and keep progressing. (MK24.4 took a set off every exercise.) Cardio is untouched.
    /// MK29.2: also before basketball and on too little rest; `because` is what the exercise's note says.
    public static func lighter(_ routine: WorkoutRoutine, because: String = "moved for a night out") -> WorkoutRoutine {
        var copy = routine
        for group in muscleGroups(routine) {
            guard let index = group.indices.last(where: { copy.exercises[$0].exercise.defaultSets >= 2 }) else { continue }
            copy.exercises[index].exercise.defaultSets -= 1
            // Swapped to one of its alternatives on the day: still one set less.
            copy.exercises[index].exercise.alternatives = copy.exercises[index].exercise.alternatives?.map { alternative in
                var lighter = alternative
                lighter.defaultSets = max(1, alternative.defaultSets - 1)
                return lighter
            }
            copy.exercises[index].exercise.notes = joined(copy.exercises[index].exercise.notes,
                                                          "One set less today (\(group.title.lowercased())): \(because).")
        }
        return copy
    }

    /// MK24.5: what `lighter` changes, muscle by muscle ("Chest 9 → 8 sets").
    public struct SetChange: Equatable {
        public var muscle: String
        public var before: Int
        public var after: Int
    }

    public static func lighterChanges(_ routine: WorkoutRoutine) -> [SetChange] {
        let light = lighter(routine)
        return muscleGroups(routine).map { group in
            SetChange(muscle: group.title,
                      before: group.indices.reduce(0) { $0 + routine.exercises[$1].exercise.defaultSets },
                      after: group.indices.reduce(0) { $0 + light.exercises[$1].exercise.defaultSets })
        }
    }

    /// MK24.5: an exercise's main muscle: the one it works most directly (ties go by the Muscle list), from the
    /// exercise library, or its category when the name isn't known. nil for cardio and unrecognised exercises.
    public static func mainMuscle(of exercise: ExerciseDefinition) -> Muscle? {
        guard !exercise.isCardio else { return nil }
        let muscles = ExerciseLibrary.muscles(for: exercise.name, category: exercise.category)
        var best: (muscle: Muscle, share: Double)?
        for muscle in Muscle.allCases {
            let share = muscles[muscle] ?? 0
            if share > (best?.share ?? 0) { best = (muscle, share) }
        }
        return best?.muscle
    }

    /// The routine's lifts grouped by main muscle, in routine order (an unrecognised exercise is its own group).
    static func muscleGroups(_ routine: WorkoutRoutine) -> [(title: String, indices: [Int])] {
        let ordered = routine.exercises.indices.sorted {
            (routine.exercises[$0].order, $0) < (routine.exercises[$1].order, $1)
        }
        var groups: [(title: String, indices: [Int])] = []
        for index in ordered {
            let exercise = routine.exercises[index].exercise
            guard !exercise.isCardio else { continue }
            let title = mainMuscle(of: exercise)?.title ?? exercise.name
            if let at = groups.firstIndex(where: { $0.title == title }) {
                groups[at].indices.append(index)
            } else {
                groups.append((title, [index]))
            }
        }
        return groups
    }

    /// MK24.5: what to do with a session you'd miss for a night out (`targets` from moveTargets).
    /// MK27: Monday's chest and Tuesday's back are skipped: Friday / Saturday make up for them with an extra set, as
    /// for any missed Monday or Tuesday. Sunday's light legs are skipped too (Wednesday's heavy legs carry the week).
    /// Wednesday's legs move to Thursday (the make-up day); anything else to Thursday, the rest day, when it's free;
    /// otherwise the closest free day before the night, then after it. Nowhere free: skip.
    public static func nightOutAdvice(for date: Date, targets: [Date], calendar: Calendar = .current) -> NightOutAdvice {
        let weekday = calendar.component(.weekday, from: date)
        func label(_ day: Date, _ name: String) -> String { calendar.isDateInToday(day) ? "Today" : name }
        switch weekday {
        case 2:
            return NightOutAdvice(action: .skip, why: "Friday's chest day makes up for it with an extra set on the main presses, "
                                  + "like any missed Monday.")
        case 3:
            return NightOutAdvice(action: .skip, why: "Saturday's back day makes up for it with an extra set on the main pulls, "
                                  + "like any missed Tuesday.")
        case 1:
            return NightOutAdvice(action: .skip, why: "It's the light legs day: skip it, Wednesday's heavy legs carry the week.")
        default:
            if let thursday = targets.first(where: { calendar.component(.weekday, from: $0) == 5 }) {
                let why: String
                switch weekday {
                case 4: why = "\(label(thursday, "Thursday")) is the legs make-up day anyway."
                case 6: why = "\(label(thursday, "Thursday")) is your rest day, the day before the night out: swap them."
                default: why = "\(label(thursday, "Thursday")) is the free day that week."
                }
                return NightOutAdvice(action: .move(thursday), why: why)
            }
        }
        return NightOutAdvice.closest(for: date, targets: targets, calendar: calendar)
    }

    /// MK25: the abs session, its own session on a rest day (MK27: Thursday). Doesn't count toward the week's
    /// gym sessions; it's the lock-in's weekly abs. (Same id as MK24.4's Sunday light session, which it replaces.)
    public static let absSessionID = UUID(uuidString: "5F117000-0000-4000-8000-000000000002")!
    public static var absSession: WorkoutRoutine {
        func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "5F117000-0000-4000-8000-%012d", 100 + n)) ?? UUID() }
        func core(_ n: Int, _ name: String, sets: Int, _ low: Int, _ high: Int, increment: Double) -> RoutineExercise {
            RoutineExercise(id: id(10 + n),
                            exercise: ExerciseDefinition(id: id(n), name: name, category: .core, repMin: low, repMax: high,
                                                         defaultSets: sets, restSeconds: 60, weightIncrementKg: increment),
                            order: n)
        }
        return WorkoutRoutine(id: absSessionID, name: "Abs session", exercises: [
            core(1, "Hanging Leg Raise", sets: 3, 10, 15, increment: 0),
            core(2, "Cable Crunch", sets: 3, 10, 20, increment: 2.5),
            core(3, "Plank (seconds)", sets: 3, 30, 60, increment: 0)
        ])
    }

    /// MK25.2: the session before basketball: no arm or shoulder isolation work (biceps, triceps, delts), then one set
    /// less for every muscle left. An all-arms routine just gets the lighter version.
    public static func easierBeforeBasketball(_ routine: WorkoutRoutine) -> WorkoutRoutine {
        let armsAndShoulders: Set<Muscle> = [.biceps, .triceps, .frontDelts, .sideDelts, .rearDelts]
        var copy = routine
        copy.exercises.removeAll { item in mainMuscle(of: item.exercise).map(armsAndShoulders.contains) ?? false }
        return lighter(copy.exercises.contains { !$0.exercise.isCardio } ? copy : routine, because: "basketball's next")
    }

    /// MK25: Saturday and Sunday: a longer session, finished with a 10–20 min run (unless it already has cardio).
    public static func withWeekendRun(_ routine: WorkoutRoutine) -> WorkoutRoutine {
        guard !routine.exercises.contains(where: { $0.exercise.isCardio }) else { return routine }
        var copy = routine
        let run = ExerciseDefinition(id: UUID(uuidString: "5F117000-0000-4000-8000-000000000105")!, name: "Treadmill Run", category: .cardio,
                                     repMin: 1, repMax: 1, defaultSets: 1, restSeconds: 0, weightIncrementKg: 0,
                                     notes: "10–20 min to finish the weekend session.", targetMinutes: 15)
        copy.exercises.append(RoutineExercise(id: UUID(uuidString: "5F117000-0000-4000-8000-000000000115")!, exercise: run,
                                              order: (copy.exercises.map(\.order).max() ?? 0) + 1))
        return copy
    }

    /// MK27: chest and back days end with one abs exercise, unless the routine has one: hanging leg raises after
    /// chest, cable crunches after back (the grip's done by then).
    public static func withAbs(_ routine: WorkoutRoutine, slot: Slot) -> WorkoutRoutine {
        guard slot == .chest || slot == .back, !routine.exercises.contains(where: { $0.exercise.category == .core }) else { return routine }
        let chest = slot == .chest
        let abs = ExerciseDefinition(id: UUID(uuidString: chest ? "5F117000-0000-4000-8000-000000000106" : "5F117000-0000-4000-8000-000000000107")!,
                                     name: chest ? "Hanging Leg Raise" : "Cable Crunch", category: .core,
                                     repMin: 10, repMax: chest ? 15 : 20, defaultSets: 3, restSeconds: 60, weightIncrementKg: chest ? 0 : 2.5,
                                     notes: chest ? "Off the pull-up bar. No swinging: curl the hips up." : "Rope on the high cable. Round the spine, ribs to hips.")
        var copy = routine
        let lastLift = copy.exercises.filter { !$0.exercise.isCardio }.map(\.order).max() ?? 0
        // Before any cardio already in the routine.
        for index in copy.exercises.indices where copy.exercises[index].order > lastLift { copy.exercises[index].order += 1 }
        copy.exercises.append(RoutineExercise(id: UUID(uuidString: chest ? "5F117000-0000-4000-8000-000000000116" : "5F117000-0000-4000-8000-000000000117")!,
                                              exercise: abs, order: lastLift + 1))
        copy.exercises.sort { $0.order < $1.order }
        return copy
    }

    /// The other session was missed: +1 set on the first two lifts for this slot, last set of every lift to failure.
    public static func compensated(_ routine: WorkoutRoutine, slot: Slot) -> WorkoutRoutine {
        var copy = routine
        let main: ExerciseCategory = slot == .chest ? .chest : slot == .back ? .back : .legs
        let primary = copy.exercises.indices.filter { copy.exercises[$0].exercise.category == main }.prefix(2)
        for index in copy.exercises.indices where !copy.exercises[index].exercise.isCardio {
            if primary.contains(index) { copy.exercises[index].exercise.defaultSets += 1 }
            copy.exercises[index].exercise.lastSetToFailure = true
            copy.exercises[index].exercise.notes = joined(copy.exercises[index].exercise.notes, "Only session this week: last set to failure (0 RIR).")
        }
        return copy
    }

    private static func joined(_ a: String?, _ b: String) -> String {
        guard let a, !a.isEmpty else { return b }
        return a + "\n" + b
    }
}

private extension FixedSplit.Day {
    func with(_ note: String?) -> FixedSplit.Day {
        var copy = self
        if let note { copy.notes.append(note) }
        return copy
    }
}
