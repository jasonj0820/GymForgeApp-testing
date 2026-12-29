import Foundation

/// Things tracked alongside workouts: rest days, pain flags, nutrition and tape measurements.
/// Stored in the iPhone snapshot (not sent to the Watch). Every field decodes as optional so
/// older backups still load.
public struct GymExtras: Codable, Equatable {
    public var restDays: [Date]
    public var painFlags: [PainFlag]
    public var nutrition: [NutritionDay]
    public var tape: [TapeEntry]
    public var nutritionPhase: NutritionPhase?
    /// Bulk / recomp / cut history (the last one without an end is the current phase).
    public var phases: [PhaseRecord]
    /// Mini-cut prompt when the 4-week body-fat average goes above this (%).
    public var miniCutThreshold: Double?
    /// Planned workouts, sick and travel days (rest days stay in `restDays`).
    public var dayPlans: [DayPlan]
    /// Coaching suggestions you accepted (followed up in the weekly review).
    public var suggestions: [CoachSuggestion]
    /// Muscles you want to bring up (the weekly review checks they got extra work).
    public var priorityMuscles: [ExerciseCategory]
    /// Coach suggestions you said "not now" to (hidden for 4 weeks), by suggestion id.
    public var declinedProposals: [String: Date]
    /// MK10: rest days planned ahead (the day before or earlier) — Sergeant Cluck is chill on these.
    public var plannedRestDays: [Date]
    /// MK11.3: "Give me a break" history (the newest may be running).
    public var breaks: [GymBreak]
    /// MK20.2: weight and body fat you typed in (the Sunday weigh-in), merged with Apple Health.
    public var weighIns: [WeighIn]
    /// MK21: nights logged with "Going to sleep" / "I'm awake" that Apple Health couldn't take (no Health
    /// access on this install), kept here so sleep and the recovery score still work.
    public var manualSleep: [DateInterval]
    /// MK24: the 10-second "how do you feel" check-in (one per day).
    public var checkIns: [ReadinessCheckIn]
    /// MK24: quick notes from Today's + button.
    public var dayNotes: [DayNote]
    /// MK24: lift goals, exercise history key → target estimated one-rep max (kg).
    public var liftGoals: [String: Double]
    /// MK24: weeks marked busy (exams, a heavy work week): Monday of the week → sessions taken off the goal.
    public var busyWeeks: [BusyWeek]
    /// MK24 (G): what you ate, saved meals, the recipe book and this week's meal prep.
    public var foodLog: [FoodEntry]
    public var savedMeals: [SavedMeal]
    public var recipes: [Recipe]
    public var prepPlan: [PrepItem]
    /// Day ("yyyy-MM-dd") → millilitres of water.
    public var water: [String: Int]
    public var caffeine: [CaffeineEntry]
    public var dayTags: [DayTag]
    public var goalWeight: GoalWeight?
    /// MK24 (I): shot charts, drills, jumps and game stats.
    public var hoops: Hoops
    /// MK24.4: "Going out?" — sessions skipped or moved to another day.
    public var sessionMoves: [SessionMove]
    /// MK24.7: lock-in periods (the last one not reviewed yet is the current one).
    public var lockIns: [LockIn]
    /// MK25.3: equivalent weights on the home machines, by exercise history key.
    public var equivalents: [String: WeightEquivalent]
    /// MK25.3: training at home: workouts use the equivalents.
    public var trainingAtHome: Bool
    /// MK29: your own say over which lifts count as the same one, by history key.
    public var liftLinks: [String: LiftLinkChoice]
    /// MK26: why planned sessions were skipped, in your words.
    public var skipReasons: [SkipReason]
    /// MK26: the end-of-week call on each week's skips.
    public var skipVerdicts: [SkipVerdict]

    public init(restDays: [Date] = [], painFlags: [PainFlag] = [], nutrition: [NutritionDay] = [],
                tape: [TapeEntry] = [], nutritionPhase: NutritionPhase? = nil, phases: [PhaseRecord] = [],
                miniCutThreshold: Double? = nil) {
        self.restDays = restDays
        self.painFlags = painFlags
        self.nutrition = nutrition
        self.tape = tape
        self.nutritionPhase = nutritionPhase
        self.phases = phases
        self.miniCutThreshold = miniCutThreshold
        self.dayPlans = []
        self.suggestions = []
        self.priorityMuscles = []
        self.declinedProposals = [:]
        self.plannedRestDays = []
        self.breaks = []
        self.weighIns = []
        self.manualSleep = []
        self.checkIns = []
        self.dayNotes = []
        self.liftGoals = [:]
        self.busyWeeks = []
        self.foodLog = []
        self.savedMeals = []
        self.recipes = []
        self.prepPlan = []
        self.water = [:]
        self.caffeine = []
        self.dayTags = []
        self.goalWeight = nil
        self.hoops = Hoops()
        self.sessionMoves = []
        self.lockIns = []
        self.equivalents = [:]
        self.trainingAtHome = false
        self.liftLinks = [:]
        self.skipReasons = []
        self.skipVerdicts = []
    }

    enum CodingKeys: String, CodingKey {
        case restDays, painFlags, nutrition, tape, nutritionPhase, phases, miniCutThreshold
        case dayPlans, suggestions, priorityMuscles, declinedProposals, plannedRestDays, breaks, weighIns, manualSleep
        case checkIns, dayNotes, liftGoals, busyWeeks
        case foodLog, savedMeals, recipes, prepPlan, water, caffeine, dayTags, goalWeight, hoops
        case sessionMoves, lockIns, equivalents, trainingAtHome, liftLinks
        case skipReasons, skipVerdicts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        restDays = try c.decodeIfPresent([Date].self, forKey: .restDays) ?? []
        painFlags = try c.decodeIfPresent([PainFlag].self, forKey: .painFlags) ?? []
        nutrition = try c.decodeIfPresent([NutritionDay].self, forKey: .nutrition) ?? []
        tape = try c.decodeIfPresent([TapeEntry].self, forKey: .tape) ?? []
        nutritionPhase = try c.decodeIfPresent(NutritionPhase.self, forKey: .nutritionPhase)
        phases = try c.decodeIfPresent([PhaseRecord].self, forKey: .phases) ?? []
        miniCutThreshold = try c.decodeIfPresent(Double.self, forKey: .miniCutThreshold)
        dayPlans = try c.decodeIfPresent([DayPlan].self, forKey: .dayPlans) ?? []
        suggestions = try c.decodeIfPresent([CoachSuggestion].self, forKey: .suggestions) ?? []
        priorityMuscles = try c.decodeIfPresent([ExerciseCategory].self, forKey: .priorityMuscles) ?? []
        declinedProposals = try c.decodeIfPresent([String: Date].self, forKey: .declinedProposals) ?? [:]
        plannedRestDays = try c.decodeIfPresent([Date].self, forKey: .plannedRestDays) ?? []
        breaks = try c.decodeIfPresent([GymBreak].self, forKey: .breaks) ?? []
        weighIns = try c.decodeIfPresent([WeighIn].self, forKey: .weighIns) ?? []
        manualSleep = try c.decodeIfPresent([DateInterval].self, forKey: .manualSleep) ?? []
        checkIns = try c.decodeIfPresent([ReadinessCheckIn].self, forKey: .checkIns) ?? []
        dayNotes = try c.decodeIfPresent([DayNote].self, forKey: .dayNotes) ?? []
        liftGoals = try c.decodeIfPresent([String: Double].self, forKey: .liftGoals) ?? [:]
        busyWeeks = try c.decodeIfPresent([BusyWeek].self, forKey: .busyWeeks) ?? []
        foodLog = try c.decodeIfPresent([FoodEntry].self, forKey: .foodLog) ?? []
        savedMeals = try c.decodeIfPresent([SavedMeal].self, forKey: .savedMeals) ?? []
        recipes = try c.decodeIfPresent([Recipe].self, forKey: .recipes) ?? []
        prepPlan = try c.decodeIfPresent([PrepItem].self, forKey: .prepPlan) ?? []
        water = try c.decodeIfPresent([String: Int].self, forKey: .water) ?? [:]
        caffeine = try c.decodeIfPresent([CaffeineEntry].self, forKey: .caffeine) ?? []
        dayTags = try c.decodeIfPresent([DayTag].self, forKey: .dayTags) ?? []
        goalWeight = try c.decodeIfPresent(GoalWeight.self, forKey: .goalWeight)
        hoops = try c.decodeIfPresent(Hoops.self, forKey: .hoops) ?? Hoops()
        sessionMoves = try c.decodeIfPresent([SessionMove].self, forKey: .sessionMoves) ?? []
        lockIns = try c.decodeIfPresent([LockIn].self, forKey: .lockIns) ?? []
        equivalents = try c.decodeIfPresent([String: WeightEquivalent].self, forKey: .equivalents) ?? [:]
        trainingAtHome = try c.decodeIfPresent(Bool.self, forKey: .trainingAtHome) ?? false
        liftLinks = try c.decodeIfPresent([String: LiftLinkChoice].self, forKey: .liftLinks) ?? [:]
        skipReasons = try c.decodeIfPresent([SkipReason].self, forKey: .skipReasons) ?? []
        skipVerdicts = try c.decodeIfPresent([SkipVerdict].self, forKey: .skipVerdicts) ?? []
        // MK29.3: saved under the exercise's name as it was typed then.
        func rekeyed<Value>(_ all: [String: Value]) -> [String: Value] {
            Dictionary(all.sorted { $0.key < $1.key }.map { (ExerciseLog.key(for: $0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        }
        equivalents = rekeyed(equivalents)
        liftGoals = rekeyed(liftGoals)
        liftLinks = rekeyed(liftLinks).filter { $0.value.link?.usualKey != $0.key }   // two spellings linked to each other: one lift now
        for index in painFlags.indices { painFlags[index].exerciseKey = ExerciseLog.key(for: painFlags[index].exerciseKey) }
        for index in suggestions.indices {
            guard let key = suggestions[index].exerciseKey, !key.hasPrefix("muscle:") else { continue }
            suggestions[index].exerciseKey = ExerciseLog.key(for: key)
        }
    }

    /// MK26: the reason given for skipping `date`'s session, if any.
    public func skipReason(on date: Date, calendar: Calendar = .current) -> SkipReason? {
        skipReasons.last { calendar.isDate($0.day, inSameDayAs: date) }
    }

    /// MK20.2: the weigh-in logged on the same day as `date`, if any.
    public func weighIn(on date: Date, calendar: Calendar = .current) -> WeighIn? {
        weighIns.last { calendar.isDate($0.date, inSameDayAs: date) }
    }

    public var currentPhaseRecord: PhaseRecord? { phases.last(where: { $0.end == nil }) }

    public func isRestDay(_ date: Date, calendar: Calendar = .current) -> Bool {
        restDays.contains { calendar.isDate($0, inSameDayAs: date) }
    }

    /// A rest day you planned ahead (not one declared on the day).
    public func isPlannedRestDay(_ date: Date, calendar: Calendar = .current) -> Bool {
        isRestDay(date, calendar: calendar) && plannedRestDays.contains { calendar.isDate($0, inSameDayAs: date) }
    }

    public func nutrition(on date: Date, calendar: Calendar = .current) -> NutritionDay? {
        nutrition.first { calendar.isDate($0.day, inSameDayAs: date) }
    }

    /// Unresolved pain flags for an exercise (by name, so swaps and routines share them).
    public func activePainFlags(for exercise: ExerciseDefinition) -> [PainFlag] {
        // Also matches flags saved before a machine name was added to the exercise.
        painFlags.filter { !$0.resolved && ($0.exerciseKey == exercise.historyKey || $0.exerciseKey == ExerciseLog.key(for: exercise.name)) }
    }
}

// MARK: - Pain flags

public enum PainArea: String, Codable, CaseIterable, Identifiable {
    case shoulder, elbow, wrist, neck, upperBack, lowerBack, hip, knee, ankle, other
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .shoulder: return "Shoulder"
        case .elbow: return "Elbow"
        case .wrist: return "Wrist"
        case .neck: return "Neck"
        case .upperBack: return "Upper back"
        case .lowerBack: return "Lower back"
        case .hip: return "Hip"
        case .knee: return "Knee"
        case .ankle: return "Ankle"
        case .other: return "Other"
        }
    }
}

public struct PainFlag: Identifiable, Codable, Equatable {
    public var id: UUID
    public var date: Date
    public var exerciseKey: String
    public var exerciseName: String
    public var area: PainArea
    /// 1 = niggle, 2 = sore, 3 = sharp / had to stop.
    public var severity: Int
    public var note: String?
    public var resolved: Bool

    public init(id: UUID = UUID(), date: Date = .now, exercise: ExerciseDefinition, area: PainArea,
                severity: Int, note: String? = nil) {
        self.id = id
        self.date = date
        self.exerciseKey = exercise.historyKey
        self.exerciseName = exercise.name
        self.area = area
        self.severity = severity
        self.note = note
        self.resolved = false
    }

    public var severityText: String {
        switch severity {
        case 3: return "sharp"
        case 2: return "sore"
        default: return "niggle"
        }
    }

    /// What to do next time this exercise comes up.
    public func advice(swap: String?) -> String {
        switch severity {
        case 3:
            return swap.map { "Sharp \(area.title.lowercased()) pain last time — swap to \($0) today, or skip it." }
                ?? "Sharp \(area.title.lowercased()) pain last time — skip it today or go very light. See a physio if it persists."
        case 2:
            return "Sore \(area.title.lowercased()) last time — go ~20% lighter and stop if it hurts." + (swap.map { " Or try \($0)." } ?? "")
        default:
            return "\(area.title) niggle last time — warm up well and keep the reps smooth."
        }
    }
}

// MARK: - Nutrition

public enum NutritionPhase: String, Codable, CaseIterable, Identifiable {
    case cutting, recomp, bulking
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .cutting: return "Cutting"
        case .recomp: return "Recomp"
        case .bulking: return "Bulking"
        }
    }
    /// Protein per kg of body weight.
    public var gramsPerKg: Double {
        switch self {
        case .cutting, .recomp: return 2.2
        case .bulking: return 1.6
        }
    }

    public static func from(goal: TrainingGoal) -> NutritionPhase {
        switch goal {
        case .loseFat: return .cutting
        case .recomposition, .maintain: return .recomp
        case .buildMuscle, .getStronger: return .bulking
        }
    }
}

public struct NutritionDay: Codable, Equatable {
    public var day: Date
    public var creatine: Bool
    public var proteinG: Double
    /// MK10.2: calories eaten (nil = not logged that day).
    public var calories: Double?

    public init(day: Date, creatine: Bool = false, proteinG: Double = 0, calories: Double? = nil) {
        self.day = day
        self.creatine = creatine
        self.proteinG = proteinG
        self.calories = calories
    }
}

/// One bulk / recomp / cut block.
public struct PhaseRecord: Identifiable, Codable, Equatable {
    public var id: UUID
    public var phase: NutritionPhase
    public var start: Date
    public var end: Date?
    /// Mini-cut: a short cut with a planned end, then back to bulking.
    public var isMiniCut: Bool
    public var plannedEnd: Date?

    public init(id: UUID = UUID(), phase: NutritionPhase, start: Date, end: Date? = nil,
                isMiniCut: Bool = false, plannedEnd: Date? = nil) {
        self.id = id
        self.phase = phase
        self.start = start
        self.end = end
        self.isMiniCut = isMiniCut
        self.plannedEnd = plannedEnd
    }

    public var title: String { isMiniCut ? "Mini-cut" : phase.title }
}

extension NutritionPhase {
    /// The training goal the coach uses for this phase.
    public var trainingGoal: TrainingGoal {
        switch self {
        case .cutting: return .loseFat
        case .recomp: return .recomposition
        case .bulking: return .buildMuscle
        }
    }
}

// MARK: - Tape measurements

public enum TapeSite: String, Codable, CaseIterable, Identifiable {
    case neck, chest, shoulders, arm, forearm, waist, hips, thigh, calf
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .neck: return "Neck"
        case .chest: return "Chest"
        case .shoulders: return "Shoulders"
        case .arm: return "Arm (flexed)"
        case .forearm: return "Forearm"
        case .waist: return "Waist (navel)"
        case .hips: return "Hips"
        case .thigh: return "Thigh"
        case .calf: return "Calf"
        }
    }
}

/// MK20.2: a weigh-in you typed in yourself — weight (kg), body fat (%), or both.
public struct WeighIn: Identifiable, Codable, Equatable {
    public var id: UUID
    public var date: Date
    public var weightKg: Double?
    public var bodyFatPercent: Double?

    public init(id: UUID = UUID(), date: Date = .now, weightKg: Double?, bodyFatPercent: Double?) {
        self.id = id
        self.date = date
        self.weightKg = weightKg
        self.bodyFatPercent = bodyFatPercent
    }

    public var points: [BodyMetricPoint] {
        [weightKg.map { BodyMetricPoint(id: id, metric: .bodyWeight, date: date, value: $0) },
         bodyFatPercent.map { BodyMetricPoint(metric: .bodyFatPercentage, date: date, value: $0) }].compactMap { $0 }
    }

    /// The weigh-in day this is for: today if it's the weigh-in day (Sunday unless changed, MK24), otherwise the most recent one.
    public static func sunday(onOrBefore date: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: date)
        let back = (calendar.component(.weekday, from: day) - weekday + 7) % 7   // weekday 1 = Sunday
        return calendar.date(byAdding: .day, value: -back, to: day) ?? day
    }
}

public struct TapeEntry: Identifiable, Codable, Equatable {
    public var id: UUID
    public var date: Date
    /// Centimetres by TapeSite raw value.
    public var values: [String: Double]

    public init(id: UUID = UUID(), date: Date = .now, values: [String: Double]) {
        self.id = id
        self.date = date
        self.values = values
    }

    public func value(_ site: TapeSite) -> Double? { values[site.rawValue] }
}

/// MK14: Sergeant Cluck chases your protein. Each checkpoint expects a share of the day's target by then;
/// a nag is scheduled only while you're behind it, and logging protein reschedules them all.
public enum ProteinNag {
    public struct Checkpoint: Equatable {
        public let hour: Int
        public let minute: Int
        /// Share of the target that should be eaten by this time.
        public let share: Double
    }

    /// 12:00, 16:00 and 19:30 unless changed (MK24: Settings → Notifications).
    public static var checkpoints: [Checkpoint] {
        zip(NotificationTimes.proteinTimes, [0.35, 0.6, 0.85]).map { Checkpoint(hour: $0.0.hour, minute: $0.0.minute, share: $0.1) }
    }

    /// Checkpoints you'd miss at the current intake.
    public static func behind(eaten: Double, target: Double) -> [Checkpoint] {
        guard target > 0 else { return [] }
        return checkpoints.filter { eaten < target * $0.share }
    }

    public static func message(eaten: Double, target: Double, at checkpoint: Checkpoint) -> (title: String, body: String) {
        let left = Int((target - eaten).rounded())
        let should = Int((target * checkpoint.share).rounded())
        if checkpoint == checkpoints.last {
            return ("🪖 PROTEIN: \(left) g SHORT", "\(Int(eaten)) of \(Int(target)) g and the kitchen closes soon. Shake, yoghurt, chicken — now.")
        }
        if eaten <= 0 {
            return ("🪖 No protein logged", "Target \(Int(target)) g. You should be at \(should) g by now, recruit.")
        }
        return ("🪖 Protein behind", "\(Int(eaten)) g so far — should be \(should) g by now. \(left) g to go.")
    }
}

/// MK15: the recap you get when you go to bed: what you hit today and what to do tomorrow.
public enum DailyRecap {
    public struct Recap: Equatable {
        public let title: String
        public let lines: [String]
        public let advice: [String]
        public var text: String { (lines + [""] + advice.map { "→ " + $0 }).joined(separator: "\n") }
    }

    public static func make(proteinG: Double, target: Double?, creatine: Bool, trained: Bool,
                            stepsDone: Int, stepsTotal: Int, gymTomorrow: String?, missed: String? = nil) -> Recap {
        var lines: [String] = []
        var advice: [String] = []
        var hits = 0, goals = 2

        if let target, target > 0 {
            let pct = Int((proteinG / target * 100).rounded())
            lines.append("Protein \(Int(proteinG)) / \(Int(target)) g (\(pct)%)")
            if proteinG >= target * 0.95 {
                hits += 1
                advice.append("Protein on target. Keep it boring and repeat it tomorrow.")
            } else {
                let short = Int((target - proteinG).rounded())
                advice.append("\(short) g short. Tomorrow: protein at breakfast (eggs or Greek yoghurt) and a shake \(gymTomorrow == nil ? "with lunch" : "after training").")
            }
        } else {
            goals -= 1
            lines.append("Protein \(Int(proteinG)) g (no target yet)")
            advice.append("Log your weight on the Body tab to get a protein target.")
        }

        lines.append(creatine ? "Creatine ✓" : "Creatine ✗")
        if creatine { hits += 1 } else { advice.append("Creatine missed: take 5 g with breakfast. Every day matters more than timing.") }

        lines.append(trained ? "Trained today ✓" : missed.map { "\($0) ✗" } ?? "Rest day")

        if stepsTotal > 0 {
            goals += 1
            lines.append("Routine \(stepsDone) / \(stepsTotal) steps")
            if stepsDone >= stepsTotal { hits += 1 } else { advice.append("\(stepsTotal - stepsDone) routine step\(stepsTotal - stepsDone == 1 ? "" : "s") left. They're back on tomorrow's list.") }
        }

        if let gymTomorrow { advice.append("\(gymTomorrow) tomorrow. Lights out on time.") }

        let title = hits == goals ? "🪖 Day recap: everything on target" : "🪖 Day recap: \(hits) of \(goals) on target"
        return Recap(title: title, lines: lines, advice: Array(advice.prefix(3)))
    }
}

/// MK16: Sunday's meal-prep step, sized from your protein target (5 weekday lunches at ~30% of the day each).
public enum MealPrep {
    public static let lunches = 5
    public static func title(target: Double?) -> String {
        guard let target, target > 0 else { return "Meal prep · \(lunches) protein lunches" }
        let grams = Int((target * 0.3 / 5).rounded()) * 5
        return "Meal prep · \(lunches) lunches × \(grams) g protein"
    }
}


// MARK: - MK24

/// "How do you feel?" in three taps, for days without sleep or heart-rate data.
public struct ReadinessCheckIn: Codable, Equatable {
    public var date: Date
    public var sleepHours: Double
    /// 1 = fresh, 2 = a bit sore, 3 = very sore.
    public var soreness: Int
    /// 1 = low, 2 = normal, 3 = high.
    public var energy: Int

    public init(date: Date, sleepHours: Double, soreness: Int, energy: Int) {
        self.date = date
        self.sleepHours = sleepHours
        self.soreness = soreness
        self.energy = energy
    }

    /// Same scale as the Health-based score: 75+ ready, 55+ moderate, below that take it easier.
    public var readiness: Readiness {
        var score = 100
        var concerns: [String] = []
        var fine: [String] = []
        let text = String(format: "%.1f h", sleepHours)
        if sleepHours < 5 { score -= 35; concerns.append("Only \(text) sleep") }
        else if sleepHours < 6 { score -= 20; concerns.append("Short sleep (\(text))") }
        else if sleepHours < 7 { score -= 8; concerns.append("Slightly short sleep (\(text))") }
        else { fine.append("Good sleep (\(text))") }
        switch soreness {
        case 3: score -= 25; concerns.append("Very sore")
        case 2: score -= 10; concerns.append("A bit sore")
        default: fine.append("Not sore")
        }
        switch energy {
        case 1: score -= 25; concerns.append("Low energy")
        case 3: score = min(100, score + 5); fine.append("High energy")
        default: fine.append("Normal energy")
        }
        score = max(0, min(100, score))
        let level: Readiness.Level = score >= 75 ? .ready : (score >= 55 ? .moderate : .low)
        return Readiness(level: level, score: score, concerns: concerns, fine: fine + ["from your check-in"], sleepHours: sleepHours)
    }
}

public struct DayNote: Codable, Equatable, Identifiable {
    public var id: UUID
    public var date: Date
    public var text: String
    public init(id: UUID = UUID(), date: Date, text: String) {
        self.id = id
        self.date = date
        self.text = text
    }
}

public struct BusyWeek: Codable, Equatable {
    /// Start of the week (as the app's calendar has it).
    public var weekStart: Date
    /// Sessions taken off the weekly goal.
    public var fewer: Int
    public var reason: String?
    public init(weekStart: Date, fewer: Int, reason: String? = nil) {
        self.weekStart = weekStart
        self.fewer = fewer
        self.reason = reason
    }
}


// MARK: - MK24.7: lock-in period

/// A stretch you commit to, to any end date: gym, protein, calories and sleep, marked day by day, with a
/// summary at the end. Targets are fixed when it starts. Missed days are marked, never reset. Behind on
/// sessions, Splitday pushes harder on getting you to the gym; the training itself doesn't change.
public struct LockIn: Codable, Equatable, Identifiable {
    public var id: UUID
    /// First and last day (start of day).
    public var start: Date
    public var end: Date
    public var proteinG: Double
    /// nil: calories aren't tracked.
    public var calories: Double?
    public var sleepHours: Double
    /// The summary was seen after it ended.
    public var reviewed: Bool

    public static let sessionsPerWeek = 4
    public static let nightsOutPerWeek = 1
    /// MK25: weekly targets on top of the gym sessions: More training (days), an abs session, a cardio session.
    public static let moreTrainingPerWeek = 5

    /// MK25: one lock-in week (MK26: Monday to Sunday, only the days inside the lock-in).
    public struct Week: Equatable {
        public var start: Date
        public var sessions: Int
        public var moreTraining: Int
        public var abs: Bool
        public var cardio: Bool
        /// Starts before or ends after the lock-in.
        public var partial: Bool

        public init(start: Date, sessions: Int, moreTraining: Int, abs: Bool, cardio: Bool, partial: Bool) {
            self.start = start
            self.sessions = sessions
            self.moreTraining = moreTraining
            self.abs = abs
            self.cardio = cardio
            self.partial = partial
        }

        public var gymMet: Bool { sessions >= LockIn.sessionsPerWeek }
        public var moreTrainingMet: Bool { moreTraining >= LockIn.moreTrainingPerWeek }
        public var allMet: Bool { gymMet && moreTrainingMet && abs && cardio }
    }

    /// MK25: the week's last two days (MK26: Saturday and Sunday), what the week still needs besides gym sessions ("abs", "cardio",
    /// "More training 3 of 5" while 5 is still reachable). `daysLeft` counts today.
    public static func stillToDo(_ week: Week, daysLeft: Int) -> [String] {
        var missing: [String] = []
        if !week.moreTrainingMet, week.moreTraining + daysLeft >= moreTrainingPerWeek {
            missing.append("More training \(week.moreTraining) of \(moreTrainingPerWeek)")
        }
        if !week.abs { missing.append("abs") }
        if !week.cardio { missing.append("cardio") }
        return missing
    }
    /// Calories count within ±10% of the target.
    public static let calorieTolerance = 0.1

    public init(id: UUID = UUID(), start: Date, end: Date, proteinG: Double, calories: Double?, sleepHours: Double,
                reviewed: Bool = false) {
        self.id = id
        self.start = Calendar.current.startOfDay(for: start)
        self.end = Calendar.current.startOfDay(for: end)
        self.proteinG = proteinG
        self.calories = calories
        self.sleepHours = sleepHours
        self.reviewed = reviewed
    }

    public func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let day = calendar.startOfDay(for: date)
        return day >= start && day <= end
    }

    public func isOver(now: Date = .now, calendar: Calendar = .current) -> Bool { calendar.startOfDay(for: now) > end }

    public func totalDays(calendar: Calendar = .current) -> Int {
        (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }

    /// Day 1 is the first day.
    public func dayNumber(_ date: Date, calendar: Calendar = .current) -> Int {
        (calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day ?? 0) + 1
    }

    /// What a day had, gathered by the app.
    public struct DayInput {
        public enum NightOut { case pass, over }
        public var date: Date
        public var isToday: Bool
        public var trained: Bool
        /// A session was planned (the fixed split's Mon/Tue/Wed/Sat/Sun, a planned routine, a moved session).
        public var trainingDay: Bool
        /// Sick or travel day.
        public var excused: Bool
        /// The week's night out (a pass) or one over the allowance (a miss).
        public var nightOut: NightOut?
        public var proteinG: Double
        /// nil: nothing logged.
        public var calories: Double?
        /// nil: no sleep data for the night before.
        public var sleepHours: Double?

        public init(date: Date, isToday: Bool, trained: Bool, trainingDay: Bool, excused: Bool = false, nightOut: NightOut? = nil,
                    proteinG: Double = 0, calories: Double? = nil, sleepHours: Double? = nil) {
            self.date = date
            self.isToday = isToday
            self.trained = trained
            self.trainingDay = trainingDay
            self.excused = excused
            self.nightOut = nightOut
            self.proteinG = proteinG
            self.calories = calories
            self.sleepHours = sleepHours
        }
    }

    /// `off`: doesn't count that day (rest day, the week's night out, sick). `pending`: today, still open.
    /// `partial` (MK26.1, protein only): short of the target, kept as a percentage, not a fail.
    public enum Mark: Equatable { case hit, miss, pending, off, noData, partial }

    public struct Day: Equatable {
        public var date: Date
        public var gym: Mark
        public var protein: Mark
        public var calories: Mark
        public var sleep: Mark
        /// MK26.1: protein eaten as a percentage of the target (rounded down, so 99% is never shown for a hit).
        public var proteinPercent: Int = 0
        public var marks: [Mark] { [gym, protein, calories, sleep] }
        public var missed: Bool { marks.contains(.miss) }
        /// Every target that counted was hit.
        public var perfect: Bool { !marks.contains { $0 == .miss || $0 == .pending || $0 == .noData || $0 == .partial } }
    }

    /// MK26.1: protein achieved across finished days, each day counting up to 100% (a big day doesn't cover a short
    /// one). nil before the first finished day.
    public static func proteinAchieved(_ days: [Day]) -> Int? {
        let finished = days.filter { $0.protein != .pending }
        guard !finished.isEmpty else { return nil }
        return finished.map { min($0.proteinPercent, 100) }.reduce(0, +) / finished.count
    }

    public func mark(_ input: DayInput) -> Day {
        let open: Mark = input.isToday ? .pending : .miss
        let gym: Mark
        if input.trained { gym = .hit }
        else if input.excused || input.nightOut == .pass { gym = .off }
        else if input.nightOut == .over { gym = .miss }
        else { gym = input.trainingDay ? open : .off }
        let protein: Mark = input.proteinG >= proteinG ? .hit : input.isToday ? .pending : .partial
        var kcal: Mark = .off
        if let target = calories {
            if let eaten = input.calories {
                if eaten > target * (1 + Self.calorieTolerance) { kcal = .miss }
                else if eaten >= target * (1 - Self.calorieTolerance) { kcal = .hit }
                else { kcal = open }
            } else {
                kcal = open
            }
        }
        let sleep: Mark = input.sleepHours.map { $0 >= sleepHours ? .hit : .miss } ?? (input.isToday ? .pending : .noData)
        let percent = proteinG > 0 ? Int((input.proteinG / proteinG * 100).rounded(.down)) : 0
        return Day(date: input.date, gym: gym, protein: protein, calories: kcal, sleep: sleep, proteinPercent: percent)
    }

    /// Push harder on getting to the gym (the training doesn't change) when this week is behind 4 sessions — at most
    /// one spare day left (Sunday is the last) for the ones still needed — or last week ended under 4 and nothing's
    /// done yet this week. `daysLeft`: days from today to Sunday that can still hold a session.
    public static func behind(sessions: Int, daysLeft: Int, lastWeek: Int?) -> Bool {
        let needed = sessionsPerWeek - sessions
        guard needed > 0 else { return false }
        if daysLeft <= needed + 1 { return true }
        return sessions == 0 && (lastWeek ?? sessionsPerWeek) < sessionsPerWeek
    }

    /// What Splitday and Sergeant Cluck say when you're behind.
    public static func pushLine(sessions: Int, daysLeft: Int, lastWeek: Int?) -> String {
        let needed = sessionsPerWeek - sessions
        if daysLeft < needed {
            return "\(sessions) of \(sessionsPerWeek) this week and only \(daysLeft) day\(daysLeft == 1 ? "" : "s") left. 4 is gone, so every session counts now. Get in there today."
        }
        if sessions == 0, daysLeft > needed + 1 {
            return "Last week finished on \(lastWeek ?? 0) of \(sessionsPerWeek). Not again: start this week with a session today."
        }
        return "\(sessions) of \(sessionsPerWeek) this week with \(daysLeft) day\(daysLeft == 1 ? "" : "s") left. No slack: get to the gym today."
    }
}

/// MK25.3: "I usually do 39 kg; on this machine 32 kg feels the same for the same reps."
public struct WeightEquivalent: Codable, Hashable {
    public var usualKg: Double
    public var hereKg: Double
    public init(usualKg: Double, hereKg: Double) {
        self.usualKg = usualKg
        self.hereKg = hereKg
    }
    /// This machine ÷ usual (0 when not set up).
    public var ratio: Double { usualKg > 0 && hereKg > 0 ? hereKg / usualKg : 0 }
}

// MARK: - MK26: skip reasons and the end-of-week verdict

/// Why a planned gym session didn't happen, in your words.
public struct SkipReason: Codable, Equatable {
    /// The day skipped (start of day).
    public var day: Date
    /// What was planned ("Back + rear delts").
    public var session: String
    public var reason: String

    public init(day: Date, session: String, reason: String) {
        self.day = day
        self.session = session
        self.reason = reason
    }
}

/// One skipped session in a week, as the judge sees it.
public struct SkipItem: Equatable, Identifiable {
    public var id: Date { day }
    public var day: Date
    public var session: String
    /// nil = you never said why.
    public var reason: String?
    /// Skipped from the night-out planner.
    public var nightOut: Bool

    public init(day: Date, session: String, reason: String?, nightOut: Bool = false) {
        self.day = day
        self.session = session
        self.reason = reason
        self.nightOut = nightOut
    }
}

/// Sergeant Cluck's end-of-week call: each skip a good reason or you lacking, and his verdict on the week.
public struct SkipVerdict: Codable, Equatable {
    public struct Call: Codable, Equatable {
        public var day: Date
        public var fair: Bool
        public var why: String

        public init(day: Date, fair: Bool, why: String) {
            self.day = day
            self.fair = fair
            self.why = why
        }
    }

    public var weekStart: Date
    public var calls: [Call]
    public var summary: String
    public var byAppleIntelligence: Bool
    /// What was judged (days and reasons): a new skip or a changed reason gets judged again.
    public var key: String

    public init(weekStart: Date, calls: [Call], summary: String, byAppleIntelligence: Bool, key: String) {
        self.weekStart = weekStart
        self.calls = calls
        self.summary = summary
        self.byAppleIntelligence = byAppleIntelligence
        self.key = key
    }

    public var lacking: Int { calls.filter { !$0.fair }.count }

    /// "Good reasons", "Slacking", "Mixed: 1 of 3 fair".
    public var headline: String {
        if lacking == 0 { return "Good reasons" }
        if lacking == calls.count { return "Slacking" }
        return "Mixed: \(calls.count - lacking) of \(calls.count) fair"
    }
}

/// MK26: judging the week's skips. Apple Intelligence does it when it can (`instructions`, `prompt`, `parse`);
/// the rules here are the fallback, and fill in any skip the model's answer leaves out.
public enum SkipJudge {
    /// The quick picks on the "Why?" sheet.
    public static let quickReasons = ["Sick", "Injured", "Work", "Uni or exams", "Family", "Travelling", "Too tired",
                                      "Couldn't be bothered", "Forgot"]
    public static let noReason = "No real reason"

    private static let solid = ["sick", "ill", "flu", "fever", "covid", "vomit", "injur", "pain", "hurt", "doctor", "hospital",
                                "physio", "dentist", "appointment", "exam", "test", "funeral", "emergency", "family",
                                "travel", "flight", "trip", "wedding"]
    private static let lacking = ["tired", "lazy", "bothered", "motivat", "feel like", "felt like", "forgot", "overslept",
                                  "slept in", "game", "gaming", "netflix", "youtube", "tiktok", "bored", "meh", "hungover",
                                  "hangover", "no reason", "no real reason", "nah", "couldn't be", "didn't want"]
    private static let obligations = ["work", "shift", "uni", "assignment", "deadline", "study", "class", "lecture", "car",
                                      "closed", "power", "storm", "flood", "kid", "mum", "dad", "partner", "move", "moving"]

    /// The rules' call on one skip. `nightsOutBefore`: skipped nights out earlier the same week.
    public static func rule(_ item: SkipItem, nightsOutBefore: Int) -> SkipVerdict.Call {
        func call(_ fair: Bool, _ why: String) -> SkipVerdict.Call { SkipVerdict.Call(day: item.day, fair: fair, why: why) }
        if item.nightOut {
            return nightsOutBefore == 0 ? call(true, "Your one planned night out this week.")
                : call(false, "A second night out the same week. That one's on you.")
        }
        guard let reason = item.reason?.lowercased().replacingOccurrences(of: "’", with: "'"),
              !reason.trimmingCharacters(in: .whitespaces).isEmpty else {
            return call(false, "No reason given.")
        }
        // Whole words by their start ("ill", "illness"; not "still"); phrases anywhere.
        let words = reason.split { !$0.isLetter && $0 != "'" }.map(String.init)
        func has(_ keys: [String]) -> Bool {
            keys.contains { key in key.contains(" ") ? reason.contains(key) : words.contains { $0.hasPrefix(key) } }
        }
        if has(solid) { return call(true, "A real reason. Rest up and get back to it.") }
        if has(lacking) { return call(false, "That's not a reason, soldier. That's an excuse.") }
        if has(obligations) { return call(true, "Life got in the way. Fair, once.") }
        return call(true, "Taking your word for it.")
    }

    public static func judgeByRules(_ items: [SkipItem]) -> [SkipVerdict.Call] {
        var nightsOut = 0
        return items.map { item in
            defer { if item.nightOut { nightsOut += 1 } }
            return rule(item, nightsOutBefore: nightsOut)
        }
    }

    /// Sergeant Cluck's line on the week, from the calls.
    public static func summary(_ calls: [SkipVerdict.Call]) -> String {
        let lazy = calls.filter { !$0.fair }.count
        if calls.isEmpty { return "No skipped sessions this week. Outstanding." }
        if lazy == 0 { return "\(calls.count == 1 ? "One skip" : "\(calls.count) skips"), all with good reasons. Accepted. Now get back in there." }
        if lazy == calls.count { return "\(lazy == 1 ? "One skip" : "\(lazy) skips") and not one real reason. You were lacking, soldier. Fix it this week." }
        return "\(calls.count - lazy) fair, \(lazy) lacking. The fair ones I'll let go. The rest: no repeats this week."
    }

    /// What was judged: a new skip or a changed reason means a new verdict.
    public static func key(_ items: [SkipItem]) -> String {
        items.map { "\(Int($0.day.timeIntervalSince1970))|\($0.nightOut ? "out" : ($0.reason ?? "-"))" }.joined(separator: ";")
    }

    /// For Apple's on-device model.
    public static let instructions = """
    You are Sergeant Cluck, the strict but fair drill-sergeant chicken in a gym app. At the end of the week you judge \
    each skipped gym session: was it a good reason, or was the lifter lacking? Good reasons: illness, injury, exams or \
    real deadlines, work shifts, family matters, travel, emergencies, and one planned night out a week. Lacking: tired \
    without a cause, no motivation, forgot, couldn't be bothered, games or TV, a second night out, or no reason at all. \
    Reply with one line per skip, exactly: number | fair | why  or  number | lacking | why  (why is at most 12 words). \
    Then one last line: verdict | one or two sentences on the whole week in Sergeant Cluck's voice. Never give medical advice.
    """

    public static func prompt(_ items: [SkipItem], calendar: Calendar = .current) -> String {
        let lines = items.enumerated().map { index, item in
            let day = calendar.weekdaySymbols[calendar.component(.weekday, from: item.day) - 1]
            let why = item.nightOut ? "night out (planned)" : (item.reason ?? "no reason given")
            return "\(index + 1). \(day), \(item.session): \(why)"
        }
        return "Skipped sessions this week:\n" + lines.joined(separator: "\n")
    }

    /// Reads the model's answer. A skip it left out (or an unreadable line) gets the rules' call; no verdict line
    /// gets the rules' summary. nil when nothing at all could be read.
    public static func parse(_ answer: String, items: [SkipItem]) -> (calls: [SkipVerdict.Call], summary: String)? {
        var read: [Int: SkipVerdict.Call] = [:]
        var verdict: String?
        for raw in answer.split(whereSeparator: \.isNewline) {
            let parts = raw.split(separator: "|", maxSplits: 2).map { $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "*-."))) }
            guard parts.count >= 2 else { continue }
            if parts[0].lowercased() == "verdict" {
                verdict = parts[1...].joined(separator: " ").trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let number = Int(parts[0]), items.indices.contains(number - 1) else { continue }
            let word = parts[1].lowercased()
            let fair: Bool
            if ["fair", "good", "good reason", "ok", "valid"].contains(word) { fair = true }
            else if ["lacking", "lazy", "slacking", "not fair", "bad", "excuse"].contains(word) { fair = false }
            else { continue }
            let why = parts.count > 2 && !parts[2].isEmpty ? parts[2] : (fair ? "Fair." : "Lacking.")
            read[number - 1] = SkipVerdict.Call(day: items[number - 1].day, fair: fair, why: why)
        }
        guard !read.isEmpty else { return nil }
        let rules = judgeByRules(items)
        let calls = items.indices.map { read[$0] ?? rules[$0] }
        return (calls, verdict.flatMap { $0.isEmpty ? nil : $0 } ?? summary(calls))
    }
}
