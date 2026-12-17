import XCTest

/// Walks a service's Variables and Settings tabs and the pending-change bars, and keeps a
/// screenshot of each state. SVC_PROJECT names the project (a test project of its own), SVC_APP an
/// app service in it and SVC_DB a database; SHOTS a folder, PREFIX the names' start. It edits only
/// those services: it adds a variable and a setting, reviews them, and deploys them.
final class ServiceConfigUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var prefix: String { env["PREFIX"] ?? "" }

    @MainActor
    func testServiceConfig() throws {
        guard let project = env["SVC_PROJECT"].flatMap({ $0.isEmpty ? nil : $0 }), let appName = env["SVC_APP"] else {
            throw XCTSkip("no SVC_PROJECT")
        }
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        let card = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", project)).firstMatch
        for _ in 0..<8 where !(card.exists && card.isHittable) { app.swipeUp() }
        card.tap()
        sleep(4)
        shot(app, "canvas")

        open(app, service: appName)
        tab(app, "variables")
        sleep(2)
        shot(app, "variables")

        // Show a value, then add one in its sheet, which waits for the next deploy.
        let eye = app.buttons["Show GREETING"]
        if eye.waitForExistence(timeout: 5) { eye.tap() }
        let new = app.buttons["variable-new"]
        XCTAssertTrue(new.waitForExistence(timeout: 5), "no + for a new variable")
        new.tap()
        let key = app.descendants(matching: .any)["variable-key"].firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 5), "the new variable's sheet did not open")
        key.typeText("IOS_TEST_ADDED")
        let value = app.descendants(matching: .any)["variable-value"].firstMatch
        value.tap()
        value.typeText("first value")
        shot(app, "variables-adding")
        app.buttons["variable-add"].tap()
        sleep(3)
        XCTAssertFalse(key.exists, "the sheet stayed open after Add")
        XCTAssertTrue(app.staticTexts["IOS_TEST_ADDED"].waitForExistence(timeout: 5), "the added variable is not listed")
        shot(app, "variables-added")

        // Typing a reference lists what it can point at, with the sheet grown to show them.
        new.tap()
        let refValue = app.descendants(matching: .any)["variable-value"].firstMatch
        if refValue.waitForExistence(timeout: 5) {
            refValue.tap()
            refValue.typeText("${{cach")
            sleep(2)
            shot(app, "variables-reference")
        }
        app.buttons["Cancel"].firstMatch.tap()
        sleep(1)

        // A row's menu, and its confirmation (cancelled).
        let actions = app.buttons["GREETING actions"]
        if actions.waitForExistence(timeout: 5) {
            actions.tap()
            sleep(1)
            shot(app, "variables-menu")
            let delete = app.buttons["Delete…"]
            if delete.waitForExistence(timeout: 3) {
                delete.tap()
                sleep(1)
                shot(app, "variables-delete-confirm")
                if app.buttons["Cancel"].exists { app.buttons["Cancel"].firstMatch.tap() } else { app.tap() }
            }
        }

        // Editing in place.
        let greeting = app.staticTexts["GREETING"].firstMatch
        if greeting.exists {
            greeting.tap()
            sleep(1)
            shot(app, "variables-edit")
            app.buttons["Cancel"].firstMatch.tap()
        }

        // Everything as .env text.
        let raw = app.buttons["Edit as Text"]
        if raw.waitForExistence(timeout: 3) {
            raw.tap()
            sleep(2)
            shot(app, "variables-raw")
            app.buttons["Cancel"].firstMatch.tap()
            sleep(1)
        }

        let provided = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Provided by Servera'")).firstMatch
        if provided.exists {
            for _ in 0..<4 where !provided.isHittable { app.swipeUp() }
            provided.tap()
            sleep(1)
            app.swipeUp()
            shot(app, "variables-provided")
        }

        // Settings, section by section.
        tab(app, "settings")
        sleep(3)
        shot(app, "settings-01")
        for i in 2...12 {
            app.swipeUp(velocity: .slow)
            sleep(1)
            shot(app, String(format: "settings-%02d", i))
        }

        // A draft: a start command, then Save Changes.
        let filter = app.textFields["settings-filter"]
        if filter.waitForExistence(timeout: 3) {
            filter.tap()
            filter.typeText("start")
            sleep(1)
            shot(app, "settings-filtered")
            let add = app.buttons["Start Command"]
            if add.exists {
                add.tap()
                let field = app.textFields["node server.js"]
                if field.waitForExistence(timeout: 3) {
                    field.tap()
                    field.typeText("node server.js")
                }
            }
            dismissKeyboard(app)
            sleep(1)
            shot(app, "settings-draft")
            let save = app.buttons["settings-save"]
            if save.exists {
                save.tap()
                sleep(3)
                shot(app, "settings-saved")
            }
            if app.buttons["Clear filter"].exists { app.buttons["Clear filter"].tap() }
        }

        // The volume: add one, then its sheet.
        let jump = app.buttons["Storage"]
        if jump.waitForExistence(timeout: 3) {
            let width = app.windows.firstMatch.frame.maxX
            for _ in 0..<4 where jump.frame.maxX > width - 8 {
                app.buttons["General"].firstMatch.swipeLeft()
                sleep(1)
            }
            jump.tap()
            sleep(2)
            shot(app, "settings-storage")
            let volume = app.buttons["volume-card"]
            if !volume.exists, app.buttons["Volume"].exists {
                app.buttons["Volume"].tap()
                let path = app.textFields["/data"]
                if path.waitForExistence(timeout: 3) {
                    path.tap()
                    path.typeText("/data")
                    app.buttons["Add"].firstMatch.tap()
                    sleep(4)
                }
            }
            if volume.waitForExistence(timeout: 5) {
                volume.tap()
                sleep(3)
                shot(app, "volume-metrics")
                for name in ["Backups", "Settings"] where app.segmentedControls.buttons[name].exists {
                    app.segmentedControls.buttons[name].tap()
                    sleep(2)
                    shot(app, "volume-" + name.lowercased())
                }
                app.buttons["Done"].firstMatch.tap()
                sleep(1)
            }
        }

        // The service's change bar, and its review.
        app.swipeDown()
        sleep(1)
        shot(app, "service-changes-bar")
        let review = app.buttons["Review changes"]
        if review.waitForExistence(timeout: 5) {
            review.tap()
            sleep(3)
            shot(app, "service-review")
            app.buttons["Cancel"].firstMatch.tap()
            sleep(1)
        }

        // The canvas's bar and the environment's review.
        app.buttons["Close"].firstMatch.tap()
        sleep(3)
        shot(app, "canvas-pending")
        let reviewAll = app.buttons["Review"]
        if reviewAll.waitForExistence(timeout: 5) {
            reviewAll.tap()
            sleep(3)
            shot(app, "canvas-review")
            app.buttons["Cancel"].firstMatch.tap()
            sleep(1)
        }
        let more = app.buttons["More"]
        if more.exists {
            more.tap()
            sleep(1)
            shot(app, "canvas-more")
            app.tap()
        }

        // A database's settings.
        if let db = env["SVC_DB"].flatMap({ $0.isEmpty ? nil : $0 }) {
            app.buttons["Fit the canvas"].firstMatch.tap()
            sleep(2)
            open(app, service: db)
            tab(app, "settings")
            sleep(3)
            shot(app, "db-settings-01")
            for i in 2...10 {
                app.swipeUp(velocity: .slow)
                sleep(1)
                shot(app, String(format: "db-settings-%02d", i))
            }
            app.buttons["Close"].firstMatch.tap()
            sleep(1)
        }

        // Deploy what waits, from the canvas.
        if env["SVC_DEPLOY"] == "1" {
            let deploy = app.buttons["pending-deploy"]
            if deploy.waitForExistence(timeout: 5) {
                deploy.tap()
                sleep(2)
                shot(app, "canvas-deployed")
            }
        }
    }

    @MainActor
    private func open(_ app: XCUIApplication, service: String) {
        let node = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", service + ",")).firstMatch
        XCTAssertTrue(node.waitForExistence(timeout: 10), "no card for \(service)")
        node.tap()
        sleep(3)
        shot(app, "panel-" + service)
        // The panel to its full height.
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.53))
        start.press(forDuration: 0.1, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)))
        sleep(2)
    }

    @MainActor
    private func tab(_ app: XCUIApplication, _ name: String) {
        let button = app.buttons["panel-tab-" + name]
        guard button.waitForExistence(timeout: 5) else { return }
        // The tabs scroll sideways when they do not fit.
        let width = app.windows.firstMatch.frame.maxX
        for _ in 0..<4 where button.frame.maxX > width - 8 {
            app.buttons["panel-tab-overview"].firstMatch.swipeLeft()
            sleep(1)
        }
        button.tap()
    }

    @MainActor
    private func dismissKeyboard(_ app: XCUIApplication) {
        // Return ends a one-line field and the filter; in a value field it saves, which an empty name refuses.
        if app.keyboards.count > 0 { app.typeText("\n") }
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let png = app.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = prefix + name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = env["SHOTS"] {
            try? png.write(to: URL(fileURLWithPath: dir).appending(path: prefix + name + ".png"))
        }
    }
}
