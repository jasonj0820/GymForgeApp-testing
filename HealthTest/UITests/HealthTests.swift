import XCTest

/// Throwaway: allows Health in both apps, lets the "scale" save readings, and watches what Splitday makes of them.
final class HealthTests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.jasonj0820.splitday")
    let host = XCUIApplication()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    func log(_ text: String) {
        let format = DateFormatter()
        format.dateFormat = "h:mm:ss a"
        let line = format.string(from: Date()) + "  test  " + text + "\n"
        if let file = FileHandle(forWritingAtPath: "/tmp/healthtest/log.txt") { file.seekToEndOfFile(); file.write(Data(line.utf8)); try? file.close() }
    }

    func keep(_ name: String, _ root: XCUIApplication) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/healthtest/\(name).png"))
        try? root.debugDescription.write(toFile: "/tmp/healthtest/\(name).txt", atomically: true, encoding: .utf8)
    }

    /// "Turn On All", then "Allow", wherever this iOS puts the sheet.
    func allowHealth(_ name: String, _ asking: XCUIApplication) {
        let roots = [asking, XCUIApplication(bundleIdentifier: "com.apple.HealthPrivacyService"), XCUIApplication(bundleIdentifier: "com.apple.Health.HealthPrivacyService")]
        func find(_ ids: [String], _ labels: [String]) -> XCUIElement? {
            for root in roots where root === asking || root.state != .notRunning {
                let wanted = NSPredicate(format: "identifier IN %@ OR label IN %@", ids, labels)
                for query in [root.buttons, root.cells, root.switches, root.staticTexts] {
                    let hit = query.matching(wanted).firstMatch
                    if hit.exists { return hit }
                }
            }
            return nil
        }
        let end = Date().addingTimeInterval(40)
        while Date() < end {
            if let all = find(["UIA.Health.AuthSheet.AllCategoryButton"], ["Turn On All", "Turn All Categories On"]) {
                keep("\(name)-sheet", asking)
                all.tap()
                Thread.sleep(forTimeInterval: 1)
                if let allow = find(["UIA.Health.AuthSheet.DoneButton"], ["Allow"]) { allow.tap(); log("\(name): Health allowed") } else { log("\(name): no Allow button") }
                Thread.sleep(forTimeInterval: 2)
                return
            }
            Thread.sleep(forTimeInterval: 1)
        }
        log("\(name): NO HEALTH SHEET")
        keep("\(name)-nosheet", asking)
    }

    func allowAlerts() {
        let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "Allow Full Access", "OK"])).firstMatch
        for _ in 0..<5 where allow.waitForExistence(timeout: 5) {
            log("asks: " + springboard.alerts.firstMatch.label)
            allow.tap()
            Thread.sleep(forTimeInterval: 1)
        }
    }

    func testHealth() {
        continueAfterFailure = true
        app.launchArguments = ["-healthtest", "watch", "-weighin.daily", "YES"]
        app.launch()
        allowHealth("splitday", app)
        allowAlerts()
        keep("1-splitday", app)

        host.launchArguments = ["write"]
        host.launch()
        allowHealth("host", host)
        Thread.sleep(forTimeInterval: 5)
        keep("2-host", host)

        app.activate()
        Thread.sleep(forTimeInterval: 10)
        keep("3-splitday-back", app)

        // Started again: straight from Health, nothing counted twice.
        app.terminate()
        app.launchArguments = ["-healthtest", "workout", "-weighin.daily", "YES"]
        app.launch()
        Thread.sleep(forTimeInterval: 30)
        keep("4-after-workout", app)

        host.launchArguments = ["read"]
        host.launch()
        allowHealth("host-read", host)
        Thread.sleep(forTimeInterval: 5)
    }
}
