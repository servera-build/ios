import XCTest

/// The frame of the Mac app, in the demo: closer and back again by every way there is, every place,
/// every pane, search, the state, Add and the keys. What a page shows in detail is not looked at here.
@MainActor
final class FrameUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    /// The demo at an address of the dashboard, with a list of installations of its own: the Mac's own
    /// connections stay out of the run.
    private func open(_ address: String = "/") {
        app?.terminate()
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-macStore", "uitest", "-at", address, "-macSize", "1320x860", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        XCTAssertTrue(any("state").waitForExistence(timeout: 30), "the bar did not show")
    }

    private func any(_ id: String) -> XCUIElement { app.windows.firstMatch.descendants(matching: .any)[id].firstMatch }

    private func press(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(any(id).waitForExistence(timeout: 15), "\(id) is not there", file: file, line: line)
        any(id).click()
    }

    /// A project by its card, beside the services drawn on it: those open themselves.
    private func pressProject(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let card = any("project-\(name)")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "\(name) is not there", file: file, line: line)
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.08)).click()
    }

    private func key(_ key: XCUIKeyboardKey, _ modifiers: XCUIElement.KeyModifierFlags = []) { app.typeKey(key, modifierFlags: modifiers) }

    private func assertAt(_ id: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(any(id).waitForExistence(timeout: 10), message, file: file, line: line)
    }

    private func words() -> Set<String> {
        guard let tree = try? app.windows.firstMatch.snapshot() else { return [] }
        var words = Set<String>()
        func read(_ node: any XCUIElementSnapshot) {
            let id = node.identifier
            guard !id.hasPrefix("place-"), !id.hasPrefix("bar-"), !["state", "account"].contains(id) else { return }
            for word in [node.label, node.title, node.value as? String ?? ""] where !word.isEmpty { words.insert(word) }
            for child in node.children { read(child) }
        }
        read(tree)
        return words
    }

    private func assertOwn(_ page: String, since before: Set<String>, file: StaticString = #filePath, line: UInt = #line) {
        var own = Set<String>()
        for _ in 0..<20 where own.isEmpty {
            own = words().subtracting(before)
            if own.isEmpty { Thread.sleep(forTimeInterval: 0.5) }
        }
        XCTAssertFalse(own.isEmpty, "\(page) shows nothing of its own", file: file, line: line)
        for bad in ["could not be reached", "too far apart in version", "The server answered"] {
            XCTAssertFalse(own.contains { $0.contains(bad) }, "\(page) failed", file: file, line: line)
        }
    }

    // MARK: Three distances

    func testCloserAndBack() {
        open()
        pressProject("storefront")
        assertAt("place-health", "the project did not open")
        press("service-api")
        assertAt("service-state", "the service did not open")

        let ways: [(String, () -> Void)] = [
            ("Esc", { self.key(.escape) }),
            ("Command-Up", { self.key(.upArrow, .command) }),
            ("Command-[", { self.app.typeKey("[", modifierFlags: .command) }),
        ]
        for (name, back) in ways {
            back()
            assertAt("service-api", "\(name) did not lead to the project")
            press("service-api")
            assertAt("service-state", "the service did not open again")
        }
        // The names of the path, and the mark before them.
        app.windows.firstMatch.buttons["storefront"].firstMatch.click()
        assertAt("service-api", "the project's name did not lead to it")
        app.typeKey("[", modifierFlags: .command)
        assertAt("service-state", "Command-[ did not lead back to the service")
        app.typeKey("]", modifierFlags: .command)
        assertAt("service-api", "Command-] did not lead forward again")
        app.windows.firstMatch.buttons["All projects"].firstMatch.click()
        assertAt("project-storefront", "the mark did not lead to every project")
        pressProject("storefront")
        assertAt("service-api", "the project did not open again")
        key(.escape)
        assertAt("project-storefront", "Esc did not lead to every project")
    }

    // MARK: Places

    func testEveryPlace() {
        open()
        walk(["servers", "settings", "projects"])
        open("/projects/storefront")
        walk(["logs", "health", "settings", "services"])
        open("/projects/storefront?service=api")
        walk(["deployments", "logs", "variables", "settings", "overview"])
        open("/projects/storefront?service=postgres")
        walk(["data", "backups", "logs", "settings", "overview"])
        // The same by number.
        for (number, place) in ["overview", "data", "backups"].enumerated() {
            let before = words()
            app.typeKey(String(number + 1), modifierFlags: .command)
            assertOwn("Command-\(number + 1), \(place)", since: number == 0 ? [] : before)
        }
    }

    private func walk(_ places: [String]) {
        for place in places {
            assertAt("place-\(place)", "there is no \(place)")
            let before = words()
            press("place-\(place)")
            assertOwn(place, since: before)
        }
    }

    func testEverySettingsPane() {
        open()
        app.typeKey(",", modifierFlags: .command)
        for name in ["Notifications", "Backups", "Domains", "Sources", "People", "Updates", "You"] { pane(name) }
        for pane in ["agents", "administrators", "sign-in", "activity"] {
            open("/settings/\(pane)")
            assertOwn(pane, since: [])
        }
        open("/projects/storefront/settings")
        for name in ["Variables", "General"] { pane(name) }
    }

    private func pane(_ label: String) {
        let word = app.windows.firstMatch.buttons[label].firstMatch
        XCTAssertTrue(word.waitForExistence(timeout: 10), "Settings has no \(label)")
        let before = words()
        word.click()
        assertOwn(label, since: before)
    }

    // MARK: At every distance

    func testSearch() {
        for start in ["/", "/projects/storefront", "/projects/storefront?service=api"] {
            open(start)
            app.typeKey("k", modifierFlags: .command)
            let field = app.windows.firstMatch.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10), "Command-K did not open Search, from \(start)")
            key(.escape)
            XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Esc did not close Search")
            press("bar-search")
            XCTAssertTrue(field.waitForExistence(timeout: 10), "Search did not open, from \(start)")
            field.typeText("analytics")
            Thread.sleep(forTimeInterval: 1)
            key(.return)
            XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Search did not open what was found, from \(start)")
            assertAt("place-health", "Search did not open the project, from \(start)")
        }
    }

    func testStateList() {
        open("/projects/storefront?service=api")
        let before = words()
        press("state")
        assertOwn("the state list", since: before)
        key(.escape)
        assertAt("service-state", "Esc closed more than the list")
    }

    func testAdd() {
        open()
        let home = words()
        app.typeKey("n", modifierFlags: [.command, .shift])
        assertOwn("New Project", since: home)
        key(.escape)
        assertAt("project-storefront", "Esc did not leave New Project")
        pressProject("storefront")
        assertAt("service-api", "the project did not open")
        let project = words()
        press("bar-add")
        assertOwn("Add", since: project)
        key(.escape)
        assertAt("service-api", "Esc closed more than Add")
    }
}
