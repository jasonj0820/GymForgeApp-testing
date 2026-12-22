import SwiftUI

// MARK: - What today is

/// MK21: what the home screen's top card is about today.
enum HomeToday {
    case inProgress
    case sick
    case travel
    case run
    case basketball
    /// `FixedSplit.Day`: the title and notes shown with it.
    case train(WorkoutRoutine, FixedSplit.Day?)
    case done([WorkoutLog], next: WorkoutRoutine?)
    case rest(title: String, notes: [String], next: WorkoutRoutine?)
    case noRoutines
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

    /// MK25: the split's rest day (MK27: Thursday) with no abs session yet this week (the abs at the end of chest and
    /// back days count once they add up to 6 sets): the abs session, its own session. It doesn't count toward the
    /// week's gym sessions.
    func restDayAbs(next: WorkoutRoutine?) -> HomeToday? {
        let cal = Calendar.current
        if let abs = workoutLogs.last(where: { $0.routineID == FixedSplit.absSessionID && cal.isDateInToday($0.startedAt) }) {
            return .done([abs], next: next)
        }
        guard !absDone(inWeekOf: .now) else { return nil }
        let split = splitDay(on: .now)
        return .train(FixedSplit.absSession, FixedSplit.Day(kind: .rest, title: "\(split?.title ?? "Rest day") · abs",
                                                            notes: ["Just this week's abs today."] + (split?.notes ?? [])))
    }

    /// A run / basketball planned for today and not done yet.
    var plannedCardioToday: ActivityKind? {
        guard let kind = extras.cardioPlanned(on: .now) else { return nil }
        let done = kind == .basketball ? basketballLogged(on: .now)
            : workoutLogs.contains { $0.routineID == CardioIDs.run && Calendar.current.isDateInToday($0.startedAt) }
        return done ? nil : kind
    }

    /// Today in one answer: a workout in progress, a sick or travel day, today's session, the run or game on top of
    /// it, what's already done, or rest. Without a split, otherwise the routine you've gone longest without.
    var homeToday: HomeToday {
        if activeWorkout != nil { return .inProgress }
        let day = dayOn(.now)
        if day == .sick { return .sick }
        if day == .travel { return .travel }
        // MK23: on the split, "up next" is its next session, not whichever routine you'd gone longest without.
        let next = nextSplitSession?.routine ?? suggestedRoutine
        if let routine = sessionToday { return .train(routine, sessionNote(day)) }
        if let cardio = plannedCardioToday { return cardio == .run ? .run : .basketball }
        let logged = workoutLogs.filter { Calendar.current.isDateInToday($0.startedAt) && $0.routineID != FixedSplit.absSessionID }
        if !logged.isEmpty { return .done(logged, next: next) }
        switch day {
        case .rest(let chosen):
            if !chosen, let abs = restDayAbs(next: next) { return abs }
            if chosen, goingOut(on: .now) == nil {
                return .rest(title: "Rest day", notes: ["You're resting today. Changed your mind? It's under Change today."], next: next)
            }
            let split = splitDay(on: .now)
            return .rest(title: split?.title ?? "Going out: no gym today", notes: split?.notes ?? [], next: next)
        case .basketball: return .rest(title: "Basketball done", notes: [], next: next)   // logged as stats or drills
        default:
            if let next { return .train(next, nil) }
            return .noRoutines
        }
    }

    /// The top card's line about today's session: the split's own, or why it's a different one.
    private func sessionNote(_ day: DayOn) -> FixedSplit.Day? {
        guard case .gym(_, _, let chosen) = day else { return nil }
        let split = splitDay(on: .now)
        guard chosen else {
            // Rotating routines: moved here with "Going out" (on the split, its own notes say so).
            return split ?? movedIn(on: .now).map { move in
                let from = move.day.formatted(.dateTime.weekday(.wide))
                return FixedSplit.Day(kind: .rest, title: "Moved from \(from)",
                                      notes: ["Moved from \(from) because you're going out. Lighter: one set less for every muscle."])
            }
        }
        guard let split else { return FixedSplit.Day(kind: .rest, title: "Planned") }
        return FixedSplit.Day(kind: .rest, title: "Your pick", notes: ["Instead of the split's \(split.title.lowercased())."])
    }
}

// MARK: - Home

/// MK21: the home screen, pared back to what you open a gym app for. MK28: today's session first, then what's
/// running or waiting on you, the routine, the week and food. Your other workouts are on the Workouts tab.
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

                StepTimerCard()   // MK28: only while one is running
                HomeHeroCard(today: today)
                // Around bedtime, or while "Going to sleep" is running. The rest of the time it's on Body → Sleep & recovery.
                if store.inBedtimeWindow() || SleepHealth.manualStart != nil {
                    SleepCard()
                }
                SkippedSessionPrompt()   // MK26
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
                HomeRoutineCard(showWeighIn: $showWeighIn)
                HomeWeekCard()
                HomeHeadsUpCard()
                HomeFuelCard()
                DayTimelineCard()
                DayNotesCard()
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
            if kind == .lockIn {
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
