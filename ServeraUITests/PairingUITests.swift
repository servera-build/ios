import XCTest

/// Pairs with a running installation and lists its projects. Needs a pairing link from that
/// installation's dashboard, given to the test runner as PAIR_LINK (xcodebuild passes
/// TEST_RUNNER_PAIR_LINK); skipped without one. SHOTS names a folder for screenshots.
final class PairingUITests: XCTestCase {
    @MainActor
    func testPairAndListProjects() throws {
        let env = ProcessInfo.processInfo.environment
        let link = try XCTUnwrap(env["PAIR_LINK"].flatMap { $0.isEmpty ? nil : $0 }, "no PAIR_LINK")
        let app = XCUIApplication()
        app.launchArguments = ["-pairLink", link]
        app.launch()

        let connect = app.buttons["Connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 10), "the connect sheet did not show")
        shot(app, "1-connect", env)
        connect.tap()

        XCTAssertTrue(app.staticTexts["Projects"].waitForExistence(timeout: 20), "no project list after connecting")
        let online = app.buttons.containing(NSPredicate(format: "label CONTAINS 'online'")).firstMatch
        XCTAssertTrue(online.waitForExistence(timeout: 10), "no project runs anything")
        shot(app, "2-projects", env)

        // A project that runs something: an empty one shows its empty state instead.
        online.tap()
        XCTAssertTrue(app.staticTexts["Running"].firstMatch.waitForExistence(timeout: 20), "the project shows no running service")
        sleep(1)
        shot(app, "3-project", env)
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
