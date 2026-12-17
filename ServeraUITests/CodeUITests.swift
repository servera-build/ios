import XCTest

/// Walks the Terminal, a function's Code tab with its Test panel and Add a file, and a serverless
/// function's Requests, keeping a screenshot of each. Skipped when the app is not paired.
/// SHOTS names a folder for the screenshots and PREFIX starts their names. FN_PROJECT and FN_SERVICE
/// name a function of the tester's own that may be edited and deployed (ios-test-fn); FN_LAB names a
/// project whose functions are only read (fn lab), DB_PROJECT and DB_SERVICE a database whose client
/// is opened and left without a command.
final class CodeUITests: XCTestCase {
    @MainActor
    func testCodeAndTerminal() throws {
        let env = ProcessInfo.processInfo.environment
        let prefix = env["PREFIX"] ?? ""
        let lab = env["FN_LAB"] ?? "fn lab"
        // SECTIONS picks parts to walk (lab, db, replicas, own); all of them when unset.
        let sections = Set((env["SECTIONS"] ?? "lab,db,replicas,own").split(separator: ",").map(String.init))
        var app = XCUIApplication()

        // A running function: its code, a test request, a terminal with harmless commands.
        if sections.contains("lab") {
        app = try open(lab, "hello-bun")
        tab(app, "code")
        sleep(2)
        shot(app, prefix + "code", env)
        app.buttons["code-test"].tap()
        sleep(1)
        shot(app, prefix + "code-test-empty", env)
        app.buttons["Send"].tap()
        XCTAssertTrue(app.staticTexts["test-answer"].waitForExistence(timeout: 15) || app.otherElements["test-answer"].exists)
        sleep(1)
        shot(app, prefix + "code-test-answer", env)
        app.buttons["Close"].firstMatch.tap()
        sleep(1)

        // The code full screen, and Test from there with the keyboard put away first.
        app.buttons["code-open"].tap()
        XCTAssertTrue(app.textViews["code-editor"].waitForExistence(timeout: 10), "the editor did not open full screen")
        sleep(1)
        shot(app, prefix + "code-full", env)
        app.buttons["code-test-full"].tap()
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 5), "Test did not open over the editor")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the editor's keyboard stayed over the Test sheet")
        shot(app, prefix + "code-full-test", env)
        // The sheet's own Close: the editor's, under it, is called Close too.
        app.navigationBars["Test"].buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Send"].waitForNonExistence(timeout: 5), "the Test sheet did not close")
        app.navigationBars.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["code-open"].waitForExistence(timeout: 5), "the editor did not close back to the panel")
        sleep(1)

        tab(app, "terminal")
        app.buttons["terminal-open"].tap()
        let connected = app.staticTexts["Connected to the container."]
        XCTAssertTrue(connected.waitForExistence(timeout: 20), "the terminal did not connect")
        dismissKeyboardTip(app)
        reconnectIfEnded(app)
        shot(app, prefix + "terminal-connected", env)
        // One typing: the terminal's blinking caret keeps the app from ever being idle, and each
        // typing waits for that first.
        app.typeText("echo hello from the phone; pwd; ls /\n")
        sleep(2)
        shot(app, prefix + "terminal-commands", env)
        app.typeText("exit\n")
        // The installation's proxy ends open sessions when it reloads, so any end will do here.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Session ended'")).firstMatch.waitForExistence(timeout: 10))
        shot(app, prefix + "terminal-ended", env)
        app.buttons["terminal-reconnect"].tap()
        XCTAssertTrue(connected.waitForExistence(timeout: 20), "the terminal did not reconnect")
        // Closed, the panel keeps a glance at the session.
        app.navigationBars.buttons["Close"].firstMatch.tap()
        let glance = app.buttons["terminal-glance"]
        XCTAssertTrue(glance.waitForExistence(timeout: 5) && glance.isHittable, "the terminal did not close back to the panel")
        sleep(1)
        shot(app, prefix + "terminal-glance", env)
        app.terminate()

        // A function from a repository: read only. A crashed service: no terminal.
        app = try open(lab, "from-repo")
        tab(app, "code")
        sleep(3)
        shot(app, prefix + "code-from-repo", env)
        app.terminate()
        app = try open(lab, "ad-worker")
        tab(app, "terminal")
        sleep(1)
        shot(app, prefix + "terminal-nothing-running", env)
        app.terminate()
        // A serverless function's Requests on Overview, the sheet pulled up to show them.
        app = try open(lab, env["FN_SERVERLESS"] ?? "sl")
        app.buttons["Sheet Grabber"].firstMatch.tap()
        sleep(4)
        shot(app, prefix + "overview-requests-list", env)
        app.terminate()
        }

        // A database: its own client first, a shell beside it.
        if sections.contains("db"), let project = env["DB_PROJECT"], let service = env["DB_SERVICE"] {
            app = try open(project, service)
            tab(app, "terminal")
            app.buttons["terminal-open"].tap()
            XCTAssertTrue(app.staticTexts["Connected to the database client."].waitForExistence(timeout: 25))
            sleep(3)
            shot(app, prefix + "terminal-db", env)
            app.buttons["terminal-menu"].tap()
            app.buttons["Shell"].tap()
            XCTAssertTrue(app.staticTexts["Connected to the container."].waitForExistence(timeout: 20))
            sleep(1)
            shot(app, prefix + "terminal-db-shell", env)
            app.terminate()
        }

        // A service with two replicas: a picker for which one the shell opens in.
        if sections.contains("replicas"), let project = env["FN_PROJECT"], let service = env["REPLICAS_SERVICE"] {
            app = try open(project, service)
            tab(app, "terminal")
            sleep(2)
            shot(app, prefix + "terminal-replicas", env)
            app.buttons["Replica 2"].tap()
            app.buttons["terminal-open"].tap()
            XCTAssertTrue(app.staticTexts["Connected to the container."].waitForExistence(timeout: 20))
            reconnectIfEnded(app)
            app.typeText("hostname\n")
            sleep(2)
            shot(app, prefix + "terminal-replica-2", env)
            app.terminate()
        }

        // The tester's own function: Requests on Overview, an edit with a completion, a new file, Deploy.
        guard sections.contains("own"), let project = env["FN_PROJECT"], let service = env["FN_SERVICE"] else { return }
        app = try open(project, service)
        sleep(6)
        shot(app, prefix + "overview-requests", env)
        tab(app, "code")
        sleep(2)
        app.buttons["code-open"].tap()
        let editor = app.textViews["code-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.97)).tap()
        sleep(1)
        shot(app, prefix + "code-editing", env)
        app.typeText("\nconst name = process.env.SERVERA_S")
        sleep(1)
        shot(app, prefix + "code-completion", env)
        let suggestion = app.buttons["suggestion-SERVERA_SERVICE_NAME"]
        if suggestion.waitForExistence(timeout: 3) { suggestion.tap() }
        sleep(1)
        app.buttons["Hide Keyboard"].tap()
        sleep(1)
        shot(app, prefix + "code-edited", env)

        app.buttons["Add a file"].firstMatch.tap()
        let path = app.textFields["add-file-path"]
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        path.typeText("bad name")
        sleep(1)
        shot(app, prefix + "code-add-invalid", env)
        let added = "lib/t\(Int(Date().timeIntervalSince1970) % 100_000).ts"
        path.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + added)
        sleep(1)
        shot(app, prefix + "code-add-valid", env)
        app.buttons["Add File"].tap()
        sleep(1)
        app.typeText("export const twice = (n: number) => n * 2;\n")
        app.buttons["Hide Keyboard"].tap()
        sleep(1)
        shot(app, prefix + "code-new-file", env)
        app.buttons["code-file-\(added)"].press(forDuration: 1)
        sleep(1)
        shot(app, prefix + "code-file-menu", env)
        // A tap anywhere closes the menu without reaching what is under it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        sleep(1)
        // Deploy asks the phone's owner first (Face ID or the passcode), which a test cannot answer:
        // it stops at that question.
        if env["FN_DEPLOY"] == "1" {
            app.buttons["code-deploy-full"].tap()
            sleep(2)
            shot(app, prefix + "code-deploy-owner-check", env)
        }
    }

    /// Launches the app afresh and opens a service's panel.
    @MainActor
    private func open(_ project: String, _ service: String) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        sleep(2)
        let card = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", project)).firstMatch
        for _ in 0..<8 where !(card.exists && card.isHittable) { app.swipeUp() }
        card.tap()
        let node = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", service + ",")).firstMatch
        XCTAssertTrue(node.waitForExistence(timeout: 10), "no card for \(service)")
        sleep(2)
        node.tap()
        sleep(3)
        return app
    }

    /// The installation's proxy ends open sessions whenever its configuration reloads, which on a
    /// shared development installation is often: a session that ended before typing opens again.
    @MainActor
    private func reconnectIfEnded(_ app: XCUIApplication) {
        let reconnect = app.buttons["terminal-reconnect"]
        if reconnect.exists {
            reconnect.tap()
            _ = app.staticTexts["Connected to the container."].waitForExistence(timeout: 20)
        }
    }

    /// The simulator's first keyboard shows a tip about sliding to type; it covers the keys.
    @MainActor
    private func dismissKeyboardTip(_ app: XCUIApplication) {
        let tip = app.buttons["Continue"]
        if tip.waitForExistence(timeout: 2) { tip.tap() }
    }

    @MainActor
    private func tab(_ app: XCUIApplication, _ slug: String) {
        let button = app.buttons["panel-tab-" + slug]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "no \(slug) tab")
        button.tap()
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
