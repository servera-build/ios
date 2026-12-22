import XCTest

/// Walks the variables of a service on a phone: looks at one, changes it, chooses a reference, adds
/// one, pastes a .env file, deletes one. VARS_AT names a demo server of the main repository
/// (http://127.0.0.1:8124) and VARS_COOKIE its state; SHOTS a folder for pictures.
final class VariablesUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    @MainActor
    func testVariables() throws {
        guard let at = env["VARS_AT"] else { throw XCTSkip("no VARS_AT") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-server", at, "-token", "demo", "-at", "/projects/storefront?service=api&tab=variables",
                               "-cookie", env["VARS_COOKIE"] ?? "vars=few;s=\(UUID().uuidString)"]
        if let size = env["VARS_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()

        // One press shows a value, a second line of the form its fate.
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
        value.typeText("4")
        XCTAssertEqual(value.value as? String, "info4", "typing did not go on after the value")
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
        app.buttons["variable-new"].tap()
        let key = field(app, "variable-key")
        XCTAssertTrue(key.waitForExistence(timeout: 5), "Add Variable opened nothing")
        sleep(1)
        shot(app, "6-add")
        key.typeText("MADE_HERE=yes")
        XCTAssertEqual(key.value as? String, "MADE_HERE")
        shot(app, "7-add-typed")
        app.buttons["variable-add"].tap()
        XCTAssertTrue(row(app, "MADE_HERE").waitForExistence(timeout: 8), "the new one is not listed")

        // A whole .env file pasted as the name adds all of it.
        UIPasteboard.general.string = "PORT=3000\nNODE_ENV=production\nAPI_NAME=\"api two\"\n"
        app.buttons["variable-new"].tap()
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
        app.buttons["More"].firstMatch.tap()
        app.buttons["Edit as Text"].tap()
        sleep(2)
        shot(app, "13-text")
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
