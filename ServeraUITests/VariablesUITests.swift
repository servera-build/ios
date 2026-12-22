import XCTest

/// Walks the variables of a service. On a phone: looks at one, changes it, chooses a reference, adds
/// one, pastes a .env file, deletes one. On an iPad the same in the rows, by keys. VARS_AT names a
/// demo server of the main repository (http://127.0.0.1:8124) and VARS_COOKIE its state; SHOTS a
/// folder for pictures.
final class VariablesUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    @MainActor
    func testVariables() throws {
        let app = try open()
        guard app.windows.firstMatch.frame.width < 700 else { throw XCTSkip("the rows are edited here") }

        // One press shows a value.
        let level = row(app, "LOG_LEVEL")
        XCTAssertTrue(level.waitForExistence(timeout: 30), "the variables did not come")
        level.tap()
        let value = field(app, "variable-value")
        XCTAssertTrue(value.waitForExistence(timeout: 5), "a press did not open the variable")
        XCTAssertEqual(value.value as? String, "info", "its value does not stand in the open")
        sleep(1)
        shot(app, "1-one")
        value.tap()
        // The keyboard is up, and the sheet has moved out of its way.
        sleep(3)
        app.keys["s"].tap()
        XCTAssertEqual(value.value as? String, "infos", "typing did not go on after the value")
        XCTAssertTrue(app.keys["s"].isHittable, "the keyboard went down while typing")
        shot(app, "2-typed")
        app.buttons["Save"].tap()
        sleep(1)
        shot(app, "2-saving")
        XCTAssertTrue(value.waitForNonExistence(timeout: 8), "Save did not close it")
        sleep(1)
        shot(app, "3-saved")

        // A reference is chosen from a list.
        row(app, "SMTP_FROM").tap()
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        app.buttons["Reference"].tap()
        sleep(1)
        shot(app, "4-references")
        let redis = app.buttons.containing(NSPredicate(format: "label CONTAINS 'redis.REDIS_URL'")).firstMatch
        XCTAssertTrue(redis.waitForExistence(timeout: 5), "nothing is offered")
        redis.tap()
        sleep(1)
        shot(app, "5-chosen")
        XCTAssertTrue((value.value as? String ?? "").contains("${{redis.REDIS_URL}}"), "the reference was not put in")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(value.waitForNonExistence(timeout: 5))

        // KEY=value typed as the name fills both.
        app.buttons["Add Variable"].tap()
        let key = field(app, "variable-key")
        XCTAssertTrue(key.waitForExistence(timeout: 5), "Add Variable opened nothing")
        sleep(1)
        shot(app, "6-add")
        // By its own keys the keyboard stays where it is on the way to the value.
        for name in ["M", "more", "shift", "="] {
            let press = app.keys[name].exists ? app.keys[name] : app.buttons[name].firstMatch
            XCTAssertTrue(press.waitForExistence(timeout: 3), "no key \(name)")
            press.tap()
        }
        sleep(1)
        XCTAssertEqual(key.value as? String, "M", "the = is not where the name ends")
        shot(app, "6-split")
        XCTAssertTrue(app.keys["space"].isHittable, "the keyboard went down on the way to the value")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(key.waitForNonExistence(timeout: 5))
        app.buttons["Add Variable"].tap()
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        sleep(1)
        key.typeText("MADE_HERE=yes")
        XCTAssertEqual(key.value as? String, "MADE_HERE")
        shot(app, "7-add-typed")
        // What is typed by a test puts the keyboard away for a moment, and the sheet moves.
        sleep(2)
        app.buttons["variable-add"].tap()
        XCTAssertTrue(row(app, "MADE_HERE").waitForExistence(timeout: 8), "the new one is not listed")

        // A whole .env file pasted as the name adds all of it.
        UIPasteboard.general.string = "PORT=3000\nNODE_ENV=production\nAPI_NAME=\"api two\"\n"
        app.buttons["Add Variable"].tap()
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        sleep(1)
        key.typeKey("v", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["3 variables added"].waitForExistence(timeout: 8), "it does not say how many")
        shot(app, "8-pasted")
        XCTAssertTrue(row(app, "NODE_ENV").exists)

        // One is deleted from its sheet, and stays struck through until the next deploy.
        row(app, "SMTP_FROM").tap()
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        app.buttons["More for SMTP_FROM"].tap()
        sleep(1)
        shot(app, "9-menu")
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Put Back"].waitForExistence(timeout: 8), "it was not deleted")
        sleep(1)
        shot(app, "10-deleted")

        // Sealing asks first, in the same sheet.
        row(app, "STRIPE_SECRET_KEY").tap()
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        app.buttons["More for STRIPE_SECRET_KEY"].tap()
        app.buttons["Seal…"].tap()
        XCTAssertTrue(app.buttons["Seal"].waitForExistence(timeout: 5), "it did not ask")
        sleep(1)
        shot(app, "11-seal")
        app.buttons["Seal"].tap()
        XCTAssertTrue(app.buttons["Seal"].waitForNonExistence(timeout: 8))
        row(app, "STRIPE_SECRET_KEY").tap()
        sleep(1)
        shot(app, "12-replace")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(value.waitForNonExistence(timeout: 5))

        // All of it as text.
        app.buttons["More for All Variables"].tap()
        app.buttons["Edit as Text…"].tap()
        sleep(2)
        shot(app, "13-text")
    }

    @MainActor
    func testVariablesInRows() throws {
        let app = try open()
        guard app.windows.firstMatch.frame.width >= 700 else { throw XCTSkip("a phone has sheets") }

        let level = row(app, "LOG_LEVEL")
        XCTAssertTrue(level.waitForExistence(timeout: 30), "the variables did not come")
        shot(app, "w1-list")
        level.tap()
        let value = app.textViews["Value of LOG_LEVEL"]
        XCTAssertTrue(value.waitForExistence(timeout: 5), "a press did not open the row")
        sleep(2)
        shot(app, "w2-open")
        app.typeText("debug\n")
        XCTAssertTrue(value.waitForNonExistence(timeout: 5), "Return did not save")
        sleep(1)
        shot(app, "w3-saved")

        // $ lists what it can lead to; the keys choose.
        row(app, "SMTP_FROM").tap()
        let from = app.textViews["Value of SMTP_FROM"]
        XCTAssertTrue(from.waitForExistence(timeout: 5))
        sleep(2)
        app.typeText("$redis")
        sleep(1)
        shot(app, "w4-references")
        app.typeText("\n")
        XCTAssertEqual(from.value as? String, "${{redis.REDIS_URL}}")
        app.typeText("\n")
        XCTAssertTrue(from.waitForNonExistence(timeout: 5))

        // One after the other at the end of the list.
        app.buttons["Add Variable"].tap()
        sleep(2)
        app.typeText("FIRST\tone\n")
        XCTAssertTrue(row(app, "FIRST").waitForExistence(timeout: 8), "the new one is not listed")
        app.typeText("SECOND\ttwo\n")
        XCTAssertTrue(row(app, "SECOND").waitForExistence(timeout: 8), "the second one is not listed")
        shot(app, "w5-added")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.6)).tap()
        sleep(1)
        shot(app, "w6-closed")
        XCTAssertTrue(app.buttons["Add Variable"].waitForExistence(timeout: 5), "a press beside it did not close the empty row")

        // A .env file pasted on the page itself.
        UIPasteboard.general.string = "PORT=3000\nNODE_ENV=production\n"
        app.typeKey("v", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["2 variables added"].waitForExistence(timeout: 8), "the page did not take what was pasted")
        shot(app, "w7-pasted")
    }

    @MainActor
    private func open() throws -> XCUIApplication {
        guard let at = env["VARS_AT"] else { throw XCTSkip("no VARS_AT") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-server", at, "-token", "demo", "-at", "/projects/storefront?service=api&tab=variables",
                               "-cookie", env["VARS_COOKIE"] ?? "vars=few;s=\(UUID().uuidString)"]
        if let size = env["VARS_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
        return app
    }

    private func row(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ":")).firstMatch
    }

    private func field(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any)[name].firstMatch
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let folder = env["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent((env["PREFIX"] ?? "") + name + ".png"))
    }
}
