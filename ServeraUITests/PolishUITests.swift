import XCTest

/// Spot checks of the polish pass: opens a service's panel on a given tab and keeps screenshots
/// a moment apart, to tell a settled screen from one caught mid-animation. POLISH_PROJECT,
/// POLISH_SERVICE and POLISH_TAB name the place; SHOTS the folder.
final class PolishUITests: XCTestCase {
    @MainActor
    func testPanelTab() throws {
        let env = ProcessInfo.processInfo.environment
        guard let project = env["POLISH_PROJECT"], let service = env["POLISH_SERVICE"], let tab = env["POLISH_TAB"] else {
            throw XCTSkip("no POLISH_*")
        }
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("not paired") }
        let card = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", project)).firstMatch
        for _ in 0..<8 where !(card.exists && card.isHittable) { app.swipeUp() }
        card.tap()
        let node = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", service + ",")).firstMatch
        XCTAssertTrue(node.waitForExistence(timeout: 10))
        sleep(2)
        node.tap()
        let pill = app.buttons["panel-tab-" + tab]
        XCTAssertTrue(pill.waitForExistence(timeout: 10))
        pill.tap()
        sleep(1)
        shot(app, "tab-1s", env)
        sleep(3)
        shot(app, "tab-4s", env)
        app.swipeDown()
        sleep(2)
        shot(app, "after-swipe", env)
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String, _ env: [String: String]) {
        let png = app.screenshot().pngRepresentation
        if let dir = env["SHOTS"] { try? png.write(to: URL(fileURLWithPath: dir).appending(path: name + ".png")) }
    }
}
