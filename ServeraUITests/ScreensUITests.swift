import XCTest

/// Walks an app that is already paired through its screens and keeps a screenshot of each, for a
/// look at the design on every device and appearance. Skipped when the app is not paired.
/// SHOTS names a folder for the screenshots, PREFIX starts their names, PROJECT names the project
/// to open (the first one otherwise).
final class ScreensUITests: XCTestCase {
    @MainActor
    func testScreens() throws {
        let env = ProcessInfo.processInfo.environment
        let prefix = env["PREFIX"] ?? ""
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else {
            throw XCTSkip("the app is not paired")
        }
        sleep(3)
        shot(app, prefix + "projects", env)

        let name = env["PROJECT"].flatMap { $0.isEmpty ? nil : $0 }
        let card = name.map { app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", $0)).firstMatch }
            ?? app.buttons.containing(NSPredicate(format: "label CONTAINS 'production'")).firstMatch
        // The grid is lazy: a card far down exists only once it is scrolled to.
        for _ in 0..<8 where !(card.exists && card.isHittable) { app.swipeUp() }
        XCTAssertTrue(card.waitForExistence(timeout: 10), "no project card")
        card.tap()
        sleep(4)
        shot(app, prefix + "project", env)

        // A service's panel, tab by tab: SERVICE names it.
        guard let serviceName = env["SERVICE"].flatMap({ $0.isEmpty ? nil : $0 }) else { return }
        let node = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", serviceName + ",")).firstMatch
        XCTAssertTrue(node.waitForExistence(timeout: 10), "no card for \(serviceName)")
        node.tap()
        sleep(4)
        shot(app, prefix + "service-overview", env)
        for tab in ["Deployments", "Logs"] {
            let button = app.buttons["panel-tab-" + tab.lowercased()]
            guard button.waitForExistence(timeout: 5) else { continue }
            button.tap()
            sleep(4)
            shot(app, prefix + "service-" + tab.lowercased(), env)
        }
        if app.buttons["panel-tab-deployments"].exists {
            app.buttons["panel-tab-deployments"].tap()
            sleep(2)
            let row = app.buttons.containing(NSPredicate(format: "label CONTAINS 'from a push' OR label CONTAINS 'imported' OR label CONTAINS 'by hand'")).firstMatch
            if row.waitForExistence(timeout: 5) {
                row.tap()
                sleep(3)
                shot(app, prefix + "deployment", env)
                if app.buttons["Build Logs"].exists {
                    app.buttons["Build Logs"].tap()
                    sleep(3)
                    shot(app, prefix + "deployment-build", env)
                }
            }
        }
    }

    /// Pinches the canvas and moves a card by touch and hold, for a look at the gestures. GESTURES
    /// names the card; the card is moved back afterwards by the caller, through the API.
    @MainActor
    func testCanvasGestures() throws {
        let env = ProcessInfo.processInfo.environment
        guard let name = env["GESTURES"].flatMap({ $0.isEmpty ? nil : $0 }) else { throw XCTSkip("no GESTURES") }
        let prefix = env["PREFIX"] ?? ""
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        let project = env["PROJECT"] ?? ""
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", project)).firstMatch.tap()
        let card = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        sleep(2)
        app.pinch(withScale: 1.8, velocity: 2)
        sleep(1)
        shot(app, prefix + "pinched", env)
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 120)))
        sleep(2)
        shot(app, prefix + "moved", env)
    }

    /// Moves the canvas the ways a person does, quickly one after another, and checks every drag
    /// moved the cards: none may stick. MOTION names the project; the caller records the screen.
    @MainActor
    func testCanvasMotion() throws {
        let env = ProcessInfo.processInfo.environment
        guard let project = env["MOTION"].flatMap({ $0.isEmpty ? nil : $0 }) else { throw XCTSkip("no MOTION") }
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        let projectCard = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", project)).firstMatch
        for _ in 0..<8 where !(projectCard.exists && projectCard.isHittable) { app.swipeUp() }
        projectCard.tap()
        let card = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Running'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        sleep(2)
        let window = app.windows.firstMatch
        let middle = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        let moves: [CGVector] = [CGVector(dx: -120, dy: 0), CGVector(dx: 160, dy: 60), CGVector(dx: 0, dy: -140),
                                 CGVector(dx: -80, dy: 90), CGVector(dx: 140, dy: -40)]
        for (i, delta) in moves.enumerated() {
            let before = card.frame.origin
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(delta), withVelocity: i % 2 == 0 ? 600 : 2000,
                         thenHoldForDuration: 0)
            let after = card.frame.origin
            XCTAssertGreaterThan(hypot(after.x - before.x, after.y - before.y), 20, "drag \(i + 1) did not move the canvas")
            if i == 2 {
                app.pinch(withScale: 1.4, velocity: 1.5)
                let pinched = card.frame.origin
                middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 90, dy: 30)))
                XCTAssertGreaterThan(hypot(card.frame.origin.x - pinched.x, card.frame.origin.y - pinched.y), 20,
                                     "the drag right after a pinch did not move the canvas")
            }
        }
        // The whole canvas back in view, then centring on a card.
        app.buttons["Fit the canvas"].tap()
        sleep(2)
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(2)
        shot(app, (env["PREFIX"] ?? "") + "motion-centred", env)
        app.buttons["Close"].firstMatch.tap()
        sleep(1)
        shot(app, (env["PREFIX"] ?? "") + "motion-end", env)
    }

    /// Slides a finger along a service's CPU chart, and lifts a card with a short hold and moves it,
    /// for a recording to show both. CHART names the project and SERVICE the service.
    @MainActor
    func testTouches() throws {
        let env = ProcessInfo.processInfo.environment
        guard let project = env["CHART"].flatMap({ $0.isEmpty ? nil : $0 }), let service = env["SERVICE"] else { throw XCTSkip("no CHART") }
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        let projectCard = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", project)).firstMatch
        for _ in 0..<8 where !(projectCard.exists && projectCard.isHittable) { app.swipeUp() }
        projectCard.tap()
        let node = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", service + ",")).firstMatch
        XCTAssertTrue(node.waitForExistence(timeout: 10))
        sleep(2)
        // A short hold lifts the card and it moves on its own: its distance to another card changes,
        // which a pan of the whole canvas would not do. Then it goes back.
        let other = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Running' AND NOT (label BEGINSWITH %@)", service + ",")).firstMatch
        let gap = { node.frame.minY - other.frame.minY }
        let before = gap()
        let start = node.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.3, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 60)), withVelocity: 80, thenHoldForDuration: 0.5)
        sleep(1)
        XCTAssertGreaterThan(abs(gap() - before), 30, "a short hold did not lift the card")
        let moved = node.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        moved.press(forDuration: 0.3, thenDragTo: moved.withOffset(CGVector(dx: 0, dy: -60)), withVelocity: 80, thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertLessThan(abs(gap() - before), 12, "the card did not come back")
        node.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let cpu = app.otherElements.containing(NSPredicate(format: "label BEGINSWITH 'CPU'")).firstMatch
        let chart = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'CPU'")).firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 10) || cpu.exists)
        sleep(2)
        let left = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        left.press(forDuration: 0.4, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)),
                   withVelocity: 120, thenHoldForDuration: 1)
        sleep(1)
    }

    /// Opens the app at a place, as a tapped notification does: OPEN_LINK is a servera://open link.
    @MainActor
    func testOpenLink() throws {
        let env = ProcessInfo.processInfo.environment
        guard let link = env["OPEN_LINK"].flatMap({ $0.isEmpty ? nil : $0 }) else { throw XCTSkip("no OPEN_LINK") }
        let app = XCUIApplication()
        app.launchArguments = ["-openLink", link]
        app.launch()
        sleep(8)
        shot(app, (env["PREFIX"] ?? "") + "opened", env)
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
