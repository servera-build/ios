import XCTest

/// Opens every screen the demo has, so a recording proxy in front of the installation keeps what
/// each one asks (docs/demo.md). Runs only with DEMO_WALK set. Each place is opened from a fresh
/// launch with a servera://open link, so one screen left open cannot send the next tap elsewhere:
/// INSTALLATION is the installation's id, PROJECTS lists project:environment, SERVICES lists
/// project:environment:service, each separated by semicolons.
final class DemoWalkUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    @MainActor
    func testWalk() throws {
        guard env["DEMO_WALK"] != nil, let installation = env["INSTALLATION"] else { throw XCTSkip("DEMO_WALK is not set") }
        let list = { (name: String) in (self.env[name] ?? "").split(separator: ";").map { $0.split(separator: ":").map(String.init) } }

        // Projects, status, Servers, Agents, Settings.
        var app = launch(nil)
        tapIfExists(app.buttons["status-button"])
        sleep(1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.05)).tap()
        app.buttons["Servers"].firstMatch.tap()
        sleep(4)
        let servers = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'online'"))
        let count = servers.count
        for i in 0..<min(count, 3) {
            app = launch(nil)
            app.buttons["Servers"].firstMatch.tap()
            sleep(3)
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'online'")).element(boundBy: i)
            guard row.exists else { continue }
            row.tap()
            sleep(6)
        }
        app = launch(nil)
        app.buttons["Agents"].firstMatch.tap()
        sleep(3)
        for pane in ["workspace", "members", "registries", "audit", "backups", "signin", "github", "cloudflare",
                     "notifications", "updates", "account", "phone", "cli", "tokens"] {
            app = launch(nil)
            app.buttons["Settings"].firstMatch.tap()
            sleep(2)
            let row = app.buttons["settings-" + pane]
            for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
            guard row.exists else { continue }
            row.tap()
            sleep(3)
        }

        // Each project's sections.
        for p in list("PROJECTS") where p.count == 2 {
            let link = "servera://open?installation=\(installation)&project=\(p[0])&environment=\(p[1])"
            for section in ["Observability", "Logs", "Settings"] {
                app = launch(link)
                let tab = app.buttons[section].firstMatch
                guard tab.waitForExistence(timeout: 5) else { continue }
                tab.tap()
                sleep(section == "Logs" ? 8 : 5)
                if section == "Settings" {
                    for s in ["general", "variables", "environments", "previews", "tokens", "webhooks"] {
                        let row = app.buttons["proj-settings-" + s]
                        guard row.waitForExistence(timeout: 2) else { continue }
                        row.tap()
                        sleep(3)
                        app.navigationBars.buttons.element(boundBy: 0).tap()
                        sleep(1)
                    }
                }
            }
            app = launch(link)
            tapIfExists(app.buttons["proj-activity"])
            sleep(3)
        }

        // Each service's tabs.
        for s in list("SERVICES") where s.count == 3 {
            let link = "servera://open?installation=\(installation)&project=\(s[0])&environment=\(s[1])&service=\(s[2])"
            app = launch(link)
            for slug in ["overview", "code", "deployments", "database", "backups", "logs", "variables", "settings"] {
                let tab = app.buttons["panel-tab-" + slug]
                guard tab.waitForExistence(timeout: 2) else { continue }
                tab.tap()
                sleep(slug == "logs" ? 8 : 3)
                if slug == "deployments" {
                    let row = app.buttons.containing(NSPredicate(format: "label CONTAINS 'by hand' OR label CONTAINS 'from a push'")).firstMatch
                    if row.waitForExistence(timeout: 3) {
                        row.tap()
                        sleep(4)
                        tapIfExists(app.buttons["Build Logs"])
                        sleep(3)
                        app = launch(link)
                    }
                }
                if slug == "database" {
                    let table = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'db-table-'")).firstMatch
                    if table.waitForExistence(timeout: 3) {
                        table.tap()
                        sleep(4)
                        app = launch(link)
                    }
                }
            }
        }
    }

    @MainActor private func launch(_ link: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = link.map { ["-openLink", $0] } ?? []
        app.launch()
        _ = app.staticTexts["Projects"].waitForExistence(timeout: 20)
        sleep(link == nil ? 3 : 5)
        return app
    }

    @MainActor private func tapIfExists(_ element: XCUIElement) {
        if element.exists && element.isHittable { element.tap() }
    }
}
