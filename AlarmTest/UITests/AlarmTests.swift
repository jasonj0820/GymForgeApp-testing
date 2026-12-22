import XCTest

/// Throwaway: does the chain of alarms really ring, stop and carry on? Drives the installed app and iOS's own alarm screen.
final class AlarmTests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.jason.gymforge")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    var name_ = ""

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
        if allow.waitForExistence(timeout: 6) {
            keep("permission")
            allow.tap()
            log("allowed alarms")
        }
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
        start("A-open", "15,40")
        ringAndStop("first", within: 30)
        ringAndStop("second", within: 40)
    }

    func testB_otherApp() {
        start("B-home", "15,45")
        Thread.sleep(forTimeInterval: 4)
        XCUIDevice.shared.press(.home)
        ringAndStop("first", within: 30)
        ringAndStop("second", within: 45)
    }

    func testC_closed() {
        start("C-closed", "18,50")
        Thread.sleep(forTimeInterval: 4)
        app.terminate()
        log("app closed")
        ringAndStop("first", within: 30)
        ringAndStop("second", within: 50)
    }

    func testD_locked() {
        start("D-locked", "18,50")
        Thread.sleep(forTimeInterval: 4)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        log("locked")
        ringAndStop("first", within: 40)
        ringAndStop("second", within: 50)
        XCUIDevice.shared.press(.home)
    }

    func testE_silencedInApp() {
        start("E-silence", "12")
        let end = Date().addingTimeInterval(30)
        while Date() < end, stopControl() == nil { Thread.sleep(forTimeInterval: 0.5) }
        log(stopControl() == nil ? "DIDN'T RING" : "rings")
        app.buttons["Silence"].tap()
        Thread.sleep(forTimeInterval: 3)
        log(stopControl() == nil ? "silenced from the app" : "STILL RINGING after Silence")
        keep("after")
        XCTAssertNil(stopControl())
    }
}
