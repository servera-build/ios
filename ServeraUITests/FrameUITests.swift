import XCTest

/// The frame of the iPhone app, in the demo: closer and back again by every way there is, every place,
/// every pane, search, the state and Add. What a page shows in detail is not looked at here.
final class FrameUITests: Walk {
    // MARK: Three distances

    func testCloserAndBack() {
        open()
        press("project-storefront")
        XCTAssertTrue(button("place-services").waitForExistence(timeout: 10), "the project did not open")
        press("service-api")
        XCTAssertTrue(app.descendants(matching: .any)["service-state"].firstMatch.waitForExistence(timeout: 10), "the service did not open")
        XCTAssertTrue(button("place-overview").isSelected, "a service does not open at its Overview")

        // The arrow, one step at a time; and it is gone where there is nothing further back.
        press("back")
        XCTAssertTrue(button("service-api").waitForExistence(timeout: 10), "back did not lead to the project")
        press("back")
        XCTAssertTrue(button("project-storefront").waitForExistence(timeout: 10), "back did not lead to every project")
        waitUntilGone(button("back"), "there is a way back from the first page")

        // The swipe from the edge.
        press("project-storefront")
        press("service-api")
        XCTAssertTrue(button("place-overview").waitForExistence(timeout: 10))
        swipeBack()
        XCTAssertTrue(button("service-api").waitForExistence(timeout: 10), "a swipe did not lead to the project")
        swipeBack()
        XCTAssertTrue(button("project-storefront").waitForExistence(timeout: 10), "a swipe did not lead to every project")
    }

    /// From a part of a service's settings, which are one page, and from a pane inside Settings, back is one step.
    func testBackFromDeepIn() {
        open("/projects/storefront?service=api&tab=settings&section=networking")
        press("back")
        XCTAssertTrue(button("place-services").waitForExistence(timeout: 10), "back did not lead to the project")
        open("/settings/agents")
        let inner = words()
        press("back")
        assertOwn("You", since: inner)
        press("back")
        XCTAssertTrue(button("place-settings").waitForExistence(timeout: 10), "back did not lead to Settings")
        waitUntilGone(button("back"), "Settings has a way back")
    }

    /// The map's own hands: two fingers and one move it, and none of it leads out of the project, which
    /// the system closes by the same gestures where a page grew out of its card.
    func testTheMapKeepsItsGestures() {
        open()
        press("project-storefront")
        let card = button("service-api")
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the project did not open")
        let map = app.windows.firstMatch
        func width() -> CGFloat { Thread.sleep(forTimeInterval: 1); return card.exists ? card.frame.width : 0 }

        var before = width()
        // Farther away at once, then closer and farther again, slowly and quickly.
        for (scale, velocity) in [(0.6, -1.0), (2.0, 2.0), (0.5, -1.0), (1.8, 6.0), (0.5, -8.0)] as [(CGFloat, CGFloat)] {
            map.pinch(withScale: scale, velocity: velocity)
            let now = width()
            XCTAssertTrue(button("place-services").exists && now > 0, "a pinch to \(scale) closed the project")
            XCTAssertTrue(scale < 1 ? now < before : now > before, "a pinch to \(scale) went from \(before) to \(now)")
            before = now
        }
        let top = map.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.3)), was = card.frame.midY
        top.press(forDuration: 0.02, thenDragTo: map.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)))
        XCTAssertGreaterThan(width(), 0, "a finger drawn down closed the project")
        XCTAssertGreaterThan(card.frame.midY, was, "a finger drawn down did not move the map")

        swipeBack()
        XCTAssertTrue(button("project-storefront").waitForExistence(timeout: 10), "a swipe from the edge no longer leads back")
    }

    private func swipeBack() {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
    }

    // MARK: Places

    func testEveryPlace() {
        open()
        walk(["servers", "settings", "projects"], of: "home")
        open("/projects/storefront")
        walk(["logs", "health", "settings", "services"], of: "project")
        open("/projects/storefront?service=api")
        walk(["deployments", "logs", "variables", "settings", "overview"], of: "app")
        open("/projects/storefront?service=postgres")
        walk(["data", "backups", "logs", "settings", "overview"], of: "database")
    }

    private func walk(_ places: [String], of what: String) {
        for place in places {
            XCTAssertTrue(button("place-\(place)").waitForExistence(timeout: 15), "\(what) has no \(place)")
            let before = words()
            press("place-\(place)")
            let chosen = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: button("place-\(place)"))
            wait(for: [chosen], timeout: 15)
            assertOwn("\(what)-\(place)", since: before)
        }
    }

    func testEverySettingsPane() {
        open("/settings")
        for pane in ["You", "Notifications", "Backups", "Domains", "Sources", "People", "Updates"] {
            let before = words()
            pressRow(pane)
            assertOwn("settings-\(pane)", since: before)
            press("back", "\(pane) has no way back")
            waitUntilGone(button("back"), "back from \(pane) did not lead to Settings")
        }
        for pane in ["agents", "sign-in", "activity"] {
            open("/settings/\(pane)")
            XCTAssertTrue(button("back").waitForExistence(timeout: 10), "\(pane) did not open")
            assertOwn("settings-\(pane)", since: [])
        }
        open("/projects/storefront/settings")
        for pane in ["General", "Variables", "Environments", "Access", "Webhooks"] {
            let before = words()
            pressRow(pane)
            assertOwn("project-settings-\(pane)", since: before)
            press("back")
            XCTAssertTrue(button("place-settings").waitForExistence(timeout: 10))
        }
    }

    // MARK: At every distance

    func testSearch() {
        for start in ["/", "/projects/storefront", "/projects/storefront?service=api"] {
            open(start)
            press("bar-search")
            let field = app.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10), "Search has no field, from \(start)")
            field.typeText("analytics")
            pressFound("analytics")
            waitUntilGone(field, "Search stayed open")
            XCTAssertTrue(button("place-services").waitForExistence(timeout: 10), "Search did not open the project, from \(start)")
        }
    }

    private func pressFound(_ name: String) {
        let found = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ AND NOT identifier BEGINSWITH 'project-'", name)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 10), "Search did not find \(name)")
        found.tap()
    }

    func testStateList() {
        for start in ["/", "/projects/storefront?service=api"] {
            open(start)
            press("state")
            let fact = factOfTheState
            XCTAssertTrue(fact.waitForExistence(timeout: 10), "the list does not say why all is well, from \(start)")
            keep("state")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
            waitUntilGone(fact, "the list does not close")
        }
    }

    /// What the demo's list says while nothing needs anyone.
    private var factOfTheState: XCUIElement { any("services online") }

    func testAdd() {
        open()
        let home = words()
        press("bar-new-project")
        assertOwn("new-project", since: home)
        open("/projects/storefront")
        XCTAssertTrue(button("service-api").waitForExistence(timeout: 15))
        let project = words()
        press("bar-add")
        assertOwn("add", since: project)
    }

    func testAccount() {
        open()
        press("account")
        XCTAssertTrue(any("Leave Demo").waitForExistence(timeout: 10), "the account menu has no way out")
    }

    // MARK: From outside

    /// The links of a widget, a notification and a Live Activity.
    func testLinks() {
        let link = "servera://open?installation=00000000-0000-4000-8000-000000000de0"
        open(nil, ["-openLink", "\(link)&at=/settings/backups"])
        XCTAssertTrue(button("back").waitForExistence(timeout: 10), "an address did not open its place")
        open(nil, ["-openLink", "\(link)&show=state"])
        XCTAssertTrue(factOfTheState.waitForExistence(timeout: 10), "the state did not open")
    }

    /// A phone without a passcode asks before it changes what runs, and does nothing on Cancel.
    func testAsksWithoutPasscode() {
        open("/projects/storefront?service=api", ["-noPasscode", "YES"])
        let more = app.buttons["More"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 15), "the service has no menu")
        more.tap()
        app.buttons["Redeploy"].firstMatch.tap()
        let question = app.alerts["Redeploy api?"]
        XCTAssertTrue(question.waitForExistence(timeout: 10), "nothing was asked")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Redeploying api"].exists)
    }

    /// With the largest text there is, everything in the frame can still be pressed.
    func testLargestText() {
        for start in ["/", "/projects/storefront", "/projects/storefront?service=api"] {
            open(start, ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
            var ids = ["bar-search", "state", "account", "place-settings"]
            if start != "/" { ids.append("back") }
            for id in ids {
                XCTAssertTrue(button(id).waitForExistence(timeout: 10) && button(id).isHittable, "\(id) cannot be pressed at \(start)")
            }
            keep("largest-\(ids.count)-\(start.count)")
        }
    }
}
