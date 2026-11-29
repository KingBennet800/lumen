import XCTest

/// Walks through Lumen on an iPad simulator and keeps screenshots, so
/// every build shows what the app really looks like.
final class ScreenshotTour: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launch()
    }

    func testTour() {
        wait(8)
        snap("01 Home")

        tapTab("Explore")
        wait(6)
        snap("02 Explore")

        tapTab("Subscriptions")
        wait(2)
        snap("03 Subscriptions")

        tapTab("Search")
        let field = app.searchFields.firstMatch
        if field.waitForExistence(timeout: 5) {
            field.tap()
            field.typeText("big buck bunny blender\n")
        }
        wait(6)
        snap("04 Search")

        // A video GitHub's network is allowed to stream natively.
        app.open(URL(string: "lumen://watch?v=dQw4w9WgXcQ")!)
        let stage0 = app.otherElements["player-stage"].firstMatch
        if stage0.waitForExistence(timeout: 15) {
            wait(12)
            snap("05 Player")
            let stage = app.otherElements["player-stage"].firstMatch
            if stage.exists { stage.tap() }
            wait(1)
            snap("06 Player controls")

            XCUIDevice.shared.orientation = .portrait
            wait(3)
            snap("07 Player portrait")
            XCUIDevice.shared.orientation = .landscapeLeft
            wait(2)

            // Esc is Lumen's keyboard shortcut for minimizing the player.
            app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
            wait(1)
            snap("08a After Esc")
            wait(4)
            snap("08b After Esc, 5 s")
            let mini = app.buttons["Close player"].firstMatch
            let escWorked = mini.waitForExistence(timeout: 5)
            log("Esc minimized: \(escWorked)")
            var how = "Esc key"
            if !escWorked {
                let minimize = app.buttons["minimize-button"].firstMatch
                log("minimize button exists: \(minimize.exists)")
                if !minimize.exists, stage.exists { stage.tap(); wait(1) }
                log("after showing controls, exists: \(minimize.exists) hittable: \(minimize.exists && minimize.isHittable)")
                if minimize.exists { minimize.tap() }
                how = "button"
                if !mini.waitForExistence(timeout: 5) {
                    log("button didn't minimize; trying swipe down")
                    if stage.exists { stage.swipeDown(velocity: .fast) }
                    how = "swipe"
                }
            }
            log("mini player shown: \(mini.waitForExistence(timeout: 5)) via \(how)")
            snap("08 Mini player (\(how))")
        }

        tapTab("Library")
        wait(2)
        snap("09 Library")

        let settings = app.buttons["settings-button"].firstMatch
        if settings.waitForExistence(timeout: 3) {
            settings.tap()
            wait(2)
            snap("10 Settings")
        }
    }

    private func tapTab(_ name: String) {
        let candidates = [app.tabBars.buttons[name], app.buttons[name], app.otherElements[name], app.staticTexts[name]]
        for c in candidates where c.firstMatch.exists && c.firstMatch.isHittable {
            c.firstMatch.tap()
            return
        }
        // Sheets or the full player can cover the tab bar; get them out of the way first.
        if app.buttons["Done"].firstMatch.exists { app.buttons["Done"].firstMatch.tap() }
        if app.buttons["Minimize"].firstMatch.isHittable { app.buttons["Minimize"].firstMatch.tap() }
        if app.buttons[name].firstMatch.exists { app.buttons[name].firstMatch.tap() }
    }

    private func log(_ message: String) {
        print("TOUR: \(message)")
    }

    private func wait(_ seconds: TimeInterval) {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "pause")], timeout: seconds)
    }

    private func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
