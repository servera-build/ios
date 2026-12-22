import Foundation
import Testing
@testable import Servera

/// What an installation sends, and what a person reads.
struct PushWordsTests {
    @Test(arguments: [
        ("deployment.succeeded", "Deployed · api", "api (shop/production) deployed", "api is live", "shop"),
        ("deployment.failed", "Failed · api", "api (shop/staging) failed to deploy: the build failed: npm ci exited with 1.", "api failed", "The build failed: npm ci exited with 1 · shop, staging"),
        ("deployment.failed", "Failed · api", "api (shop/production) failed to deploy: Held back. /checkout answers 500 on the new version.", "api was held back", "/checkout answers 500 on the new version · shop"),
        ("deployment.failed", "Failed · api", "api (shop/production) failed to deploy: Held back. MAPS_KEY can be read in /app.js.", "api was held back", "MAPS_KEY can be read in /app.js · shop"),
        ("deployment.crashed", "Crashed · api", "api (shop/production) crashed: out of memory", "api is down", "Out of memory · shop"),
        ("backup.failed", "Backup failed · postgres", "Backup of postgres (shop/production) failed: no space left", "The last backup of postgres failed", "No space left · shop"),
        ("node.offline", "Offline · fra1", "🔴 fra1 is offline: it has not answered for 2m0s. Services on it may be down.", "fra1 is offline", "It has not answered for 2 min. Services on it may be down."),
        ("node.online", "Online · fra1", "🟢 fra1 is back online.", "fra1 is online again", "fra1 is back online."),
        ("monitor.triggered", "Triggered · api", "🔴 High CPU on api (shop/production): cpu is 0.9 (above 0.8)", "High CPU on api", "shop · cpu is 0.9 (above 0.8)"),
        ("monitor.resolved", "Resolved · api", "🟢 Resolved: High CPU on api (shop/staging)", "High CPU on api is over", "shop, staging"),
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

    /// A tap opens where it is mended: the server, or the service's deployments.
    @Test func link() throws {
        let installation = UUID(), one = UUID(), two = UUID()
        func place(_ type: String, _ ids: String) throws -> Destination {
            let payload = try JSONDecoder().decode(PushPayload.self, from: Data("""
            {"v":1,"type":"\(type)","severity":"critical","title":"","body":"","installation":"\(installation)",\(ids)}
            """.utf8))
            return try #require(URL(string: payload.link).flatMap(Destination.init))
        }
        let server = try place("node.offline", "\"node\":\"\(one)\"")
        #expect(server.address.flatMap { URL(string: $0) }.flatMap(Place.init(address:))?.server == one)
        let service = try place("deployment.failed", "\"project\":\"\(one)\",\"service\":\"\(two)\",\"node\":\"\(one)\"")
        #expect(service.address == nil && service.serviceID == two && service.tab == .deployments)
    }
}
