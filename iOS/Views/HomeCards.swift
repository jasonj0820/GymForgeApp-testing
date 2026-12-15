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
        case .basketball, .askCourt: return .orange
        case .train, .noRoutines: return .accentColor
        }
    }

    @ViewBuilder
    private var content: some View {
        switch today {
        case .inProgress: inProgress
        case .sick: sick
        case .travel: travel
        case .askCourt(let day): askCourt(day)
        case .basketball(let day): basketball(day)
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

    @ViewBuilder
    private var courtChange: some View {
        if store.fixedSplitOn, store.courtToday != nil {
            Button("Change basketball answer") { store.courtToday = nil }
                .font(.caption)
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

    /// The routine after today's, offered quietly (rest days and once you've trained).
    private func nextUp(_ routine: WorkoutRoutine) -> some View {
        HStack(spacing: 10) {
            NavigationLink {
                SessionPreviewView(routine: routine)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("UP NEXT").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    Text(routine.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button("Start") { Task { await store.startWorkout(routine) } }
                .buttonStyle(.bordered)
                .disabled(routine.exercises.isEmpty)
        }
        .padding(.top, 2)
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

    private func train(_ routine: WorkoutRoutine, split: FixedSplit.Day?) -> some View {
        let light = ((store.readiness?.suggestLightSession ?? false) || store.comebackSuggested) && !store.profile.isDeloadActive()
        return VStack(alignment: .leading, spacing: 12) {
            eyebrow(split.map { "Today · \($0.title)" } ?? "Up next", "bolt.fill")
            VStack(alignment: .leading, spacing: 4) {
                Text(routine.name).font(.title.bold())
                Text(meta(routine)).font(.subheadline).foregroundStyle(.secondary)
            }
            notes(split?.notes ?? [])
            blockLine
            // "+ Watch" only when the Watch app is really there.
            bigButton(store.watchBridge.isWatchReady ? "Start on iPhone + Watch" : "Start workout", "play.fill") {
                Task { await store.startWorkout(routine) }
            }
            .disabled(routine.exercises.isEmpty)
            HStack(spacing: 8) {
                NavigationLink {
                    SessionPreviewView(routine: routine)
                } label: {
                    Label("Plan & coaching", systemImage: "list.bullet.clipboard").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                if light {
                    Button {
                        Task { await store.startWorkout(routine, light: true) }
                    } label: {
                        Label("Light session", systemImage: "leaf").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.green)
                    .disabled(routine.exercises.isEmpty)
                }
            }
            .font(.subheadline)
            courtChange
            GoingOutRow()   // MK24.4
            RestSwapRow()   // MK25
        }
    }

    private func done(_ logs: [WorkoutLog], next: WorkoutRoutine?) -> some View {
        let sets = logs.reduce(0) { $0 + $1.totalSets }
        let minutes = Int((logs.reduce(0.0) { $0 + $1.duration } / 60).rounded())
        let latest = logs.max { $0.startedAt < $1.startedAt }
        return VStack(alignment: .leading, spacing: 10) {
            eyebrow("Done today", "checkmark.seal.fill")
            Text(logs.map(\.routineName).joined(separator: " + ")).font(.title.bold())
            Text("\(sets) sets · \(minutes) min")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            blockLine
            if let latest {
                Button {
                    store.summaryLog = latest
                } label: {
                    Label("View summary", systemImage: "doc.text.magnifyingglass").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .font(.subheadline)
            }
            if let next { nextUp(next) }
        }
    }

    private func rest(title: String, lines: [String], next: WorkoutRoutine?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            eyebrow("Rest day", "moon.zzz.fill")
            Text(title).font(.title.bold())
            notes(lines)
            GoingOutRestRow()   // MK24.4
            RestSwapRow()   // MK25
            blockLine
            if let next { nextUp(next) }
        }
    }

    private func askCourt(_ day: FixedSplit.Day) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            eyebrow("Today", "basketball.fill")
            Text("Playing basketball today?").font(.title2.bold())
            notes(day.notes)
            VStack(spacing: 8) {
                Button { store.courtToday = .fullCourt } label: {
                    Label("Full-court / hard pickup: skip chest", systemImage: "basketball.fill").frame(maxWidth: .infinity, alignment: .leading)
                }
                Button { store.courtToday = .light } label: {
                    Label("Light shootaround: 25-min micro chest", systemImage: "basketball").frame(maxWidth: .infinity, alignment: .leading)
                }
                Button { store.courtToday = FixedSplit.Court.none } label: {
                    Label("No basketball: full chest day", systemImage: "dumbbell.fill").frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.bordered)
            .font(.subheadline)
            GoingOutRow()   // MK24.4
        }
    }

    private func basketball(_ day: FixedSplit.Day?) -> some View {
        let played = store.workoutLogs.contains { $0.routineID == CardioIDs.basketball && Calendar.current.isDateInToday($0.startedAt) }
        return VStack(alignment: .leading, spacing: 10) {
            eyebrow(day == nil ? "Planned today" : "Today", "basketball.fill")
            Text(day?.title ?? "Basketball").font(.title.bold())
            notes(day?.notes ?? [])
            if played {
                Label("Basketball logged today", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                bigButton("Start basketball", "basketball.fill") { cardioSetup = .basketball }
                    .disabled(store.phoneRecorder.isActive)
            }
            courtChange
        }
    }

    private var run: some View {
        VStack(alignment: .leading, spacing: 10) {
            eyebrow("Planned today", "figure.run")
            Text("Run").font(.title.bold())
            bigButton("Start run", "figure.run") { cardioSetup = .run }
                .disabled(store.phoneRecorder.isActive)
        }
    }

    private var sick: some View {
        VStack(alignment: .leading, spacing: 8) {
            eyebrow("Sick day", "cross.case.fill")
            Text("Rest up").font(.title.bold())
            Text("This week's goal is lowered and Sergeant Cluck is standing down.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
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

// MARK: - This week

/// The week at a glance: sessions against your goal, the day row, other goals, Sergeant Cluck.
struct HomeWeekCard: View {
    @EnvironmentObject private var store: PhoneAppStore
    @State private var askRestReason = false   // MK26

    var body: some View {
        let stats = store.consistency
        let goals = TrainingGoalTracker.progress(goals: store.profile.trainingGoals, liftGoal: store.thisWeekGoal,
                                                 logs: store.workoutLogs, cardio: store.cardioSessions)
            .filter { $0.kind != .lifting }
        let loggedToday = store.workoutLogs.contains { Calendar.current.isDateInToday($0.startedAt) }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").font(.headline)
                Spacer()
                Text("\(stats.thisWeekCount) / \(stats.weeklyGoal)").font(.title3.bold().monospacedDigit())
                Text("sessions").font(.subheadline).foregroundStyle(.secondary)
            }
            GymWeekRow(logs: store.workoutLogs, restDays: store.extras.restDays, plans: store.extras.dayPlans)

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
                CluckBanner(snapshot: store.cluckSnapshot) { store.skipToday(reason: $0) }   // MK26: asks why first
            }

            HStack(spacing: 8) {
                if !loggedToday {
                    Button {
                        // MK26: resting on a day with a session planned is a skip: why?
                        if !store.isRestDay(.now) && store.trainingDayToday { askRestReason = true } else { store.toggleRestDay() }
                    } label: {
                        Label(store.isRestDay(.now) ? "Undo rest day" : "Rest day today",
                              systemImage: store.isRestDay(.now) ? "arrow.uturn.backward" : "moon.zzz")
                            .frame(maxWidth: .infinity)
                    }
                    .tint(store.isRestDay(.now) ? .gray : .indigo)
                }
                NavigationLink { WeekPlanView() } label: {
                    Label("Plan week", systemImage: "calendar").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .font(.subheadline)
            .lineLimit(1)
            NightOutLink()   // MK24.5
        }
        .card()
        .sheet(isPresented: $askRestReason) {
            SkipReasonSheet(question: "Resting instead of \(store.sessionTitle(on: .now).lowercased()) today. Why?") { store.restToday(reason: $0) }
        }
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

/// Everything that used to be its own card when it needed you — weigh-in, reviews, planning, recovery,
/// phase warnings, the coach's top note — as one-line rows. Hidden when there's nothing.
struct HomeHeadsUpCard: View {
    @EnvironmentObject private var store: PhoneAppStore
    @EnvironmentObject private var dayfold: DayfoldStore
    @Binding var showWeighIn: Bool

    var body: some View {
        let readiness = store.readiness
        let lowRecovery = readiness?.suggestLightSession ?? false
        let review = store.blockReview
        let phase = store.phaseCoach
        let phaseAlert = phase.muscleWarning ?? phase.deloadSuggestion ?? phase.miniCutPrompt
        let insight = store.coachInsights.first { $0.kind != .recovery || readiness == nil }
        // MK23: when the routine card above already lists the weigh-in step, don't ask for it twice.
        let inRoutine = dayfold.todayRows().contains { RoutineOrder.needsWeighIn($0, store: store) }
        let weighIn = Calendar.current.component(.weekday, from: .now) == 1 && store.extras.weighIn(on: .now) == nil && !inRoutine
        let backupStale = !Demo.isOn && BackupStatus.isStale(workouts: store.workoutLogs.count)
        // With the fixed-day split on, the split already says which days you train — no prompt to plan.
        let planWeek = store.weekNeedsPlan && store.todayPlanKind == nil && !store.fixedSplitOn
        let reviewDue = store.weeklyReviewDue
        let hasPhase = phase.miniCutDone || phaseAlert != nil
        let urgent = weighIn || reviewDue || review != nil || planWeek || lowRecovery || backupStale
        if urgent || hasPhase || insight != nil {
            VStack(alignment: .leading, spacing: 0) {
                Text("For you").font(.headline).padding(.bottom, 4)
                if weighIn {
                    Button { showWeighIn = true } label: {
                        row("scalemass.fill", .accentColor, "Sunday weigh-in", "Log this week's weight and body fat.")
                    }
                }
                if backupStale {
                    NavigationLink { SettingsDataPage() } label: {
                        row("externaldrive.badge.exclamationmark", .orange,
                            BackupStatus.daysSinceFull.map { "Last full backup was \($0) days ago" } ?? "No full backup yet",
                            "More Training can't be recovered after a re-sign without one. Turn on the automatic backup.")
                    }
                }
                if reviewDue {
                    Button { store.showWeeklyReview = true } label: {
                        row("chart.bar.doc.horizontal", .accentColor, "Your weekly review is ready", nil)
                    }
                }
                if let review {
                    NavigationLink { BlockReviewView(review: review) } label: {
                        row("flag.checkered", .accentColor, "Block review", review.headline)
                    }
                }
                if planWeek {
                    NavigationLink { WeekPlanView() } label: {
                        row("calendar", .accentColor, "Plan your week", "Pick your training and rest days — planned rest keeps Sergeant Cluck calm.")
                    }
                }
                if lowRecovery, let readiness {
                    NavigationLink { RecoveryView() } label: {
                        row("bed.double.fill", .orange, "Recovery is low (\(readiness.score))", "Consider the light session today.")
                    }
                }
                if phase.miniCutDone {
                    NavigationLink { PhaseView() } label: {
                        row("flag.checkered", .green, "Mini-cut finished", "Back to bulking?")
                    }
                } else if let phaseAlert {
                    NavigationLink { PhaseView() } label: {
                        row(phaseAlert.severe ? "exclamationmark.triangle.fill" : "lightbulb.fill",
                            phaseAlert.severe ? .red : .orange, phaseAlert.title, nil)
                    }
                }
                if let insight {
                    NavigationLink { CoachView() } label: {
                        row(insight.systemImage, .accentColor, insight.title, insight.message)
                    }
                }
            }
            .buttonStyle(.plain)
            .card()
        }
    }

    private func row(_ icon: String, _ color: Color, _ title: String, _ detail: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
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
                }
                .tint(day.creatine ? .green : .gray)
            }
            .buttonStyle(.bordered)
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

// MARK: - Quick starts

/// Your other routines as compact rows (tap for the plan, Start to go), then run / basketball.
struct HomeQuickStart: View {
    @EnvironmentObject private var store: PhoneAppStore
    /// The routine already on the top card.
    let excluding: UUID?

    var body: some View {
        let routines = store.routines.filter { $0.id != excluding }
        VStack(alignment: .leading, spacing: 12) {
            if !routines.isEmpty {
                Text(excluding == nil ? "Workouts" : "More workouts").font(.title3.bold())
                VStack(spacing: 0) {
                    ForEach(Array(routines.enumerated()), id: \.element.id) { index, routine in
                        if index > 0 { Divider() }
                        row(routine)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
            }
            CardioStartCard()
        }
    }

    private func row(_ routine: WorkoutRoutine) -> some View {
        let last = store.lastDone(routine)
        let count = routine.exercises.count
        let detail = "\(count) exercise\(count == 1 ? "" : "s") · "
            + (last > .distantPast ? "last done " + last.formatted(.relative(presentation: .named)) : "not done yet")
        return HStack(spacing: 10) {
            NavigationLink {
                SessionPreviewView(routine: routine)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(routine.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button("Start") { Task { await store.startWorkout(routine) } }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(routine.exercises.isEmpty || store.activeWorkout != nil)
        }
        .padding(.vertical, 9)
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
            if readiness.suggestLightSession {
                Text("Consider a light session today — one less set and ~10% lighter, without affecting your progression.")
                    .font(.footnote)
            }
        }
        .card()
    }
}


// MARK: - MK24.4: "Going out?"

/// Under today's session: going out tonight? Opens the night-out planner on today: skip the session, or move
/// it to a free day this week (Sunday at the latest), one set less for every muscle.
/// On a day that took a moved session: undo instead.
struct GoingOutRow: View {
    @EnvironmentObject private var store: PhoneAppStore
    var day: Date = .now
    @State private var planning = false

    var body: some View {
        if let moved = store.movedIn(on: day) {
            Button { store.undoGoingOut(moved) } label: {
                Label("Moved here from \(GoingOutText.weekday(moved.day)) · Undo", systemImage: "arrow.uturn.backward")
            }
            .font(.caption)
        } else if store.canGoOut(on: day) {
            Button { planning = true } label: {
                Label("Going out?", systemImage: "party.popper")
            }
            .font(.caption)
            .sheet(isPresented: $planning) {
                NightOutPlanner(night: day).environmentObject(store)
            }
        }
    }
}

/// MK25: the rest day before chest on the fixed split (MK27: Thursday): train Friday's chest today and take Friday off instead.
struct RestSwapRow: View {
    @EnvironmentObject private var store: PhoneAppStore

    var body: some View {
        let cal = Calendar.current
        if store.fixedSplitOn, cal.component(.weekday, from: .now) == 5,
           !store.workoutLogs.contains(where: { $0.countsAsTraining && cal.isDateInToday($0.startedAt) }),
           let friday = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: .now)), store.goingOut(on: friday) == nil,
           let chest = store.splitRoutine(.chest, on: friday) {   // MK27.1: Friday's, so Chest 2
            Button { Task { await store.startWorkout(chest) } } label: {
                Label("Train chest today, rest Friday instead", systemImage: "arrow.left.arrow.right")
            }
            .font(.caption)
        }
    }
}

/// On the rest card: undo a night out, or do tomorrow's session today because you're going out tomorrow.
struct GoingOutRestRow: View {
    @EnvironmentObject private var store: PhoneAppStore

    var body: some View {
        if let move = store.goingOut(on: .now) {
            Button { store.undoGoingOut(move) } label: {
                Label(move.skipped ? "Staying in? Put today's session back" : "Staying in? Undo the move", systemImage: "arrow.uturn.backward")
            }
            .font(.caption)
        } else if let tomorrow = store.goingOutTomorrowOffer {
            Button { store.moveSession(from: tomorrow, to: .now) } label: {
                Label("Going out tomorrow? Do \(GoingOutText.weekday(tomorrow))'s session today, one set less per muscle", systemImage: "party.popper")
            }
            .font(.caption)
        }
    }
}

// MARK: - MK24.5: plan a night out ahead

/// On the week card: nights out already planned, and the way in to plan one.
struct NightOutLink: View {
    @EnvironmentObject private var store: PhoneAppStore
    @State private var planning = false

    var body: some View {
        let planned = store.upcomingNightsOut
        Button { planning = true } label: {
            if let first = planned.first {
                Label(GoingOutText.summary(first) + (planned.count > 1 ? " · +\(planned.count - 1) more" : ""),
                      systemImage: "party.popper.fill")
            } else {
                Label("Going out this week? Plan the night", systemImage: "party.popper")
            }
        }
        .font(.subheadline)
        .tint(planned.isEmpty ? Color.accentColor : Color.indigo)
        .sheet(isPresented: $planning) {
            NightOutPlanner().environmentObject(store)
        }
    }
}

/// Pick the night. Splitday shows the session you'd miss and suggests what to do with it: going out Friday
/// moves chest to Thursday, one set less for every muscle; Monday's or Tuesday's is skipped (Friday / Saturday
/// make up for it, MK27). Nights already planned can be undone here.
struct NightOutPlanner: View {
    @EnvironmentObject private var store: PhoneAppStore
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Date]
    /// Opened on one night (Today's "Going out?", Plan week): close once it's planned.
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
                    Text("The session you'd miss goes to a free day that week (Sunday at the latest, the end of the week) with one set less for every muscle, or it's skipped and comes off that week's goal. Sergeant Cluck stays at ease on the night.")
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
                    Label("Move to \(GoingOutText.label(target))", systemImage: "arrow.right.circle.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            case .skip:
                Text("Skip it").font(.headline)
                Text(plan.advice.why).font(.subheadline).foregroundStyle(.secondary)
                Text("It comes off \(goalWords).").font(.subheadline)
                Button { choose(.skip) } label: {
                    Label("Skip \(GoingOutText.whose(night)) session", systemImage: "party.popper.fill").frame(maxWidth: .infinity)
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
    static func question(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? "Going out today?" : "Going out on \(weekday(date))?"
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
        case .pending, .partial: return .orange
        case .off, .noData: return .secondary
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
        Label(title, systemImage: met ? "checkmark.circle.fill" : judged ? "xmark.circle" : "circle")
            .foregroundStyle(met ? Color.green : judged ? Color.red : Color.secondary)
            .lineLimit(1)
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
            VStack(alignment: .leading, spacing: 8) {
                Label("Missed \(GoingOutText.weekday(item.day))'s session", systemImage: "questionmark.bubble.fill")
                    .font(.headline)
                Text("\(item.session) didn't happen. Why? Sergeant Cluck judges the week's skips on Sunday night.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button { asking = item } label: {
                    Label("Tell him why", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .card()
            .sheet(item: $asking) { item in
                SkipReasonSheet(question: "Why did you miss \(GoingOutText.weekday(item.day))'s \(item.session.lowercased())?") {
                    store.recordSkipReason($0, on: item.day, session: item.session)
                }
            }
        }
    }
}
