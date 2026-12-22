import XCTest

/// Connects to a running installation and opens a project. Needs a pairing link from that
/// installation's dashboard, given to the test runner as PAIR_LINK (xcodebuild passes
/// TEST_RUNNER_PAIR_LINK); skipped without one.
final class PairingUITests: XCTestCase {
    @MainActor
    func testConnectAndOpenAProject() throws {
        guard let link = ProcessInfo.processInfo.environment["PAIR_LINK"], !link.isEmpty else { throw XCTSkip("no PAIR_LINK") }
        let app = XCUIApplication()
        app.launchArguments = ["-pairLink", link]
        app.launch()
        let connect = app.buttons["Connect"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 10), "the app did not ask before it connects")
        connect.tap()
        XCTAssertTrue(app.buttons["state"].waitForExistence(timeout: 30), "the installation did not open")
        let project = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'project-'")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 15), "the installation has no project")
        project.tap()
        XCTAssertTrue(app.buttons["place-services"].waitForExistence(timeout: 20), "the project did not open")
    }
}
