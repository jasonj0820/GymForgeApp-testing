import SwiftUI
import UserNotifications
import Combine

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
            AlarmTest.log("button '\(action.rawValue)' of \(id.uuidString.suffix(3)) reached the app")
            StepTimers.shared.press(action, alarmID: id)
            // MK28.1: the workout's rest alarm, and More Training's.
            if id == ReminderScheduler.restAlarmID { ReminderScheduler.cancelRestEnd() }
            if MTVault.isAlarm(id) { MTVault.shared.alarmStopped() }
            await TimerAlarm.settled()
        }
        StepTimers.shared.onDone = { PhoneAppStore.shared.tickRoutineStep($0.taskID, now: $0.started) }
        StepTimers.shared.onChange = { RoutineStepReminders.reschedule(store: PhoneAppStore.shared) }
        TimerAlarm.observe {
            StepTimers.shared.sync()
            AlarmTest.log("iOS says: " + (TimerAlarm.states() ?? [:]).map { "\($0.key.uuidString.suffix(3)) \($0.value)" }.sorted().joined(separator: ", "))
        }
        AlarmTest.log("app process started")
        SharedGroup.migrateIfNeeded()   // MK20.7: sideloaded installs get a renamed App Group
    }

    var body: some Scene {
        WindowGroup {
            // MK22: one app. The routine (formerly the separate Dayfold half) lives on Today.
            // MK23: in demo mode (`-demo YES -screen …`) one screen opens directly, with made-up data.
            Group {
                if AlarmTest.isOn {
                    AlarmTestView()
                } else if Demo.isOn, let screen = Demo.screen {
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
                guard !Demo.isOn, !AlarmTest.isOn else { return }   // demo: no prompts, no notifications
                await store.requestHealthAccess()
                await store.appBecameActive()
                dayfoldBecameActive()
                launched = true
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

enum AlarmTest {
    static let isOn = CommandLine.arguments.contains("-alarmtest")
    static func log(_ text: String) {
        let path = "/tmp/alarmtest/log.txt"
        let line = Date.now.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(1))) + "  app   " + text + "\n"
        if let file = FileHandle(forWritingAtPath: path) { file.seekToEndOfFile(); file.write(Data(line.utf8)); try? file.close() }
    }
}

struct AlarmTestView: View {
    @ObservedObject private var vault = MTVault.shared
    @State private var last = ""
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 40) {
            Text("Alarm test, step \(vault.data.activeInterval?.index ?? -1)")
            Button("Silence") { AlarmTest.log("pausing"); vault.pauseInterval() }
        }
        .onReceive(tick) { _ in
            vault.advanceInterval()   // as the timer screen does
            Task {
                let center = UNUserNotificationCenter.current()
                let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.contains(".mt.int") || $0.contains("timer") }
                let now = "step \(vault.data.activeInterval?.index ?? -1), notifications: \(ids.count) waiting, \(await center.deliveredNotifications().count) delivered"
                if now != last { last = now; AlarmTest.log(now) }
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(1))
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            let what = CommandLine.arguments.last ?? ""
            if what == "step" {
                _ = await ReminderScheduler.requestPermission()
                await StepTimers.shared.start(RoutineTask(title: "Retainer", routine: .daily), minutes: 1)?.value
                AlarmTest.log("step timer started, rings: \(StepTimers.shared.timers.map(\.rings))")
            } else {
                await vault.testStart(what.split(separator: ",").compactMap { Double($0) })
            }
        }
    }
}
