import XCTest

/// The settings a paired app reaches after confirming the password (ADR 0079): Profile & security,
/// Backups' destination dialog and Sign-in's provider dialog, photographed without saving anything.
/// Run it once in light and once in dark (`simctl ui … appearance dark`). SHOTS names a folder.
final class AccountSettingsUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    @MainActor
    func testAccountBackupsSignIn() throws {
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["settings-account"].waitForExistence(timeout: 10), "no Settings list")

        open(app, "account")
        shot(app, "a1-account")
        app.swipeUp(velocity: .slow)
        sleep(1)
        shot(app, "a2-account-sessions-apps")
        if app.buttons["connect-app"].exists {
            app.buttons["connect-app"].tap()
            sleep(2)
            shot(app, "a3-connect-app-or-confirm")
            close(app)
        }
        back(app)

        open(app, "backups")
        shot(app, "b1-backups")
        if app.buttons["add-destination"].exists {
            app.buttons["add-destination"].tap()
            sleep(1)
            shot(app, "b2-destination-providers")
            if app.buttons["destination-hetzner"].exists {
                app.buttons["destination-hetzner"].tap()
                sleep(1)
                shot(app, "b3-destination-storage-box")
            }
            close(app)
        }
        back(app)

        open(app, "signin")
        shot(app, "c1-signin")
        if app.buttons["Add Provider"].exists {
            app.buttons["Add Provider"].tap()
            sleep(1)
            shot(app, "c2-signin-kinds")
            let google = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Google'")).firstMatch
            if google.exists {
                google.tap()
                sleep(1)
                shot(app, "c3-signin-google")
            }
            close(app)
        }
        back(app)
    }

    @MainActor
    private func open(_ app: XCUIApplication, _ pane: String) {
        let row = app.buttons["settings-\(pane)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no \(pane) row")
        for _ in 0..<6 where !row.isHittable {
            app.swipeUp(velocity: .slow)
            sleep(1)
        }
        row.tap()
        sleep(2)
    }

    @MainActor
    private func back(_ app: XCUIApplication) {
        let button = app.navigationBars.buttons.element(boundBy: 0)
        if button.exists { button.tap() }
        sleep(1)
        // Back at the list's top for the next row.
        for _ in 0..<3 { app.swipeDown(velocity: .slow) }
    }

    /// Cancels whatever sheets are up: a password question over a dialog, then the dialog.
    @MainActor
    private func close(_ app: XCUIApplication) {
        for _ in 0..<3 {
            let cancel = ["Cancel", "Done", "Back"].map { app.navigationBars.buttons[$0] }.first { $0.exists }
            guard let cancel else { break }
            cancel.tap()
            sleep(1)
        }
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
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
