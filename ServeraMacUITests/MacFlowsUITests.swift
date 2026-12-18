import XCTest

/// The Mac app's main flows, through the demo, so no installation is needed. `-macUITest YES` keeps
/// the Mac's own pairing out of the run: the app starts at the welcome screen and saves nothing.
final class MacFlowsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launchDemo() {
        app = XCUIApplication()
        // No window comes back from an earlier run (a Settings window left open, say).
        app.launchArguments = ["-macUITest", "YES", "-macAppearance", ProcessInfo.processInfo.environment["APPEARANCE"] ?? "light", "-ApplePersistenceIgnoreState", "YES", "-macSize", "1320x860"]
        app.launch()
        let demo = app.buttons["try-demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 20), "no welcome screen")
        demo.click()
        XCTAssertTrue(element("storefront").waitForExistence(timeout: 20), "the demo's projects did not show")
    }

    /// Anything with this identifier or label, or a label that starts with it ("worker, Running").
    @MainActor
    private func element(_ name: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ OR label == %@ OR label BEGINSWITH %@", name, name, name + ","))
            .firstMatch
    }

    @MainActor
    private func openStorefront() {
        element("storefront").click()
        XCTAssertTrue(element("api").waitForExistence(timeout: 15), "the storefront's canvas did not show its services")
    }

    @MainActor
    func testOpenProjectAndDragCard() throws {
        launchDemo()
        openStorefront()
        // A card the service panel does not cover.
        let card = element("api")
        let before = card.frame
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.2))
        start.click(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 140, dy: 90)))
        sleep(1)
        let after = element("api").frame
        XCTAssertGreaterThan(abs(after.midX - before.midX) + abs(after.midY - before.midY), 40,
                             "the card did not move: \(before) → \(after)")
    }

    @MainActor
    func testPaletteOpensServiceAndTabs() throws {
        launchDemo()
        openStorefront()
        app.typeKey("k", modifierFlags: .command)
        let field = app.textFields["palette-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "⌘K did not open the palette")
        field.typeText("worker")
        sleep(1)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["panel-tab-deployments"].waitForExistence(timeout: 10), "the palette did not open the service")

        XCTAssertTrue(app.buttons["panel-tab-deployments"].exists, "the service panel has no tabs")

        // ⌘1–4: the project's sections, as the View menu lists them.
        for (key, section) in [("2", "Observability"), ("3", "Logs"), ("4", "Settings"), ("1", "Architecture")] {
            app.typeKey(key, modifierFlags: .command)
            let selected = NSPredicate(format: "value == 1")
            expectation(for: selected, evaluatedWith: app.radioButtons[section].firstMatch)
            waitForExpectations(timeout: 5)
        }
    }

    @MainActor
    func testEscapeClosesDeploymentSheet() throws {
        launchDemo()
        openStorefront()
        element("api").click()
        let tab = app.buttons["panel-tab-deployments"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "the service panel did not open")
        tab.click()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'deployment-'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no deployment rows")
        row.click()
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 5), "the deployment sheet did not open")
        app.typeKey(.escape, modifierFlags: [])
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.sheets.firstMatch)
        waitForExpectations(timeout: 5)
    }

    @MainActor
    func testAccountMenuSettingsAndLeave() throws {
        launchDemo()
        let account = app.menuButtons["account-menu"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 5), "no account menu")
        account.click()
        let settings = account.menuItems["Settings…"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "the account menu has no Settings…")
        settings.click()
        let settingsWindow = app.windows["settings"]
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 10), "Settings did not open")
        settingsWindow.buttons[XCUIIdentifierCloseWindow].click()

        account.click()
        let leave = account.menuItems["Leave Demo"]
        XCTAssertTrue(leave.waitForExistence(timeout: 5), "the account menu has no Leave Demo")
        leave.click()
        // Its confirmation names the same action.
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Leave Demo' OR title == 'Leave Demo'")).firstMatch
        if confirm.waitForExistence(timeout: 3) { confirm.click() }
        XCTAssertTrue(app.buttons["try-demo"].waitForExistence(timeout: 10), "leaving the demo did not go back to the welcome screen")
    }
}

extension MacFlowsUITests {
    /// A reference chip shows the masked value it resolves to while the pointer rests on it.
    @MainActor
    func testReferenceChipHover() throws {
        launchDemo()
        openStorefront()
        element("api").click()
        let tab = app.buttons["panel-tab-variables"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "the service panel did not open")
        tab.click()
        let chip = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'ref-chip-postgres.'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "no reference chip in api's variables")
        chip.hover()
        let value = app.descendants(matching: .any)["ref-chip-value"]
        XCTAssertTrue(value.waitForExistence(timeout: 5), "hovering the chip showed no value")
        XCTAssertFalse((value.value as? String ?? value.label).isEmpty, "the hover shows an empty value")
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "reference-chip-hover"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
