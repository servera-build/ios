import Foundation
import Testing
@testable import Servera

/// What an installation sends, and what a person reads.
struct PushWordsTests {
    @Test(arguments: [
        ("deployment.succeeded", "Deployed · api", "api (shop/production) deployed", "api is live", "shop"),
        ("deployment.failed", "Failed · api", "api (shop/staging) failed to deploy: the build failed: npm ci exited with 1.", "api failed", "The build failed: npm ci exited with 1 · shop, staging"),
        ("deployment.failed", "Held back · api", "api (shop/production) was held back: /checkout answers 500 on the new version.", "api was held back", "/checkout answers 500 on the new version · shop"),
        ("deployment.failed", "Held back · api", "api (shop/production) was held back: MAPS_KEY can be read in /app.js.", "api was held back", "MAPS_KEY can be read in /app.js · shop"),
        ("deployment.crashed", "Crashed · api", "api (shop/production) crashed: out of memory", "api is down", "Out of memory · shop"),
        ("backup.failed", "Backup failed · postgres", "Backup of postgres (shop/production) failed: no space left", "The last backup of postgres failed", "No space left · shop"),
        ("node.offline", "Offline · fra1", "🔴 fra1 is offline: it has not answered for 2m0s. Services on it may be down.", "fra1 is offline", "It has not answered for 2 min. Services on it may be down."),
        ("node.online", "Online · fra1", "🟢 fra1 is back online.", "fra1 is online again", "fra1 is back online."),
        ("monitor.triggered", "Triggered · api", "🔴 High CPU on api (shop/production): cpu is 0.9 (above 0.8)", "High CPU on api", "shop · cpu is 0.9 (above 0.8)"),
        ("monitor.resolved", "Resolved · api", "🟢 Resolved: High CPU on api (shop/staging)", "High CPU on api is over", "shop, staging"),
        ("platform.administrators", "Administrators changed", "Ada made Bob an administrator of this installation.", "Administrators changed", "Ada made Bob an administrator of this installation."),
        // Nothing this knows: as it came, without the sign before it.
        ("test", "Test", "Notifications from this installation reach this device.", "Test", "Notifications from this installation reach this device."),
        // An installation that already says it so.
        ("deployment.succeeded", "api is live", "shop", "api is live", "shop"),
    ])
    func words(type: String, title: String, body: String, says: String, under: String) {
        let words = PushWords(type: type, title: title, body: body)
        #expect(words.title == says)
        #expect(words.body == under)
    }

    /// The installation says a time of day in UTC; a phone shows its own.
    @Test(arguments: [("at 12:02", "At", "2026-12-22T12:04:10Z", "2026-12-22T12:02:00Z"), ("around 23:58", "Around", "2026-12-22T00:01:00Z", "2026-12-21T23:58:00Z")])
    func lostTables(said: String, word: String, sent: String, at: String) throws {
        let sent = try Date(sent, strategy: .iso8601), at = try Date(at, strategy: .iso8601)
        let words = PushWords(type: "database.tables_gone", title: "Tables disappeared · postgres",
                              body: "14 tables disappeared from postgres \(said) UTC. users, orders, payments and 11 more, about 104,000 rows. A deploy of api was running. Servera can open them again.", sent: sent)
        #expect(words.title == "14 tables disappeared from postgres")
        #expect(words.body == "\(word) \(Format.time(at, seconds: false)). users, orders, payments and 11 more, about 104,000 rows. A deploy of api was running. Servera can open them again.")
    }

    /// Which project's database it was stands before the time, as with every other notification.
    @Test(arguments: [
        ("14 tables disappeared from postgres (shop/production) at 12:02 UTC.", "14 tables disappeared from postgres", "shop · at "),
        ("The table users in postgres (shop/staging) lost its rows at 12:02 UTC.", "The table users in postgres lost its rows", "shop, staging · at "),
        ("The database shop disappeared from postgres (shop/production) around 12:02 UTC.", "The database shop disappeared from postgres", "shop · around "),
    ])
    func lostTablesOfAProject(said: String, title: String, begins: String) throws {
        let sent = try Date("2026-12-22T12:04:10Z", strategy: .iso8601), at = try Date("2026-12-22T12:02:00Z", strategy: .iso8601)
        let words = PushWords(type: "database.tables_gone", title: "Tables disappeared · postgres", body: "\(said) Servera can open them again.", sent: sent)
        #expect(words.title == title)
        #expect(words.body == "\(begins)\(Format.time(at, seconds: false)). Servera can open them again.")
    }

    /// A tap opens where it is mended: the server, the service's deployments, or the administrators.
    @Test func link() throws {
        let installation = UUID(), one = UUID(), two = UUID()
        func place(_ type: String, _ ids: String) throws -> Destination {
            let payload = try JSONDecoder().decode(PushPayload.self, from: Data("""
            {"v":1,"type":"\(type)","severity":"critical","title":"","body":"","installation":"\(installation)"\(ids.isEmpty ? "" : ",\(ids)")}
            """.utf8))
            return try #require(URL(string: payload.link).flatMap(Destination.init))
        }
        let server = try place("node.offline", "\"node\":\"\(one)\"")
        #expect(server.address.flatMap { URL(string: $0) }.flatMap(Place.init(address:))?.server == one)
        let service = try place("deployment.failed", "\"project\":\"\(one)\",\"service\":\"\(two)\",\"node\":\"\(one)\"")
        let people = try place("platform.administrators", "")
        #expect(Place(people) == Place(home: .settings, pane: .administrators))
        #expect(service.address == nil && service.serviceID == two && service.tab == .deployments)
    }
}
