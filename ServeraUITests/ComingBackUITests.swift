import XCTest

/// Whatever ends the app, it comes back where it was. `-comesBack YES` keeps the place of the demo, which is
/// otherwise not come back to.
final class ComingBackUITests: Walk {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Ends the app in the background, and starts it as a person does: with nothing said about where.
    private func endAndStart() {
        toBackground()
        app.terminate()
        start()
    }

    private func toBackground() {
        XCUIDevice.shared.press(.home)
        // XCTest never hears of it on an iPhone Duo, where the app goes there all the same.
        _ = app.wait(for: .runningBackgroundSuspended, timeout: 4)
    }

    private func start() { open(nil, ["-comesBack", "YES"]) }

    /// In a wide window the names of the bar lead back, and its mark to every project; there is no arrow.
    private var wide: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// Another app and back, on inner pages: the same page, of the same run. On an iPhone Duo the system lays
    /// the window out for its other screen meanwhile. The demo is not come back to, so an end would show.
    func testAwayAndBack() {
        for (address, place) in [("/projects/storefront?service=api&tab=variables", "variables"), ("/projects/storefront", "services"), ("/settings", "settings")] {
            open(address)
            XCTAssertTrue(button("place-\(place)").waitForExistence(timeout: 10), "\(address) did not open")
            for _ in 0..<2 {
                toBackground()
                Thread.sleep(forTimeInterval: 2)
                XCTAssertNotEqual(app.state, .notRunning, "the app ended in the background, at \(address)")
                app.activate()
                XCTAssertTrue(button("place-\(place)").waitForExistence(timeout: 10) && button("place-\(place)").isSelected, "\(address) is not open any more")
            }
        }
    }

    func testAService() {
        // The test before may have left it somewhere.
        open("/", ["-comesBack", "YES"])
        press("project-storefront")
        press("service-api")
        press("place-variables")
        XCTAssertTrue(button("place-variables").isSelected)
        endAndStart()
        XCTAssertTrue(button("place-variables").waitForExistence(timeout: 10), "the service is not open")
        XCTAssertTrue(button("place-variables").isSelected, "the service is open at another page")
        // The way back is the usual one.
        if wide {
            // A narrow one has the arrow in place of the names, and it leads to the project.
            press(button("back").exists ? "back" : "All projects")
            if button("service-api").waitForExistence(timeout: 5) { press("All projects") }
        } else {
            press("back")
            XCTAssertTrue(button("service-api").waitForExistence(timeout: 10), "back did not lead to the project")
            press("back")
        }
        XCTAssertTrue(button("project-storefront").waitForExistence(timeout: 10), "back did not lead to every project")
        endAndStart()
        XCTAssertTrue(button("project-storefront").waitForExistence(timeout: 10))
    }

    /// A shell is over with the app; the service it was in is not.
    func testATerminal() {
        open("/projects/storefront?service=api&tab=terminal", ["-comesBack", "YES"])
        Thread.sleep(forTimeInterval: 2)
        endAndStart()
        XCTAssertTrue(button("place-overview").waitForExistence(timeout: 10))
        // In a wide window the terminal is no step of its own.
        guard !wide else { return }
        press("back")
        XCTAssertTrue(button("service-api").waitForExistence(timeout: 10), "the terminal was still a step")
    }

    /// What was deleted meanwhile: the nearest place that still is, and no word about it.
    func testAServiceThatIsGone() {
        open("/projects/storefront?service=00000000-0000-4000-8000-00000000dead", ["-comesBack", "YES"])
        XCTAssertTrue(any("This service is not here").waitForExistence(timeout: 10), "a link to nothing does not say so")
        endAndStart()
        XCTAssertTrue(button("service-api").waitForExistence(timeout: 10), "the project does not show")
        XCTAssertFalse(any("This service is not here").exists)
    }

    func testAProjectThatIsGone() {
        open("/projects/00000000-0000-4000-8000-00000000dead?service=00000000-0000-4000-8000-00000000beef", ["-comesBack", "YES"])
        XCTAssertTrue(any("This project is gone").waitForExistence(timeout: 10), "a link to nothing does not say so")
        endAndStart()
        XCTAssertTrue(button("project-storefront").waitForExistence(timeout: 10), "the projects do not show")
    }

    /// A link, a notification or a widget says where to go.
    func testALinkWins() {
        open("/projects/storefront?service=api", ["-comesBack", "YES"])
        toBackground()
        app.terminate()
        open(nil, ["-comesBack", "YES", "-openLink", "servera://open?installation=00000000-0000-4000-8000-000000000de0&at=/settings/backups"])
        XCTAssertTrue(button("place-servers").waitForExistence(timeout: 10), "the link did not open its place")
        XCTAssertFalse(button("place-variables").exists, "the service is open, not what the link says")
        if !wide { XCTAssertTrue(button("back").exists) }
    }

    /// The demo and its launch arguments start where they always did.
    func testWithoutTheArgument() {
        open("/projects/storefront?service=api")
        toBackground()
        app.terminate()
        open()
        XCTAssertTrue(button("project-storefront").waitForExistence(timeout: 10))
    }

    /// Closed in the app switcher, it starts anew.
    func testClosedByAPerson() throws {
        let screen = springboard.frame.size
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad || screen.width > screen.height * 0.6, "the switcher of an iPad and of an iPhone Duo is another one")
        open("/projects/storefront", ["-comesBack", "YES"])
        XCTAssertTrue(button("place-services").waitForExistence(timeout: 10))
        toBackground()
        Thread.sleep(forTimeInterval: 2)
        let foot = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.999))
        foot.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)), withVelocity: .slow, thenHoldForDuration: 1)
        let card = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        card.press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "it was not closed")
        XCUIDevice.shared.press(.home)
        start()
        XCTAssertTrue(button("project-storefront").waitForExistence(timeout: 10), "what a person closed came back")
    }
}
