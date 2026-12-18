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
        app.launchArguments = ["-macUITest", "YES", "-macAppearance", "light"]
        app.launch()
        let demo = app.buttons["try-demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 20), "no welcome screen")
        demo.click()
        XCTAssertTrue(element("storefront").waitForExistence(timeout: 20), "the demo's projects did not show")
    }

    /// Anything with this identifier or label.
    @MainActor
    private func element(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ OR label == %@", name, name)).firstMatch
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
        let card = element("worker")
        let before = card.frame
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.click(forDuration: 0.3, thenDragTo: start.withOffset(CGVector(dx: 140, dy: 90)))
        sleep(1)
        let after = element("worker").frame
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
        for (key, section, shows) in [("2", "Observability", "Observability"), ("3", "Logs", "Logs"),
                                      ("4", "Settings", "Settings"), ("1", "Architecture", "api")] {
            app.typeKey(key, modifierFlags: .command)
            XCTAssertTrue(element(shows).waitForExistence(timeout: 5), "⌘\(key) did not show \(section)")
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
        let account = app.menuButtons["account-menu"]
        XCTAssertTrue(account.waitForExistence(timeout: 5), "no account menu")
        account.click()
        let settings = app.menuItems["Settings…"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "the account menu has no Settings…")
        settings.click()
        XCTAssertTrue(app.windows["Settings"].waitForExistence(timeout: 10), "Settings did not open")
        app.windows["Settings"].buttons[XCUIIdentifierCloseWindow].click()

        account.click()
        let leave = app.menuItems["Leave Demo"]
        XCTAssertTrue(leave.waitForExistence(timeout: 5), "the account menu has no Leave Demo")
        leave.click()
        if app.buttons["Leave"].waitForExistence(timeout: 3) { app.buttons["Leave"].click() }
        XCTAssertTrue(app.buttons["try-demo"].waitForExistence(timeout: 10), "leaving the demo did not go back to the welcome screen")
    }
}
