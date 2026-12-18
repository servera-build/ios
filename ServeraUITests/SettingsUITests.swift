import XCTest

/// Walks Settings pane by pane on an app that is already paired, keeping a screenshot of each screen,
/// sheet and confirmation. The only changes it makes are its own and undone at once: an ios-test API
/// token reaching one project (created, then revoked) and an ios-test webhook channel to 127.0.0.1:9 (added, paused,
/// resumed, deleted). Everything else stops at its confirmation and cancels. SHOTS names a folder for
/// the screenshots, PREFIX starts their names.
final class SettingsUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var prefix: String { env["PREFIX"] ?? "" }

    @MainActor
    func testSettings() throws {
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["settings-account"].waitForExistence(timeout: 10), "no Settings list")
        sleep(1)
        shot(app, "00-list")

        // Workspace → General, and what stands before deleting it.
        if open(app, "workspace") {
            shot(app, "01-workspace")
            for label in ["View requirements", "Delete Workspace…"] where app.buttons[label].exists {
                app.buttons[label].tap()
                sleep(1)
                shot(app, "01-workspace-delete")
                dismissSheet(app)
            }
            back(app)
        }

        // Members, and the invitation sheet up to its button.
        if open(app, "members") {
            shot(app, "02-members")
            if app.buttons["Invite People"].exists {
                app.buttons["Invite People"].tap()
                sleep(1)
                shot(app, "02-members-invite")
                dismissSheet(app)
            }
            back(app)
        }

        // Registries: the kinds, then GitHub's form.
        if open(app, "registries") {
            shot(app, "03-registries")
            if app.buttons["Add Registry"].exists {
                app.buttons["Add Registry"].tap()
                sleep(1)
                shot(app, "03-registries-kinds")
                if app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'GitHub'")).firstMatch.exists {
                    app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'GitHub'")).firstMatch.tap()
                    sleep(1)
                    shot(app, "03-registries-form")
                    app.navigationBars.buttons["Back"].tap()
                    sleep(1)
                }
                dismissSheet(app)
            }
            back(app)
        }

        // Audit log: the days, a filter, an entry folded out, older entries.
        if open(app, "audit") {
            sleep(2)
            shot(app, "04-audit")
            let entry = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Admin'")).firstMatch
            if entry.exists {
                entry.tap()
                sleep(1)
                shot(app, "04-audit-entry")
            }
            if app.buttons["Everything"].exists {
                app.buttons["Everything"].tap()
                sleep(1)
                shot(app, "04-audit-filter-menu")
                if app.buttons["Deployments"].exists { app.buttons["Deployments"].tap() } else { app.tap() }
                sleep(2)
                shot(app, "04-audit-filtered")
            }
            if app.buttons["With the installation"].exists {
                app.buttons["With the installation"].tap()
                sleep(2)
                shot(app, "04-audit-installation")
            }
            scrollToBottom(app)
            shot(app, "04-audit-bottom")
            back(app)
        }

        // Backups: where the copies go (the providers, or the saved one's form).
        if open(app, "backups") {
            sleep(1)
            shot(app, "05-backups")
            let destination = ["Add Destination", "Change"].map { app.buttons[$0] }.first { $0.exists }
            if let destination {
                destination.tap()
                sleep(1)
                shot(app, "05-backups-destination")
                dismissSheet(app)
            }
            app.swipeUp()
            sleep(1)
            shot(app, "05-backups-bottom")
            back(app)
        }

        if open(app, "signin") {
            shot(app, "06-signin")
            if app.buttons["Add Provider"].exists {
                app.buttons["Add Provider"].tap()
                sleep(1)
                shot(app, "06-signin-add")
                dismissSheet(app)
            }
            back(app)
        }

        // Git providers: GitHub, other servers and the workspaces; the add-a-server sheet.
        if open(app, "github") {
            sleep(2)
            shot(app, "07-git")
            app.swipeUp()
            sleep(1)
            shot(app, "07-git-bottom")
            if app.buttons["Add Git Server"].exists {
                app.buttons["Add Git Server"].tap()
                sleep(1)
                shot(app, "07-git-add-server")
                dismissSheet(app)
            }
            back(app)
        }

        if open(app, "cloudflare") {
            sleep(1)
            shot(app, "08-cloudflare")
            back(app)
        }

        if open(app, "notifications") {
            sleep(1)
            shot(app, "09-notifications")
            notificationChannel(app)
            app.swipeUp()
            sleep(1)
            shot(app, "09-notifications-bottom")
            if app.buttons["Set Up"].exists || app.buttons["Change"].exists {
                (app.buttons["Set Up"].exists ? app.buttons["Set Up"] : app.buttons["Change"]).tap()
                sleep(1)
                shot(app, "09-notifications-smtp")
                dismissSheet(app)
            }
            back(app)
        }

        if open(app, "updates") {
            sleep(2)
            shot(app, "10-updates")
            app.swipeUp()
            sleep(1)
            shot(app, "10-updates-bottom")
            back(app)
        }

        // Profile & security: the password sheet, sessions and the paired apps.
        if open(app, "account") {
            sleep(1)
            shot(app, "11-account")
            if app.buttons["Change Password"].exists {
                app.buttons["Change Password"].tap()
                sleep(1)
                shot(app, "11-account-password")
                dismissSheet(app)
            }
            app.swipeUp()
            sleep(1)
            shot(app, "11-account-bottom")
            back(app)
        }

        // Phone notifications: the switch, with the events once on. A build without a relay says
        // so and keeps the switch off; turning them on (Apple's token, the relay) is left to a device.
        if open(app, "phone") {
            sleep(2)
            let toggle = app.switches["phone-notifications"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 10), "no notifications switch")
            if !toggle.isEnabled {
                XCTAssertTrue(app.staticTexts["This build of the app has no notification relay."].exists)
            }
            shot(app, "12-phone-notifications")
            back(app)
        }

        if open(app, "tokens") {
            sleep(1)
            shot(app, "12-tokens")
            token(app)
            back(app)
        }
    }

    /// Creates the ios-test token, shows it once, then revokes it.
    @MainActor
    private func token(_ app: XCUIApplication) {
        app.buttons["Create Token"].firstMatch.tap()
        let name = app.textFields["GitHub Actions"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("ios-test-token\n")
        sleep(1)
        shot(app, "12-tokens-create")
        let only = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Only selected'")).firstMatch
        for _ in 0..<3 where !only.isHittable { app.swipeUp() }
        only.tap()
        sleep(1)
        app.swipeUp()
        shot(app, "12-tokens-create-projects")
        // Reaches one project of this run's own: the token is restricted, as the dialog makes it.
        // One of the test runs' own projects: ios-test-proj, or what HomeUITests made.
        let project = app.buttons.containing(NSPredicate(format: "label CONTAINS 'ios-test-proj'")).firstMatch
        let any = app.buttons.containing(NSPredicate(format: "label CONTAINS 'ios-test'")).firstMatch
        // On an installation the other tests have not run against, any project will do.
        let first = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' service' OR label ENDSWITH ' services'")).firstMatch
        if project.exists { project.tap() } else if any.exists { any.tap() } else {
            XCTAssertTrue(first.waitForExistence(timeout: 10), "the token sheet lists no project")
            first.tap()
        }
        sleep(1)
        shot(app, "12-tokens-create-chosen")
        app.navigationBars["Create a token"].buttons["Create Token"].tap()
        XCTAssertTrue(app.staticTexts["Token created"].waitForExistence(timeout: 10), "no token shown")
        shot(app, "12-tokens-created")
        app.navigationBars.buttons["Done"].tap()
        sleep(2)
        shot(app, "12-tokens-with-test")
        let more = app.buttons["More for ios-test-token"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "no ios-test-token row")
        more.tap()
        app.buttons["Revoke…"].tap()
        sleep(1)
        shot(app, "12-tokens-revoke-confirm")
        app.buttons["Revoke Token"].tap()
        sleep(2)
        XCTAssertFalse(app.buttons["More for ios-test-token"].exists, "the test token is still listed")
        shot(app, "12-tokens-revoked")
    }

    /// Adds the ios-test webhook channel (the check fails, as 127.0.0.1:9 answers nothing; Save
    /// Anyway keeps it), pauses and resumes it, then deletes it.
    @MainActor
    private func notificationChannel(_ app: XCUIApplication) {
        app.buttons["Add Channel"].firstMatch.tap()
        sleep(1)
        shot(app, "09-notifications-kinds")
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Webhook'")).firstMatch.tap()
        let url = app.textFields["https://"]
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        url.tap()
        url.typeText("http://127.0.0.1:9/")
        let name = app.textFields["Webhook alerts"]
        name.tap()
        name.typeText("ios-test")
        shot(app, "09-notifications-form")
        app.navigationBars.buttons["Add Channel"].tap()
        let anyway = app.buttons["Save Anyway"]
        if anyway.waitForExistence(timeout: 15) {
            shot(app, "09-notifications-problem")
            anyway.tap()
        }
        if app.staticTexts["Signing secret"].waitForExistence(timeout: 10) {
            shot(app, "09-notifications-secret")
            app.navigationBars.buttons["Done"].tap()
        }
        sleep(2)
        shot(app, "09-notifications-with-test")
        let more = app.buttons["More for ios-test"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "no ios-test channel")
        more.tap()
        sleep(1)
        shot(app, "09-notifications-menu")
        app.buttons["Pause"].tap()
        sleep(2)
        shot(app, "09-notifications-paused")
        app.buttons["More for ios-test"].tap()
        app.buttons["Resume"].tap()
        sleep(2)
        app.buttons["More for ios-test"].tap()
        app.buttons["Delete"].tap()
        sleep(1)
        shot(app, "09-notifications-delete-confirm")
        app.buttons["Delete Channel"].tap()
        sleep(2)
        XCTAssertFalse(app.buttons["More for ios-test"].exists, "the test channel is still listed")
    }

    // MARK: Moving around

    @MainActor
    private func open(_ app: XCUIApplication, _ pane: String) -> Bool {
        let row = app.buttons["settings-\(pane)"]
        guard row.waitForExistence(timeout: 5) else { return false }
        // A swipe leaves the list gliding: tapping a row that is still moving fails ("no longer
        // valid after interruption handling"), so each swipe is a short one, and the tap waits
        // until the row stays put.
        for _ in 0..<6 where !row.isHittable {
            app.swipeUp(velocity: .slow)
            sleep(1)
        }
        var frame = row.frame
        for _ in 0..<10 {
            usleep(300_000)
            if row.frame == frame { break }
            frame = row.frame
        }
        row.tap()
        sleep(2)
        return true
    }

    @MainActor
    private func back(_ app: XCUIApplication) {
        let button = app.navigationBars.buttons.element(boundBy: 0)
        if button.exists { button.tap() }
        sleep(1)
    }

    @MainActor
    private func dismissSheet(_ app: XCUIApplication) {
        for label in ["Cancel", "Done"] where app.navigationBars.buttons[label].exists {
            app.navigationBars.buttons[label].tap()
            sleep(1)
            return
        }
        app.swipeDown(velocity: .fast)
        sleep(1)
    }

    @MainActor
    private func scrollToBottom(_ app: XCUIApplication) {
        for _ in 0..<3 { app.swipeUp() }
        sleep(1)
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let png = app.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = prefix + name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = env["SHOTS"] {
            try? png.write(to: URL(fileURLWithPath: dir).appending(path: prefix + name + ".png"))
        }
    }
}
