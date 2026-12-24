"""Throwaway: gives a copy of the app a "-movetest export|import|look" launch, using the app's own export and import calls."""
import sys
root = sys.argv[1]
def rep(path, old, new):
    text = open(path).read()
    assert text.count(old) == 1, (path, text.count(old), old)
    open(path, "w").write(text.replace(old, new))
app = root + "/iOS/GymForgeApp.swift"
rep(app, "                guard !Demo.isOn else { return }   // demo: no prompts, no notifications\n",
         "                if MoveTest.isOn { MoveTest.run(store, dayfold); return }\n                guard !Demo.isOn else { return }\n")
rep(root + "/iOS/Private/MTVault.swift", "    func lock() {\n", "    func testOpen() throws { try load(); isUnlocked = true }\n    func lock() {\n")
open(app, "a").write('''
@MainActor enum MoveTest {
    static let isOn = CommandLine.arguments.contains("-movetest")
    static let file = URL(fileURLWithPath: "/tmp/movetest/everything.gfbackup")
    static func log(_ text: String) {
        if let out = FileHandle(forWritingAtPath: "/tmp/movetest/log.txt") { out.seekToEndOfFile(); out.write(Data((text + "\\n").utf8)); try? out.close() }
    }

    static func run(_ store: PhoneAppStore, _ dayfold: DayfoldStore) {
        let vault = MTVault.shared, photos = ProgressPhotoStore.shared
        func state() -> String {
            let step = dayfold.rows(.daily).first { $0.task.title == "Move test step" }
            let sets = store.workoutLogs.reduce(0) { $0 + $1.totalSets }, kg = Int(store.workoutLogs.reduce(0) { $0 + $1.totalVolumeKg })
            return "\\(store.workoutLogs.count) workouts (\\(sets) sets, \\(kg) kg), \\(store.routines.count) routines, \\(store.extras.weighIns.count) weigh-ins, "
                + "goal \\(store.weeklyGoal), style \\(store.profile.coachStyle.rawValue), \\(dayfold.rows(.daily).count) daily steps, own step \\(step.map { $0.done ? "ticked" : "NOT TICKED" } ?? "MISSING"), "
                + "weigh-in day \\(UserDefaults.standard.integer(forKey: "weighin.weekday")), progress photos \\(photos.entries.count) (\\(photos.saved().count) readable), "
                + "private \\(vault.data.measurements.count) entries and \\(vault.data.photos.count) photos (\\((try? vault.exportPayloadJSON().count).map { $0 > 0 ? "readable" : "EMPTY" } ?? "UNREADABLE"))"
        }
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800)).image { UIColor.orange.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 600, height: 800)) }
        do {
            switch CommandLine.arguments.last {
            case "export":
                store.restore(Demo.snapshot())
                dayfold.saveTask(RoutineTask(title: "Move test step", routine: .daily))
                if let row = dayfold.rows(.daily).first(where: { $0.task.title == "Move test step" }) { dayfold.setDone(row, done: true) }
                UserDefaults.standard.set(4, forKey: "weighin.weekday")
                photos.add(picture, pose: .front, weightKg: 77)
                try? vault.testOpen()
                for day in 0..<3 { vault.addMeasurement(MTMeasurement(date: .now.addingTimeInterval(Double(-day) * 86_400), notes: "test")) }
                vault.addPhoto(picture)
                let bytes = try FullBackup.make(gym: store.backup, privateData: vault.exportPayloadJSON(), photos: photos.saved(), passcode: "move-test")
                try bytes.write(to: file)
                log("old app, exported \\(bytes.count / 1024) KB: " + state())
            case "import":
                try vault.testOpen()
                log("new app, before: " + state())
                do { _ = try FullBackup.open(Data(contentsOf: file), passcode: "wrong-one"); log("OPENED WITH A WRONG PASSCODE") } catch { log("wrong passcode: \\(error.localizedDescription)") }
                let payload = try FullBackup.open(Data(contentsOf: file), passcode: "move-test")
                FullBackup.apply(settings: payload.settings)
                store.restore(payload.gym)
                try photos.restore(payload.progressPhotos ?? [])
                if let data = payload.privateData { log("private items added: \\(try vault.importPayloadJSON(data))") }
                log("new app, after: " + state())
            default:
                try vault.testOpen()
                log("new app, started again: " + state())
            }
        } catch { log("FAILED: \\(error)") }
        log("done")
    }
}
''')
