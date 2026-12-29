import Foundation
import Combine
import SwiftUI
import WidgetKit
import UserNotifications

@MainActor
final class PhoneAppStore: ObservableObject {
    @Published var routines: [WorkoutRoutine] = []
    @Published var workoutLogs: [WorkoutLog] = [] {
        didSet {
            progressCache = nil
            refreshCluck()
        }
    }
    /// MK29: the linked lifts and the log on their usual scale (`progressData`), until the log changes.
    var progressCache: ProgressData?
    /// MK29: a set far above the usual one, waiting for your answer before it's logged.
    @Published var outlierAsk: OutlierQuestion?
    @Published var weeklyGoal: Int = 5
    @Published var profile = UserProfile()
    @Published var activeWorkout: ActiveWorkoutState? {
        didSet {
            activeWorkoutChanged(from: oldValue)
            // Starting (or ending) a workout calms Sergeant Cluck down.
            if (oldValue == nil) != (activeWorkout == nil) {
                startBrief = nil
                refreshCluck()
            }
        }
    }
    /// MK29.2: Start was tapped: your coach's brief is up, and its button opens the workout.
    @Published var startBrief: StartBrief?
    /// Live workout screen is open (full screen). Starting a workout opens it straight away.
    @Published var showWorkout = false
    /// Finished-workout summary sheet.
    @Published var summaryLog: WorkoutLog?
    /// Banner shown on the workout screen when a set is a PR.
    @Published var prBanner: PRHit?
    /// The green tick that pops up when a set is logged (on iPhone or Watch).
    @Published var setTick: SetTick?
    /// Weekly review sheet (Sunday night notification, or the Today card).
    @Published var showWeeklyReview = false
    /// Runs and basketball (details; each also has a workout log so it counts for the week).
    @Published var cardioSessions: [CardioSession] = []
    /// Live numbers from the Watch during a run / basketball session.
    @Published var liveCardio: ActivityProgress?
    /// Shown after a run / basketball session arrives from the Watch.
    @Published var cardioSummary: CardioSession?
    /// Set when data was restored from iCloud on a fresh install.
    @Published var restoredBackupDate: Date?
    /// Day this week's "Not today" snooze was used.
    @Published var cluckSnoozedDay: Date? = CluckStore.load()?.snoozedDay
    /// Rest days, pain flags, nutrition, tape measurements.
    @Published var extras = GymExtras() {
        didSet { if extras.liftLinks != oldValue.liftLinks { progressCache = nil } }
    }
    /// MK23: why the last save failed (nil = saving normally). Shown on Today and in Diagnostics.
    @Published private(set) var saveProblem: String?
    /// MK24: how many readings the last Apple Health export import added.
    var lastImportAdded = 0

    let healthKit = HealthKitClient()
    let watchBridge = PhoneWatchBridge()
    /// Dayfold (routines + before-bed checklist), merged into GymForge in MK12.
    private(set) var dayfold: DayfoldStore?

    /// One instance for the app and the background Shortcuts action, with Dayfold wired in.
    static let shared: PhoneAppStore = {
        let store = PhoneAppStore()
        let dayfold = DayfoldStore()
        store.dayfold = dayfold
        // MK28: no bag to pack when you train at home.
        dayfold.gymTomorrow = { [weak store] in store?.extras.trainingAtHome == true ? nil : store?.gymSessionTomorrow() }
        dayfold.onChange = { [weak store] in store?.dayfoldChanged() }
        // MK28: the split has its own abs (chest, back and rest days), so the routine only adds them without it.
        dayfold.isRestDay = { [weak store] in store.map { !$0.fixedSplitOn && $0.isRestDay() } ?? false }
        dayfold.mealPrepTitle = { [weak store] in MealPrep.title(target: store?.proteinTargetG) }
        // MK24 (119): sick and travel days pause the routine.
        dayfold.isPaused = { [weak store] date in store?.extras.dayPlan(on: date)?.kind.isExcused ?? false }
        DayfoldNotifications.isPaused = { [weak store] date in
            MainActor.assumeIsolated { store?.extras.dayPlan(on: date)?.kind.isExcused ?? false }
        }
        // MK23: one Sunday ping, not two, when the routine already reminds you to weigh in.
        WeighInReminder.coveredByRoutine = { [weak dayfold] in
            guard let config = dayfold?.snapshot.configuration else { return false }
            let reminded = config.routines.contains { $0.kind == .weekly && $0.remindersEnabled }
            return reminded && config.tasks.contains {
                $0.enabled && $0.routine == .weekly && $0.weekdays.contains(WeighIn.weekday) && $0.isWeighIn
            }
        }
        return store
    }()
    let cloud = CloudBackup()
    let liveActivity = LiveActivityManager()
    /// MK10: runs / basketball recorded on the iPhone (no Watch).
    let phoneRecorder = PhoneActivityRecorder()
    /// When the Watch last sent run / basketball numbers (the card is cleared if they stop coming).
    var lastCardioProgressAt: Date?
    var cardioStaleTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var seenPRs = Set<UUID>()
    private var bannerTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var restBuzzTask: Task<Void, Never>?
    private var restBuzzEnd: Date?
    private var hadLocalData = false
    /// MK29.3: the routines as last saved, to see which exercise changed.
    private var settled: [WorkoutRoutine] = []
    /// Workouts cancelled or ended with nothing logged: late updates for them are ignored.
    private var endedWorkoutIDs = Set<UUID>()
    /// On a fresh install, don't back up (and overwrite iCloud) until we've checked for a backup to restore.
    private var backupReady = false

    init() {
        SafetyCopy.makeIfNewBuild(from: snapshotURL)   // MK23: before this build reads or changes anything
        load()
        _ = writer   // made now, so it sees the app come on screen
        NotificationCenter.default.addObserver(forName: .healthBridgeChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.healthBridgeChanged() }
        }
        healthKit.setManual(extras.weighIns)
        healthKit.setLocalSleep(extras.manualSleep)
        ensurePhaseRecord()
        migrateAssistedPullUps()
        backupReady = hadLocalData
        if routines.isEmpty {
            routines = SeedData.starterRoutines
            save()
        }
        addLightLegsRoutine()   // MK27
        addHomeSplitRoutines()   // MK27.1
        dropSplitPlans()   // MK28
        joinSameExercises()   // MK29.3

        // Nested ObservableObjects: forward their changes so views refresh.
        watchBridge.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        healthKit.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        cloud.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        watchBridge.onCompletedWorkout = { [weak self] log in
            Task { @MainActor in self?.receiveCompletedWorkout(log) }
        }
        watchBridge.onActiveWorkoutUpdate = { [weak self] state in
            Task { @MainActor in self?.receiveActiveState(state) }
        }
        watchBridge.onCancelWorkout = { [weak self] id in
            Task { @MainActor in self?.receiveCancel(id) }
        }
        watchBridge.onNeedsSnapshot = { [weak self] in
            Task { @MainActor in self?.pushSnapshotToWatch() }
        }
        watchBridge.onNeedsActiveWorkout = { [weak self] in
            Task { @MainActor in self?.resendActiveWorkout() }
        }
        watchBridge.onActivityProgress = { [weak self] progress in
            Task { @MainActor in self?.receiveActivityProgress(progress) }
        }
        watchBridge.onCompletedActivity = { [weak self] session in
            Task { @MainActor in self?.receiveCompletedActivity(session) }
        }
        phoneRecorder.onProgress = { [weak self] progress in
            self?.receiveActivityProgress(progress)
        }
        phoneRecorder.recoverCheckpoint()
        watchBridge.activate()
        PhoneWatchBridge.current = watchBridge
        NotificationCenter.default.publisher(for: .cluckChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.cluckSnoozedDay = CluckStore.load()?.snoozedDay
                self.refreshCluck()
            }
            .store(in: &cancellables)
        refreshCluck()

        if !hadLocalData {
            Task {
                await restoreFromCloudIfFreshInstall()
                backupReady = true
            }
        }
        restoreActiveWorkout()
    }

    // MARK: Derived data

    var snapshot: AppSnapshot {
        var snapshot = AppSnapshot(routines: routines, workoutLogs: workoutLogs, weeklyGoal: weeklyGoal, profile: profile, extras: extras)
        snapshot.cardioSessions = cardioSessions
        return snapshot
    }

    /// MK28.2: what every backup holds. The daily routine has a file of its own, and none of them had it.
    var backup: AppSnapshot {
        var backup = snapshot
        backup.dailyRoutine = dayfold.flatMap { try? JSONEncoder().encode($0.snapshot) }
        return backup
    }

    var consistency: ConsistencyStats {
        var stats = ConsistencyCalculator.stats(logs: workoutLogs, weeklyGoal: weeklyGoal, breaks: extras.breaks.map(\.interval),
                                                freezes: StreakFreeze.enabled)   // MK24 (151)
        // Sick / travel days take sessions off this week's goal.
        stats.weeklyGoal = thisWeekGoal
        return stats
    }

    /// MK24: today's check-in counts when it's there (it's what you said this morning); otherwise
    /// sleep and heart rate from Health, an export or Shortcuts.
    var readiness: Readiness? {
        if let checkIn = todaysCheckIn { return checkIn.readiness }
        return ReadinessEngine.evaluate(
            sleep: healthKit.sleep,
            restingHR: healthKit.restingHeartRate,
            hrv: healthKit.heartRateVariability
        )
    }

    var todaysCheckIn: ReadinessCheckIn? {
        extras.checkIns.last { Calendar.current.isDateInToday($0.date) }
    }

    func saveCheckIn(_ checkIn: ReadinessCheckIn) {
        extras.checkIns.removeAll { Calendar.current.isDate($0.date, inSameDayAs: checkIn.date) }
        extras.checkIns.append(checkIn)
        extras.checkIns = Array(extras.checkIns.suffix(120))
        saveExtras()
    }

    var coachInsights: [CoachInsight] {
        CoachEngine.insights(CoachContext(
            profile: profile,
            weeklyGoal: weeklyGoal,
            logs: workoutLogs,
            bodyWeight: healthKit.bodyWeight,
            bodyFat: healthKit.bodyFat,
            readiness: readiness,
            consistency: consistency   // MK17: breaks and sick / travel days, same as Today
        ))
    }

    var categoryLookup: [String: ExerciseCategory] { MuscleVolume.lookup(from: routines) }

    /// Exercises across all routines, de-duplicated by name (they share history).
    var uniqueExercises: [ExerciseDefinition] {
        var seen = Set<String>()
        return routines.flatMap(\.exercises).map(\.exercise).filter { seen.insert($0.historyKey).inserted }
    }

    /// Routine exercises, their preset swaps, and anything else ever logged (e.g. imported from Strong).
    var progressExercises: [ExerciseDefinition] {
        var seen = Set<String>()
        var result = routines.flatMap(\.allExercises).filter { seen.insert($0.historyKey).inserted }
        for log in workoutLogs.loggedExercises() where seen.insert(ExerciseLog.key(for: log.exerciseName)).inserted {
            result.append(ExerciseDefinition(
                id: log.exerciseID,
                name: log.exerciseName,
                category: log.resolvedCategory,
                repMin: log.repMinAtTime,
                repMax: log.repMaxAtTime,
                weightIncrementKg: log.weightIncrementKgAtTime
            ))
        }
        return result
    }

    var sortedLogs: [WorkoutLog] { workoutLogs.sorted { $0.startedAt > $1.startedAt } }

    /// Today's session, otherwise the routine you've gone longest without.
    var suggestedRoutine: WorkoutRoutine? {
        sessionToday ?? routines.filter { !$0.exercises.isEmpty }.min { lastDone($0) < lastDone($1) }
    }

    func lastDone(_ routine: WorkoutRoutine) -> Date {
        workoutLogs.filter { $0.routineID == routine.id }.map(\.startedAt).max() ?? .distantPast
    }

    func previousLog(for exercise: ExerciseDefinition, before date: Date? = nil) -> ExerciseLog? {
        workoutLogs.previousLog(for: exercise, before: date)
    }

    /// MK29: across every kit it's been done on, on the usual lift's scale.
    func history(for exercise: ExerciseDefinition) -> [ExerciseHistoryPoint] {
        progressLogs.history(for: usualLift(exercise))
    }

    func monthlyReport(for month: Date) -> MonthlyReport {
        MonthlyReportBuilder.build(
            month: month,
            logs: progressLogs,
            weeklyGoal: weeklyGoal,
            style: profile.coachStyle,
            bodyWeight: healthKit.bodyWeight,
            bodyFat: healthKit.bodyFat,
            sleep: healthKit.sleep,
            categoryLookup: categoryLookup
        )
    }

    // MARK: App lifecycle

    func requestHealthAccess() async {
        guard !Demo.isOn else { return }
        await healthKit.requestAuthorization()
        if healthKit.authorizationError == nil { observeHealth() }
    }

    /// MK29: sleep, weight and heart rate come in by themselves, also while the app is closed.
    func observeHealth() {
        guard !Demo.isOn else { return }
        healthKit.observe { [weak self] in self?.healthDataChanged() }
    }

    @Published var notificationStatus: UNAuthorizationStatus = .notDetermined
    private var lastNotificationStatus: UNAuthorizationStatus?

    /// Asks for notification permission if needed, and re-plans everything whenever permission
    /// changes (notifications planned before permission is granted are silently dropped by iOS).
    func ensureNotifications() async {
        guard !Demo.isOn else { return }
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined && (profile.cluckEnabled || profile.reminders) {
            _ = await ReminderScheduler.requestPermission()
            status = await center.notificationSettings().authorizationStatus
        }
        notificationStatus = status
        if status != lastNotificationStatus {
            lastNotificationStatus = status
            CluckNotifier.registerCategory()
        }
    }

    func appBecameActive() async {
        // Recreates the workout Live Activity if it couldn't start in the background or was swiped away.
        syncLiveActivity()
        clearStaleCardio()
        await ensureNotifications()
        await healthKit.refreshBodyMetrics()
        await healthKit.refreshRecovery()
        healthDataChanged()
        ProteinNotifier.reschedule(store: self)   // target follows your latest weight
        QuoteNotifier.reschedule()
        refreshSleep()
        rescheduleReminders()
        AutoBackup.runIfDue(store: self)
        DailyNudges.reschedule(store: self)
        CluckPraise.check(store: self)   // MK24 (153)
        NotificationBudget.enforceSoon()   // MK24 (147): last, once everything's planned
    }

    // MARK: Routines

    func addRoutine(named name: String) {
        routines.append(WorkoutRoutine(name: name, exercises: []))
        persistAndSync()
    }

    func duplicateRoutine(_ routine: WorkoutRoutine) {
        // Fresh IDs, so editing the copy (e.g. renaming an exercise) never mixes up the original's history.
        // History is still shared by exercise name, as everywhere else.
        func fresh(_ exercise: ExerciseDefinition) -> ExerciseDefinition {
            var copy = exercise
            copy.id = UUID()
            copy.alternatives = exercise.alternatives?.map { alternative in
                var newAlternative = alternative
                newAlternative.id = UUID()
                return newAlternative
            }
            return copy
        }
        let copy = WorkoutRoutine(name: routine.name + " Copy", exercises: routine.exercises.map {
            RoutineExercise(exercise: fresh($0.exercise), order: $0.order, supersetWithNext: $0.supersetWithNext)
        })
        routines.append(copy)
        persistAndSync()
    }

    func deleteRoutines(at offsets: IndexSet) {
        let gone = Set(offsets.map { routines[$0].id })
        routines.remove(atOffsets: offsets)
        // MK24: days planned for a deleted routine (from today on) go back to unplanned, instead of
        // silently falling through to "whichever routine you've gone longest without".
        let today = Calendar.current.startOfDay(for: .now)
        let before = extras.dayPlans.count
        extras.dayPlans.removeAll { $0.day >= today && $0.routineID.map(gone.contains) == true }
        if extras.dayPlans.count != before { saveExtras() }
        persistAndSync()
    }

    func moveRoutines(from source: IndexSet, to destination: Int) {
        routines.move(fromOffsets: source, toOffset: destination)
        persistAndSync()
    }

    func updateRoutine(_ routine: WorkoutRoutine) {
        guard let idx = routines.firstIndex(where: { $0.id == routine.id }) else { return }
        routines[idx] = routine
        // MK24: a renamed routine keeps its planned days, under its new name.
        var renamed = false
        for i in extras.dayPlans.indices where extras.dayPlans[i].routineID == routine.id && extras.dayPlans[i].routineName != routine.name {
            extras.dayPlans[i].routineName = routine.name
            renamed = true
        }
        if renamed { saveExtras() }
        persistAndSync()
    }

    func deleteWorkout(_ log: WorkoutLog) {
        // Later sets may become PRs once this session is gone.
        workoutLogs = withRecords(workoutLogs.filter { $0.id != log.id })
        persistAndSync()
        rescheduleReminders()
    }

    /// Updates an exercise's notes everywhere it appears (including as a preset swap) and in the live workout.
    func updateNote(exerciseID: UUID, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: String? = trimmed.isEmpty ? nil : trimmed
        for r in routines.indices {
            for e in routines[r].exercises.indices {
                if routines[r].exercises[e].exercise.id == exerciseID {
                    routines[r].exercises[e].exercise.notes = value
                }
                if var alternatives = routines[r].exercises[e].exercise.alternatives {
                    for a in alternatives.indices where alternatives[a].id == exerciseID {
                        alternatives[a].notes = value
                    }
                    routines[r].exercises[e].exercise.alternatives = alternatives
                }
            }
        }
        if var state = activeWorkout {
            state.updateNotes(exerciseID: exerciseID, notes: value)
            activeWorkout = state
            watchBridge.sendActiveState(state, reliable: false)
        }
        persistAndSync()
    }

    // MARK: Settings & coaching

    func setWeeklyGoal(_ value: Int) {
        weeklyGoal = min(max(value, 1), 7)
        persistAndSync()
        rescheduleReminders()
    }

    /// MK11.1: running and basketball goals (lifting stays `weeklyGoal`).
    func setTrainingGoals(_ goals: TrainingGoals) {
        var updated = profile
        updated.trainingGoals = goals == TrainingGoals() ? nil : goals
        guard updated != profile else { return }
        setProfile(updated)
    }

    func setProfile(_ value: UserProfile) {
        profile = value
        persistAndSync()
        rescheduleReminders()
    }

    func startDeloadWeek() {
        var updated = profile
        updated.deloadUntil = Calendar.current.date(byAdding: .day, value: 7, to: .now)
        setProfile(updated)
    }

    func endDeload() {
        var updated = profile
        updated.deloadUntil = nil
        setProfile(updated)
    }

    func perform(_ action: CoachAction) {
        switch action {
        case .endDeload: endDeload()
        }
    }

    func setReminders(enabled: Bool) async {
        var updated = profile
        if enabled {
            updated.reminders = await ReminderScheduler.requestPermission()
        } else {
            updated.reminders = false
        }
        setProfile(updated)
    }

    func rescheduleReminders() {
        // MK11.3: no "you're behind" reminders on a full break.
        var reminderProfile = profile
        if activeBreak?.mode == .full { reminderProfile.reminders = false }
        ReminderScheduler.reschedule(profile: reminderProfile, logs: workoutLogs.filter(\.countsAsTraining), weeklyGoal: max(thisWeekGoal, 1))
        WeighInReminder.reschedule(weighIns: extras.weighIns)
        refreshCluck()
    }

    // MARK: Sergeant Cluck

    /// Everything the widget and the nags need. An in-progress workout counts as trained today.
    var cluckSnapshot: CluckSnapshot {
        let cutoff = Calendar.current.date(byAdding: .day, value: -21, to: .now) ?? .distantPast
        // MK10.2: only weight training calms him down (a run or a game doesn't count).
        var dates = workoutLogs.filter(\.countsAsTraining).map(\.startedAt).filter { $0 >= cutoff }
        if let active = activeWorkout, active.routine.exercises.contains(where: { !$0.exercise.isCardio }) { dates.append(active.startedAt) }
        // MK11: streak, worry signals, gym pattern and sleep for his new moods.
        let stats = ConsistencyCalculator.stats(logs: workoutLogs, weeklyGoal: weeklyGoal, breaks: extras.breaks.map(\.interval),
                                                freezes: StreakFreeze.enabled)
        let streak = stats.streakWeeks - (stats.thisWeekCount >= stats.weeklyGoal ? 1 : 0)
        let report = sleepReport
        let painRecent = extras.painFlags.contains { !$0.resolved && $0.date > Date().addingTimeInterval(-14 * 86_400) }
        // MK11.1: late nights only come up at bedtime (Lights out mood) — during the day he talks gym.
        let worried = readiness?.level == .low
        // MK11.3: no "inconsistent training" comments about a break you took in the last 4 weeks.
        let recentBreak = extras.breaks.contains { $0.finish > Date().addingTimeInterval(-28 * 86_400) }
        let pattern: (line: String?, skipWeekday: Int?) = recentBreak ? (nil, nil)
            : CluckPatterns.gym(logs: workoutLogs, plans: extras.dayPlans, weeklyGoal: weeklyGoal)
        // MK11.3: a break week has the break's goal (2, or 0 on a full break).
        let cluckGoal = GymBreakRules.breakInWeek(of: .now, breaks: extras.breaks)?.weekGoal(normal: weeklyGoal) ?? weeklyGoal
        var snapshot = CluckSnapshot(goal: cluckGoal, workoutDates: dates, snoozedDay: cluckSnoozedDay,
                             coachStyle: profile.coachStyle.rawValue, enabled: profile.cluckEnabled,
                             updatedAt: .now, restDays: extras.restDays.filter { $0 >= cutoff },
                             excusedDays: extras.dayPlans.filter { $0.kind.isExcused && $0.day >= cutoff }.map(\.day),
                             plannedRestDays: extras.plannedRestDays.filter { $0 >= cutoff && extras.isRestDay($0) })
        snapshot.travelDays = extras.dayPlans.filter { $0.kind == .travel && $0.day >= cutoff }.map(\.day)   // MK24.2
        snapshot.goingOutDays = extras.sessionMoves.filter { $0.day >= cutoff }.map(\.day)                 // MK24.4
        snapshot.skippedDays = extras.sessionMoves.filter { $0.skipped && $0.day >= cutoff }.map(\.day)
        snapshot.streakWeeks = max(streak, 0)
        snapshot.worried = worried
        // MK11.1: Locked In mid-workout, Protective with a pain flag, Empathetic after a run-down session.
        snapshot.inWorkout = activeWorkout != nil
        snapshot.breakUntil = activeBreak?.finish
        snapshot.pain = painRecent
        snapshot.toughDay = workoutLogs.contains { Calendar.current.isDateInToday($0.startedAt) && ($0.tagSet.contains(.unusualFatigue) || $0.tagSet.contains(.sick)) }
        snapshot.skipWeekday = pattern.skipWeekday
        snapshot.patternLine = pattern.line
        snapshot.bedtimes = profile.sleepSchedule?.bedtime
        snapshot.lateNights = profile.sleepSchedule == nil ? nil : report.lateNights7
        // MK24.7: behind on a lock-in: push harder on getting to the gym.
        let today = Calendar.current.startOfDay(for: .now)
        let push = (0..<3).compactMap { offset -> LockInPush? in
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: today), let line = lockInPush(on: day) else { return nil }
            return LockInPush(day: day, line: line)
        }
        snapshot.lockInPush = push.isEmpty ? nil : push
        return snapshot
    }

    func refreshCluck() {
        let snapshot = cluckSnapshot
        CluckStore.save(snapshot)
        CluckNotifier.reschedule(snapshot)
        scheduleRecap()
        WidgetCenter.shared.reloadTimelines(ofKind: CluckStore.widgetKind)
        watchBridge.sendCluck(snapshot)
        CluckActivityManager.sync(snapshot, workoutActive: activeWorkout != nil)
    }

    /// This week so far, for the Sunday recap.
    private func scheduleRecap(now: Date = .now) {
        let cal = Calendar.current
        guard let week = cal.mondayFirst.dateInterval(of: .weekOfYear, for: now) else { return }
        let thisWeek = workoutLogs.filter { $0.startedAt >= week.start && $0.startedAt < week.end && $0.countsAsTraining }
        let earlier = workoutLogs.filter { $0.startedAt < week.start }
        let prs = thisWeek.reduce(0) { $0 + $1.exercises.reduce(0) { $0 + $1.sets.filter { $0.isPR == true }.count } }
        var liftsUp = Set<String>()
        for log in thisWeek {
            for exercise in log.exercises where !exercise.isCardio {
                let key = ExerciseLog.key(for: exercise.exerciseName)
                let before = earlier.flatMap(\.exercises).filter { ExerciseLog.key(for: $0.exerciseName) == key }
                    .map(\.bestWeightKg).max() ?? 0
                if before > 0 && exercise.bestWeightKg > before + 0.001 { liftsUp.insert(key) }
            }
        }
        let rest = extras.restDays.filter { $0 >= week.start && $0 < week.end }.count
        let wins = phaseCoach.weeklyWins
        CluckNotifier.scheduleReviewReminder(standalone: !profile.cluckEnabled)
        CluckNotifier.scheduleRecap(enabled: profile.cluckEnabled, sessions: thisWeek.count, goal: max(thisWeekGoal, 1),
                                    prs: prs, liftsUp: liftsUp.count, restDays: rest, style: profile.coachStyle.rawValue,
                                    strongerLifts: wins.liftsUp, leanChange: wins.leanUp, phase: nutritionPhase.rawValue)
    }

    // MARK: Rest days, pain flags, nutrition, tape

    func saveExtras() {
        persistAndSync()
        refreshCluck()
    }

    func addPainFlag(_ flag: PainFlag) {
        extras.painFlags.append(flag)
        saveExtras()
    }

    func resolvePainFlags(for exercise: ExerciseDefinition) {
        for index in extras.painFlags.indices where extras.painFlags[index].exerciseKey == exercise.historyKey {
            extras.painFlags[index].resolved = true
        }
        saveExtras()
    }

    func resolvePainFlag(_ id: UUID) {
        if let index = extras.painFlags.firstIndex(where: { $0.id == id }) {
            extras.painFlags[index].resolved = true
            saveExtras()
        }
    }

    var nutritionPhase: NutritionPhase {
        extras.nutritionPhase ?? NutritionPhase.from(goal: profile.goal)
    }

    func setNutritionPhase(_ phase: NutritionPhase) {
        setPhase(phase)
    }

    /// MK27.1, one-time: the home gym's Chest 1 / Back 1 / Chest 2 / Back 2 (any you already have by name are kept).
    /// Numbered routines win over the old ones on the split, so those can stay or go.
    private func addHomeSplitRoutines() {
        let key = "migration.homeSplit27_1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let names = Set(routines.map { $0.name.lowercased() })
        let missing = SeedData.homeSplitRoutines.filter { !names.contains($0.name.lowercased()) }
        guard !missing.isEmpty else { return }
        routines.append(contentsOf: missing)
        persistAndSync()
    }

    /// MK28, one-time: days "Auto-plan" filled with what the split has anyway. Today follows Plan week now, so a leftover
    /// "Chest Day" from an older plan would take the place of the split's "Chest 1". Picking the other numbered one
    /// ("Chest 2" on a Monday) was your choice: it stays.
    private func dropSplitPlans() {
        let key = "migration.splitPlans28"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard fixedSplitOn else { return }
        let today = Calendar.current.startOfDay(for: .now)
        let before = extras.dayPlans.count
        extras.dayPlans.removeAll { plan in
            guard plan.kind == .workout, plan.day >= today, movedIn(on: plan.day) == nil,
                  let routine = routines.first(where: { $0.id == plan.routineID }), let slot = FixedSplit.slot(of: routine) else { return false }
            return slot == FixedSplit.plannedSlot(weekday: Calendar.current.component(.weekday, from: plan.day))
                && (routine.id == splitRoutine(slot, on: plan.day)?.id || routine.name.last?.isNumber != true)
        }
        if extras.dayPlans.count != before { persistAndSync() }
    }

    /// MK29.3, one-time: an exercise you have in two routines, spelled differently or not, is one: its settings are the same in
    /// both, and its records are worked out again across all of its sessions.
    private func joinSameExercises() {
        settled = routines
        let key = "migration.sameExercise29_3"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        joinExercises()
        persistAndSync()
    }

    private func joinExercises() {
        routines.joinSettings(logs: workoutLogs)
        routines.joinHistory(logs: workoutLogs)
        settled = routines
        workoutLogs = withRecords(workoutLogs)
    }

    /// MK27, one-time: Sunday's light legs routine for the six-day split (unless there's one already).
    private func addLightLegsRoutine() {
        let key = "migration.lightLegs27"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard !routines.contains(where: { FixedSplit.slot(of: $0) == .legsLight }) else { return }
        routines.append(SeedData.lightLegRoutine)
        persistAndSync()
    }

    /// One-time: assisted pull-ups / chin-ups use 6–10 reps (the weight is assistance, so less = harder).
    private func migrateAssistedPullUps() {
        let key = "migration.assistedPull610"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        func fix(_ exercise: inout ExerciseDefinition) -> Bool {
            let name = exercise.name.lowercased()
            guard exercise.isAssisted, name.contains("pull") || name.contains("chin") else { return false }
            exercise.repMin = 6
            exercise.repMax = 10
            return true
        }
        var changed = false
        for r in routines.indices {
            for e in routines[r].exercises.indices {
                if fix(&routines[r].exercises[e].exercise) { changed = true }
                var alternatives = routines[r].exercises[e].exercise.alternativeList
                for a in alternatives.indices where fix(&alternatives[a]) { changed = true }
                routines[r].exercises[e].exercise.alternativeList = alternatives
            }
        }
        if changed { persistAndSync() }
    }

    // MARK: Phase (bulk / recomp / cut)

    var currentPhaseRecord: PhaseRecord? { extras.currentPhaseRecord }

    /// Older data has no phase history: start one from today.
    private func ensurePhaseRecord() {
        guard extras.currentPhaseRecord == nil else { return }
        extras.phases.append(PhaseRecord(phase: nutritionPhase, start: Calendar.current.startOfDay(for: .now)))
    }

    /// One setting drives the nutrition target, the coach's goal and the phase reports.
    func setPhase(_ phase: NutritionPhase, start: Date = .now, miniCut: Bool = false) {
        let now = Date()
        if let index = extras.phases.lastIndex(where: { $0.end == nil }) {
            if extras.phases[index].phase == phase && !miniCut && !extras.phases[index].isMiniCut { return }
            extras.phases[index].end = now
        }
        extras.phases.append(PhaseRecord(phase: phase, start: Calendar.current.startOfDay(for: start), isMiniCut: miniCut,
                                         plannedEnd: miniCut ? Calendar.current.date(byAdding: .weekOfYear, value: 5, to: now) : nil))
        extras.nutritionPhase = phase
        var updated = profile
        updated.goal = phase.trainingGoal
        profile = updated
        persistAndSync()
        rescheduleReminders()
    }

    func setPhaseStart(_ date: Date) {
        guard let index = extras.phases.lastIndex(where: { $0.end == nil }) else { return }
        extras.phases[index].start = Calendar.current.startOfDay(for: date)
        persistAndSync()
    }

    func startMiniCut() { setPhase(.cutting, miniCut: true) }
    func endMiniCut() { setPhase(.bulking) }

    var miniCutThreshold: Double { extras.miniCutThreshold ?? 20 }

    func setMiniCutThreshold(_ value: Double) {
        extras.miniCutThreshold = value
        persistAndSync()
    }

    var phaseCoach: PhaseCoach {
        PhaseCoach(phase: nutritionPhase, phaseRecord: currentPhaseRecord, logs: progressLogs, exercises: coachedRoutines.flatMap { $0.exercises.map { usualLift($0.exercise) } },
                   weights: healthKit.bodyWeight, fats: healthKit.bodyFat, sleep: healthKit.sleep,
                   nutrition: extras.nutrition, proteinTarget: proteinTargetG, weeklyGoal: weeklyGoal,
                   miniCutThreshold: miniCutThreshold)
    }

    var latestBodyWeightKg: Double? {
        healthKit.bodyWeight.max(by: { $0.date < $1.date })?.value
    }

    /// Grams of protein per day for your phase and latest body weight.
    var proteinTargetG: Double? {
        latestBodyWeightKg.map { ($0 * nutritionPhase.gramsPerKg).rounded() }
    }

    func nutritionToday(_ date: Date = .now) -> NutritionDay {
        extras.nutrition(on: date) ?? NutritionDay(day: Calendar.current.startOfDay(for: date))
    }

    private func updateNutrition(_ date: Date = .now, _ change: (inout NutritionDay) -> Void) {
        let cal = Calendar.current
        var day = nutritionToday(date)
        change(&day)
        extras.nutrition.removeAll { cal.isDate($0.day, inSameDayAs: date) }
        extras.nutrition.append(day)
        // Keep a year of daily ticks.
        if let cutoff = cal.date(byAdding: .day, value: -400, to: date) {
            extras.nutrition.removeAll { $0.day < cutoff }
        }
        persistAndSync()
        ProteinNotifier.reschedule(store: self)
        // MK24 (124): routine steps linked to creatine or the protein target tick themselves.
        if cal.isDateInToday(date) {
            if day.creatine { dayfold?.autoTick(.creatine) }
            if let target = proteinTargetG, target > 0, day.proteinG >= target { dayfold?.autoTick(.protein) }
        }
    }

    func toggleCreatine() { updateNutrition { $0.creatine.toggle() } }
    func addProtein(_ grams: Double) { updateNutrition { $0.proteinG = max(0, $0.proteinG + grams) } }
    /// For a food logged on (or deleted from) a day that isn't today.
    func addProtein(_ grams: Double, on date: Date) { updateNutrition(date) { $0.proteinG = max(0, $0.proteinG + grams) } }
    func addCalories(_ kcal: Double, on date: Date) { updateNutrition(date) { $0.calories = max(0, ($0.calories ?? 0) + kcal) } }
    func setProtein(_ grams: Double) { updateNutrition { $0.proteinG = max(0, grams) } }
    func addCalories(_ kcal: Double) { updateNutrition { $0.calories = max(0, ($0.calories ?? 0) + kcal) } }
    func setCalories(_ kcal: Double?) { updateNutrition { $0.calories = kcal.map { max(0, $0) } } }

    /// MK10.2: calorie target, maintenance and the bulk fat-gain check.
    var calorieCoach: CalorieCoach {
        let coach = phaseCoach
        return CalorieCoach(phase: nutritionPhase, isMiniCut: currentPhaseRecord?.isMiniCut == true,
                            weights: healthKit.bodyWeight, fats: healthKit.bodyFat, nutrition: extras.nutrition,
                            logs: workoutLogs, cardio: cardioSessions, proteinTarget: proteinTargetG,
                            strengthChange: coach.strengthChange, miniCutThreshold: miniCutThreshold,
                            heightCm: profile.heightCm, age: profile.age(), sex: profile.sex)
    }

    /// Mini-cut time / bulk adding mostly fat: a notification (at most once every 2 weeks each).
    func checkBodyAlerts() {
        let defaults = UserDefaults.standard
        func notify(_ key: String, title: String, body: String) {
            if let last = defaults.object(forKey: key) as? Date, Date().timeIntervalSince(last) < 14 * 86_400 { return }
            defaults.set(Date(), forKey: key)
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: key, content: content,
                                                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)))
        }
        if let prompt = phaseCoach.miniCutPrompt {
            notify("gymforge.body.minicut", title: prompt.title, body: prompt.message)
        } else if let check = calorieCoach.fatGainCheck, check.level == .act {
            notify("gymforge.body.fatgain", title: check.title,
                   body: String(format: "About %.0f%% of your last %.1f kg was fat. ", check.fatShare * 100, check.weightGain)
                       + (check.advice.first ?? ""))
        }
    }

    // MARK: Apple Health export import (MK20.4)

    /// Reads an export.zip / export.xml off the main thread, then uses it everywhere and fills in any
    /// of your details (height, birthday, sex) that the export has.
    func importHealthExport(from url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> HealthImportData {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let result = try await Task.detached(priority: .userInitiated) {
            try HealthExportImporter.run(url: url, progress: progress)
        }.value
        // MK24: adds to what's there instead of replacing it, so readings that came in through Shortcuts
        // since the last export (or older exports) are kept. `newReadings` says how much was really new.
        let (merged, added) = (HealthImportData.load() ?? HealthImportData(importedAt: .distantPast)).merging(result)
        try merged.save()
        lastImportAdded = added
        healthKit.setImported(merged)
        HealthImportReminder.schedule()
        var updated = profile
        if let height = result.heightCm { updated.heightCm = (height * 10).rounded() / 10 }
        if let birth = result.birthDate { updated.birthDate = birth }
        if let sex = result.sex { updated.sex = sex }
        if updated != profile { setProfile(updated) }
        checkBodyAlerts()
        ProteinNotifier.reschedule(store: self)
        dayfold?.autoTickWeighIn(weightDates: healthKit.bodyWeight.map(\.date))
        return result
    }

    func removeHealthImport() {
        HealthImportData.delete()
        healthKit.setImported(nil)
        HealthImportReminder.schedule()
    }

    /// MK24: readings sent from a Shortcuts automation (see HealthBridge) — pick them up straight away.
    func healthBridgeChanged() {
        healthKit.setImported(HealthImportData.load())
        healthDataChanged()
    }

    /// New readings, from Apple Health itself (MK29) or the Shortcut.
    private func healthDataChanged() {
        adoptHealthWeighIn(force: false)   // MK24.2: a weight from today on your weigh-in day counts as the weigh-in
        checkBodyAlerts()
        dayfold?.autoTickWeighIn(weightDates: healthKit.bodyWeight.map(\.date))
        objectWillChange.send()
        // MK29.2: last night can take a set off today's session, and you may start it on the Watch.
        let brief = nextSessions.first?.brief
        if brief != watchBrief {
            watchBrief = brief
            pushSnapshotToWatch()
        }
    }
    private var watchBrief: String?

    // MARK: Sleep kept in the app (MK21)

    /// A night logged with "Going to sleep" / "I'm awake" that Apple Health couldn't save. Kept with your
    /// other data (and in backups) so last night, the sleep score and the recovery score still work.
    func keepManualSleep(_ night: DateInterval) {
        extras.manualSleep.append(night)
        extras.manualSleep = Array(extras.manualSleep.sorted { $0.start < $1.start }.suffix(400))
        healthKit.setLocalSleep(extras.manualSleep)
        persistAndSync()
    }

    // MARK: Sunday weigh-in (MK20.2)

    /// Saves a typed-in weigh-in. One per day: a second one the same day replaces the first.
    func saveWeighIn(_ entry: WeighIn) {
        extras.weighIns.removeAll { $0.id == entry.id || Calendar.current.isDate($0.date, inSameDayAs: entry.date) }
        extras.weighIns.append(entry)
        extras.weighIns.sort { $0.date < $1.date }
        weighInsChanged()
    }

    func deleteWeighIn(_ id: UUID) {
        extras.weighIns.removeAll { $0.id == id }
        weighInsChanged()
    }

    /// This Sunday's weigh-in (or the last Sunday's, Monday to Saturday), if logged.
    var thisWeeksWeighIn: WeighIn? {
        let sunday = WeighIn.sunday(onOrBefore: .now)
        return extras.weighIns.last { $0.date >= sunday }
    }

    private func weighInsChanged() {
        healthKit.setManual(extras.weighIns)
        persistAndSync()
        WeighInReminder.reschedule(weighIns: extras.weighIns)
        checkBodyAlerts()
        ProteinNotifier.reschedule(store: self)   // target follows your latest weight
        dayfold?.autoTickWeighIn(weightDates: healthKit.bodyWeight.map(\.date))
    }

    func addTape(_ entry: TapeEntry) {
        extras.tape.append(entry)
        extras.tape.sort { $0.date < $1.date }
        persistAndSync()
    }

    func deleteTape(_ id: UUID) {
        extras.tape.removeAll { $0.id == id }
        persistAndSync()
    }

    /// Uses this week's snooze for today. Returns false if it's already used.
    @discardableResult
    func snoozeCluckToday() -> Bool {
        CluckStore.save(cluckSnapshot)
        let used = CluckStore.snoozeToday()
        cluckSnoozedDay = CluckStore.load()?.snoozedDay
        refreshCluck()
        return used
    }

    // MARK: Import & backup

    func importWorkouts(_ logs: [WorkoutLog]) {
        workoutLogs.append(contentsOf: logs)
        workoutLogs.sort { $0.startedAt < $1.startedAt }
        persistAndSync()
    }

    func restore(_ snapshot: AppSnapshot) {
        routines = snapshot.routines
        workoutLogs = snapshot.workoutLogs
        weeklyGoal = snapshot.weeklyGoal
        profile = snapshot.profile ?? UserProfile()
        extras = snapshot.extras ?? GymExtras()
        healthKit.setManual(extras.weighIns)
        healthKit.setLocalSleep(extras.manualSleep)
        cardioSessions = snapshot.cardioSessions ?? []
        ensurePhaseRecord()
        joinExercises()   // MK29.3: a backup from before
        save()
        pushSnapshotToWatch()
        rescheduleReminders()
        // Older backups have none: yours stays as it is.
        if let saved = snapshot.dailyRoutine.flatMap({ try? JSONDecoder().decode(DayfoldSnapshot.self, from: $0) }) { dayfold?.restore(saved) }
    }

    func backupNow() async {
        backupReady = true
        await cloud.backupNow(backup)
    }

    private func restoreFromCloudIfFreshInstall() async {
        guard cloud.isEnabled, cloud.isSignedIn, workoutLogs.isEmpty else { return }
        guard let backup = try? await cloud.fetchLatest(), !backup.snapshot.workoutLogs.isEmpty else { return }
        // The fetch can take a while: don't overwrite a workout logged in the meantime.
        guard workoutLogs.isEmpty, activeWorkout == nil else { return }
        restore(backup.snapshot)
        restoredBackupDate = backup.date
    }

    // MARK: Live workout (shared with the Watch)

    /// MK29.2: the coach's brief comes first, unless you've read it (`briefed`: on its own screen, or in Preview).
    /// `allSets`: the full session, on too little rest too.
    func startWorkout(_ routine: WorkoutRoutine, light: Bool = false, budgetMinutes: Int? = nil, briefed: Bool = false, allSets: Bool = false) async {
        guard !routine.exercises.isEmpty, activeWorkout == nil else {
            showWorkout = activeWorkout != nil
            return
        }
        guard briefed else {
            if readiness == nil { await healthKit.refreshRecovery() }   // just opened: last night isn't read yet
            startBrief = StartBrief(routine: routine, light: light, plan: sessionPlan(routine, light: light))
            return
        }
        let routine = todays(routine, allSets: allSets || light).routine
        var state = ActiveWorkoutState.start(routine: routine, profile: profile, light: light)
        if let budgetMinutes {
            // Short on time: trim sets from the least important exercises first, then skip whole ones.
            state = TimeBudget.fit(state, minutes: budgetMinutes, priority: budgetPriority(for: state)).state
            state.sessionTags = [.limitedTime]   // MK11.1: so a trimmed session isn't read as a weaker one
        }
        if activeBreak != nil, state.sessionTags == nil {
            state.sessionTags = [.limitedTime]   // MK11.3: break sessions stay out of trends
        }
        if dayAfterBigNight, !(state.sessionTags ?? []).contains(.unusualFatigue) {
            state.sessionTags = (state.sessionTags ?? []) + [.unusualFatigue]   // MK24 (110)
        }
        // MK25.2: the easier session before basketball doesn't count against your progression.
        if splitDay(on: .now)?.beforeBasketball == true, FixedSplit.slot(of: routine) != nil,
           !(state.sessionTags ?? []).contains(.intentionallyEasier) {
            state.sessionTags = (state.sessionTags ?? []) + [.intentionallyEasier]
        }
        setKit(&state)
        activeWorkout = state
        showWorkout = true
        WorkoutStartAction.runSoon()   // MK24: your playlist / Shortcut
        pushSnapshotToWatch()
        watchBridge.sendStartWorkout(state)
        await healthKit.launchWatchStrengthWorkout()
        _ = await ReminderScheduler.requestPermission()
    }

    func prefill(for item: RoutineExercise) -> (weightKg: Double, reps: Int) {
        guard let state = activeWorkout else { return (0, item.exercise.repMin) }
        return state.prefill(for: item, logs: workoutLogs)
    }

    /// Today's per-set plan for an exercise in the workout in progress.
    func setPlan(for item: RoutineExercise) -> SetPlan {
        activeWorkout?.setPlan(for: item, logs: workoutLogs) ?? SetPlan(targets: [], reason: "")
    }

    func cardioPrefill(for item: RoutineExercise) -> (minutes: Double, km: Double?) {
        guard let state = activeWorkout else { return (Double(item.exercise.cardioMinutes), nil) }
        return state.cardioPrefill(for: item, logs: workoutLogs)
    }

    /// MK29: a weight far above your usual one is asked about first (`outlierAsk`), unless it's `checked` already.
    func completeSetOnPhone(weightKg: Double, reps: Int, durationSeconds: Double? = nil, distanceKm: Double? = nil, rir: Int? = nil,
                            checked: Bool = false, outlier: Bool = false) {
        guard var state = activeWorkout, let item = state.currentItem else { return }
        if !checked, let question = outlierQuestion(weightKg: weightKg, reps: reps, rir: rir, item: item, in: state) {
            outlierAsk = question
            return
        }
        let target = state.prefill(for: item, logs: workoutLogs)
        let isCardio = item.exercise.isCardio
        _ = state.completeSet(
            weightKg: weightKg,
            reps: reps,
            durationSeconds: durationSeconds,
            distanceKm: distanceKm,
            rir: isCardio ? nil : rir,
            outlier: outlier,
            targetWeightKg: isCardio ? nil : target.weightKg,
            targetReps: isCardio ? nil : target.reps,
            history: workoutLogs
        )
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
    }

    /// Mirrors what you're typing to the Watch so its Rest button can log it.
    func sendDraft(weightKg: Double?, reps: Int?, durationSeconds: Double? = nil, distanceKm: Double? = nil) {
        guard let state = activeWorkout, let item = state.currentItem else { return }
        watchBridge.sendDraft(WorkoutDraft(
            workoutID: state.workoutID,
            exerciseID: item.exercise.id,
            setNumber: state.sets(for: item).count + 1,
            weightKg: weightKg,
            reps: reps,
            durationSeconds: durationSeconds,
            distanceKm: distanceKm
        ))
    }

    func jumpToExercise(_ index: Int) {
        guard var state = activeWorkout else { return }
        state.jump(toExercise: index)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: false)
    }

    func skipExercise(at index: Int) {
        guard var state = activeWorkout else { return }
        state.skipExercise(at: index)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
    }

    func addExtraSet(toExercise index: Int) {
        guard var state = activeWorkout else { return }
        state.addExtraSet(to: index)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
    }

    func swapExercise(at index: Int, to replacement: ExerciseDefinition) {
        guard var state = activeWorkout else { return }
        state.swapExercise(at: index, to: replacement)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
    }

    /// Fixes a set you already logged (any exercise in this workout).
    func editSet(id: UUID, weightKg: Double, reps: Int, durationSeconds: Double? = nil, distanceKm: Double? = nil, rir: Int?, outlier: Bool = false) {
        guard var state = activeWorkout else { return }
        state.editSet(id: id, weightKg: weightKg, reps: reps, durationSeconds: durationSeconds,
                      distanceKm: distanceKm, rir: rir, outlier: outlier, history: workoutLogs)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
    }

    func deleteSet(id: UUID) {
        guard var state = activeWorkout else { return }
        state.deleteSet(id: id, history: workoutLogs)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
    }

    /// More or fewer sets planned for an exercise today.
    /// MK11.1: session context on the workout in progress.
    func toggleSessionTag(_ tag: SessionTag) {
        guard var state = activeWorkout else { return }
        state.toggleTag(tag)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
    }

    /// MK11.1: session context on a saved workout (re-runs the coaching that depends on it).
    func toggleSessionTag(_ tag: SessionTag, on log: WorkoutLog) {
        guard var copy = workoutLogs.first(where: { $0.id == log.id }) else { return }
        var tags = copy.sessionTags ?? []
        if let index = tags.firstIndex(of: tag) { tags.remove(at: index) } else { tags.append(tag) }
        copy.sessionTags = tags.isEmpty ? nil : tags
        saveCorrectedWorkout(copy)
    }

    func setPlannedSets(_ count: Int, at index: Int) {
        guard var state = activeWorkout else { return }
        state.setPlannedSets(count, at: index)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
    }

    /// Adds a new swap option to an exercise mid-workout. It's saved to the routine too,
    /// so it's there next time (and on the Watch).
    @discardableResult
    func addSwapOption(named rawName: String, at index: Int, swapNow: Bool) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, var state = activeWorkout,
              index >= 0, index < state.routine.exercises.count else { return false }
        let item = state.routine.exercises[index]
        let planned = state.plannedExercise(for: item)
        let key = ExerciseLog.key(for: name)

        // Already an option (or the planned exercise itself)? Just use it.
        if let existing = planned.withAlternatives.first(where: { $0.historyKey == key }) {
            if swapNow, existing.id != item.exercise.id { swapExercise(at: index, to: existing) }
            return true
        }

        // Today's copy keeps today's phase rep range / deload sets; the routine gets the normal settings.
        var option = planned.makeAlternative(named: name)
        if let r = routines.firstIndex(where: { $0.id == state.routine.id }),
           let e = routines[r].exercises.firstIndex(where: { $0.id == item.id }) {
            var saved = routines[r].exercises[e].exercise.makeAlternative(named: name)
            saved.id = option.id
            routines[r].exercises[e].exercise.alternativeList.append(saved)
        }
        option.notes = nil
        state.addSwapOption(option, at: index)
        if swapNow { state.swapExercise(at: index, to: option) }
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)
        persistAndSync()
        return true
    }

    func skipRest() {
        guard var state = activeWorkout else { return }
        state.endRest()
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: false)
    }

    func addRest(seconds: Int) {
        guard var state = activeWorkout else { return }
        state.extendRest(by: seconds)
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: false)
    }

    /// The Watch owns the HealthKit session, so ask it to finish. If it can't be reached,
    /// save on iPhone now; the Watch's version (with heart rate + calories) replaces it if it arrives later.
    func finishWorkout() {
        guard var state = activeWorkout else { return }
        state.finishRequested = true
        state.revision += 1
        activeWorkout = state
        watchBridge.sendActiveState(state, reliable: true)

        guard watchBridge.isReachable else {
            saveLocally(state)
            return
        }
        let id = state.workoutID
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, let current = self.activeWorkout, current.workoutID == id else { return }
            self.saveLocally(current)
        }
    }

    func cancelWorkout() {
        guard let state = activeWorkout else { return }
        endedWorkoutIDs.insert(state.workoutID)
        showWorkout = false
        activeWorkout = nil
        watchBridge.sendCancel(state.workoutID)
    }

    private func saveLocally(_ state: ActiveWorkoutState) {
        if state.totalCompletedSets > 0 {
            let log = state.makeLog()
            receiveCompletedWorkout(log)
            // MK29: the Watch saves the workouts it was part of to Apple Health itself. The rest go from here.
            if Capabilities.healthWorks(self), (watchBridge.lastReceived ?? .distantPast) < state.startedAt {
                Task { await healthKit.saveStrength(log) }
            }
        } else {
            endedWorkoutIDs.insert(state.workoutID)
            showWorkout = false
            activeWorkout = nil
        }
    }

    private func activeWorkoutChanged(from old: ActiveWorkoutState?) {
        syncLiveActivity()
        persistActiveWorkout()

        if let state = activeWorkout, state.isResting, let end = state.restEndDate {
            // Locked iPhone: the notification vibrates the iPhone, or the Watch if you're wearing it.
            // (When GymForge is open on the Watch it buzzes on its own, so skip the duplicate.)
            if watchBridge.isReachable {
                ReminderScheduler.cancelRestEnd()
            } else {
                ReminderScheduler.scheduleRestEnd(at: end, nextExercise: state.currentItem?.exercise.name ?? "next set")
            }
            // App open on the iPhone: vibrate the iPhone itself when rest ends.
            if restBuzzEnd != end {
                restBuzzEnd = end
                restBuzzTask?.cancel()
                restBuzzTask = Task { @MainActor [weak self] in
                    let wait = end.timeIntervalSinceNow
                    if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                    guard !Task.isCancelled, let self, self.activeWorkout?.restEndDate == end || self.activeWorkout?.isResting == false else { return }
                    if UIApplication.shared.applicationState == .active {
                        ReminderScheduler.cancelRestEnd()   // MK28: you heard it here
                        RestSound.play(announcement: self.restAnnouncement())
                        MTHaptics.longStrong(seconds: 1.5)
                    }
                }
            }
        } else {
            ReminderScheduler.cancelRestEnd()
            // Rest skipped by hand (more than a moment early) or workout ended: no buzz.
            if activeWorkout == nil || (restBuzzEnd.map { $0.timeIntervalSinceNow > 2 } ?? false) {
                restBuzzTask?.cancel()
                restBuzzEnd = nil
            }
        }

        // A new set was logged (here or on the Watch): green tick.
        if let state = activeWorkout, let old, old.workoutID == state.workoutID {
            let oldIDs = Set(old.completedSets.values.flatMap { $0 }.map(\.id))
            let fresh = state.completedSets.flatMap { key, list in
                list.filter { !oldIDs.contains($0.id) }.map { (exerciseID: key, set: $0) }
            }
            // Only fresh ones: sets queued while the app was closed don't tick when it opens.
            if let newest = fresh.max(by: { $0.set.completedAt < $1.set.completedAt }),
               newest.set.completedAt.timeIntervalSinceNow > -15 {
                showSetTick(newest.set, exerciseID: newest.exerciseID, in: state)
            }
        }

        // PR set deleted or edited down: take its banner away.
        if let banner = prBanner, activeWorkout?.lastPR?.id != banner.id {
            prBanner = nil
            bannerTask?.cancel()
        }

        if let pr = activeWorkout?.lastPR, !seenPRs.contains(pr.id) {
            seenPRs.insert(pr.id)
            prBanner = pr
            bannerTask?.cancel()
            bannerTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run { self?.prBanner = nil }
            }
        }
    }

    /// What the train voice says when rest ends: the exercise you're about to do and its target.
    private func restAnnouncement() -> String? {
        guard let state = activeWorkout, let item = state.currentItem else { return nil }
        let lastID = state.lastLoggedSet?.id
        let previousExerciseID = lastID.flatMap { id in
            state.completedSets.first { $0.value.contains { $0.id == id } }?.key
        }
        let reps = item.exercise.isCardio ? nil : state.prefill(for: item, logs: workoutLogs).reps
        return RestSound.announcement(for: state, previousExerciseID: previousExerciseID, reps: reps)
    }

    private func showSetTick(_ set: WorkoutSetLog, exerciseID: UUID, in state: ActiveWorkoutState) {
        let finishedItem = state.routine.exercises.first {
            $0.exercise.id == exerciseID && state.isFinished($0) && !state.isSkipped($0)
        }
        let caption: String? = state.isComplete ? "All sets done" : finishedItem.map { "\($0.exercise.name) done" }
        let tick = SetTick(id: set.id, isPR: set.isPR == true, caption: caption)
        let visible = showWorkout && UIApplication.shared.applicationState == .active
        if visible && SetTick.hapticEnabled { SetTick.playHaptic(pr: tick.isPR) }
        guard visible && SetTick.animationEnabled else { return }
        setTick = tick
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: tick.isPR || caption != nil ? 1_700_000_000 : 1_100_000_000)
            guard !Task.isCancelled, self?.setTick?.id == tick.id else { return }
            self?.setTick = nil
        }
    }

    private func resendActiveWorkout() {
        guard let state = activeWorkout else { return }
        watchBridge.sendActiveState(state, reliable: false)
    }

    // MARK: Incoming from Watch

    private func receiveCompletedWorkout(_ finished: WorkoutLog) {
        var log = withHomeWeights(finished)   // MK29
        endedWorkoutIDs.insert(log.id)
        if let idx = workoutLogs.firstIndex(where: { $0.id == log.id }) {
            let existing = workoutLogs[idx]
            if log.activeCaloriesKcal != nil || log.totalSets >= existing.totalSets {
                workoutLogs[idx] = log
            }
        } else if log.totalSets > 0 {
            workoutLogs.append(log)
        }

        // MK29: records are settled once the new weights are on the usual scale.
        if log.atHome == true || !liftLinks.isEmpty {
            workoutLogs = withRecords(workoutLogs)
            log = workoutLogs.first { $0.id == log.id } ?? log
        }

        let wasActive = activeWorkout?.workoutID == log.id
        if wasActive {
            showWorkout = false
            activeWorkout = nil
        }
        persistAndSync()
        rescheduleReminders()
        DailyNudges.reschedule(store: self)   // MK24: no "leave for the gym" once you've been

        // Show the summary for a workout that just ended (not for an old one arriving late).
        if (wasActive || summaryLog?.id == log.id), Date().timeIntervalSince(log.endedAt) < 30 * 60 {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 700_000_000)
                self?.summaryLog = log
            }
        }
    }

    private func receiveActiveState(_ state: ActiveWorkoutState) {
        if workoutLogs.contains(where: { $0.id == state.workoutID }) { return }
        if endedWorkoutIDs.contains(state.workoutID) {
            // A late update for a workout you already cancelled here: tell the Watch again.
            watchBridge.sendCancel(state.workoutID)
            return
        }
        if let current = activeWorkout {
            if current.workoutID != state.workoutID {
                // Never let a different workout replace one with sets logged.
                if current.totalCompletedSets > 0 {
                    watchBridge.sendActiveState(current, reliable: true)
                    return
                }
            } else if state.revision < current.revision {
                // Older copy — but a Finish from the Watch side still counts.
                guard state.finishRequested, !current.finishRequested else { return }
                let merged = current.merged(with: state)
                activeWorkout = merged
                watchBridge.sendActiveState(merged, reliable: true)
                return
            } else if state.revision == current.revision {
                // Both devices changed at the same moment. Only the Watch settles ties (it merges both
                // copies and sends a newer one, which we adopt) — merging on both sides would ping-pong.
                return
            }
        } else {
            guard abs(state.startedAt.timeIntervalSinceNow) < 6 * 3600 else { return }
            // A workout started on the Watch: open it here too.
            showWorkout = true
            activeWorkout = state
            applyHomeRatios()   // MK29: the Watch doesn't know which kit you're on
            return
        }
        activeWorkout = state
    }

    private func receiveCancel(_ id: UUID) {
        endedWorkoutIDs.insert(id)
        if activeWorkout?.workoutID == id {
            showWorkout = false
            activeWorkout = nil
        }
    }

    /// MK23: at most one send per burst of changes. Every tick of a box used to pack and send the lot.
    private var watchSnapshot: AppSnapshot {
        var copy = snapshot
        copy.sessions = nextSessions
        return copy.trimmedForWatch()
    }

    func pushSnapshotToWatch() {
        guard writer.isActive else {
            // Not on screen (a notification button, a Watch message): send now, the app may be paused next.
            watchBridge.sync(snapshot: watchSnapshot)
            return
        }
        guard !watchPushWaiting else { return }
        watchPushWaiting = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self else { return }
            self.watchPushWaiting = false
            self.watchBridge.sync(snapshot: self.watchSnapshot)
        }
    }
    private var watchPushWaiting = false

    // MARK: Persistence

    private var snapshotURL: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        // Demo mode has its own file, so pictures for GitHub never touch (or show) real data.
        return base.appendingPathComponent(Demo.isOn ? "gymforge-demo.json" : "gymforge.json")
    }

    /// "1.2 MB", for Diagnostics.
    var dataFileSize: String {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: snapshotURL.path)[.size] as? Int) ?? nil
        return bytes.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "No file yet"
    }

    private func load() {
        if Demo.isOn {
            let demo = Demo.snapshot()
            routines = demo.routines
            workoutLogs = demo.workoutLogs
            weeklyGoal = demo.weeklyGoal
            profile = demo.profile ?? UserProfile()
            extras = demo.extras ?? GymExtras()
            cardioSessions = []
            hadLocalData = true
            return
        }
        guard FileManager.default.fileExists(atPath: snapshotURL.path) else { return }
        hadLocalData = true
        do {
            let loaded = try FileStore.shared.loadSnapshot(from: snapshotURL)
            routines = loaded.routines
            workoutLogs = loaded.workoutLogs
            weeklyGoal = loaded.weeklyGoal
            profile = loaded.profile ?? UserProfile()
            extras = loaded.extras ?? GymExtras()
            cardioSessions = loaded.cardioSessions ?? []
        } catch {
            // MK29: started in the background (Health does that now) after a restart, before the iPhone's first unlock: nothing
            // can be read yet, and an empty app left in memory would be saved over your data. iOS starts it again.
            if (error as? CocoaError)?.code == .fileReadNoPermission { exit(0) }
            // Never overwrite data we couldn't read (e.g. an older build installed over a newer one):
            // keep a copy, then behave like a fresh install (offers the iCloud backup, holds new backups until then).
            AppLog.error("Data", "Your data file couldn't be read, so it was set aside untouched: \(error.localizedDescription)")
            let stamp = Int(Date().timeIntervalSince1970)
            let keep = snapshotURL.deletingLastPathComponent().appendingPathComponent("gymforge-unreadable-\(stamp).json")
            try? FileManager.default.copyItem(at: snapshotURL, to: keep)
            hadLocalData = false
        }
    }

    // MARK: Workout in progress (survives iOS closing the app mid-session)

    private var activeWorkoutURL: URL {
        snapshotURL.deletingLastPathComponent().appendingPathComponent("gymforge-active.json")
    }

    private func persistActiveWorkout() {
        guard !Demo.isOn else { return }   // a demo workout must not reopen on the next launch
        if let state = activeWorkout, let data = try? JSONEncoder.gymForge.encode(state) {
            try? data.write(to: activeWorkoutURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } else {
            try? FileManager.default.removeItem(at: activeWorkoutURL)
        }
    }

    private func restoreActiveWorkout() {
        guard !Demo.isOn, activeWorkout == nil,
              let data = try? Data(contentsOf: activeWorkoutURL),
              let state = try? JSONDecoder.gymForge.decode(ActiveWorkoutState.self, from: data),
              abs(state.startedAt.timeIntervalSinceNow) < 6 * 3600,
              !workoutLogs.contains(where: { $0.id == state.workoutID }) else {
            try? FileManager.default.removeItem(at: activeWorkoutURL)
            liveActivity.sync(nil, style: profile.coachStyle)
            return
        }
        activeWorkout = state
        showWorkout = true
        // If the Watch has moved on since, it sends its newer copy back. Wait for the connection first.
        let id = state.workoutID
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, let current = self.activeWorkout, current.workoutID == id else { return }
            self.watchBridge.sendActiveState(current, reliable: false)
        }
    }

    /// MK23: written in the background, once per burst of changes (see SnapshotWriter). A failure is no
    /// longer silent: it's logged and shown on Today until a save works again.
    private lazy var writer: SnapshotWriter = {
        let writer = SnapshotWriter(url: snapshotURL)
        writer.onResult = { [weak self] problem in
            Task { @MainActor in self?.saveFinished(problem) }
        }
        return writer
    }()

    private func save() {
        writer.write(snapshot)
        if backupReady, !Demo.isOn { cloud.scheduleBackup { [weak self] in self?.backup } }
    }

    private func saveFinished(_ problem: String?) {
        if let problem { AppLog.error("Save", "Your latest changes couldn't be saved: \(problem)") }
        if saveProblem != problem { saveProblem = problem }
    }

    /// For settings screens: a two-way link to one profile field.
    func profileBinding<Value>(_ keyPath: WritableKeyPath<UserProfile, Value>) -> Binding<Value> {
        Binding(
            get: { self.profile[keyPath: keyPath] },
            set: { value in
                var profile = self.profile
                profile[keyPath: keyPath] = value
                self.setProfile(profile)
            }
        )
    }

    func persistAndSync() {
        if routines != settled {
            // MK29.3: whatever changed an exercise (you, the coach, a new routine), it's the same in every routine that has it.
            var shared = routines
            shared.shareSettings(since: settled)
            shared.joinHistory(logs: workoutLogs)
            settled = shared
            if shared != routines { routines = shared }
        }
        save()
        pushSnapshotToWatch()
    }
}
