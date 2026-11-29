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
        let news = app.buttons["News"].firstMatch
        log("News chip hittable: \(news.exists && news.isHittable)")
        if news.exists { news.tap() }
        wait(3)
        log("News chip selected after tap: \(news.exists && news.isSelected)")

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
            let pause = app.buttons["Pause"].firstMatch
            log("Pause exists: \(pause.exists) hittable: \(pause.exists && pause.isHittable)")
            if pause.exists {
                pause.tap()
                wait(1)
                log("after tapping Pause, Play button exists: \(app.buttons["Play"].firstMatch.exists)")
                if app.buttons["Play"].firstMatch.exists { app.buttons["Play"].firstMatch.tap() }
            }
            let chevron = app.buttons["minimize-button"].firstMatch
            log("minimize (before rotation) exists: \(chevron.exists) hittable: \(chevron.exists && chevron.isHittable)")

            XCUIDevice.shared.orientation = .portrait
            wait(3)
            snap("07 Player portrait")
            XCUIDevice.shared.orientation = .landscapeLeft
            wait(3)

            // Show the controls and press the glass chevron.
            let minimize = app.buttons["minimize-button"].firstMatch
            let mini = app.buttons["Close player"].firstMatch
            if !minimize.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).tap(); wait(1) }
            log("minimize button exists: \(minimize.exists) hittable: \(minimize.exists && minimize.isHittable)")
            dumpTree(matching: ["inimize", "player-stage"])
            if minimize.exists { minimize.tap() }
            var how = "button"
            wait(3)
            if !mini.exists {
                // Esc is Lumen's keyboard shortcut for minimizing the player.
                app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
                how = "Esc key"
                wait(3)
            }
            log("mini player shown: \(mini.exists) via \(how)")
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

    /// Prints the accessibility-tree lines that mention any of `words`.
    private func dumpTree(matching words: [String]) {
        for line in app.debugDescription.split(separator: "\n") where words.contains(where: { line.contains($0) }) {
            log("tree: " + line.trimmingCharacters(in: .whitespaces).prefix(200))
        }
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
