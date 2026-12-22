import XCTest

/// Throwaway: does the chain of alarms really ring, stop and carry on? Drives the installed app and iOS's own alarm screen.
final class AlarmTests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.jason.gymforge")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    var name_ = ""
    static var asked = false

    override func setUp() { continueAfterFailure = true }

    func log(_ text: String) {
        let format = DateFormatter()
        format.dateFormat = "h:mm:ss.S a"
        let line = format.string(from: Date()) + "  test  " + name_ + ": " + text + "\n"
        if let file = FileHandle(forWritingAtPath: "/tmp/alarmtest/log.txt") { file.seekToEndOfFile(); file.write(Data(line.utf8)); try? file.close() }
    }

    func keep(_ step: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/alarmtest/\(name_)-\(step).png"))
        try? springboard.debugDescription.write(toFile: "/tmp/alarmtest/\(name_)-\(step).txt", atomically: true, encoding: .utf8)
    }

    func start(_ name: String, _ seconds: String) {
        name_ = name
        log("=== \(seconds)")
        app.launchArguments = ["-alarmtest", seconds]
        app.launch()
        let allow = springboard.alerts.buttons["Allow"]
        for _ in 0..<2 where allow.waitForExistence(timeout: Self.asked ? 1 : 8) {
            log("asks: " + springboard.alerts.firstMatch.label)
            allow.tap()
            Thread.sleep(forTimeInterval: 1)
        }
        Self.asked = true
    }

    func stopControl() -> XCUIElement? {
        let says = NSPredicate(format: "label CONTAINS[c] 'stop' OR identifier CONTAINS[c] 'stop'")
        for query in [springboard.buttons, springboard.sliders, springboard.otherElements] {
            let hit = query.matching(says).firstMatch
            if hit.exists { return hit }
        }
        return nil
    }

    @discardableResult
    func ringAndStop(_ step: String, within seconds: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let stop = stopControl() {
                log("\(step) rings: '\(stop.label)' / '\(stop.identifier)', type \(stop.elementType.rawValue), hittable \(stop.isHittable)")
                keep(step)
                if stop.elementType == .button { stop.tap() } else { slide(stop) }
                Thread.sleep(forTimeInterval: 2)
                if let still = stopControl() { log("\(step): still there after a tap, sliding"); slide(still); Thread.sleep(forTimeInterval: 2) }
                log("\(step) " + (stopControl() == nil ? "stopped" : "NOT stopped"))
                return true
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        log("\(step) DIDN'T RING within \(Int(seconds)) s")
        keep(step + "-missing")
        XCTFail("\(name_) \(step)")
        return false
    }

    func slide(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: element.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)))
    }

    func testA_open() {
        start("A-open", "20,25,25")
        ringAndStop("first", within: 40)
        ringAndStop("second", within: 40)
        ringAndStop("third", within: 40)
    }

    func testB_otherApp() {
        start("B-home", "20,30,30")
        Thread.sleep(forTimeInterval: 5)
        XCUIDevice.shared.press(.home)
        ringAndStop("first", within: 40)
        Thread.sleep(forTimeInterval: 10); keep("10s-after-stopping")
        ringAndStop("second", within: 45)
        ringAndStop("third", within: 45)
    }

    func testC_closed() {
        start("C-closed", "20,30,30")
        Thread.sleep(forTimeInterval: 5)
        app.terminate()
        log("app closed")
        ringAndStop("first", within: 40)
        Thread.sleep(forTimeInterval: 10); keep("10s-after-stopping")
        ringAndStop("second", within: 45)
        ringAndStop("third", within: 45)
    }

    func testD_locked() {
        start("D-locked", "20,30,30")
        Thread.sleep(forTimeInterval: 5)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        log("locked")
        ringAndStop("first", within: 40)
        Thread.sleep(forTimeInterval: 10); keep("10s-after-stopping")
        ringAndStop("second", within: 45)
        ringAndStop("third", within: 45)
        XCUIDevice.shared.press(.home)
    }

    /// The app is open and nobody stops the first one: does it ring on while the app moves to the next step?
    func testE_silencedInApp() {
        start("E-silence", "15,60")
        let end = Date().addingTimeInterval(30)
        while Date() < end, stopControl() == nil { Thread.sleep(forTimeInterval: 0.5) }
        log(stopControl() == nil ? "DIDN'T RING" : "rings")
        Thread.sleep(forTimeInterval: 6)
        log(stopControl() == nil ? "STOPPED BY ITSELF" : "still rings 6 s later")
        keep("ringing")
        app.buttons["Silence"].tap()
        Thread.sleep(forTimeInterval: 3)
        log(stopControl() == nil ? "silenced from the app" : "STILL RINGING after Silence")
        keep("after")
        XCTAssertNil(stopControl())
    }

    /// Nobody stops the first one and the app is closed.
    func testF_ignored() {
        start("F-ignored", "15,30,30")
        Thread.sleep(forTimeInterval: 5)
        app.terminate()
        let end = Date().addingTimeInterval(30)
        while Date() < end, stopControl() == nil { Thread.sleep(forTimeInterval: 0.5) }
        log(stopControl() == nil ? "DIDN'T RING" : "first rings, left alone")
        Thread.sleep(forTimeInterval: 12); keep("backup")
        Thread.sleep(forTimeInterval: 22); keep("second-on-top")
        ringAndStop("whichever", within: 10)
        ringAndStop("next", within: 45)
    }

    /// A step of the daily routine, like Retainer.
    func testG_stepTimer() {
        start("G-step", "step")
        Thread.sleep(forTimeInterval: 8)
        app.terminate()
        log("app closed")
        XCUIDevice.shared.press(.home)
        keep("counting")
        ringAndStop("step", within: 80)
        Thread.sleep(forTimeInterval: 14); keep("14s-after-stopping")
    }
}
