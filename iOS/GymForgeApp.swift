import SwiftUI
import UserNotifications

@main
struct GymForgeApp: App {
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var appDelegate
    // Shared so the background Shortcuts action (UpdateCardsIntent) uses the same stores.
    @StateObject private var store = PhoneAppStore.shared
    @StateObject private var dayfold = PhoneAppStore.shared.dayfold!
    @Environment(\.scenePhase) private var scenePhase
    /// The first launch runs its own sequence below; only later returns to the app re-check.
    @State private var launched = false
    @State private var showWindDown = false
    @State private var showWakeUp = false
    @State private var showWeighIn = false

    init() {
        // MK20.6: the More Training widget's buttons run here (LiveActivityIntent → app process).
        MTWidgetControl.handler = {
            MTLiveTimer.handleWidget($0)
            await TimerAlarm.settled()   // MK28.1
        }
        // MK24: the workout Live Activity's Done button logs the planned set here.
        WorkoutWidgetControl.handler = { PhoneAppStore.shared.completeSetFromLockScreen() }
        // MK24 (111, 117): the routine widget's ticks and the routine reminders' Done buttons.
        RoutineWidgetControl.handler = { PhoneAppStore.shared.tickRoutineStep($0) }
        RoutineStepReminders.registerCategories()
        // MK28: step timers. The alarm's buttons and its Lock Screen card run here, and a finished timer ticks its step.
        TimerAlarmControl.handler = { action, id in
            StepTimers.shared.press(action, alarmID: id)
            // MK28.1: the workout's rest alarm, and More Training's.
            if id == ReminderScheduler.restAlarmID { ReminderScheduler.cancelRestEnd() }
            if MTVault.isAlarm(id) { MTVault.shared.alarmStopped() }
            await TimerAlarm.settled()
        }
        StepTimers.shared.onDone = { PhoneAppStore.shared.tickRoutineStep($0.taskID, now: $0.started) }
        StepTimers.shared.onChange = { RoutineStepReminders.reschedule(store: PhoneAppStore.shared) }
        TimerAlarm.observe { StepTimers.shared.sync() }
        SharedGroup.migrateIfNeeded()   // MK20.7: sideloaded installs get a renamed App Group
    }

    var body: some Scene {
        WindowGroup {
            // MK22: one app. The routine (formerly the separate Dayfold half) lives on Today.
            // MK23: in demo mode (`-demo YES -screen …`) one screen opens directly, with made-up data.
            Group {
                if Demo.isOn, let screen = Demo.screen {
                    DemoRoot(screen: screen)
                } else {
                    RootTabView()
                }
            }
            .environmentObject(store)
            .environmentObject(dayfold)
            .sheet(isPresented: $showWindDown) {
                WindDownView().environmentObject(store).environmentObject(dayfold)
            }
            .sheet(isPresented: $showWakeUp) {
                WakeUpView().environmentObject(store).environmentObject(dayfold)
            }
            .sheet(isPresented: $showWeighIn) {
                WeighInSheet().environmentObject(store)
            }
            .task {
                // One permission prompt at a time: Health first, then notifications,
                // then (re)plan every notification now that they're allowed.
                guard !Demo.isOn else { return }   // demo: no prompts, no notifications
                await store.requestHealthAccess()
                await store.appBecameActive()
                dayfoldBecameActive()
                launched = true
                if HealthTest.isOn { await HealthTest.run(store) }
                if let pending = AppLink.pending { open(pending) }
            }
            .onOpenURL(perform: open)
            .onReceive(NotificationCenter.default.publisher(for: .appLink)) { note in
                if launched, let url = note.object as? URL { open(url) }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, launched, !Demo.isOn {
                Task {
                    await store.appBecameActive()
                    dayfoldBecameActive()
                }
            }
        }
    }

    private func dayfoldBecameActive() {
        dayfold.autoTickWeighIn(weightDates: store.healthKit.bodyWeight.map(\.date))
        dayfold.refresh()
        dayfold.notifications.refreshPermission()
        StepTimers.shared.sync()   // MK28
    }

    /// gymforge://bedtime · wakeup · winddown · weighin · mt · dayfold (the routine) · gym (just opens the app)
    /// · health-done / health-cancel / health-error (the Health Shortcut handing back, MK24.2)
    private func open(_ url: URL) {
        AppLink.pending = nil
        guard url.scheme == "gymforge" else { return }
        switch url.host {
        case "bedtime":   // MK11.2: "I'm going to bed" on the bedtime Live Activity.
            store.goingToBed()
        case "wakeup":
            showWakeUp = true
        case "winddown":
            store.startWindDown()
            showWindDown = true
        case "weighin":   // MK20.2: the Sunday 9am reminder.
            showWeighIn = true
        case "health-done", "health-cancel", "health-error":   // MK24.2: back from the Splitday Health Shortcut.
            HealthShortcut.returned(url.host ?? "")
        case "mt":   // MK17: the More Training timer card. Still unlocked mid-timer; otherwise asks first.
            NotificationCenter.default.post(name: .openMoreTraining, object: nil)
        case "dayfold":   // A routine reminder was tapped, or the "Routine" quick action.
            NotificationCenter.default.post(name: .dayfoldOpenRoutine, object: url.lastPathComponent)
        default:
            break
        }
    }
}

enum HealthTest {
    static let isOn = CommandLine.arguments.contains("-healthtest")
    static func log(_ text: String) {
        let line = Date.now.formatted(.dateTime.hour().minute().second()) + "  app   " + text + "\n"
        if let file = FileHandle(forWritingAtPath: "/tmp/healthtest/log.txt") { file.seekToEndOfFile(); file.write(Data(line.utf8)); try? file.close() }
    }

    @MainActor static func run(_ store: PhoneAppStore) async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        log("Health: \(Capabilities.healthLine(store)); time sensitive (2 = on): \(settings.timeSensitiveSetting.rawValue); iCloud signed in: \(store.cloud.isSignedIn)")
        var last = ""
        func look() {
            let h = store.healthKit
            func one(_ p: [BodyMetricPoint]) -> String { p.last.map { "\($0.value) (\(p.count))" } ?? "none" }
            let now = "weight \(one(h.bodyWeight)), fat \(one(h.bodyFat)), sleep \(h.sleep.last.map { "\($0.hoursAsleep) h (\(h.sleep.count))" } ?? "none"), resting \(one(h.restingHeartRate)), HRV \(one(h.heartRateVariability)); weigh-ins \(store.extras.weighIns.map { "\($0.weightKg ?? 0) kg \($0.bodyFatPercent ?? 0) %" }); workouts \(store.workoutLogs.count)"
            if now != last { last = now; log(now) }
        }
        look()
        if CommandLine.arguments.contains("workout"), let routine = store.routines.first {
            await store.startWorkout(routine)
            for kg in [50.0, 50, 100, 50] { store.completeSetOnPhone(weightKg: kg, reps: 8, rir: 2); try? await Task.sleep(for: .seconds(1)); log("logged \(kg): \(store.activeWorkout?.totalCompletedSets ?? -1) sets, asks: \(store.outlierAsk?.message ?? "nothing")"); store.outlierAsk = nil }
            try? await Task.sleep(for: .seconds(5))
            store.finishWorkout()
            log("finished: \(store.workoutLogs.last.map { "\($0.totalSets) sets, \($0.healthCalories) kcal" } ?? "NO LOG")")
        }
        while true { try? await Task.sleep(for: .milliseconds(500)); look() }
    }
}
