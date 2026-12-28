import SwiftUI

/// MK24: the home screen's cards, moved out of TodayView.swift (it had grown past 800 lines).

// MARK: - Top card: today's session

/// The one card that answers "what am I doing today?" — with the Start button on it.
struct HomeHeroCard: View {
    @EnvironmentObject private var store: PhoneAppStore
    let today: HomeToday
    @State private var cardioSetup: ActivityKind?

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(accent.opacity(0.22), lineWidth: 1))
            .sheet(item: $cardioSetup) { kind in
                NavigationStack { ActivityStartSheet(kind: kind) }
                    .presentationDetents([.medium, .large])
            }
    }

    private var accent: Color {
        switch today {
        case .inProgress, .done, .run: return .green
        case .sick: return .red
        case .travel: return .teal
        case .rest: return .indigo
        case .basketball: return .orange
        case .train, .noRoutines: return .accentColor
        }
    }

    @ViewBuilder
    private var content: some View {
        switch today {
        case .inProgress: inProgress
        case .sick: sick
        case .travel: travel
        case .basketball: basketball
        case .run: run
        case .train(let routine, let split): train(routine, split: split)
        case .done(let logs, let next): done(logs, next: next)
        case .rest(let title, let lines, let next): rest(title: title, lines: lines, next: next)
        case .noRoutines: noRoutines
        }
    }

    // MARK: Pieces

    private func eyebrow(_ text: String, _ icon: String) -> some View {
        Label(text.uppercased(), systemImage: icon)
            .font(.caption.weight(.bold))
            .foregroundStyle(accent)
    }

    private func notes(_ lines: [String]) -> some View {
        ForEach(lines, id: \.self) { line in
            Text(line)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "3 exercises · ≈36 min · last done 5 days ago"
    private func meta(_ routine: WorkoutRoutine) -> String {
        let count = routine.exercises.count
        var parts = ["\(count) exercise\(count == 1 ? "" : "s")"]
        if count > 0 { parts.append("≈\(TimeBudget.estimateMinutes(ActiveWorkoutState(routine: routine))) min") }
        let last = store.lastDone(routine)
        parts.append(last > .distantPast ? "last done " + last.formatted(.relative(presentation: .named)) : "not done yet")
        return parts.joined(separator: " · ")
    }

    /// Deload, or where you are in the training block and how hard to push.
    @ViewBuilder
    private var blockLine: some View {
        if store.profile.isDeloadActive() {
            HStack {
                Label("Deload: one less set, ~10% lighter", systemImage: "leaf.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.green)
                Spacer()
                if store.profile.deloadUntil != nil {
                    Button("End") { store.endDeload() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        } else if let position = store.profile.program?.position(at: .now) {
            let effort = EffortTarget.text(EffortTarget.reps(profile: store.profile))
            Label("Week \(position.week) of \(position.block.weeks) · \(position.block.phase.title) block · \(effort)",
                  systemImage: "chart.bar.doc.horizontal")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func bigButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(accent)
    }

    /// Everything that isn't the main action: side by side, grey, so the start button stands out.
    private func secondary<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8, content: content)
            .menuStyle(.button)
            .buttonStyle(.quiet)
            .font(.subheadline)
            .lineLimit(1)
    }

    private func previewLink(_ routine: WorkoutRoutine) -> some View {
        NavigationLink {
            SessionPreviewView(routine: routine)
        } label: {
            Label("Preview", systemImage: "list.bullet.clipboard").frame(maxWidth: .infinity)
        }
    }

    /// The session after today's, offered quietly (rest days and once you've trained).
    private func nextUp(_ routine: WorkoutRoutine) -> some View {
        let day = store.nextSplitSession?.day
        return HStack(spacing: 10) {
            NavigationLink {
                SessionPreviewView(routine: routine)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("UP NEXT" + (day.map { " · " + GoingOutText.weekday($0).uppercased() } ?? ""))
                        .font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    Text(routine.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button("Start now") { Task { await store.startWorkout(routine) } }
                .buttonStyle(.quiet)
                .controlSize(.small)
                .font(.subheadline)
                .disabled(routine.exercises.isEmpty)
        }
        .padding(.top, 2)
    }

    /// A run or game planned on top of today's gym session.
    @ViewBuilder
    private var cardioToday: some View {
        if let kind = store.plannedCardioToday {
            HStack {
                Label(kind == .run ? "Run today" : "Basketball today", systemImage: kind == .run ? "figure.run" : "basketball.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Start") { cardioSetup = kind }
                    .buttonStyle(.quiet)
                    .controlSize(.small)
                    .font(.subheadline)
                    .disabled(store.phoneRecorder.isActive)
            }
        }
    }

    // MARK: States

    @ViewBuilder
    private var inProgress: some View {
        if let active = store.activeWorkout {
            VStack(alignment: .leading, spacing: 10) {
                eyebrow("In progress", "record.circle")
                Text(active.routine.name).font(.title.bold())
                Text("\(active.totalCompletedSets) of \(active.totalPlannedSets) sets done")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                SwiftUI.ProgressView(value: Double(min(active.totalCompletedSets, active.totalPlannedSets)),
                                     total: Double(max(active.totalPlannedSets, 1)))
                    .tint(.green)
                bigButton("Resume workout", "play.fill") { store.showWorkout = true }
            }
        }
    }

    private func train(_ session: WorkoutRoutine, split: FixedSplit.Day?) -> some View {
        let routine = store.asToday(session)   // MK29.2: with a set less for every muscle on too little rest
        let recovery = store.readiness.flatMap { $0.suggestLightSession ? $0.score : nil }
        let light = (recovery != nil || store.comebackSuggested) && !store.profile.isDeloadActive()
        // MK29: the coach's brief. MK29.2: the day and the main lift; the whole of it comes up with Start, and in Preview.
        let brief = store.sessionPlan(routine, day: split).brief
        return VStack(alignment: .leading, spacing: 12) {
            eyebrow(split.map { "Today · \($0.title)" } ?? "Up next", "bolt.fill")
            VStack(alignment: .leading, spacing: 4) {
                Text(routine.name).font(.title.bold())
                Text(meta(routine)).font(.subheadline).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("COACH").font(.caption2.weight(.bold)).foregroundStyle(accent)
                ForEach(brief.prefix(2), id: \.self) { line in
                    Text(line).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
            blockLine
            // "+ Watch" only when the Watch app is really there.
            bigButton(store.watchBridge.isWatchReady ? "Start on iPhone + Watch" : "Start workout", "play.fill") {
                Task { await store.startWorkout(routine) }
            }
            .disabled(routine.exercises.isEmpty)
            if light {
                Button {
                    Task { await store.startWorkout(routine, light: true) }
                } label: {
                    Label(recovery.map { "Recovery is low (\($0)): start it as a light session" } ?? "Start it as a light session", systemImage: "leaf")
                        .frame(maxWidth: .infinity)
                }
                .font(.subheadline.weight(.semibold))
                .tint(.green)
                .disabled(routine.exercises.isEmpty)
            }
            secondary {
                previewLink(routine)
                ChangeTodayMenu()
            }
            cardioToday
        }
    }

    private func done(_ logs: [WorkoutLog], next: WorkoutRoutine?) -> some View {
        let sets = logs.reduce(0) { $0 + $1.totalSets }
        let minutes = Int((logs.reduce(0.0) { $0 + $1.duration } / 60).rounded())
        let latest = logs.filter { !$0.exercises.allSatisfy(\.isCardio) }.max { $0.startedAt < $1.startedAt }
        return VStack(alignment: .leading, spacing: 10) {
            eyebrow("Done today", "checkmark.seal.fill")
            Text(logs.map(\.routineName).joined(separator: " + ")).font(.title.bold())
            Text((sets > 0 ? "\(sets) sets · " : "") + "\(minutes) min")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            blockLine
            if let latest {
                secondary {
                    Button {
                        store.summaryLog = latest
                    } label: {
                        Label("View summary", systemImage: "doc.text.magnifyingglass").frame(maxWidth: .infinity)
                    }
                }
            }
            if let next { nextUp(next) }
        }
    }

    private func rest(title: String, lines: [String], next: WorkoutRoutine?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            eyebrow(title == "Rest day" ? "Today" : "Rest day", "moon.zzz.fill")
            Text(title).font(.title.bold())
            notes(lines)
            blockLine
            if let next { nextUp(next) }
            secondary { ChangeTodayMenu() }
        }
    }

    private var basketball: some View {
        VStack(alignment: .leading, spacing: 10) {
            eyebrow("Planned today", "basketball.fill")
            Text("Basketball").font(.title.bold())
            bigButton("Start basketball", "basketball.fill") { cardioSetup = .basketball }
                .disabled(store.phoneRecorder.isActive)
            secondary { ChangeTodayMenu() }
        }
    }

    private var run: some View {
        VStack(alignment: .leading, spacing: 10) {
            eyebrow("Planned today", "figure.run")
            Text("Run").font(.title.bold())
            bigButton("Start run", "figure.run") { cardioSetup = .run }
                .disabled(store.phoneRecorder.isActive)
            secondary { ChangeTodayMenu() }
        }
    }

    private var sick: some View {
        VStack(alignment: .leading, spacing: 8) {
            eyebrow("Sick day", "cross.case.fill")
            Text("Rest up").font(.title.bold())
            Text("This week's goal is lowered and Sergeant Cluck is standing down.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            secondary { ChangeTodayMenu() }
        }
    }

    private var travel: some View {
        VStack(alignment: .leading, spacing: 10) {
            eyebrow("Travel day", "airplane")
            Text("Hotel workout").font(.title.bold())
            Text("No gym? 20 minutes: push-ups, squats, pike push-ups, lunges, glute bridges and a plank. It doesn't count against your week either way.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            bigButton("Start hotel workout", "figure.strengthtraining.functional") {
                Task { await store.startTravelWorkout() }
            }
            secondary { ChangeTodayMenu() }
        }
    }

    private var noRoutines: some View {
        VStack(alignment: .leading, spacing: 10) {
            eyebrow("Get started", "sparkles")
            Text("No workouts yet").font(.title.bold())
            Text("Build your first routine and it shows up here, ready to start.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            NavigationLink {
                RoutineBuilderView()
            } label: {
                Label("Build a routine", systemImage: "hammer").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }
}

// MARK: - Change today

/// MK28: every way to change today, in one menu. (It was "Going out?" on this card, "Rest day today" and "Going out this
/// week?" on the week card, two more in the + menu, and Sergeant Cluck's "Not today".)
struct ChangeTodayMenu: View {
    @EnvironmentObject private var store: PhoneAppStore
    @State private var askRestReason = false
    @State private var planningNight = false

    var body: some View {
        let session = store.plannedSessionName(on: .now)
        let cardio = store.extras.cardioPlanned(on: .now)
        Menu {
            undo
            Menu {
                ForEach(store.routines.filter { !$0.exercises.isEmpty && $0.name != session }) { routine in
                    Button(routine.name) { store.setDay(.now, to: .routine(routine.id)) }
                }
            } label: {
                Label(session == nil ? "Train today" : "Another workout", systemImage: "dumbbell")
            }
            ForEach(ActivityKind.allCases) { kind in
                let name = kind == .run ? "run" : "basketball"
                Button { store.setCardio(cardio == kind ? nil : kind, on: .now) } label: {
                    Label((cardio == kind ? "No " : "Add ") + name, systemImage: kind == .run ? "figure.run" : "basketball")
                }
            }
            Section {
                Button { planningNight = true } label: { Label("Going out…", systemImage: "party.popper") }
                if !store.extras.isRestDay(.now) {
                    Button {
                        // MK26: resting on a day with a session planned is a skip: why?
                        if store.trainingDayToday { askRestReason = true } else { store.restToday(reason: nil) }
                    } label: { Label("Rest today", systemImage: "moon.zzz") }
                }
                Button { store.setDay(.now, to: .ill) } label: { Label("Sick", systemImage: "cross.case") }
                Button { store.setDay(.now, to: .travel) } label: { Label("Travelling", systemImage: "airplane") }
            }
        } label: {
            Label("Change today", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $askRestReason) {
            SkipReasonSheet(question: "Resting instead of \(session ?? "your session") today. Why?") { store.restToday(reason: $0) }
        }
        .sheet(isPresented: $planningNight) { NightOutPlanner().environmentObject(store) }
    }

    /// Back to what the plan had, however today was changed.
    @ViewBuilder
    private var undo: some View {
        if let move = store.goingOut(on: .now) {
            Button { store.undoGoingOut(move) } label: { Label("Staying in: put today's session back", systemImage: "arrow.uturn.backward") }
        } else if let moved = store.movedIn(on: .now) {
            Button { store.undoGoingOut(moved) } label: {
                Label("Back to \(GoingOutText.weekday(moved.day))", systemImage: "arrow.uturn.backward")
            }
        } else if store.dayOn(.now).isYourChoice {
            Button { store.setDay(.now, to: .unplanned) } label: { Label("Back to the plan", systemImage: "arrow.uturn.backward") }
        }
    }
}

// MARK: - This week

/// The week at a glance: sessions against your goal, the day row, other goals, Sergeant Cluck.
struct HomeWeekCard: View {
    @EnvironmentObject private var store: PhoneAppStore

    var body: some View {
        let stats = store.consistency
        let goals = TrainingGoalTracker.progress(goals: store.profile.trainingGoals, liftGoal: store.thisWeekGoal,
                                                 logs: store.workoutLogs, cardio: store.cardioSessions)
            .filter { $0.kind != .lifting }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").font(.headline)
                Spacer()
                Text("\(stats.thisWeekCount) / \(stats.weeklyGoal)").font(.title3.bold().monospacedDigit())
                Text("sessions").font(.subheadline).foregroundStyle(.secondary)
            }
            GymWeekRow()

            // Streak, the last 4 weeks, your running / basketball goals, and the way in to change them.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if stats.streakWeeks > 0 {
                        chip("\(stats.streakWeeks)-week streak", icon: "flame.fill", color: .orange)
                    }
                    // MK24 (151): freezes you've earned (4 goal weeks each) cover a missed week.
                    if stats.freezesBanked > 0 {
                        chip("\(stats.freezesBanked) streak freeze\(stats.freezesBanked == 1 ? "" : "s")", icon: "snowflake", color: .cyan)
                    }
                    if stats.last4WeeksTarget > 0 {
                        chip("Last 4 weeks \(stats.last4WeeksCount)/\(stats.last4WeeksTarget)", icon: nil, color: .secondary)
                    }
                    ForEach(goals) { goal in
                        chip("\(goal.title) \(goal.text)", icon: goal.met ? "checkmark" : nil, color: goal.met ? .green : .secondary)
                    }
                    NavigationLink { TrainingGoalsView() } label: {
                        chip("Goals", icon: "target", color: .accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }

            if store.profile.cluckEnabled {
                CluckBanner(snapshot: store.cluckSnapshot)
            }

            NavigationLink { WeekPlanView() } label: {
                Label("Plan week", systemImage: "calendar").frame(maxWidth: .infinity)
            }
            .buttonStyle(.quiet)
            .font(.subheadline)
            // Nights out already planned (planning one is under Change today and in Plan week).
            ForEach(store.upcomingNightsOut, id: \.day) { move in
                Label(GoingOutText.summary(move), systemImage: "party.popper.fill")
                    .font(.footnote)
                    .foregroundStyle(.indigo)
            }
        }
        .card()
    }

    private func chip(_ text: String, icon: String?, color: Color) -> some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.14)))
        .fixedSize()
    }
}

// MARK: - For you

/// What needs you now — reviews, planning, backups, phase warnings, the coach's top note — as one-line rows. Hidden
/// when there's nothing. MK28: what another card already says is left out (the week's count, low recovery, and on
/// Sundays the weigh-in and the review, which are in the Sunday reset).
struct HomeHeadsUpCard: View {
    @EnvironmentObject private var store: PhoneAppStore
    /// MK25.1: last month's recap has been opened.
    @AppStorage(MonthlyReportView.seenKey) private var seenMonth = ""

    var body: some View {
        let phase = store.phaseCoach
        let phaseAlert = phase.muscleWarning ?? phase.miniCutPrompt
        // MK29: the coach's one message, unless it's "carry on" (or the week off you already know about).
        let coach = store.coachCall
        let call = [.keepGoing, .rest].contains(coach.kind) ? nil : coach
        let backupStale = !Demo.isOn && BackupStatus.isStale(workouts: store.workoutLogs.count)
        // With the fixed-day split on, the split already says which days you train — no prompt to plan.
        let planWeek = store.weekNeedsPlan && !store.fixedSplitOn
        let reviewDue = store.weeklyReviewDue && Calendar.current.component(.weekday, from: .now) != 1
        let recap = MonthlyReportView.recapDue(store: store, seen: seenMonth)
        if backupStale || recap != nil || reviewDue || store.blockReview != nil || planWeek || phase.miniCutDone || phaseAlert != nil || call != nil {
            VStack(alignment: .leading, spacing: 0) {
                Text("For you").font(.headline).padding(.bottom, 4)
                if let call {
                    NavigationLink { CoachView() } label: {
                        LinkRow(icon: call.icon, title: "Coach: \(call.title)", detail: call.message)
                    }
                }
                if backupStale {
                    NavigationLink { SettingsDataPage() } label: {
                        LinkRow(icon: "externaldrive.badge.exclamationmark",
                                title: BackupStatus.daysSinceFull.map { "Last full backup was \($0) days ago" } ?? "No full backup yet",
                                detail: "More Training can't be recovered after a re-sign without one. Turn on the automatic backup.", tint: .orange)
                    }
                }
                if let recap {
                    NavigationLink { MonthlyReportView(month: recap) } label: {
                        LinkRow(icon: "calendar.badge.checkmark", title: "Your \(recap.formatted(.dateTime.month(.wide))) recap is ready",
                                detail: "Goal, body weight, body fat, lifts and consistency.")
                    }
                }
                if reviewDue {
                    Button { store.showWeeklyReview = true } label: {
                        LinkRow(icon: "chart.bar.doc.horizontal", title: "Your weekly review is ready")
                    }
                }
                if let review = store.blockReview {
                    NavigationLink { BlockReviewView(review: review) } label: {
                        LinkRow(icon: "flag.checkered", title: "Block review", detail: review.headline)
                    }
                }
                if planWeek {
                    NavigationLink { WeekPlanView() } label: {
                        LinkRow(icon: "calendar", title: "Plan your week",
                                detail: "Pick your training and rest days — planned rest keeps Sergeant Cluck calm.")
                    }
                }
                if phase.miniCutDone {
                    NavigationLink { PhaseView() } label: {
                        LinkRow(icon: "flag.checkered", title: "Mini-cut finished", detail: "Back to bulking?", tint: .green)
                    }
                } else if let phaseAlert {
                    NavigationLink { PhaseView() } label: {
                        LinkRow(icon: phaseAlert.severe ? "exclamationmark.triangle.fill" : "lightbulb.fill", title: phaseAlert.title,
                                tint: phaseAlert.severe ? .red : .orange)
                    }
                }
            }
            .buttonStyle(.plain)
            .card()
        }
    }
}

// MARK: - Nutrition (compact)

/// Today's protein and creatine in one small card. The full cards (phase picker, calories, macros,
/// typing a total) are one tap away in Nutrition & phase.
struct HomeFuelCard: View {
    @EnvironmentObject private var store: PhoneAppStore

    var body: some View {
        let day = store.nutritionToday()
        let target = store.proteinTargetG
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Nutrition").font(.headline)
                Spacer()
                NavigationLink { NutritionView() } label: {
                    HStack(spacing: 3) {
                        Text("Details")
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                    .font(.subheadline)
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text("Protein").font(.subheadline)
                Spacer()
                Text("\(Int(day.proteinG))" + (target.map { " / \(Int($0)) g" } ?? " g"))
                    .font(.subheadline.bold().monospacedDigit())
            }
            if let target, target > 0 {
                SwiftUI.ProgressView(value: min(day.proteinG / target, 1))
                    .tint(day.proteinG >= target ? .green : .accentColor)
            }
            HStack(spacing: 8) {
                Button("+20 g") { store.addProtein(20) }
                Button("+40 g") { store.addProtein(40) }
                Spacer(minLength: 0)
                Button {
                    store.toggleCreatine()
                } label: {
                    Label("Creatine", systemImage: day.creatine ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(day.creatine ? Color.green : Color.primary)
                }
            }
            .buttonStyle(.quiet)
            .font(.subheadline.weight(.semibold))
            if let kcal = day.calories, kcal > 0 {
                Text("\(Int(kcal)) kcal logged today")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

struct ReadinessCard: View {
    let readiness: Readiness

    private var color: Color {
        switch readiness.level {
        case .ready: return .green
        case .moderate: return .yellow
        case .low: return .orange
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(readiness.title, systemImage: "bed.double.fill")
                    .font(.headline)
                    .foregroundStyle(color)
                Spacer()
                Text("\(readiness.score)")
                    .font(.title2.bold())
                    .foregroundStyle(color)
            }
            Text(readiness.reasons.joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if readiness.isShort {
                Text("One set less for every muscle today." + (readiness.suggestLightSession
                     ? " Or start it as a light session: ~10% lighter too, without affecting your progression." : ""))
                    .font(.footnote)
            }
        }
        .card()
    }
}


// MARK: - Going out (MK24.4, MK24.5)

/// Pick the night. Splitday shows the session you'd miss and suggests what to do with it: going out Friday
/// moves chest to Thursday, one set less for every muscle; Monday's or Tuesday's is skipped (Friday / Saturday
/// make up for it, MK27). Nights already planned can be undone here.
struct NightOutPlanner: View {
    @EnvironmentObject private var store: PhoneAppStore
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Date]
    /// Opened on one night (Plan week): close once it's planned.
    private let openedOnNight: Bool

    init(night: Date? = nil) {
        _path = State(initialValue: night.map { [Calendar.current.startOfDay(for: $0)] } ?? [])
        openedOnNight = night != nil
    }

    /// Tonight and the next six nights.
    private var nights: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(nights, id: \.self) { night in
                        row(night)
                    }
                } header: {
                    Text("Which night?")
                } footer: {
                    Text("The session you'd miss goes to a free day that week (Sunday at the latest) with one set less for every muscle, or it's skipped and comes off that week's goal. Sergeant Cluck stays at ease on the night.")
                }
                // MK24 (110)
                Section {
                    Toggle("Tonight's a big one", isOn: Binding(get: { store.isBigNight(store.bigNightTonightDate) }, set: { _ in store.toggleBigNight() }))
                } footer: {
                    Text("Tomorrow's session is marked \"Unusually tired\", so lower numbers don't count against you.")
                }
            }
            .navigationTitle("Going out")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Date.self) { night in
                NightOutDetail(night: night) {
                    if openedOnNight { dismiss() } else { path.removeAll() }
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ night: Date) -> some View {
        let line = store.nightOutLine(on: night)
        if let move = store.goingOut(on: night) {
            HStack {
                text(night, line).foregroundStyle(.indigo)
                Spacer()
                Button("Undo") { store.undoGoingOut(move) }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
            }
        } else if store.canGoOut(on: night) {
            NavigationLink(value: night) { text(night, line) }
        } else {
            text(night, line).foregroundStyle(.secondary)
        }
    }

    private func text(_ night: Date, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(GoingOutText.night(night)).font(.headline)
            Text(line).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

/// One night: what you'd miss, the suggestion (with the sets it takes off), and the other options.
struct NightOutDetail: View {
    @EnvironmentObject private var store: PhoneAppStore
    let night: Date
    var onPlanned: () -> Void

    var body: some View {
        List {
            if let plan = store.nightOutPlan(for: night) {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("You'd miss").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(plan.title).font(.title3.bold())
                        if let note = store.lockInNightOutNote(for: night) {   // MK24.7
                            Text(note).font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                Section("Suggested") {
                    suggestion(plan)
                }
                let others = plan.targets.filter { plan.advice.action != .move($0) }
                if !others.isEmpty || plan.advice.action != .skip {
                    Section("Or") {
                        ForEach(others, id: \.self) { target in
                            Button { choose(.move(target)) } label: {
                                Label("Move it to \(GoingOutText.label(target)), one set less per muscle", systemImage: "arrow.right")
                            }
                        }
                        if plan.advice.action != .skip {
                            Button { choose(.skip) } label: {
                                Label("Skip it · off \(goalWords)", systemImage: "xmark.circle")
                            }
                        }
                    }
                }
            } else if store.goingOut(on: night) != nil {
                Section {
                    Label("Planned: \(store.nightOutLine(on: night).replacingOccurrences(of: "Going out · ", with: "")). Have a good night.",
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            } else {
                Section {
                    Text("Nothing to plan for this night anymore: its session is done, already moved, or it's a rest day.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Going out \(GoingOutText.weekday(night))")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func suggestion(_ plan: PhoneAppStore.NightOutPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch plan.advice.action {
            case .move(let target):
                Text("Move it to \(GoingOutText.label(target))").font(.headline)
                Text(plan.advice.why).font(.subheadline).foregroundStyle(.secondary)
                setChanges(plan.changes)
                Button { choose(.move(target)) } label: {
                    Text("Move to \(GoingOutText.label(target))").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            case .skip:
                Text("Skip it").font(.headline)
                Text(plan.advice.why).font(.subheadline).foregroundStyle(.secondary)
                Text("It comes off \(goalWords).").font(.subheadline)
                Button { choose(.skip) } label: {
                    Text("Skip \(GoingOutText.whose(night)) session").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 4)
    }

    /// "One set less for every muscle: Chest 9 → 8 · Side delts 3 → 2".
    @ViewBuilder
    private func setChanges(_ changes: [FixedSplit.SetChange]) -> some View {
        let fewer = changes.filter { $0.after < $0.before }
        if !fewer.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("One set less for every muscle").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(fewer, id: \.muscle) { change in
                    HStack {
                        Text(change.muscle)
                        Spacer()
                        Text("\(change.before) → \(change.after) sets").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    /// "this week's goal (5 → 4 sessions)", or "that week's goal" for a night next week.
    private var goalWords: String {
        guard let week = Calendar.current.mondayFirst.dateInterval(of: .weekOfYear, for: .now), week.contains(night) else { return "that week's goal" }
        let goal = store.thisWeekGoal
        return goal > 0 ? "this week's goal (\(goal) → \(goal - 1) sessions)" : "this week's goal"
    }

    private func choose(_ action: NightOutAdvice.Action) {
        switch action {
        case .move(let target): store.moveSession(from: night, to: target)
        case .skip: store.skipSession(on: night)
        }
        Haptics.success()
        onPlanned()
    }
}

enum GoingOutText {
    static func weekday(_ date: Date) -> String { date.formatted(.dateTime.weekday(.wide)) }
    /// MK24.5: "Friday · tonight", "Saturday · tomorrow", "Monday 7 Dec".
    static func night(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "\(weekday(date)) · tonight" }
        if cal.isDateInTomorrow(date) { return "\(weekday(date)) · tomorrow" }
        return date.formatted(.dateTime.weekday(.wide).day().month())
    }
    /// MK24.5: "Going out Friday: chest moved to Thursday".
    static func summary(_ move: SessionMove) -> String {
        let what = move.slot.map { $0.title.components(separatedBy: " +").first?.lowercased() ?? "session" } ?? "session"
        let when = Calendar.current.isDateInToday(move.day) ? "tonight" : weekday(move.day)
        return move.movedTo.map { "Going out \(when): \(what) moved to \(label($0))" } ?? "Going out \(when): \(what) skipped"
    }
    static func label(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "today" }
        if cal.isDateInTomorrow(date) { return "tomorrow (\(weekday(date)))" }
        return weekday(date)
    }
    static func whose(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? "today's" : "\(weekday(date))'s"
    }
}

// MARK: - MK24.7: lock-in period

/// On Today while a lock-in runs: day count, today's four targets, this week's sessions, and the push when behind.
/// Once it's over: the way into the summary.
struct LockInCard: View {
    @EnvironmentObject private var store: PhoneAppStore
    @State private var showSummary = false
    @State private var confirmEnd = false

    var body: some View {
        if let lock = store.lockIn {
            VStack(alignment: .leading, spacing: 10) {
                if lock.isOver() {
                    Label("Lock-in done: \(lock.totalDays()) days", systemImage: "lock.open.fill")
                        .font(.headline)
                    Text("Your summary is ready: every target, day by day.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button { showSummary = true } label: {
                        Label("See the summary", systemImage: "list.bullet.clipboard").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    running(lock)
                }
            }
            .card()
            .sheet(isPresented: $showSummary, onDismiss: { store.finishLockIn() }) {
                if let current = store.lockIn { LockInSummaryView(lockIn: current).environmentObject(store) }
            }
            .confirmationDialog("End the lock-in now?", isPresented: $confirmEnd, titleVisibility: .visible) {
                Button("End it and see the summary", role: .destructive) {
                    if store.endLockInNow() { showSummary = true }
                }
            } message: {
                Text("It ends after yesterday. Today isn't counted.")
            }
        }
    }

    @ViewBuilder
    private func running(_ lock: LockIn) -> some View {
        let number = lock.dayNumber(.now)
        let total = lock.totalDays()
        let today = store.lockInDay(lock)
        let food = store.nutritionToday()
        let sleep = store.sleepNightsAll.last { Calendar.current.isDateInToday($0.date) }?.hoursAsleep
        let week = store.lockInWeeks(lock).last
        let missed = store.lockInRecords(lock).filter(\.day.missed).count
        HStack {
            Label("Locked in · day \(number) of \(total)", systemImage: "lock.fill")
                .font(.headline)
            Spacer()
            Menu {
                Button { showSummary = true } label: { Label("Summary so far", systemImage: "list.bullet.clipboard") }
                Button(role: .destructive) { confirmEnd = true } label: { Label("End the lock-in", systemImage: "lock.open") }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3)
            }
            .accessibilityLabel("Lock-in options")
        }
        ProgressView(value: Double(number), total: Double(total)).tint(.orange)
        Text("Today").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        HStack(spacing: 6) {
            chip("Gym", today.gym, today.gym == .off ? "Rest" : today.gym == .hit ? "Done" : "To do")
            chip("Protein", today.protein, "\(today.proteinPercent)% · \(Int(food.proteinG)) g")   // MK26.1
            if let target = lock.calories {
                chip("Calories", today.calories, "\(Int(food.calories ?? 0))/\(Int(target))")
            }
            chip("Sleep", today.sleep, sleep.map { "\($0.formatted(.number.precision(.fractionLength(1)))) h" } ?? "–")
        }
        if let week {
            // MK25: the weekly targets.
            Text("This week · lock-in ends \(lock.end.formatted(.dateTime.weekday(.abbreviated).day().month()))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                chip("Gym", week.gymMet ? .hit : .pending, "\(week.sessions)/\(LockIn.sessionsPerWeek)+")
                chip("More training", week.moreTrainingMet ? .hit : .pending, "\(week.moreTraining)/\(LockIn.moreTrainingPerWeek)")
                chip("Abs", week.abs ? .hit : .pending, week.abs ? "Done" : "To do")
                chip("Cardio", week.cardio ? .hit : .pending, week.cardio ? "Done" : "To do")
            }
        }
        // Behind: push harder on getting to the gym (the training itself doesn't change).
        if let push = store.lockInPush(on: .now) {
            Label(push, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
        }
        Text(missed == 0 ? "No missed days yet." : "\(missed) missed day\(missed == 1 ? "" : "s") so far. They stay marked.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func chip(_ title: String, _ mark: LockIn.Mark, _ value: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: LockInMarks.icon(mark)).foregroundStyle(LockInMarks.color(mark))
            Text(title).font(.caption2.weight(.semibold))
            Text(value).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(LockInMarks.color(mark).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

enum LockInMarks {
    static func icon(_ mark: LockIn.Mark) -> String {
        switch mark {
        case .hit: return "checkmark.circle.fill"
        case .miss: return "xmark.circle.fill"
        case .pending: return "circle"
        case .off: return "minus.circle"
        case .noData: return "questionmark.circle"
        case .partial: return "circle.lefthalf.filled"
        }
    }

    static func color(_ mark: LockIn.Mark) -> Color {
        switch mark {
        case .hit: return .green
        case .miss: return .red
        case .partial: return .orange
        case .pending, .off, .noData: return .secondary   // still to do isn't a warning
        }
    }
}

/// Start one: any end date; targets for protein, calories and sleep are fixed from here.
struct LockInStartSheet: View {
    @EnvironmentObject private var store: PhoneAppStore
    @Environment(\.dismiss) private var dismiss
    @State private var end = Calendar.current.date(byAdding: .day, value: 27, to: .now) ?? .now
    @State private var protein: Double = 160
    @State private var trackCalories = true
    @State private var calories: Double = 2500
    @State private var sleep: Double = 8.5
    @State private var loaded = false

    private var tomorrow: Date { Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now)) ?? .now }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Last day", selection: $end, in: tomorrow..., displayedComponents: .date)
                    Text("\(LockIn(start: .now, end: end, proteinG: 0, calories: nil, sleepHours: 0).totalDays()) days, starting today.")
                        .foregroundStyle(.secondary)
                } footer: {
                    Text("Pick any end date.")
                }
                Section("Every day") {
                    Stepper("Protein: \(Int(protein)) g", value: $protein, in: 50...300, step: 5)
                    Toggle("Track calories", isOn: $trackCalories)
                    if trackCalories {
                        Stepper("Calories: \(Int(calories)) kcal (±10%)", value: $calories, in: 1200...5000, step: 50)
                    }
                    Stepper("Sleep: \(sleep.formatted(.number.precision(.fractionLength(0...2)))) h", value: $sleep, in: 6...10, step: 0.25)
                }
                Section {
                    LabeledContent("Gym", value: "\(LockIn.sessionsPerWeek)+ sessions")
                    LabeledContent("More training", value: "\(LockIn.moreTrainingPerWeek)+ days, ticks itself")
                    LabeledContent("Abs", value: "1 session, on a rest day")
                    LabeledContent("Cardio", value: "1 (basketball counts)")
                    LabeledContent("Nights out", value: "\(LockIn.nightsOutPerWeek), planned")
                } header: {
                    Text("Every week")
                } footer: {
                    Text("Weeks run Monday to Sunday. Each day is marked, and each week's targets too. Protein is kept as the percentage of the target you got. A miss stays a miss and nothing resets. Behind on sessions, or missing abs, cardio or More training on Saturday and Sunday, Splitday and Sergeant Cluck push harder (noon and 3pm nudges too); the training itself doesn't change. You get a summary at the end.")
                }
            }
            .navigationTitle("Lock in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        store.startLockIn(end: end, proteinG: protein, calories: trackCalories ? calories : nil, sleepHours: sleep)
                        Haptics.success()
                        dismiss()
                    }
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let target = store.proteinTargetG { protein = (target / 5).rounded() * 5 }
                if let kcal = store.calorieCoach.target?.kcal { calories = Double(kcal) }
                sleep = max(8, (store.sleepNeed * 4).rounded() / 4)
            }
        }
    }
}

/// The summary (or "so far"): days hit, each target, weekly sessions, body weight and every missed day.
struct LockInSummaryView: View {
    @EnvironmentObject private var store: PhoneAppStore
    @Environment(\.dismiss) private var dismiss
    let lockIn: LockIn

    var body: some View {
        let records = store.lockInRecords(lockIn)
        let days = records.map(\.day)
        let closed = records.filter { !$0.input.isToday }
        NavigationStack {
            List {
                Section {
                    LabeledContent("Days", value: "\(days.count) of \(lockIn.totalDays())")
                    LabeledContent("Every target hit", value: "\(days.filter(\.perfect).count) days")
                    LabeledContent("Missed days", value: "\(days.filter(\.missed).count)")
                    let weeks = store.lockInWeeks(lockIn).filter { !$0.partial && $0.start.addingTimeInterval(7 * 86_400) <= .now }
                    if !weeks.isEmpty {
                        LabeledContent("Weeks with every weekly target", value: "\(weeks.filter(\.allMet).count) of \(weeks.count)")
                    }
                } header: {
                    Text("\(lockIn.start.formatted(.dateTime.day().month())) – \(lockIn.end.formatted(.dateTime.day().month().year()))")
                }
                Section("Each week") {
                    ForEach(store.lockInWeeks(lockIn), id: \.start) { week in
                        let ongoing = week.start.addingTimeInterval(7 * 86_400) > .now   // not judged until it's over
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Week of \(week.start.formatted(.dateTime.day().month()))\(ongoing ? " (so far)" : week.partial ? " (part)" : "")")
                                .font(.subheadline.weight(.semibold))
                            HStack(spacing: 12) {
                                weekTarget("Gym \(week.sessions)", week.gymMet, judged: !ongoing && !week.partial)
                                weekTarget("More training \(week.moreTraining)", week.moreTrainingMet, judged: !ongoing && !week.partial)
                                weekTarget("Abs", week.abs, judged: !ongoing && !week.partial)
                                weekTarget("Cardio", week.cardio, judged: !ongoing && !week.partial)
                            }
                            .font(.caption)
                        }
                    }
                    line("Training days missed", days.filter { $0.gym == .miss }.count)
                }
                Section {
                    // MK26.1: how much of the target you got, not pass/fail.
                    if let achieved = LockIn.proteinAchieved(days) {
                        LabeledContent("Achieved", value: "\(achieved)%")
                    }
                    hits(days.map(\.protein), unit: "days at 100%")
                    average(closed.map(\.input.proteinG), format: { "\(Int($0)) g" })
                } header: {
                    Text("Protein · \(Int(lockIn.proteinG)) g a day")
                } footer: {
                    Text("Each day counts up to 100%, so a big day doesn't cover a short one.")
                }
                if let target = lockIn.calories {
                    Section("Calories") {
                        hits(days.map(\.calories), unit: "days within 10% of \(Int(target))")
                        average(closed.compactMap(\.input.calories), format: { "\(Int($0)) kcal" })
                    }
                }
                Section("Sleep") {
                    hits(days.map(\.sleep), unit: "nights at \(lockIn.sleepHours.formatted(.number.precision(.fractionLength(0...2)))) h+")
                    average(records.compactMap(\.input.sleepHours), format: { "\($0.formatted(.number.precision(.fractionLength(1)))) h" })
                    let noData = days.filter { $0.sleep == .noData }.count
                    if noData > 0 { line("No sleep data", noData) }
                }
                if let change = weightChange {
                    Section("Body weight") { Text(change) }
                }
                let missed = days.filter(\.missed)
                if !missed.isEmpty {
                    Section("Missed days") {
                        ForEach(missed, id: \.date) { day in
                            LabeledContent(day.date.formatted(.dateTime.weekday(.abbreviated).day().month())) {
                                Text(missedText(day)).foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
            .navigationTitle(lockIn.isOver() ? "Lock-in summary" : "Lock-in so far")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    /// ✓ met, ✗ missed (a finished full week), ○ still open.
    private func weekTarget(_ title: String, _ met: Bool, judged: Bool) -> some View {
        HStack(spacing: 4) {   // not a Label: a List gives its icon a wide column
            Image(systemName: met ? "checkmark.circle.fill" : judged ? "xmark.circle" : "circle")
            Text(title)
        }
        .foregroundStyle(met ? Color.green : judged ? Color.red : Color.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func line(_ title: String, _ count: Int) -> some View {
        LabeledContent(title, value: "\(count)")
    }

    /// "18 of 21 days at 100%" (only finished days count, plus today once it's hit or missed).
    private func hits(_ marks: [LockIn.Mark], unit: String) -> some View {
        let counted = marks.filter { $0 == .hit || $0 == .miss || $0 == .partial }
        return Text(counted.isEmpty ? "No data yet" : "\(counted.filter { $0 == .hit }.count) of \(counted.count) \(unit)")
    }

    @ViewBuilder
    private func average(_ values: [Double], format: (Double) -> String) -> some View {
        if !values.isEmpty {
            LabeledContent("Average", value: format(values.reduce(0, +) / Double(values.count)))
        }
    }

    private func missedText(_ day: LockIn.Day) -> String {
        [("Gym", day.gym), ("Protein", day.protein), ("Calories", day.calories), ("Sleep", day.sleep)]
            .filter { $0.1 == .miss }.map { $0.0 }.joined(separator: " · ")
    }

    /// First weigh-in up to the first day vs the last one up to the last day.
    private var weightChange: String? {
        let points = store.healthKit.bodyWeight.sorted { $0.date < $1.date }
        let endOfLast = min(lockIn.end, Calendar.current.startOfDay(for: .now)).addingTimeInterval(86_400)
        guard let first = points.last(where: { $0.date < lockIn.start.addingTimeInterval(86_400) }) ?? points.first(where: { $0.date >= lockIn.start }),
              let last = points.last(where: { $0.date < endOfLast }), last.date > first.date else { return nil }
        let change = last.value - first.value
        let sign = change >= 0 ? "+" : "−"
        return "\(GFFormat.kg(first.value)) → \(GFFormat.kg(last.value)) kg (\(sign)\(GFFormat.kg(abs(change))))"
    }
}

// MARK: - MK26: why a session was skipped

/// "Why?" when a planned gym session is skipped: a quick pick or your own words. Sergeant Cluck judges the week's
/// skips on Sunday night (Weekly review): a good reason, or you lacking.
struct SkipReasonSheet: View {
    let question: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(question).font(.headline)
                }
                Section("Pick one") {
                    ForEach(SkipJudge.quickReasons, id: \.self) { reason in
                        Button(reason) { save(reason) }
                    }
                }
                Section {
                    TextField("In your own words", text: $text, axis: .vertical)
                        .lineLimit(1...4)
                    Button("Save") { save(text) }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("Sergeant Cluck judges the week's skips on Sunday night\(AskCoach.unavailableReason == nil ? " with Apple Intelligence" : ""): a good reason, or you lacking. It's in the weekly review.")
                }
                Section {
                    Button(SkipJudge.noReason, role: .destructive) { save(SkipJudge.noReason) }
                }
            }
            .navigationTitle("Why?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save(_ reason: String) {
        onSave(reason.trimmingCharacters(in: .whitespacesAndNewlines))
        dismiss()
    }
}

/// On Today: the oldest session missed in the last 7 days that hasn't been explained yet.
struct SkippedSessionPrompt: View {
    @EnvironmentObject private var store: PhoneAppStore
    @State private var asking: SkipItem?

    var body: some View {
        if let item = store.unansweredSkip {
            Button { asking = item } label: {
                LinkRow(icon: "questionmark.bubble.fill", title: "Missed \(item.session) on \(GoingOutText.weekday(item.day))",
                        detail: "Tell Sergeant Cluck why. He judges the week's skips on Sunday night.", tint: .orange)
            }
            .linkCard()
            .sheet(item: $asking) { item in
                SkipReasonSheet(question: "Why did you miss \(item.session) on \(GoingOutText.weekday(item.day))?") {
                    store.recordSkipReason($0, on: item.day, session: item.session)
                }
            }
        }
    }
}
