import XCTest

/// Opens every place there is, so a recording proxy in front of the installation keeps what each one
/// asks (docs/demo.md). Runs only with DEMO_WALK set. Each place is opened from a fresh launch by its
/// link, so one page left open cannot send the next step elsewhere. INSTALLATION is the
/// installation's id, PROJECTS lists project:environment, SERVICES lists project:environment:service,
/// each separated by semicolons.
final class DemoWalkUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    @MainActor
    func testWalk() throws {
        guard env["DEMO_WALK"] != nil, let installation = env["INSTALLATION"] else { throw XCTSkip("DEMO_WALK is not set") }
        let list = { (name: String) in (self.env[name] ?? "").split(separator: ";").map { $0.split(separator: ":").map(String.init) } }
        var app: XCUIApplication!
        func see(_ address: String, _ seconds: UInt32 = 5, _ more: String = "") {
            var link = URLComponents(string: "servera://open")!
            link.queryItems = [.init(name: "installation", value: installation), .init(name: "at", value: address)]
            app = XCUIApplication()
            app.launchArguments = ["-openLink", link.string! + more]
            app.launch()
            XCTAssertTrue(app.buttons["state"].waitForExistence(timeout: 30), "\(address) did not open")
            sleep(seconds)
        }

        see("/")
        see("/", 3, "&show=state")
        see("/new")
        see("/servers")
        let servers = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'server-'")).count
        for i in 0..<min(servers, 3) {
            see("/servers", 3)
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'server-'")).element(boundBy: i).tap()
            sleep(6)
        }
        for pane in ["", "you", "notifications", "backups", "domains", "sources", "extensions", "people", "updates", "agents", "administrators", "sign-in", "activity"] {
            see("/settings/\(pane)", 4)
        }
        for p in list("PROJECTS") where p.count == 2 {
            let project = "/projects/\(p[0])"
            see("\(project)?env=\(p[1])")
            see("\(project)/logs?env=\(p[1])", 8)
            see("\(project)/health?env=\(p[1])", 6)
            for pane in ["", "general", "variables", "environments", "access", "webhooks"] { see("\(project)/settings/\(pane)?env=\(p[1])", 4) }
        }
        for s in list("SERVICES") where s.count == 3 {
            let service = "/projects/\(s[0])?env=\(s[1])&service=\(s[2])"
            see(service, 4)
            let places = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'place-'")).allElementsBoundByIndex.map { String($0.identifier.dropFirst(6)) }
            for place in places {
                see("\(service)&tab=\(place)", place == "logs" ? 8 : 5)
                guard ["deployments", "data"].contains(place) else { continue }
                // What a list opens is asked for only once it is opened.
                let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'deployment-' OR identifier BEGINSWITH 'table-'")).firstMatch
                if row.waitForExistence(timeout: 3) { row.tap(); sleep(6) }
            }
        }
    }
}
