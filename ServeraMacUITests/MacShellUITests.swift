import XCTest

/// The Mac's shell and its key flows, through the demo, so no installation is needed. A list of
/// installations of its own (`-macStore uitest`) keeps the Mac's own pairing out of the run: the
/// app starts at the welcome screen and the demo is never saved.
final class MacShellUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch() {
        app = XCUIApplication()
        // No window comes back from an earlier run.
        app.launchArguments = ["-macStore", "uitest", "-macAppearance", ProcessInfo.processInfo.environment["APPEARANCE"] ?? "light",
                               "-ApplePersistenceIgnoreState", "YES", "-macSize", "1320x860"]
        app.launch()
    }

    @MainActor
    private func launchDemo() {
        launch()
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

    /// Text that contains these words, wherever it shows.
    @MainActor
    private func text(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", words, words)).firstMatch
    }

    @MainActor
    private func openStorefront() {
        element("storefront").click()
        XCTAssertTrue(element("api").waitForExistence(timeout: 15), "the storefront's canvas did not show its services")
    }

    /// What each home place shows first, to know it is there.
    private static let places: [(id: String, shows: String)] = [
        ("servers", "The machines your projects run on"),
        ("agents", "Your AI agent creates services"),
        ("settings", "Profile & security"),
        ("projects", "storefront"),
    ]

    /// The first screen offers the three ways in. Use This Mac is only looked at: it starts a VM.
    @MainActor
    func testWelcome() throws {
        launch()
        XCTAssertTrue(app.buttons["use-this-mac"].waitForExistence(timeout: 20), "Use This Mac is not offered")
        XCTAssertTrue(app.buttons["try-demo"].exists, "the demo is not offered")
        app.buttons["sign-in"].click()
        XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 5), "no password field to sign in with")
        XCTAssertFalse(app.buttons["use-this-mac"].exists, "the first screen stayed under the sign-in form")
    }

    /// The sidebar's places each show their page.
    @MainActor
    func testSidebarPlaces() throws {
        launchDemo()
        for place in Self.places {
            let row = element("sidebar-\(place.id)")
            XCTAssertTrue(row.waitForExistence(timeout: 5), "no \(place.id) in the sidebar")
            row.click()
            XCTAssertTrue(text(place.shows).waitForExistence(timeout: 10), "\(place.id) did not show its page")
        }
    }

    /// ⌘1–⌘4 go to the places, in the sidebar's order, and ⌘, to Settings.
    @MainActor
    func testPlaceShortcutsAndSettings() throws {
        launchDemo()
        for (key, shows) in [("2", "The machines your projects run on"), ("3", "Your AI agent creates services"),
                             ("4", "Profile & security"), ("1", "storefront")] {
            app.typeKey(key, modifierFlags: .command)
            XCTAssertTrue(text(shows).waitForExistence(timeout: 10), "⌘\(key) did not show its place")
        }
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(text("Profile & security").waitForExistence(timeout: 10), "⌘, did not open Settings")
    }

    /// New Project is a page of the window: its palette narrows as you type, Esc leaves it.
    @MainActor
    func testNewProjectPage() throws {
        launchDemo()
        app.typeKey("n", modifierFlags: [.command, .shift])
        let field = app.textFields["new-project-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "⇧⌘N did not open New Project")
        XCTAssertTrue(text("Git Repository").exists, "New Project's palette lists no ways to start")
        field.typeText("bucket")
        XCTAssertTrue(text("Bucket").waitForExistence(timeout: 5), "typing did not narrow the palette")
        XCTAssertFalse(text("Git Repository").exists, "typing did not narrow the palette")
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Esc did not leave New Project")
        XCTAssertTrue(element("storefront").exists, "leaving New Project did not show the projects")
    }

    /// ⌘K at home goes to a project.
    @MainActor
    func testGlobalPaletteOpensProject() throws {
        launchDemo()
        app.typeKey("k", modifierFlags: .command)
        let field = app.textFields["palette-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "⌘K did not open the palette")
        field.typeText("storefront")
        sleep(1)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(element("api").waitForExistence(timeout: 15), "the palette did not open the project")
        XCTAssertFalse(field.exists, "the palette stayed open")
    }

    /// Esc closes a palette, and a click outside it does too.
    @MainActor
    func testPaletteCloses() throws {
        launchDemo()
        let field = app.textFields["palette-field"]
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(field.waitForExistence(timeout: 5), "⌘K did not open the palette")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Esc did not close the palette")
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(field.waitForExistence(timeout: 5), "⌘K did not open the palette again")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.92)).click()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "a click outside did not close the palette")
    }

    /// In a project, ⌘K finds a service and opens it in the panel, whose tabs each show their page.
    @MainActor
    func testProjectPaletteOpensServiceAndTabs() throws {
        launchDemo()
        openStorefront()
        app.typeKey("k", modifierFlags: .command)
        let field = app.textFields["palette-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "⌘K did not open the project's palette")
        XCTAssertTrue(text("From a Git Repository").exists, "the project's palette lists no ways to add")
        field.typeText("worker")
        sleep(1)
        app.typeKey(.return, modifierFlags: [])
        // The panel's tabs by identifier: the project's sections have some of the same names.
        let deployments = app.buttons["tab-deployments"]
        XCTAssertTrue(deployments.waitForExistence(timeout: 10), "the palette did not open the service")
        // The palette fades out over the window first; clicks land once it is gone.
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the palette stayed open")
        for (tab, shows) in [("logs", "Message"), ("variables", "Edit as Text"), ("deployments", "View Logs")] {
            app.buttons["tab-\(tab)"].click()
            XCTAssertTrue(text(shows).waitForExistence(timeout: 10), "\(tab) did not show its page")
        }
    }

    /// In a service: {} starts a reference in the add row's value and lists what it can use; Esc
    /// closes the list. In Settings, / focuses the filter.
    @MainActor
    func testReferenceButtonAndSettingsFilter() throws {
        launchDemo()
        openStorefront()
        app.typeKey("k", modifierFlags: .command)
        let field = app.textFields["palette-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "⌘K did not open the project's palette")
        field.typeText("worker")
        sleep(1)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["tab-variables"].waitForExistence(timeout: 10), "the palette did not open the service")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the palette stayed open")
        app.buttons["tab-variables"].click()
        let braces = app.buttons["reference-variable"]
        XCTAssertTrue(braces.waitForExistence(timeout: 10), "the add row has no {} button")
        braces.click()
        let value = app.textFields["variable-value"].firstMatch
        XCTAssertTrue(value.waitForExistence(timeout: 5), "no value field")
        XCTAssertEqual(value.value as? String, "${{", "{} did not start a reference")
        let list = element("Variables to reference")
        XCTAssertTrue(list.waitForExistence(timeout: 5), "{} did not list the variables to reference")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(list.waitForNonExistence(timeout: 5), "Esc did not close the list")

        app.buttons["tab-settings"].click()
        let filter = app.textFields["settings-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10), "Settings has no filter")
        // Click the page away from any field, then "/" brings the filter the keyboard.
        app.buttons["tab-settings"].click()
        app.typeText("/")
        app.typeText("zzqx")
        XCTAssertTrue(text("No settings match").waitForExistence(timeout: 5), "/ did not focus the settings filter")
        XCTAssertEqual(filter.value as? String, "zzqx", "/ was typed into the filter instead of focusing it")
    }

    /// The project's bar opens Activity and Notifications as popovers; Esc closes them.
    @MainActor
    func testProjectBarPopovers() throws {
        launchDemo()
        openStorefront()
        for name in ["Activity", "Notifications"] {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "no \(name) in the project's bar")
            button.click()
            XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5), "\(name) did not open its popover")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.popovers.firstMatch.waitForNonExistence(timeout: 5), "Esc did not close \(name)")
        }
    }

    /// ⌘1–⌘4 in a project are its sections, as the View menu lists them.
    @MainActor
    func testProjectSections() throws {
        launchDemo()
        openStorefront()
        for (key, section) in [("2", "Observability"), ("3", "Logs"), ("4", "Settings"), ("1", "Architecture")] {
            app.typeKey(key, modifierFlags: .command)
            let item = app.menuBars.menuItems[section].firstMatch
            XCTAssertTrue(item.exists, "the View menu has no \(section)")
            let selected = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@ AND (selected == true OR value == 1)", section)).firstMatch
            XCTAssertTrue(selected.waitForExistence(timeout: 5), "⌘\(key) did not select \(section)")
        }
    }

    /// The sidebar's menus name their choices: the workspaces, and Light, Dark and Automatic. A
    /// toggle in a menu once took the dashboard's switch style and showed only its checkmark.
    @MainActor
    func testSidebarMenusNameTheirChoices() throws {
        launchDemo()
        let switcher = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Workspace: '")).firstMatch
        XCTAssertTrue(switcher.waitForExistence(timeout: 5), "no workspace switcher")
        let name = String(switcher.label.dropFirst("Workspace: ".count))
        switcher.click()
        XCTAssertTrue(app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", name)).firstMatch.waitForExistence(timeout: 5),
                      "the workspace menu does not name \(name)")
        app.typeKey(.escape, modifierFlags: [])
        element("Account and appearance").click()
        for choice in ["Light", "Dark", "Automatic"] {
            XCTAssertTrue(app.menuItems[choice].waitForExistence(timeout: 5), "the appearance menu does not name \(choice)")
        }
        app.typeKey(.escape, modifierFlags: [])
    }
}
