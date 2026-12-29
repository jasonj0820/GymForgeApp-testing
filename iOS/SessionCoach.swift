import Foundation

/// Builds the session preview for a routine: today's targets (exactly what the workout
/// will prefill, including program phase and deload), last time, trend and coaching
/// written in your coach style.
struct SessionPlan {
    /// MK29: the coach's brief: what day it is and what's different about it (MK29.2: first), today's main lift, what else
    /// goes up, how hard to push.
    var brief: [String]
    var totalSets: Int
    /// MK29.2: the full session's, when too little rest took some off.
    var allSets: Int? = nil
    var exercises: [ExercisePreview]
    var isDeload: Bool
    var phaseName: String?
}

struct ExercisePreview: Identifiable {
    enum Trend {
        case new, improving, flat, declining, steady

        var label: String {
            switch self {
            case .new: return "New"
            case .improving: return "Improving"
            case .flat: return "Flat"
            case .declining: return "Down"
            case .steady: return "Steady"
            }
        }
        var symbol: String {
            switch self {
            case .new: return "sparkles"
            case .improving: return "arrow.up.right"
            case .flat: return "arrow.right"
            case .declining: return "arrow.down.right"
            case .steady: return "equal"
            }
        }
    }

    let id: UUID
    let exercise: ExerciseDefinition
    let supersetLabel: String?
    let targetTitle: String
    let targetDetail: String?
    let lastTime: String?
    let lastDate: Date?
    let trend: Trend
    let hadPR: Bool
    let coaching: [String]
    let formCues: [String]
    let swaps: [String]
    /// Today's target for each set ("80 kg × 10 · 10 · 9") and why.
    var setPlanText: String? = nil
    var planReason: String? = nil
    /// Heavier than last time (or less help).
    var goesUp = false
    /// "45 kg"
    var load = ""
}

/// MK29.2: what's on screen between Start and the workout.
struct StartBrief {
    let routine: WorkoutRoutine
    let light: Bool
    let plan: SessionPlan
}

enum SessionCoach {
    /// `dayName`: "Chest day" (nil: the routine's name). `change`: why the split made it another session than usual.
    /// `shortRest`: what rest was short, when that took a set off every muscle.
    static func plan(
        for routine: WorkoutRoutine,
        logs: [WorkoutLog],
        profile: UserProfile,
        readiness: Readiness?,
        light: Bool = false,
        dayName: String? = nil,
        change: String? = nil,
        shortRest: String? = nil,
        notes: [String] = [],
        equivalents: [String: Double] = [:],
        now: Date = .now
    ) -> SessionPlan {
        // The same adjusted routine the workout will use (phase rep ranges, deload sets/weights, home machines' kg).
        var state = ActiveWorkoutState.start(routine: routine, profile: profile, light: light, now: now)
        state.setEquivalents(equivalents)
        let style = profile.coachStyle
        let deload = state.isDeload == true

        var previews: [ExercisePreview] = []
        var totalSets = 0

        for (index, item) in state.routine.exercises.enumerated() {
            let exercise = item.exercise
            let history = logs.history(for: exercise).filter { $0.date < now }
            // MK29: what the workout aims from: a light or run-down session isn't "last time" here either.
            let previous = logs.previousLog(for: exercise, before: now)
            let ratio = state.equivalentRatio(for: exercise)
            func here(_ kg: Double) -> String {
                GFFormat.kg(ratio.map { ActiveWorkoutState.hereKg(kg, ratio: $0, step: exercise.weightIncrementKg) } ?? kg)
            }
            let recommendation = ProgressionEngine.recommendation(for: exercise, previous: previous, now: now)
            var goesUp = false
            let prefill = state.prefill(for: item, logs: logs)
            let setPlan = state.setPlan(for: item, logs: logs)

            // Target
            let title: String
            var detail: String?
            var lines: [String] = []
            if exercise.isCardio {
                title = "\(exercise.cardioMinutes) min"
                detail = recommendation.message
                lines.append(line(.cardio, style))
            } else {
                let sets = exercise.defaultSets
                totalSets += sets
                let range = "\(exercise.repMin)–\(exercise.repMax) reps"
                if exercise.isBodyweight, prefill.weightKg <= 0 {
                    title = "\(sets) × \(range)"
                    lines.append(setPlan.reason)   // MK29: it said "find a weight", every time
                } else if previous == nil || prefill.weightKg <= 0 {
                    title = "\(sets) × \(range)"
                    detail = "Pick a weight you can control for \(exercise.repMax) reps."
                    lines.append(line(.first(repMin: exercise.repMin, repMax: exercise.repMax), style))
                } else {
                    let kg = GFFormat.kg(prefill.weightKg)
                    title = "\(sets) × \(kg) kg\(exercise.isAssisted ? " assist" : "") · \(range)"
                    switch recommendation.action {
                    case .increaseWeight:
                        goesUp = !deload
                        detail = "Up from \(here(previous?.bestWeightKg ?? 0)) kg"
                        lines.append(line(.progress(kg: kg, repMin: exercise.repMin), style))
                    case .reduceWeight:
                        detail = "Down from \(here(previous?.bestWeightKg ?? 0)) kg"
                        lines.append(line(.reduce(kg: kg, repMin: exercise.repMin), style))
                    case .keepWeight(let target):
                        let last = previous?.totalReps ?? 0
                        if let done = previous?.counted.count, done != sets {
                            // MK29.3: 3 sets on Back Day, 4 on Back 1: the totals don't compare.
                            lines.append("Same \(kg) kg as last time, on \(sets) set\(sets == 1 ? "" : "s") instead of \(done).")
                        } else {
                            detail = "Beat \(last) total reps"
                            lines.append(line(.keep(kg: kg, target: target, last: last), style))
                        }
                    case .noHistory, .cardio:
                        detail = nil
                    }
                    if exercise.isAssisted {
                        // Assisted: the weight is help — less is harder. Use the plain progression message.
                        let was = previous?.leastAssistanceKg.map { GFFormat.kg($0) } ?? "?"
                        switch recommendation.action {
                        case .increaseWeight: detail = "Less assistance (was \(was) kg) — harder"
                        case .reduceWeight: detail = "More assistance (was \(was) kg)"
                        default: break
                        }
                    }
                    // MK29: the style lines are for the everyday cases. A new rep range, a set that felt easy or a few weeks off
                    // has its own reason ("you earned it" isn't it).
                    let everyday = recommendation.title.hasPrefix("Keep ") || ["Ready to progress", "Weight may be too heavy"].contains(recommendation.title)
                    if exercise.isAssisted || !everyday { lines = [recommendation.message] }
                    if deload {
                        detail = exercise.isAssisted ? "Deload: more assistance, one less set" : "Deload: lighter, one less set"
                        lines = []   // MK29.3: "time to move up" was under it
                    }
                }
            }

            // Extra coaching from recent history (at most two more lines).
            var extras: [String] = []
            let direction = trend(of: history.map(\.log), exercise: exercise)
            if !exercise.isCardio {
                if let previous, previous.sets.count >= 3,
                   let first = previous.sets.first?.reps, let last = previous.sets.last?.reps,
                   first > 0, Double(last) <= Double(first) * 0.7 {
                    extras.append(line(.dropOff(first: first, last: last, rest: exercise.restSeconds), style))
                }
                if previous?.hasPR == true {
                    extras.append(line(.prLast, style))
                } else if direction == .improving, let pct = improvement(history.map(\.log)) {
                    extras.append(line(.improving(percent: pct), style))
                }
            }
            if !deload { lines.append(contentsOf: extras.prefix(2)) }

            previews.append(ExercisePreview(
                id: item.id,
                exercise: exercise,
                supersetLabel: state.supersetLabel(for: index),
                targetTitle: title,
                targetDetail: detail,
                lastTime: history.last.map { lastTimeText($0.log) },
                lastDate: history.last?.date,
                trend: direction,
                hadPR: history.last?.log.hasPR == true,
                coaching: lines,
                formCues: FormCues.cues(for: exercise),
                swaps: exercise.alternativeList.map(\.name),
                setPlanText: exercise.isCardio || setPlan.targets.isEmpty ? nil : setPlan.compactText(for: exercise),
                planReason: exercise.isCardio ? nil : setPlan.reason,
                goesUp: goesUp,
                load: exercise.formatLoad(prefill.weightKg)
            ))
        }

        let opening = opener(state, sets: totalSets, change: change, shortRest: shortRest, sleep: readiness?.sleepHours, style: style)
        return SessionPlan(
            brief: ["\(dayName ?? routine.name). \(opening)"] + brief(previews, state: state, notes: notes),
            totalSets: totalSets,
            exercises: previews,
            isDeload: deload,
            phaseName: state.phaseName
        )
    }

    /// MK29.2: the first thing your coach says: had enough rest or not, and what that (or the week) changes today.
    private static func opener(_ state: ActiveWorkoutState, sets: Int, change: String?, shortRest: String?, sleep: Double?, style: CoachStyle) -> String {
        if state.deload { return "Light on purpose: one set less per exercise and about 10% lighter. It won't affect your progression." }
        if let change { return change }
        if let shortRest { return "Not enough rest: \(shortRest). " + line(.shortRest, style) }
        guard sets > 0 else { return "Cardio only." }
        guard let sleep, sleep >= 7 else { return "All \(sets) sets today." }
        return String(format: "%.1f h sleep, so all \(sets) sets today.", sleep)
    }

    /// MK29: what a coach would tell you before you start, most useful first.
    private static func brief(_ previews: [ExercisePreview], state: ActiveWorkoutState, notes: [String]) -> [String] {
        var lines: [String] = []
        let lifts = previews.filter { !$0.exercise.isCardio }
        if !state.deload, let main = lifts.first(where: \.goesUp)
            ?? lifts.first(where: { ExerciseLibrary.profile(for: $0.exercise.name)?.kind == .compound }) ?? lifts.first,
           let words = main.coaching.first {
            lines.append("\(main.exercise.name): \(words)")
            let others = lifts.filter { $0.goesUp && $0.id != main.id }
            if !others.isEmpty { lines.append("Also going up: " + others.map { "\($0.exercise.name) \($0.load)" }.joined(separator: ", ") + ".") }
        }
        lines += notes
        if !state.deload, let rir = state.targetRIR, !lifts.isEmpty {
            lines.append("Stop each set with \(EffortTarget.text(rir))" + (state.blockLabel.map { " (\($0.lowercased()))" } ?? "") + ".")
        }
        return lines
    }

    // MARK: - History analysis

    static func lastTimeText(_ log: ExerciseLog) -> String {
        if log.isCardio {
            var text = GFFormat.minutes(log.totalDurationSeconds)
            if log.totalDistanceKm > 0 { text += " · \(GFFormat.km(log.totalDistanceKm)) km" }
            return text
        }
        let sets = log.sets.map { "\(GFFormat.kg($0.shownWeightKg))×\($0.reps)" }
        // Collapse "60×10, 60×10, 60×10" into "60×10 ×3".
        if let first = sets.first, sets.allSatisfy({ $0 == first }), sets.count > 1 {
            return "\(first) kg  ×\(sets.count) sets"
        }
        return sets.joined(separator: "  ·  ") + " kg"
    }

    static func trend(of logs: [ExerciseLog], exercise: ExerciseDefinition) -> ExercisePreview.Trend {
        if exercise.isCardio {
            let cardio = logs.filter { $0.totalDurationSeconds > 0 }
            guard cardio.count >= 2 else { return .new }
            let a = cardio[cardio.count - 2].totalDurationSeconds, b = cardio.last!.totalDurationSeconds
            return b > a * 1.02 ? .improving : (b < a * 0.9 ? .declining : .steady)
        }
        let recent = Array(strengths(logs).suffix(4))
        guard recent.count >= 2, let latest = recent.last else { return .new }
        let earlierBest = recent.dropLast().max() ?? latest
        if latest > earlierBest * 1.01 { return .improving }
        if latest < earlierBest * 0.93 { return .declining }
        // Three or more sessions without beating the earlier best = plateau.
        if recent.count >= 3 && latest <= earlierBest * 1.005 { return .flat }
        return .steady
    }

    /// One number per session, the coach's own (MK29: adding reps on the later sets counts too).
    private static func strengths(_ logs: [ExerciseLog]) -> [Double] {
        logs.filter { !$0.isCardio && !$0.isAssisted }.compactMap(CoachBrain.strengthValue)
    }

    /// Strength change from ~3 sessions ago to the latest, in whole percent.
    static func improvement(_ logs: [ExerciseLog]) -> Int? {
        let strength = strengths(logs)
        guard strength.count >= 2, let latest = strength.last else { return nil }
        let base = strength[max(strength.count - 4, 0)]
        guard base > 0 else { return nil }
        let pct = Int(((latest / base - 1) * 100).rounded())
        return pct > 0 ? pct : nil
    }

    // MARK: - Voice

    enum Kind {
        case progress(kg: String, repMin: Int)
        case keep(kg: String, target: Int, last: Int)
        case reduce(kg: String, repMin: Int)
        case first(repMin: Int, repMax: Int)
        case cardio
        case improving(percent: Int)
        case dropOff(first: Int, last: Int, rest: Int)
        case prLast
        case shortRest
    }

    static func line(_ kind: Kind, _ style: CoachStyle) -> String {
        switch kind {
        case let .progress(kg, repMin):
            switch style {
            case .pushMe: return "You earned it — \(kg) kg today. Own the first set."
            case .motivating: return "Time to move up to \(kg) kg. Start around \(repMin) reps and build from there."
            case .analytical: return "Every working set hit the top of the range. Load \(kg) kg, target \(repMin)+ reps."
            case .supportive: return "Great work last time — try \(kg) kg. If it feels wrong, stay where you were."
            case .hardTruth: return "You hit every rep last time. \(kg) kg now. Comfort never built anything."
            case .heartbreak: return "Heavier today — \(kg) kg. Show her exactly what you turned into."
            }
        case let .keep(kg, target, last):
            switch style {
            case .pushMe: return "Same \(kg) kg. \(target)+ total reps or it didn't count."
            case .motivating: return "Stay at \(kg) kg and beat \(last) total reps — one extra rep is progress."
            case .analytical: return "Hold \(kg) kg. Last session: \(last) total reps. Target: \(target)+."
            case .supportive: return "Keep \(kg) kg and aim for \(target) reps in total. Matching last time is fine too."
            case .hardTruth: return "\(last) reps last time. \(target) today. No excuses at \(kg) kg."
            case .heartbreak: return "\(last) reps last time. Nobody thinks you'll get \(target). Get \(target) at \(kg) kg."
            }
        case let .reduce(kg, repMin):
            switch style {
            case .pushMe: return "Too heavy last time. Drop to \(kg) kg and own every rep."
            case .motivating: return "Step back to \(kg) kg — one step back to come back stronger."
            case .analytical: return "All sets finished under \(repMin) reps. Reduce to \(kg) kg and rebuild the range."
            case .supportive: return "Go a little lighter at \(kg) kg. Good reps beat heavy, ugly ones."
            case .hardTruth: return "Ego lifting is why you stalled. \(kg) kg, clean reps."
            case .heartbreak: return "Ego got you nowhere. \(kg) kg, every rep clean — rebuild like you're rebuilding yourself."
            }
        case let .first(repMin, repMax):
            switch style {
            case .pushMe: return "First time. Find a weight that makes \(repMax) reps hard — then that's your number."
            case .motivating: return "New exercise! Find a weight you can lift for \(repMin)–\(repMax) good reps."
            case .analytical: return "No history. Use set 1 to calibrate: aim to finish near \(repMax) reps with 1–2 in reserve."
            case .supportive: return "First go — start light and learn the movement. The app will take it from here."
            case .hardTruth: return "No data yet. Pick an honest weight and log it. Everything starts somewhere."
            case .heartbreak: return "Day one on this one. Everything new starts here — find your weight."
            }
        case .cardio:
            switch style {
            case .pushMe: return "Go a little longer or faster than last time. No coasting."
            case .motivating: return "Beat last time by a minute or a little more distance."
            case .analytical: return "Aim for a small increase in time or distance versus last session."
            case .supportive: return "Steady effort — any time you put in counts."
            case .hardTruth: return "Cardio is where the excuses come out. Finish the time."
            case .heartbreak: return "Run it out. Every minute is one less minute thinking about her."
            }
        case let .improving(percent):
            switch style {
            case .pushMe: return "Up \(percent)% recently. Keep the pressure on."
            case .motivating: return "\(percent)% stronger over your last few sessions — keep it rolling."
            case .analytical: return "Estimated 1RM +\(percent)% over the last few sessions."
            case .supportive: return "You're \(percent)% stronger than a few sessions ago. That's real."
            case .hardTruth: return "+\(percent)%. Good. Don't get comfortable."
            case .heartbreak: return "+\(percent)% stronger. The guy she left is already gone."
            }
        case let .dropOff(first, last, rest):
            let restText = GFFormat.duration(TimeInterval(rest))
            switch style {
            case .pushMe: return "Reps fell from \(first) to \(last) last time. Take the full \(restText) and hit every set hard."
            case .motivating: return "You went \(first) → \(last) reps. A little more rest keeps you strong to the last set."
            case .analytical: return "Rep drop-off \(first) → \(last) across sets. Consider resting longer than \(restText)."
            case .supportive: return "The last sets got tough (\(first) → \(last)). Take your time between sets."
            case .hardTruth: return "\(first) to \(last). You faded. Rest properly and finish like you started."
            case .heartbreak: return "You faded, \(first) → \(last). Finishing strong is the point — rest \(restText), then go."
            }
        case .prLast:
            switch style {
            case .pushMe: return "PR last time. Defend it."
            case .motivating: return "You set a PR last time — ride that momentum."
            case .analytical: return "Last session included a PR."
            case .supportive: return "You hit a PR last time. Well done."
            case .hardTruth: return "PR last time. Now do it again."
            case .heartbreak: return "PR last time. Keep proving it."
            }
        case .shortRest:
            switch style {
            case .pushMe: return "One set less for every muscle. Make the others count."
            case .motivating: return "One set less for every muscle today. Good sets beat more sets."
            case .analytical: return "One set less for every muscle. Weights as planned."
            case .supportive: return "One set less for every muscle today. That's the smart call."
            case .hardTruth: return "One set less for every muscle. No excuse for a lazy set, then."
            case .heartbreak: return "One set less for every muscle. You showed up anyway. That's the part she never saw."
            }
        }
    }
}
