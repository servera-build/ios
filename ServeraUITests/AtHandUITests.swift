import XCTest

/// What is always at hand: Search, the state's list, the menus of the bar, Recently Deleted, a new
/// workspace. It runs in the demo, or with AT and TOKEN at an installation; COOKIE goes to a demo
/// server that has more than one kind of everything. SHOTS names a folder for its pictures, PREFIX
/// starts their names.
final class AtHandUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testSearch() throws {
        let app = launch()
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the field is not ready to type in")
        shot(app, "search")
        // What was opened is offered first the next time.
        field.typeText("postgres")
        let first = app.buttons["found-postgres"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        shot(app, "search-postgres")
        first.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        sleep(2)
        shot(app, "search-opened")
        app.buttons["bar-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "search-in-service")
        field.typeText("zzzz")
        XCTAssertTrue(app.staticTexts["Nothing found"].waitForExistence(timeout: 5))
        shot(app, "search-nothing")
        clear(field)
        field.typeText("shortcuts dark")
        clear(field)
        field.typeText("dark")
        shot(app, "search-dark")
        field.typeText("\n")
        sleep(1)
        shot(app, "search-dark-done")
        app.buttons["bar-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        // The demo is left; there is nobody to sign out.
        field.typeText(env["AT"] == nil ? "leave demo\n" : "sign out\n")
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5), "what opens a dialog must open it once Search is gone")
        shot(app, "search-sign-out")
        app.buttons["Cancel"].tap()
        app.buttons["bar-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("automatic\n")
    }

    /// What a project's card has when it is held.
    @MainActor
    func testProjectMenu() throws {
        let app = launch()
        let tile = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'project-'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        let name = String(tile.identifier.dropFirst("project-".count))
        tile.press(forDuration: 1)
        for word in ["Open", "Settings", "Delete Project…"] { XCTAssertTrue(app.buttons[word].waitForExistence(timeout: 5), word) }
        shot(app, "project-menu")
        app.buttons["Delete Project…"].tap()
        XCTAssertTrue(app.staticTexts["Delete \(name)?"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "project-menu-delete")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Delete \(name)?"].waitForNonExistence(timeout: 5))
        tile.press(forDuration: 1)
        app.collectionViews.buttons["Settings"].tap() // the bar has one too
        XCTAssertTrue(app.staticTexts["General"].waitForExistence(timeout: 10) || app.buttons["General"].exists)
        sleep(1)
        shot(app, "project-menu-settings")
    }

    @MainActor
    func testMenus() throws {
        let app = launch()
        app.buttons["account"].tap()
        sleep(1)
        shot(app, "account")
        app.buttons["Help"].tap()
        XCTAssertTrue(app.buttons["Privacy Policy"].waitForExistence(timeout: 5))
        shot(app, "account-help")
        dismissMenu(app)
        if !app.buttons["account"].isHittable { dismissMenu(app) }
        app.buttons["account"].tap()
        sleep(1)
        app.buttons["Connect Another…"].tap()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "connect")
        app.buttons["Close"].firstMatch.tap()
        sleep(1)
        let workspace = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Workspace' OR label BEGINSWITH 'Installation'")).firstMatch
        if workspace.exists {
            workspace.tap()
            sleep(1)
            shot(app, "workspaces")
            let join = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Join '")).firstMatch
            if join.exists {
                join.tap()
                XCTAssertTrue(app.buttons["Decline"].waitForExistence(timeout: 5))
                shot(app, "join")
                app.buttons["Close"].firstMatch.tap()
                sleep(1)
                workspace.tap()
            }
            let new = app.buttons["New Workspace…"]
            if new.waitForExistence(timeout: 2) {
                new.tap()
                sleep(2)
                shot(app, "new-workspace")
                app.buttons["Cancel"].firstMatch.tap()
                sleep(1)
            } else { dismissMenu(app) }
        }
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'project-'")).firstMatch.tap()
        sleep(3)
        shot(app, "project")
        let project = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Project: '")).firstMatch
        project.tap()
        sleep(1)
        shot(app, "projects-menu")
        dismissMenu(app)
        app.buttons["account"].tap()
        sleep(1)
        shot(app, "account-in-project")
        dismissMenu(app)
    }

    @MainActor
    func testState() throws {
        let app = launch()
        app.buttons["state"].tap()
        sleep(2)
        shot(app, "state")
        let later = app.buttons["Not Now"]
        if later.exists, env["AT"] == nil {
            later.tap()
            // Nothing in the demo changes, and it says so.
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'This is a demo'")).firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(later.exists, "the demo put it aside all the same")
            shot(app, "state-in-demo")
        }
    }

    @MainActor
    func testRecentlyDeleted() throws {
        let app = launch()
        let link = app.buttons["recently-deleted"]
        guard link.waitForExistence(timeout: 5) else { throw XCTSkip("nothing was deleted") }
        for _ in 0..<12 where !link.isHittable { app.swipeUp() }
        shot(app, "deleted-link")
        link.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Put Back'")).firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "deleted")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More for'")).firstMatch.tap()
        sleep(1)
        shot(app, "deleted-menu")
        app.buttons["Delete for Good…"].tap()
        XCTAssertTrue(app.buttons["Delete for Good"].waitForExistence(timeout: 5))
        app.buttons["Delete for Good"].tap()
        XCTAssertTrue(app.staticTexts["Type the name"].waitForExistence(timeout: 5), "the name must be typed first")
        sleep(1)
        shot(app, "deleted-for-good")
    }

    /// At a real installation, with PROJECT naming a project made for this: it becomes a favorite and
    /// stops being one, is deleted, put back and deleted again.
    @MainActor
    func testFavoriteAndPutBack() async throws {
        guard let name = env["PROJECT"], let at = env["AT"], let token = env["TOKEN"] else { throw XCTSkip("Needs AT, TOKEN and PROJECT") }
        func ask(_ method: String, _ path: String, _ body: [String: String]? = nil) async throws -> Data {
            var request = URLRequest(url: URL(string: at + "/api/v1" + path)!)
            request.httpMethod = method
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            if let body {
                request.httpBody = try JSONEncoder().encode(body)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            return try await URLSession.shared.data(for: request).0
        }
        func delete() async throws {
            let text = String(decoding: try await ask("GET", "/projects"), as: UTF8.self)
            let id = try XCTUnwrap(text.firstMatch(of: try Regex("\"id\":\"([0-9a-f-]+)\",\"workspaceId\":\"[0-9a-f-]+\",\"name\":\"\(name)\""))?[1].substring)
            _ = try await ask("DELETE", "/projects/\(id)", ["confirmName": name])
        }
        let app = launch()
        let tile = app.buttons["project-\(name)"]
        for word in ["Add to Favorites", "Remove from Favorites"] {
            tile.press(forDuration: 1)
            XCTAssertTrue(app.buttons[word].waitForExistence(timeout: 5))
            shot(app, word)
            app.buttons[word].tap()
            sleep(2)
        }
        try await delete()
        XCTAssertTrue(tile.waitForNonExistence(timeout: 30))
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText("put back")
        app.buttons["found-Recently Deleted"].tap()
        let back = app.buttons["Put Back \(name)"]
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        shot(app, "put-back")
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Put Back"].exists, "a note still offers what is back")
        shot(app, "is-back")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        try await delete()
        XCTAssertTrue(tile.waitForNonExistence(timeout: 30))
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText("put back")
        app.buttons["found-Recently Deleted"].tap()
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        app.buttons["More for \(name)"].tap()
        app.buttons["Delete for Good…"].tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        shot(app, "for-good")
        app.buttons["Delete for Good"].firstMatch.tap()
        // The way into the test is a token, and a token may not do this.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'paired app'")).firstMatch.waitForExistence(timeout: 10))
        shot(app, "for-good-refused")
    }

    // MARK: -

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = (env["AT"].map { ["-server", $0, "-token", env["TOKEN"] ?? "demo"] } ?? ["-demo", "YES"])
            + (env["COOKIE"].map { ["-cookie", $0] } ?? []) + (env["ARGS"]?.split(separator: " ").map(String.init) ?? [])
        app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'project-'")).firstMatch.waitForExistence(timeout: 30))
        sleep(1)
        return app
    }

    @MainActor
    private func clear(_ field: XCUIElement) {
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (field.value as? String ?? "").count))
    }

    @MainActor
    private func dismissMenu(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93)).tap()
        sleep(1)
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let folder = env["SHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: URL(filePath: folder).appending(path: "\(env["PREFIX"] ?? "")\(name).png"))
    }
}
