import XCTest

/// Walks the project's own screens (the bar's attention, activity and Add; Logs; Observability;
/// Settings) and keeps a screenshot of each. SHOTS names a folder for the screenshots and PREFIX
/// starts their names. READ names a project that is only looked at; OWN names a throwaway project
/// (ios-test-…) where services, settings, environments, webhooks and tokens are created, and which
/// the walk deletes at its end through the Danger Zone.
final class ProjectUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
    }

    /// Opens a project from the list by its name.
    @MainActor
    private func open(_ app: XCUIApplication, project: String) throws {
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", project)).firstMatch
        for _ in 0..<8 where !(card.exists && card.isHittable) {
            if card.waitForExistence(timeout: 3), card.isHittable { break }
            app.swipeUp()
        }
        card.tap()
        sleep(4)
    }

    /// A section of the project's settings: its pill, brought into view when the row has scrolled.
    @MainActor
    private func pill(_ app: XCUIApplication, _ id: String) {
        let pill = app.buttons["proj-settings-\(id)"]
        _ = pill.waitForExistence(timeout: 5)
        let all = ["general", "variables", "environments", "previews", "tokens", "webhooks", "danger"]
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let width = app.windows.firstMatch.frame.width
        for _ in 0..<4 where pill.frame.minX < 0 || pill.frame.maxX > width {
            let y = pill.frame.midY
            let (from, to): (CGFloat, CGFloat) = (all.firstIndex(of: id) ?? 0) > 3 ? (320, 60) : (60, 320)
            origin.withOffset(CGVector(dx: from, dy: y)).press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: to, dy: y)))
            sleep(1)
        }
        pill.tap()
    }

    /// A menu item by the start of its label: items with a line under them are named by both.
    @MainActor
    private func item(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        let e = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        _ = e.waitForExistence(timeout: 5)
        // A menu still opening has its items in place but not yet tappable.
        for _ in 0..<10 where !e.isHittable { usleep(300_000) }
        return e
    }

    @MainActor
    private func tab(_ app: XCUIApplication, _ name: String) {
        let button = app.tabBars.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "no \(name) tab")
        button.tap()
        sleep(3)
    }

    /// Closes a sheet: its Cancel when it shows one, else a swipe down (twice, for the keyboard).
    @MainActor
    private func closeSheet(_ app: XCUIApplication) {
        for _ in 0..<3 {
            let cancel = app.navigationBars.buttons["Cancel"]
            if cancel.exists, cancel.isHittable {
                cancel.tap()
                sleep(1)
                return
            }
            dismissSheet(app)
        }
    }

    @MainActor
    private func dismissSheet(_ app: XCUIApplication) {
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 600)))
        sleep(1)
    }

    /// Every screen on a project that is only read: nothing is changed.
    @MainActor
    func testReadOnly() throws {
        let prefix = env["PREFIX"] ?? ""
        let app = XCUIApplication()
        try open(app, project: env["READ"].flatMap { $0.isEmpty ? nil : $0 } ?? "acme-store")
        shot(app, prefix + "01-bar")

        let attention = app.buttons["proj-attention"]
        if attention.waitForExistence(timeout: 15) {
            attention.tap()
            sleep(2)
            shot(app, prefix + "02-attention")
            dismissSheet(app)
        }
        app.buttons["proj-activity"].tap()
        sleep(3)
        shot(app, prefix + "03-activity")
        let set = app.buttons.containing(NSPredicate(format: "label CONTAINS 'change'")).firstMatch
        if set.exists {
            set.tap()
            sleep(1)
            shot(app, prefix + "04-activity-open")
        }
        dismissSheet(app)

        app.buttons["proj-add"].tap()
        sleep(2)
        shot(app, prefix + "05-add-menu")
        item(app, "Database…").tap()
        sleep(2)
        shot(app, prefix + "06-databases")
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("postgres")
        sleep(1)
        shot(app, prefix + "07-databases-search")
        closeSheet(app)
        app.buttons["proj-add"].tap()
        sleep(1)
        item(app, "Template…").tap()
        sleep(3)
        shot(app, prefix + "08-templates")
        closeSheet(app)

        // Logs
        tab(app, "Logs")
        sleep(3)
        shot(app, prefix + "10-logs")
        let search = app.textFields["proj-logs-search"]
        search.tap()
        sleep(1)
        shot(app, prefix + "11-logs-suggestions")
        search.typeText("@level:")
        sleep(1)
        shot(app, prefix + "12-logs-values")
        search.typeText("info\n")
        sleep(4)
        shot(app, prefix + "13-logs-searched")
        app.buttons["Clear the search"].tap()
        sleep(2)
        app.buttons["proj-logs-range"].tap()
        sleep(1)
        shot(app, prefix + "14-logs-range")
        app.buttons["1 day"].firstMatch.tap()
        sleep(5)
        shot(app, prefix + "15-logs-day")
        let lines = app.buttons.matching(NSPredicate(format: "label MATCHES '.*[0-9][0-9]:[0-9][0-9]:[0-9][0-9].*'"))
        _ = lines.firstMatch.waitForExistence(timeout: 5)
        if let line = lines.allElementsBoundByIndex.last(where: { $0.isHittable }) {
            line.tap()
            sleep(2)
            shot(app, prefix + "16-log-detail")
            if app.buttons["Raw Data"].exists {
                app.buttons["Raw Data"].tap()
                sleep(1)
                shot(app, prefix + "17-log-raw")
            }
            if app.buttons["View in Context"].exists {
                app.buttons["View in Context"].tap()
                sleep(3)
                shot(app, prefix + "18-log-context")
            } else {
                dismissSheet(app)
            }
        }
        // The histogram: a finger on it reads a step.
        let bars = app.otherElements["Lines over the range"]
        if bars.exists {
            let p = bars.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
            p.press(forDuration: 0.5, thenDragTo: bars.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)), withVelocity: 150, thenHoldForDuration: 1)
            sleep(1)
            XCTAssertTrue(app.buttons["proj-logs-range"].exists, "sliding along the histogram left the page")
        }

        // Observability: only looked at here; the dashboard is made on the throwaway project.
        tab(app, "Observability")
        sleep(2)
        shot(app, prefix + "20-observability")

        // Settings, section by section, looked at only.
        tab(app, "Settings")
        for section in ["general", "variables", "environments", "previews", "tokens", "webhooks", "danger"] {
            let pill = app.buttons["proj-settings-\(section)"]
            if pill.waitForExistence(timeout: 5) { pill.tap() }
            sleep(3)
            shot(app, prefix + "3\(["general", "variables", "environments", "previews", "tokens", "webhooks", "danger"].firstIndex(of: section)!)-settings-\(section)")
        }
    }

    /// Creates, edits and deletes on the throwaway project OWN, then deletes the project itself.
    @MainActor
    func testOwnProject() throws {
        guard let own = env["OWN"].flatMap({ $0.isEmpty ? nil : $0 }), own.hasPrefix("ios-test-") else { throw XCTSkip("no OWN") }
        let prefix = env["PREFIX"] ?? ""
        let app = XCUIApplication()
        try open(app, project: own)

        // A service from an image, through the Add menu.
        app.buttons["proj-add"].tap()
        sleep(1)
        item(app, "From a Container Image").tap()
        sleep(2)
        let image = app.textFields["traefik/whoami:latest"]
        image.tap()
        image.typeText("traefik/whoami:latest")
        let name = app.textFields.element(boundBy: 1)
        name.tap()
        name.typeText("ios-test-whoami")
        shot(app, prefix + "50-image-form")
        app.buttons["Create and Deploy"].tap()
        sleep(14)
        shot(app, prefix + "51-created")
        dismissSheet(app)

        app.buttons["proj-add"].tap()
        sleep(1)
        item(app, "A Function").tap()
        sleep(3)
        shot(app, prefix + "52-function-form")
        app.buttons["Cancel"].firstMatch.tap()
        sleep(1)
        app.buttons["proj-add"].tap()
        sleep(1)
        item(app, "A Cron Job").tap()
        sleep(2)
        shot(app, prefix + "53-cron-form")
        app.buttons["Repository"].firstMatch.tap()
        sleep(3)
        shot(app, prefix + "54-repositories")
        closeSheet(app)
        sleep(1)
        if app.navigationBars["A cron job"].exists { closeSheet(app) }

        // Observability: a simple dashboard, a block's menu and the Add Block sheet.
        tab(app, "Observability")
        shot(app, prefix + "60-obs-empty")
        app.buttons["Start with a Simple Dashboard"].tap()
        sleep(6)
        shot(app, prefix + "61-obs-dashboard")
        app.swipeUp()
        sleep(2)
        shot(app, prefix + "62-obs-scrolled")
        let chart = app.otherElements.matching(NSPredicate(format: "label CONTAINS 'ios-test-whoami'")).firstMatch
        if chart.exists {
            // Held, then slid to the right across the whole chart: it reads values and never leaves the page.
            let c = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
            c.press(forDuration: 0.6, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)), withVelocity: 150, thenHoldForDuration: 1.2)
            sleep(1)
            XCTAssertTrue(app.buttons["proj-obs-add"].exists, "sliding along a chart left the page")
            shot(app, prefix + "62a-obs-after-slide")
        }
        sleep(2)
        app.buttons["CPU Usage options"].firstMatch.tap()
        sleep(1)
        shot(app, prefix + "63-obs-block-menu")
        app.buttons["Full Width"].firstMatch.tap()
        sleep(2)
        app.swipeDown()
        app.swipeDown()
        app.buttons["proj-obs-add"].tap()
        sleep(3)
        shot(app, prefix + "64-obs-add-block")
        app.buttons["What the block shows"].tap()
        sleep(1)
        shot(app, prefix + "65-obs-kinds")
        item(app, "Network Ingress").swipeUp()
        sleep(1)
        item(app, "HTTP Logs").tap()
        sleep(2)
        shot(app, prefix + "66-obs-http-logs")
        app.buttons["Add Block"].firstMatch.tap()
        sleep(2)

        // Settings that change things, on this project only.
        tab(app, "Settings")
        let description = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.element(boundBy: 1)
        description.tap()
        description.typeText("Made by the iOS walk")
        app.buttons["Save Changes"].tap()
        sleep(2)
        shot(app, prefix + "70-general-saved")

        pill(app, "variables")
        sleep(2)
        app.buttons["variable-new"].tap()
        let key = app.descendants(matching: .any)["variable-key"].firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 5), "the new shared variable's sheet did not open")
        key.typeText("IOS_TEST")
        let value = app.descendants(matching: .any)["variable-value"].firstMatch
        value.tap()
        value.typeText("hello")
        app.buttons["variable-add"].tap()
        sleep(2)
        shot(app, prefix + "71-variables")
        app.buttons["More"].firstMatch.tap()
        app.buttons["Edit as Text"].tap()
        sleep(1)
        shot(app, prefix + "72-variables-text")
        app.buttons["Cancel"].firstMatch.tap()
        sleep(1)

        pill(app, "environments")
        sleep(2)
        app.buttons["New Environment"].tap()
        sleep(1)
        let envName = app.textFields["staging"]
        envName.tap()
        envName.typeText("ios-test-staging")
        shot(app, prefix + "73-new-environment")
        app.buttons["Create Environment"].tap()
        sleep(4)
        shot(app, prefix + "74-environments")
        sleep(16)
        // The environment menu with Sync, when the bar carries it.
        let envMenu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Environment:'")).firstMatch
        if envMenu.exists {
            envMenu.tap()
            sleep(1)
            shot(app, prefix + "74a-environment-menu")
            let sync = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sync'")).firstMatch
            if sync.waitForExistence(timeout: 3) {
                sync.tap()
                sleep(3)
                shot(app, prefix + "74b-sync")
                closeSheet(app)
            } else {
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
                sleep(1)
            }
        }

        // A token: its secret is never kept in a screenshot; it is revoked at once.
        pill(app, "tokens")
        sleep(2)
        shot(app, prefix + "75-tokens")
        let tokenName = app.textFields["GitHub Actions, Claude…"]
        tokenName.tap()
        tokenName.typeText("ios-test-token")
        shot(app, prefix + "75a-token-name")
        app.buttons["Create"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Token created"].waitForExistence(timeout: 5), "no created token")
        app.buttons["Done"].firstMatch.tap()
        sleep(1)
        shot(app, prefix + "76-tokens-list")
        app.buttons["Revoke ios-test-token"].tap()
        sleep(1)
        shot(app, prefix + "77-token-revoke")
        app.buttons["Revoke Token"].tap()
        sleep(2)

        // A webhook to an address that resolves nowhere (.invalid): nothing leaves this machine.
        pill(app, "webhooks")
        sleep(2)
        app.buttons["New Webhook"].tap()
        sleep(2)
        shot(app, prefix + "78-webhook-sheet")
        let hookName = app.textFields["Ops channel"]
        hookName.tap()
        hookName.typeText("ios-test-hook")
        let hookURL = app.textFields["https://example.com/webhook"]
        hookURL.tap()
        hookURL.typeText("https://hooks.ios-test.invalid/servera")
        app.swipeUp()
        sleep(1)
        shot(app, prefix + "79-webhook-sheet-scrolled")
        app.buttons["Create Webhook"].tap()
        XCTAssertTrue(app.staticTexts["Signing secret, shown once"].waitForExistence(timeout: 5), "no secret")
        app.buttons["ios-test-hook options"].tap()
        sleep(1)
        app.buttons["Edit…"].firstMatch.tap()
        sleep(2)
        shot(app, prefix + "80-webhook-edit")
        app.buttons["Cancel"].firstMatch.tap()
        sleep(1)
        app.buttons["ios-test-hook options"].tap()
        sleep(1)
        app.buttons["Delete…"].firstMatch.tap()
        sleep(1)
        app.buttons["Delete Webhook"].firstMatch.tap()
        sleep(2)
        shot(app, prefix + "81-webhooks-empty")

        pill(app, "previews")
        sleep(3)
        shot(app, prefix + "82-previews")

        // The Danger Zone deletes the service, then the project.
        pill(app, "danger")
        sleep(3)
        shot(app, prefix + "85-danger")
        app.buttons["Delete ios-test-whoami"].tap()
        sleep(1)
        let confirm = app.textFields["ios-test-whoami"]
        confirm.tap()
        confirm.typeText("ios-test-whoami")
        shot(app, prefix + "86-delete-service")
        app.buttons["Delete Service"].tap()
        sleep(4)
        app.buttons["Delete Project"].tap()
        sleep(1)
        let confirmProject = app.textFields[own]
        confirmProject.tap()
        confirmProject.typeText(own)
        shot(app, prefix + "87-delete-project")
        app.buttons["Delete Project"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Projects"].waitForExistence(timeout: 15), "deleting the project did not go back to the projects")
        sleep(2)
        shot(app, prefix + "88-after-delete")
    }

    /// The move from Railway, on a sample move the app makes up in a debug build (no project here was
    /// imported from Railway): its panel and the switch's sheet. MIGRATION names the project to show it on.
    @MainActor
    func testMigration() throws {
        guard let project = env["MIGRATION"].flatMap({ $0.isEmpty ? nil : $0 }) else { throw XCTSkip("no MIGRATION") }
        let app = XCUIApplication()
        app.launchEnvironment["PROJ_SAMPLE_MIGRATION"] = "1"
        try open(app, project: project)
        let button = app.buttons["Moving from Railway"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no move from Railway in the bar")
        button.tap()
        sleep(2)
        shot(app, (env["PREFIX"] ?? "") + "90-migration")
        app.swipeUp()
        sleep(1)
        shot(app, (env["PREFIX"] ?? "") + "91-migration-scrolled")
    }

    /// The Sync sheet with real differences: SYNC names a throwaway project whose environments
    /// differ (set up through the API beforehand).
    @MainActor
    func testSync() throws {
        guard let own = env["SYNC"].flatMap({ $0.isEmpty ? nil : $0 }), own.hasPrefix("ios-test-") else { throw XCTSkip("no SYNC") }
        let app = XCUIApplication()
        try open(app, project: own)
        let envMenu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Environment:'")).firstMatch
        guard envMenu.waitForExistence(timeout: 10) else { throw XCTSkip("the bar has no environment menu") }
        envMenu.tap()
        sleep(1)
        item(app, "Sync").tap()
        sleep(3)
        shot(app, (env["PREFIX"] ?? "") + "74c-sync-differences")
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let png = app.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = env["SHOTS"] {
            try? png.write(to: URL(fileURLWithPath: dir).appending(path: name + ".png"))
        }
    }
}
