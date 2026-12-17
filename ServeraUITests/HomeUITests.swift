import XCTest

/// Walks the Projects tab's top (status, workspace, setup list, welcome steps), the new-project
/// palette and its pages, the Docker Compose and Railway imports, Servers with a server's page and
/// its confirmations, and Agents, keeping a screenshot of each. SHOTS names a folder for the
/// screenshots, PREFIX starts their names. It creates two projects, ios-test-home and
/// ios-test-compose, for the caller to delete; it never confirms an action on a server.
final class HomeUITests: XCTestCase {
    @MainActor
    func testHome() throws {
        let env = ProcessInfo.processInfo.environment
        let p = env["PREFIX"] ?? ""
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        sleep(3)
        shot(app, p + "01-projects", env)

        // The status and its issues.
        app.buttons["status-button"].tap()
        sleep(1)
        shot(app, p + "02-status", env)
        dismissPopover(app)

        // The workspace menu.
        app.buttons["workspace-switcher"].tap()
        sleep(1)
        shot(app, p + "03-workspace-menu", env)
        dismissPopover(app)

        // A setup item opens its welcome step; the steps run to the last one.
        let item = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Two-step sign-in'")).firstMatch
        if item.waitForExistence(timeout: 5) {
            item.tap()
            sleep(2)
            shot(app, p + "04-welcome-security", env)
            for _ in 0..<5 {
                let next = app.buttons["Skip for Now"].exists ? app.buttons["Skip for Now"] : app.buttons["Continue"]
                guard next.exists else { break }
                next.tap()
                usleep(600_000)
            }
            shot(app, p + "05-welcome-project", env)
            app.buttons["Finish Later"].tap()
            sleep(1)
        }

        // The new-project palette and its pages.
        app.buttons["new-project"].tap()
        sleep(2)
        shot(app, p + "06-new-root", env)
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("a quick blog with comments")
        sleep(1)
        shot(app, p + "07-new-prose", env)
        clear(search)
        search.typeText("vercel/next.js")
        sleep(1)
        shot(app, p + "08-new-repo-typed", env)
        clear(search)
        endSearch(app)

        open(app, "new-repo")
        sleep(3)
        shot(app, p + "09-new-repos", env)
        back(app)
        open(app, "new-database")
        sleep(2)
        shot(app, p + "10-new-databases", env)
        let dbSearch = app.searchFields.firstMatch
        dbSearch.tap()
        dbSearch.typeText("postgres")
        sleep(1)
        shot(app, p + "11-new-databases-versions", env)
        endSearch(app)
        back(app)
        open(app, "new-template")
        sleep(3)
        shot(app, p + "12-new-templates", env)
        app.buttons["Category"].tap()
        sleep(1)
        shot(app, p + "13-new-template-categories", env)
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Automation'")).firstMatch.tap()
        sleep(1)
        shot(app, p + "14-new-template-category", env)
        back(app)
        open(app, "new-image")
        sleep(1)
        shot(app, p + "15-new-image", env)
        app.typeText("ios-test-home:1")
        sleep(1)
        shot(app, p + "16-new-image-valid", env)
        back(app)

        // Railway: the token step only.
        open(app, "new-railway")
        sleep(1)
        shot(app, p + "17-railway-token", env)
        back(app)

        // Docker Compose: the example, its inspector, generated secrets, then the import.
        open(app, "new-compose")
        sleep(1)
        shot(app, p + "18-compose-empty", env)
        app.buttons["Try an Example"].tap()
        XCTAssertTrue(app.buttons["planned-wordpress"].waitForExistence(timeout: 15))
        sleep(1)
        app.swipeUp()
        sleep(1)
        shot(app, p + "19-compose-preview", env)
        app.buttons["planned-db"].tap()
        sleep(2)
        shot(app, p + "20-compose-inspector", env)
        app.swipeUp()
        sleep(1)
        shot(app, p + "21-compose-inspector-more", env)
        app.buttons["Done"].tap()
        sleep(1)
        let generate = app.buttons["Generate Secret"].exists ? app.buttons["Generate Secret"] : app.buttons["Generate Secrets"]
        if generate.exists { generate.tap() }
        let name = app.textFields["Project name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("ios-test-compose")
        sleep(2)
        app.swipeUp()
        shot(app, p + "22-compose-ready", env)
        // CREATE=0 leaves the projects out (a second run, in the other appearance).
        if env["CREATE"] != "0" {
            app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Import 2'")).firstMatch.tap()
            sleep(8)
            shot(app, p + "23-compose-imported", env)
            leaveProject(app)
            sleep(1)

            // A project from an image, made by the palette: it opens on its service.
            app.buttons["new-project"].tap()
            sleep(1)
            open(app, "new-image")
            app.typeText("ios-test-home:1")
            app.buttons["Deploy"].tap()
            sleep(8)
            shot(app, p + "24-image-created", env)
            leaveProject(app)
            sleep(1)
        } else {
            back(app)
            app.buttons["Cancel"].firstMatch.tap()
            sleep(1)
        }

        // Servers.
        app.tabBars.buttons["Servers"].tap()
        sleep(3)
        shot(app, p + "30-servers", env)
        app.buttons["Add Server"].firstMatch.tap()
        sleep(1)
        app.textFields.firstMatch.tap()
        app.typeText("ios-test-worker")
        shot(app, p + "31-add-server", env)
        app.buttons["Cancel"].tap()
        sleep(1)
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'local'")).firstMatch.tap()
        sleep(4)
        shot(app, p + "32-node", env)
        app.swipeUp()
        sleep(2)
        shot(app, p + "33-node-usage", env)
        let chart = app.otherElements.containing(NSPredicate(format: "label BEGINSWITH 'CPU, memory and disk'")).firstMatch
        if chart.exists {
            let from = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            from.press(forDuration: 0.4, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)), withVelocity: 150, thenHoldForDuration: 1)
        }
        app.buttons["7 days"].tap()
        sleep(3)
        shot(app, p + "34-node-7days", env)
        app.swipeUp()
        sleep(1)
        shot(app, p + "35-node-services", env)
        for _ in 0..<4 { app.swipeUp() }
        sleep(1)
        shot(app, p + "36-node-volumes", env)
        app.buttons["Actions for local"].tap()
        sleep(1)
        shot(app, p + "37-node-actions", env)
        app.buttons["Move Services Away…"].tap()
        sleep(1)
        shot(app, p + "38-node-drain-confirm", env)
        dismissPopover(app)
        app.buttons["Actions for local"].tap()
        sleep(1)
        app.buttons["Remove Server…"].tap()
        sleep(1)
        shot(app, p + "39-node-remove-confirm", env)
        app.buttons["Cancel"].tap()
        sleep(1)
        back(app)
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'node2'")).firstMatch.tap()
        sleep(3)
        shot(app, p + "40-node-offline", env)
        back(app)

        // Agents.
        app.tabBars.buttons["Agents"].tap()
        sleep(2)
        shot(app, p + "50-agents", env)
        app.buttons["Cursor"].tap()
        sleep(1)
        shot(app, p + "51-agents-cursor", env)
        app.swipeUp()
        sleep(1)
        shot(app, p + "52-agents-more", env)
        app.swipeUp()
        app.swipeUp()
        sleep(1)
        shot(app, p + "53-agents-aside", env)
    }

    /// Holds a finger on the server's usage chart and slides it along, for a recording to show the
    /// values it reads; the page must stay (a sideways drag is not a swipe back).
    @MainActor
    func testChartTouch() throws {
        let env = ProcessInfo.processInfo.environment
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        app.tabBars.buttons["Servers"].tap()
        let row = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'local'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        sleep(3)
        app.swipeUp()
        sleep(2)
        let chart = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'CPU, memory and disk'")).firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        let from = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.6))
        from.press(forDuration: 0.5, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.6)), withVelocity: 120, thenHoldForDuration: 1.5)
        sleep(1)
        XCTAssertTrue(app.navigationBars["local"].exists, "the drag left the server's page")
        shot(app, (env["PREFIX"] ?? "") + "70-chart-after-touch", env)
    }

    /// The notices the local installation has none of, shown with sample data.
    @MainActor
    func testNotices() throws {
        let env = ProcessInfo.processInfo.environment
        let app = XCUIApplication()
        app.launchArguments = ["-homePreviewNotices", "YES"]
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        sleep(3)
        shot(app, (env["PREFIX"] ?? "") + "60-notices", env)
    }

    @MainActor
    private func open(_ app: XCUIApplication, _ id: String) {
        let row = app.buttons[id]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no \(id)")
        row.tap()
    }

    @MainActor
    /// Goes back as a person does: a swipe from the left edge.
    private func back(_ app: XCUIApplication) {
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        sleep(1)
    }

    /// Leaves a project the app opened: it covers the screen, so its own back button.
    @MainActor
    private func leaveProject(_ app: XCUIApplication) {
        let button = app.buttons["project-back"]
        if button.waitForExistence(timeout: 5) { button.tap() } else { back(app) }
        sleep(1)
    }

    /// Leaves a search field: its close button in the bar.
    @MainActor
    private func endSearch(_ app: XCUIApplication) {
        let close = app.navigationBars.buttons["Close"]
        if close.exists { close.tap() } else { app.navigationBars.buttons["Cancel"].firstMatch.tap() }
        sleep(1)
    }

    @MainActor
    private func clear(_ field: XCUIElement) {
        if let value = field.value as? String, !value.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
    }

    @MainActor
    private func dismissPopover(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.55)).tap()
        sleep(1)
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String, _ env: [String: String]) {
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
