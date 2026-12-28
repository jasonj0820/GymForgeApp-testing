import Foundation

public enum CoachAction: String, Hashable {
    case endDeload
}

public struct CoachInsight: Identifiable, Hashable {
    public enum Kind: String { case consistency, recovery, body, program }
    public var id = UUID()
    public var kind: Kind
    public var title: String
    public var message: String
    public var priority: Int = 0
    public var action: CoachAction? = nil

    public var systemImage: String {
        switch kind {
        case .consistency: return "calendar.badge.checkmark"
        case .recovery: return "bed.double.fill"
        case .body: return "figure"
        case .program: return "chart.bar.doc.horizontal"
        }
    }

    public var actionTitle: String? {
        switch action {
        case .endDeload: return "End deload now"
        case nil: return nil
        }
    }
}

public struct CoachContext {
    public var profile: UserProfile
    public var weeklyGoal: Int
    public var logs: [WorkoutLog]
    public var bodyWeight: [BodyMetricPoint]
    public var bodyFat: [BodyMetricPoint]
    public var readiness: Readiness?
    public var now: Date
    /// MK17: the app's own week numbers (breaks pause, sick / travel days lower this week's goal).
    /// nil = work it out from the logs and the normal goal.
    public var consistency: ConsistencyStats?

    public init(
        profile: UserProfile,
        weeklyGoal: Int,
        logs: [WorkoutLog],
        bodyWeight: [BodyMetricPoint] = [],
        bodyFat: [BodyMetricPoint] = [],
        readiness: Readiness? = nil,
        now: Date = .now,
        consistency: ConsistencyStats? = nil
    ) {
        self.profile = profile
        self.weeklyGoal = weeklyGoal
        self.logs = logs
        self.bodyWeight = bodyWeight
        self.bodyFat = bodyFat
        self.readiness = readiness
        self.now = now
        self.consistency = consistency
    }
}

/// Where you stand: the week, the block, recovery and body weight. MK29: what to change about it is `CoachBrain`'s job
/// alone (plateaus, deloads, volume and "ready to add weight" were answered here a second time, often differently).
public enum CoachEngine {
    public static func insights(_ context: CoachContext) -> [CoachInsight] {
        let stats = context.consistency ?? ConsistencyCalculator.stats(logs: context.logs, weeklyGoal: context.weeklyGoal, now: context.now)
        let strength = StrengthAnalyzer.trend(logs: context.logs, now: context.now)
        let weightTrend = BodyTrendCalculator.weeklyChange(context.bodyWeight, now: context.now)
        let fatTrend = BodyTrendCalculator.weeklyChange(context.bodyFat, now: context.now)

        var result: [CoachInsight] = [consistencyInsight(stats, style: context.profile.coachStyle)]
        if let program = programInsight(context.profile, now: context.now) { result.append(program) }
        if let readiness = readinessInsight(context.readiness, style: context.profile.coachStyle) { result.append(readiness) }
        if let body = bodyInsight(goal: context.profile.goal, strength: strength, weightTrend: weightTrend, fatTrend: fatTrend) {
            result.append(body)
        }
        return result.sorted { $0.priority > $1.priority }
    }

    // MARK: Consistency & motivation

    static func consistencyInsight(_ stats: ConsistencyStats, style: CoachStyle) -> CoachInsight {
        let done = stats.thisWeekCount
        let goal = stats.weeklyGoal
        let remaining = max(goal - done, 0)
        // MK17: a full break, or a week of sick / travel days, has no target — no "X to go".
        if goal <= 0 {
            return CoachInsight(kind: .consistency, title: "No target this week",
                                message: "You're on a break or off sick / travelling, so nothing is due. \(done > 0 ? "\(done) done anyway — nice. " : "")Rest up; the streak is paused, not broken.",
                                priority: 2)
        }
        let streakNote = stats.streakWeeks >= 2 ? " \(stats.streakWeeks) weeks in a row hitting your target." : ""
        var trendNote = ""
        if let previous = stats.previous4WeeksAdherence, abs(previous - stats.last4WeeksAdherence) >= 0.1 {
            let direction = stats.last4WeeksAdherence > previous ? "up" : "down"
            trendNote = " Adherence is \(direction) from \(GFFormat.percent(previous)) to \(GFFormat.percent(stats.last4WeeksAdherence)) over the last month."
        }

        if done >= goal {
            let message: String
            switch style {
            case .pushMe: message = "\(done)/\(goal) done. Don't coast — keep the standard next week."
            case .motivating: message = "\(done) of \(goal) workouts done this week. That's how progress compounds!"
            case .analytical: message = "\(done)/\(goal) sessions (\(GFFormat.percent(stats.thisWeekAdherence))). Last 4 weeks: \(stats.last4WeeksCount)/\(stats.last4WeeksTarget)."
            case .supportive: message = "You hit your goal of \(goal) this week. Nice work looking after yourself."
            case .hardTruth: message = "\(done)/\(goal). Good. That's the minimum, not a medal. Do it again next week."
            case .heartbreak: message = "\(done)/\(goal). Every session is a version of you she never met. Keep building him."
            }
            return CoachInsight(kind: .consistency, title: "Weekly goal hit", message: message + streakNote + trendNote, priority: 3)
        }

        let message: String
        switch style {
        case .pushMe: message = "\(done)/\(goal). \(remaining) to go. No skipping."
        case .motivating: message = done == 0 ? "A fresh week: \(remaining) to go." : "\(done) done, \(remaining) to go. Keep it rolling."
        case .analytical: message = "Week adherence \(GFFormat.percent(stats.thisWeekAdherence)). Last 4 weeks: \(stats.last4WeeksCount)/\(stats.last4WeeksTarget) (\(GFFormat.percent(stats.last4WeeksAdherence)))."
        case .supportive: message = "\(remaining) more this week would hit your goal — and any session counts."
        case .hardTruth: message = "\(done)/\(goal). Nobody is coming to do your \(remaining) remaining sessions for you."
        case .heartbreak: message = "\(done)/\(goal). Missing her won't add a rep. \(remaining) more sessions will."
        }
        return CoachInsight(kind: .consistency, title: "\(done) / \(goal) workouts this week", message: message + streakNote + trendNote, priority: 6)
    }

    // MARK: Program, deload & readiness

    static func programInsight(_ profile: UserProfile, now: Date) -> CoachInsight? {
        if let until = profile.deloadUntil, until > now {
            return CoachInsight(
                kind: .program,
                title: "Deload week",
                message: "Until \(until.formatted(.dateTime.weekday(.wide))): one less set per exercise and ~10% lighter. These sessions won't count against your progression.",
                priority: 9,
                action: .endDeload
            )
        }
        guard let plan = profile.program, let position = plan.position(at: now) else { return nil }
        let block = position.block
        let message = "Week \(position.week) of \(block.weeks) in your \(block.phase.title.lowercased()) block. \(block.phase.summary)"
        return CoachInsight(kind: .program, title: "\(plan.name): \(block.phase.title)", message: message, priority: block.phase == .deload ? 9 : 2)
    }

    static func readinessInsight(_ readiness: Readiness?, style: CoachStyle) -> CoachInsight? {
        guard let readiness else { return nil }
        let why = readiness.reasons.prefix(2).joined(separator: ", ")
        switch readiness.level {
        case .low:
            let advice = (style == .pushMe || style == .hardTruth || style == .heartbreak)
                ? "Still train: a session today has one set less for every muscle. Or start it as a light one."
                : "A session today has one set less for every muscle. Or start it as a light one (~10% lighter too), or do some easy cardio."
            return CoachInsight(kind: .recovery, title: "Recovery is low today", message: "\(why). \(advice)", priority: 8)
        case .moderate:
            return CoachInsight(kind: .recovery, title: "Moderately recovered", message: "\(why). A session today has one set less for every muscle.", priority: 4)
        case .ready:
            return CoachInsight(kind: .recovery, title: "Recovered and ready", message: "\(why). A good day to push for reps.", priority: 1)
        }
    }

    // MARK: Body composition

    static func bodyInsight(goal: TrainingGoal, strength: StrengthTrend, weightTrend: Double?, fatTrend: Double?) -> CoachInsight? {
        guard let weight = weightTrend else { return nil }
        let gaining = weight > 0.15
        let losing = weight < -0.15
        let fatRising = (fatTrend ?? 0) > 0.25
        let rate = "\(GFFormat.signed(weight, decimals: 2)) kg/week"

        // MK17: the goal decides what a trend means (gaining on a cut isn't "lean gain"; losing on a bulk isn't progress).
        if gaining && goal == .loseFat {
            return CoachInsight(kind: .body, title: "Weight is trending up", message: "Body weight is \(rate)\(fatRising ? " and body fat is rising" : "") while your goal is Lose Fat. Worth checking intake before changing training.", priority: 6)
        }
        if gaining && (fatRising || weight > 0.5) {
            return CoachInsight(kind: .body, title: "Weight gain may be too fast", message: "Body weight is trending \(rate)\(fatRising ? " and body fat is rising" : ""). Your body-weight increase may be happening faster than intended for lean gain.", priority: 6)
        }
        if gaining && strength == .up {
            return CoachInsight(kind: .body, title: "Productive gain", message: "Body weight \(rate) while strength is rising — consistent with productive mass gain.", priority: 4)
        }
        if losing && (goal == .buildMuscle || goal == .getStronger) {
            return CoachInsight(kind: .body, title: "Losing weight on a muscle-building goal", message: "Body weight is \(rate) while your goal is \(goal.title). Building muscle needs a small surplus — add about 200–300 kcal a day and re-check in 2 weeks.", priority: 6)
        }
        if losing && strength == .down {
            return CoachInsight(kind: .body, title: "Strength dipping in a deficit", message: "Weight is \(rate) and strength is slipping. Consider a slower rate of loss and prioritise protein and sleep.", priority: 6)
        }
        if losing && (strength == .flat || strength == .up) {
            return CoachInsight(kind: .body, title: "Holding strength while losing weight", message: "Body weight \(rate) while strength is \(strength == .up ? "rising" : "stable"). That's still positive progress.", priority: 4)
        }
        return nil
    }
}

// MARK: - MK29: one call

/// The coach's one message: what matters most right now, and the change that goes with it when there is one. Today, the
/// Coach page and the weekly review all show this one.
public struct CoachCall: Hashable {
    public enum Kind: String { case protect, deload, rest, showUp, settle, change, keepGoing }
    public let kind: Kind
    public let title: String
    public let message: String
    /// The change to accept or turn down.
    public var proposal: CoachProposal? = nil

    public var icon: String {
        switch kind {
        case .protect: return "bandage.fill"
        case .deload: return "leaf.fill"
        case .rest: return "moon.zzz.fill"
        case .showUp: return "figure.walk.arrival"
        case .settle: return "hourglass"
        case .change: return "slider.horizontal.3"
        case .keepGoing: return "checkmark.seal.fill"
        }
    }
}

public extension CoachEngine {
    /// This many accepted changes in a week is enough: more, and nobody can tell which one worked.
    static let changesPerWeek = 2

    /// In order: something hurts, fatigue, a week off, sessions being missed, changes still settling in, the next change,
    /// and otherwise leave it alone.
    static func call(proposals: [CoachProposal], goal: Int, attendance: Attendance, next: String?, recentChanges: [String],
                     goingUp: [String], style: CoachStyle) -> CoachCall {
        func call(_ kind: CoachCall.Kind, _ proposal: CoachProposal) -> CoachCall {
            CoachCall(kind: kind, title: proposal.title, message: proposal.reason, proposal: proposal)
        }
        if let hurt = proposals.first(where: { $0.id.hasPrefix("pain-") }) { return call(.protect, hurt) }
        if let deload = proposals.first(where: { $0.change == .deload }) { return call(.deload, deload) }
        if goal <= 0 {
            return CoachCall(kind: .rest, title: "Nothing due this week", message: "You're on a break, sick or away. Rest and eat well: the plan waits for you.")
        }
        if attendance.missing {
            return CoachCall(kind: .showUp, title: "Show up first",
                             message: "\(attendance.done) of \(attendance.due) sessions in the last 4 weeks. \(showUpLine(style))" + (next.map { " Next: \($0)." } ?? ""))
        }
        if recentChanges.count >= changesPerWeek {
            return CoachCall(kind: .settle, title: "Let it settle",
                             message: "\(recentChanges.count) changes in the last week: \(recentChanges.joined(separator: "; ")). Give them two or three weeks before the next one.")
        }
        if let top = proposals.first(where: { $0.priority >= 40 }) { return call(.change, top) }
        let up = goingUp.isEmpty ? "Same plan, one more rep." : "Going up next time: \(goingUp.prefix(3).joined(separator: ", "))."
        return CoachCall(kind: .keepGoing, title: "Keep going", message: "Nothing to change. " + up)
    }

    private static func showUpLine(_ style: CoachStyle) -> String {
        switch style {
        case .pushMe: return "More sets won't fix that. Being there will."
        case .motivating: return "Your training doesn't need to change: the next session does more than any new plan."
        case .analytical: return "Under 75% attendance there's nothing to judge the plan on, so nothing in it changes yet."
        case .supportive: return "No changes to the plan and no guilt. Just the next session."
        case .hardTruth: return "The program isn't failing. You're not there for it."
        case .heartbreak: return "She isn't counting the sessions you skip. You are. Go."
        }
    }

    /// The week in two sentences, for the weekly review.
    static func checkIn(sessions: Int, goal: Int, missed: [String], liftsUp: [String]) -> String {
        var text: String
        if goal <= 0 { text = "A week off\(sessions > 0 ? ", and \(sessions) session\(sessions == 1 ? "" : "s") anyway" : "")." }
        else if sessions >= goal { text = "\(sessions) of \(goal): goal hit." }
        else { text = "\(sessions) of \(goal) sessions." }
        if !missed.isEmpty { text += " Missed: \(missed.joined(separator: ", "))." }
        if !liftsUp.isEmpty {
            text += " Stronger on \(liftsUp.prefix(3).joined(separator: ", "))" + (liftsUp.count > 3 ? " and \(liftsUp.count - 3) more." : ".")
        } else if sessions > 0 {
            text += " No lift went up this week. That's normal: judge it by the month."
        }
        return text
    }
}
