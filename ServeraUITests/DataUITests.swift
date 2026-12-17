import XCTest

/// Walks the database screens of an app that is already paired: Data, Query and Health of each
/// engine, the Backups tab and the database settings, and keeps a screenshot of each. PROJECT names
/// the project holding the test databases (ios-test-db by default), SHOTS a folder for the
/// screenshots, PREFIX starts their names. It only reads, opens and cancels, except testWrites, which
/// runs with WRITES=1 only and writes to the test databases alone.
final class DataUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var prefix: String { env["PREFIX"] ?? "" }

    @MainActor
    func testPostgres() throws {
        let app = try open(service: "ios-test-postgres")
        tab(app, "database")
        shot(app, "pg-tables")
        tapIdentifier(app, "db-table-public.customers")
        sleep(3)
        shot(app, "pg-rows")
        // Sort by a column, then scroll the grid sideways.
        app.buttons["email"].firstMatch.tap()
        sleep(2)
        shot(app, "pg-rows-sorted")
        let wide = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Customer 1'")).firstMatch
        if wide.waitForExistence(timeout: 5) { wide.swipeLeft() }
        sleep(1)
        shot(app, "pg-rows-scrolled")
        // A row opens in its sheet, read and then as fields.
        app.buttons.containing(NSPredicate(format: "label == '100'")).firstMatch.tap()
        sleep(3)
        shot(app, "pg-row-sheet")
        if app.buttons["Edit"].waitForExistence(timeout: 3) {
            app.buttons["Edit"].tap()
            sleep(1)
            shot(app, "pg-row-edit")
        }
        app.navigationBars.buttons["Close"].firstMatch.tap()
        sleep(1)
        // A filter.
        app.buttons["Filter"].firstMatch.tap()
        sleep(2)
        shot(app, "pg-filter-sheet")
        app.navigationBars.buttons["Cancel"].firstMatch.tap()
        sleep(1)
        app.buttons["Row"].firstMatch.tap()
        sleep(2)
        shot(app, "pg-new-row")
        app.navigationBars.buttons["Close"].firstMatch.tap()
        sleep(1)
        // Back to the tables, then a table in another schema.
        app.buttons["Tables"].firstMatch.tap()
        sleep(1)
        tapIdentifier(app, "db-table-billing.invoices")
        sleep(3)
        shot(app, "pg-rows-invoices")

        segment(app, "Query")
        sleep(1)
        app.buttons["Run"].firstMatch.tap()
        sleep(4)
        shot(app, "pg-query")
        segment(app, "Health")
        sleep(4)
        shot(app, "pg-health")
        app.swipeUp()
        sleep(1)
        shot(app, "pg-health-2")

        tab(app, "backups")
        shot(app, "pg-backups")
        app.swipeUp()
        sleep(1)
        shot(app, "pg-backups-2")

        tab(app, "settings")
        sleep(3)
        shot(app, "pg-settings")
        for i in 2...5 {
            app.swipeUp()
            sleep(1)
            shot(app, "pg-settings-\(i)")
        }
        if app.buttons["Add Extension"].exists {
            app.buttons["Add Extension"].tap()
            sleep(3)
            shot(app, "pg-extensions-picker")
            app.navigationBars.buttons["Done"].firstMatch.tap()
            sleep(1)
        }
        app.swipeDown()
        app.swipeDown()
        app.swipeDown()
        if app.buttons["Rebuild…"].waitForExistence(timeout: 3) {
            app.buttons["Rebuild…"].tap()
            sleep(2)
            shot(app, "pg-rebuild-sheet")
            app.navigationBars.buttons["Cancel"].firstMatch.tap()
            sleep(1)
        }
        if app.buttons["Reset Password"].waitForExistence(timeout: 3) {
            app.buttons["Reset Password"].tap()
            sleep(1)
            shot(app, "pg-reset-confirm")
        }
    }

    @MainActor
    func testRedis() throws {
        let app = try open(service: "ios-test-valkey")
        tab(app, "database")
        shot(app, "redis-keys")
        let key = app.staticTexts["session:42"].firstMatch
        if key.waitForExistence(timeout: 5) { key.tap() }
        sleep(3)
        shot(app, "redis-hash")
        app.navigationBars.buttons["Close"].firstMatch.tap()
        sleep(1)
        for name in ["user:1", "events", "leaderboard"] {
            let k = app.staticTexts[name].firstMatch
            guard k.waitForExistence(timeout: 3) else { continue }
            k.tap()
            sleep(3)
            shot(app, "redis-key-\(name.replacingOccurrences(of: ":", with: "-"))")
            app.navigationBars.buttons["Close"].firstMatch.tap()
            sleep(1)
        }
        app.buttons["Key"].firstMatch.tap()
        sleep(2)
        shot(app, "redis-new-key")
        app.navigationBars.buttons["Close"].firstMatch.tap()
        sleep(1)
        app.swipeUp()
        app.swipeUp()
        sleep(1)
        shot(app, "redis-keys-end")
        segment(app, "Query")
        app.buttons["Run"].firstMatch.tap()
        sleep(3)
        shot(app, "redis-query")
        segment(app, "Health")
        sleep(4)
        shot(app, "redis-health")
        app.swipeUp()
        sleep(1)
        shot(app, "redis-health-2")
        tab(app, "settings")
        sleep(3)
        shot(app, "redis-settings")
        tab(app, "backups")
        shot(app, "redis-backups")
    }

    @MainActor
    func testMongo() throws {
        let app = try open(service: "ios-test-mongo")
        tab(app, "database")
        shot(app, "mongo-collections")
        tapIdentifier(app, "db-table-shop.users")
        sleep(3)
        shot(app, "mongo-documents")
        app.swipeUp()
        sleep(1)
        shot(app, "mongo-documents-2")
        if app.buttons["Open"].exists {
            app.buttons["Open"].tap()
            sleep(4)
            shot(app, "mongo-opened")
        }
        app.swipeDown()
        app.swipeDown()
        let menu = app.buttons["Document actions"].firstMatch
        if menu.waitForExistence(timeout: 3) {
            menu.tap()
            sleep(1)
            shot(app, "mongo-document-menu")
            if app.buttons["Edit"].exists {
                app.buttons["Edit"].tap()
                sleep(2)
                shot(app, "mongo-editor")
                app.navigationBars.buttons["Cancel"].firstMatch.tap()
                sleep(1)
            } else {
                app.tap()
            }
        }
        segment(app, "Query")
        app.buttons["Run"].firstMatch.tap()
        sleep(3)
        shot(app, "mongo-query")
        segment(app, "Health")
        sleep(4)
        shot(app, "mongo-health")
        tab(app, "backups")
        shot(app, "mongo-backups")
        tab(app, "settings")
        sleep(3)
        shot(app, "mongo-settings")
    }

    @MainActor
    func testMySQL() throws {
        let app = try open(service: "ios-test-mysql")
        tab(app, "database")
        shot(app, "mysql-tables")
        tapIdentifier(app, "db-table-app.products")
        sleep(3)
        shot(app, "mysql-rows")
        segment(app, "Query")
        app.buttons["Run"].firstMatch.tap()
        sleep(3)
        shot(app, "mysql-query")
        segment(app, "Health")
        sleep(4)
        shot(app, "mysql-health")
        tab(app, "backups")
        shot(app, "mysql-backups")
        tab(app, "settings")
        sleep(3)
        shot(app, "mysql-settings")
    }

    /// Writes through every editor, on the test databases only (WRITES=1): a row edited and applied,
    /// a Redis key created, given an expiry and deleted, a MongoDB document inserted and deleted.
    @MainActor
    func testWrites() throws {
        guard env["WRITES"] == "1" else { throw XCTSkip("no WRITES") }
        XCUIDevice.shared.orientation = .portrait
        var app = try open(service: "ios-test-postgres")
        tab(app, "database")
        tapIdentifier(app, "db-table-public.customers")
        sleep(3)
        app.buttons.containing(NSPredicate(format: "label == '5'")).firstMatch.tap()
        sleep(2)
        app.buttons["Edit"].firstMatch.tap()
        let name = app.textFields["name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(" edited")
        sleep(2)
        let stage = app.buttons["Stage Changes"].firstMatch
        stage.tap()
        sleep(2)
        shot(app, "write-pg-staged")
        app.buttons["Apply"].firstMatch.tap()
        sleep(1)
        shot(app, "write-pg-applied")
        app.terminate()

        app = try open(service: "ios-test-valkey")
        tab(app, "database")
        app.buttons["Key"].firstMatch.tap()
        let key = app.textFields["Key"].firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        key.typeText("ios-test:key")
        app.textFields["Value"].firstMatch.tap()
        app.textFields["Value"].firstMatch.typeText("hello")
        sleep(2)
        app.buttons["Create String Key"].tap()
        sleep(2)
        shot(app, "write-redis-created")
        let pattern = app.textFields["Key pattern"].firstMatch
        if pattern.waitForExistence(timeout: 3) {
            app.buttons["Clear"].firstMatch.tap()
            pattern.tap()
            pattern.typeText("ios-test:*")
            sleep(1)
            app.buttons["Find"].firstMatch.tap()
            sleep(2)
            shot(app, "write-redis-found")
        }
        let row = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'ios-test:key'")).firstMatch
        if row.waitForExistence(timeout: 5) {
            row.tap()
            sleep(2)
            let ttl = app.textFields["Expires after, in seconds; empty never expires"].firstMatch
            ttl.tap()
            ttl.typeText("600")
            sleep(2)
            app.buttons["Set Expiry"].tap()
            sleep(2)
            shot(app, "write-redis-expiry")
            app.buttons["Delete"].firstMatch.tap()
            sleep(1)
            shot(app, "write-redis-delete-confirm")
            app.buttons["Delete Key"].firstMatch.tap()
            sleep(2)
            shot(app, "write-redis-deleted")
        }
        app.terminate()

        app = try open(service: "ios-test-mongo")
        tab(app, "database")
        tapIdentifier(app, "db-table-shop.orders")
        sleep(3)
        app.buttons["Document"].firstMatch.tap()
        let editor = app.textViews["Document"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("oops")
        app.navigationBars.buttons["Insert"].tap()
        sleep(1)
        shot(app, "write-mongo-invalid")
        editor.tap()
        editor.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        editor.typeText("{\"n\": 999, \"note\": \"from the app\"}")
        app.navigationBars.buttons["Insert"].tap()
        sleep(3)
        shot(app, "write-mongo-inserted")
        app.terminate()

        // Backups and settings of the test Postgres: a backup, a restore point, a drill and pooling.
        // Restoring and resetting the password ask for the phone's owner first (OwnerCheck), which a
        // test cannot answer: their confirmations are shown, then the app is closed.
        app = try open(service: "ios-test-postgres")
        tab(app, "backups")
        app.buttons["Back Up Now"].firstMatch.tap()
        sleep(10)
        shot(app, "write-backup-taken")
        if app.buttons["Take One Now"].exists {
            app.buttons["Take One Now"].tap()
            sleep(12)
            shot(app, "write-restore-point")
        }
        app.buttons["Run Drill"].firstMatch.tap()
        sleep(8)
        shot(app, "write-drill")
        let restore = app.buttons["Restore"].firstMatch
        if restore.waitForExistence(timeout: 5) {
            restore.tap()
            sleep(1)
            shot(app, "write-restore-confirm")
        }
        app.terminate()

        app = try open(service: "ios-test-postgres")
        tab(app, "settings")
        app.swipeUp()
        app.swipeUp()
        let pooling = app.switches["Connection Pooling"].firstMatch
        if pooling.waitForExistence(timeout: 5) {
            pooling.tap()
            sleep(3)
            shot(app, "write-pooling-on")
            let slider = app.sliders["Pool size"].firstMatch
            if slider.waitForExistence(timeout: 3) {
                slider.adjust(toNormalizedSliderPosition: 0.3)
                sleep(3)
                shot(app, "write-pool-size")
            }
        }
    }

    /// A wide window: the tables beside their rows, the Redis keys as a table, and Backups at a readable width.
    @MainActor
    func testWide() throws {
        // Turned once the panel is open: the project list's layout is not what is checked here.
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        var app = try open(service: "ios-test-postgres")
        tab(app, "database")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        shot(app, "wide-pg-data")
        tapIdentifier(app, "db-table-billing.invoices")
        sleep(3)
        shot(app, "wide-pg-invoices")
        segment(app, "Health")
        sleep(3)
        shot(app, "wide-pg-health")
        tab(app, "backups")
        shot(app, "wide-pg-backups")
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        app = try open(service: "ios-test-valkey")
        tab(app, "database")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        shot(app, "wide-redis-keys")
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        app = try open(service: "ios-test-mongo")
        tab(app, "database")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        shot(app, "wide-mongo")
    }

    // MARK: - Helpers

    /// Opens a service's panel in the test project, large.
    @MainActor
    private func open(service: String) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        guard app.staticTexts["Projects"].waitForExistence(timeout: 20) else { throw XCTSkip("the app is not paired") }
        let project = env["PROJECT"].flatMap { $0.isEmpty ? nil : $0 } ?? "ios-test-db"
        let card = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", project)).firstMatch
        sleep(2)
        // Other test projects come and go: the filter finds this one.
        let filter = app.textFields["Filter projects"].firstMatch
        if !card.exists, filter.exists {
            filter.tap()
            filter.typeText(project)
            sleep(1)
        }
        for _ in 0..<8 where !(card.exists && card.isHittable) { app.swipeUp() }
        // The databases are the run's own fixture: without it there is nothing to walk.
        guard card.exists else { throw XCTSkip("no \(project) project on this installation") }
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        let node = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", service + ",")).firstMatch
        if !node.waitForExistence(timeout: 15) { shot(app, "failure-no-card") }
        XCTAssertTrue(node.exists, "no card for \(service)")
        sleep(2)
        node.tap()
        sleep(2)
        // The sheet opens halfway: its title pulled up makes it large.
        let title = app.staticTexts[service].firstMatch
        if title.waitForExistence(timeout: 5) {
            let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)))
        }
        sleep(1)
        return app
    }

    @MainActor
    private func tab(_ app: XCUIApplication, _ slug: String) {
        let button = app.buttons["panel-tab-\(slug)"]
        if button.waitForExistence(timeout: 5) {
            let edge = app.windows.firstMatch.frame.maxX
            for _ in 0..<3 where button.frame.maxX > edge - 8 { app.buttons["panel-tab-logs"].swipeLeft() }
            button.tap()
        }
        sleep(4)
    }

    @MainActor
    private func segment(_ app: XCUIApplication, _ name: String) {
        let button = app.segmentedControls.buttons[name]
        if button.waitForExistence(timeout: 5) { button.tap() }
        sleep(1)
    }

    @MainActor
    private func tapIdentifier(_ app: XCUIApplication, _ id: String) {
        let element = app.buttons[id]
        if element.waitForExistence(timeout: 8) { element.tap() }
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
