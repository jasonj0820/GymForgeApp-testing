import SwiftUI

// MARK: - What today is

/// MK21: what the home screen's top card is about today.
enum HomeToday {
    case inProgress
    case sick
    case travel
    /// Friday in the fixed split, before you've said whether you're playing.
    case askCourt(FixedSplit.Day)
    /// A basketball day (from the split, or planned in Plan week when `day` is nil).
    case basketball(FixedSplit.Day?)
    case run
    case train(WorkoutRoutine, FixedSplit.Day?)
    case done([WorkoutLog], next: WorkoutRoutine?)
    case rest(title: String, notes: [String], next: WorkoutRoutine?)
    case noRoutines

    /// The routine already offered in the top card (left out of "More workouts").
    var featuredRoutineID: UUID? {
        switch self {
        case .train(let routine, _): return routine.id
        case .done(_, let next), .rest(_, _, let next): return next?.id
        default: return nil
        }
    }
}

extension PhoneAppStore {
    /// MK24.4: basketball logged that day (a game or session recorded on the Watch or iPhone, or game stats,
    /// shots or drills logged in Basketball).
    func basketballLogged(on date: Date) -> Bool {
        let cal = Calendar.current
        return workoutLogs.contains { $0.routineID == CardioIDs.basketball && cal.isDate($0.startedAt, inSameDayAs: date) }
            || extras.hoops.games.contains { cal.isDate($0.date, inSameDayAs: date) }
            || extras.hoops.drillLogs.contains { cal.isDate($0.date, inSameDayAs: date) }
            || extras.hoops.shots.contains { cal.isDate($0.date, inSameDayAs: date) }
    }

    /// MK24.4: Sunday on the fixed split. No basketball logged today: a light session (abs and easy cardio)
    /// instead of full rest. Nothing that tires chest or back, so Monday stays fresh.
    func sundaySuggestion(next: WorkoutRoutine?) -> HomeToday? {
        let cal = Calendar.current
        guard fixedSplitOn, cal.component(.weekday, from: .now) == 1, goingOut(on: .now) == nil else { return nil }
        if let light = workoutLogs.last(where: { $0.routineID == FixedSplit.sundayLightID && cal.isDateInToday($0.startedAt) }) {
            return .done([light], next: next)
        }
        guard !basketballLogged(on: .now) else { return nil }
        let day = FixedSplit.Day(kind: .rest, title: "No basketball logged",
                                 notes: ["No basketball today, so here's an easy one: abs and 20 minutes of easy cardio. Nothing that tires chest or back before Monday, and it doesn't count toward the week's sessions.",
                                         "Playing later? Log the game and this goes away."])
        return .train(FixedSplit.sundayLight, day)
    }

    /// A run / basketball planned for today (Plan week) and not done yet.
    var plannedCardioToday: ActivityKind? {
        guard let id = extras.dayPlan(on: .now)?.routineID else { return nil }
        let kind: ActivityKind? = id == CardioIDs.run ? .run : (id == CardioIDs.basketball ? .basketball : nil)
        guard let kind, !workoutLogs.contains(where: { $0.routineID == id && Calendar.current.isDateInToday($0.startedAt) }) else { return nil }
        return kind
    }

    /// Today in one answer: a workout in progress, a sick / travel day, the fixed split's day, what's
    /// planned, what's already done, a rest day — otherwise the routine you've gone longest without.
    var homeToday: HomeToday {
        if activeWorkout != nil { return .inProgress }
        switch todayPlanKind {
        case .ill?: return .sick
        case .travel?: return .travel
        default: break
        }
        let trained = workoutLogs.filter { $0.countsAsTraining && Calendar.current.isDateInToday($0.startedAt) }
        let split: FixedSplit.Day? = fixedSplitOn ? splitToday : nil
        // MK23: on the fixed split, "up next" is the split's next session (it used to show whichever
        // routine you'd gone longest without, e.g. Leg Day on a Sunday when Monday is chest).
        let next = (split != nil ? splitNextRoutine : nil) ?? suggestedRoutine
        if let split {
            switch split.kind {
            case .askCourt:
                return .askCourt(split)
            case .basketball:
                return .basketball(split)
            case .rest:
                if trained.isEmpty {
                    if let sunday = sundaySuggestion(next: next) { return sunday }   // MK24.4
                    return .rest(title: split.title, notes: split.notes, next: next)
                }
            case .train, .microChest:
                break
            }
        }
        if let routine = splitRoutineToday { return .train(routine, split) }
        if let routine = plannedRoutineToday {
            // MK24.4: moved here with "Going out?" (rotating routines): lighter, like on the fixed split
            // (MK24.5: one set less for every muscle).
            if !fixedSplitOn, let moved = movedIn(on: .now) {
                let from = moved.day.formatted(.dateTime.weekday(.wide))
                return .train(FixedSplit.lighter(routine),
                              FixedSplit.Day(kind: .rest, title: "Moved from \(from)",
                                             notes: ["Moved from \(from) because you're going out. Lighter: one set less for every muscle."]))
            }
            return .train(routine, split)
        }
        if let cardio = plannedCardioToday { return cardio == .run ? .run : .basketball(nil) }
        if !trained.isEmpty { return .done(trained, next: next) }
        if isRestDay(.now) {
            return .rest(title: "Recover today", notes: ["No session today. Undo it under This week if plans change."], next: next)
        }
        if let next { return .train(next, nil) }
        return .noRoutines
    }
}

// MARK: - Home

/// MK21: the home screen, pared back to what you open a gym app for — today's session with Start at the
/// top, the week, anything that needs you, protein, and quick starts. The longer cards moved to the Body
/// tab: Nutrition & phase (full protein / calories / bulk-cut) and Sleep & recovery (sleep + readiness).
struct TodayView: View {
    @EnvironmentObject private var store: PhoneAppStore
    @State private var askMoreTraining = false
    @State private var showMoreTraining = false
    @State private var showWeighIn = false
    @State private var quickAdd: QuickAdd?
    @AppStorage("checkin.dismissedDay") private var dismissedDay = ""
    private var checkInDismissed: Bool {
        get { dismissedDay == Date.now.formatted(.iso8601.year().month().day()) }
        nonmutating set { dismissedDay = newValue ? Date.now.formatted(.iso8601.year().month().day()) : "" }
    }

    var body: some View {
        let today = store.homeToday
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Long-press the title to open the private More Training section.
                VStack(alignment: .leading, spacing: 2) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text("Today")
                        .font(.largeTitle.bold())
                }
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 0.8) {
                    Haptics.heavy()
                    askMoreTraining = true
                }

                if let restored = store.restoredBackupDate {
                    Label("Restored your data from the iCloud backup of \(restored.formatted(date: .abbreviated, time: .shortened)).",
                          systemImage: "icloud.and.arrow.down")
                        .font(.footnote)
                        .card()
                }
                BreakBanner()
                BigNightBanner()   // MK24 (110)
                CluckPraiseCard()  // MK24 (153)
                // MK23: a failed save used to be silent.
                if let problem = store.saveProblem {
                    NavigationLink { DiagnosticsView() } label: {
                        Label("Your latest changes aren't being saved (\(problem)). Tap for details; don't close the app until this clears.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.leading)
                            .card()
                    }
                    .buttonStyle(.plain)
                }

                HomeHeroCard(today: today)
                LockInCard()   // MK24.7
                // MK24: no sleep or heart-rate data for today, and no check-in yet: ask in three taps.
                if store.readiness == nil, Calendar.current.component(.hour, from: .now) < 15, !checkInDismissed {
                    ReadinessCheckInCard()
                        .overlay(alignment: .topTrailing) {
                            Button { checkInDismissed = true } label: { Image(systemName: "xmark").font(.caption.bold()) }
                                .buttonStyle(.borderless).padding(14).accessibilityLabel("Not today")
                        }
                }
                SundayResetCard()
                DayTimelineCard()
                DayNotesCard()
                HomeRoutineCard(showWeighIn: $showWeighIn)
                HomeWeekCard()
                HomeHeadsUpCard(showWeighIn: $showWeighIn)
                // Sleep shows here only when it's time to act: around bedtime, or while "Going to sleep" is running.
                // The rest of the time it's on Body → Sleep & recovery.
                if store.inBedtimeWindow() || SleepHealth.manualStart != nil {
                    SleepCard()
                }
                HomeFuelCard()
                HomeQuickStart(excluding: today.featuredRoutineID)
            }
            .padding()
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .alert("More training?", isPresented: $askMoreTraining) {
            Button("Yes") {
                // Latest body fat (only if measured in the last ~4 months), read-only for the gap advice.
                let latestFat = store.healthKit.bodyFat.max(by: { $0.date < $1.date })
                MTVault.gymBodyFatPercent = latestFat.flatMap { $0.date > Date.now.addingTimeInterval(-120 * 86_400) ? $0.value : nil }
                Task {
                    if await MTVault.shared.unlock() { showMoreTraining = true }
                }
            }
            Button("No", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showMoreTraining) {
            MTRootView()
                .environmentObject(MTVault.shared)
        }
        .sheet(isPresented: $showWeighIn) { WeighInSheet().environmentObject(store) }
        .sheet(item: $quickAdd) { kind in
            if kind == .nightOut {
                NightOutPlanner().environmentObject(store)   // MK24.5
            } else if kind == .lockIn {
                LockInStartSheet().environmentObject(store)  // MK24.7
            } else {
                QuickAddSheet(kind: kind).environmentObject(store)
            }
        }
        .refreshable { await store.appBecameActive() }
        .onReceive(NotificationCenter.default.publisher(for: .openMoreTraining)) { _ in
            if !showMoreTraining { askMoreTraining = true }
        }
        .toolbar {
            // MK15: More Training in plain sight (still Face ID / passcode). Long-pressing the title still works.
            Button { askMoreTraining = true } label: { Label("More Training", systemImage: "lock.shield.fill") }
            QuickAddMenu(sheet: $quickAdd, showWeighIn: $showWeighIn)
            NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
        }
    }
}
