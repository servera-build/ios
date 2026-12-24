import Foundation
import Testing
@testable import Servera

/// What the apps say where the dashboard says the same: buckets, what was deleted, and the variables a
/// service only receives.
@MainActor
struct SameWordsTests {
    private static func json<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
        try APIClient.decode(type, from: String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self))
    }

    private static func bucket(_ more: [String: Any]) throws -> BucketInfo {
        try json(BucketInfo.self, ["bucket": "uploads-k3x9", "endpoint": "https://s3.example.com", "region": "servera"].merging(more) { $1 })
    }

    @Test func aBucketsPrivateEndpointIsOnlyForServicesHere() throws {
        let bucket = try Self.bucket(["privateEndpoint": "http://s3.storage.servera.internal"])
        #expect(!bucket.facts(of: "Uploads", references: false).contains { $0.key == "PRIVATE_ENDPOINT" })
        let facts = bucket.facts(of: "Uploads", references: true)
        #expect(facts.contains { $0.key == "PRIVATE_ENDPOINT" && $0.text == "${{Uploads.PRIVATE_ENDPOINT}}" })
        #expect(BucketInfo.lines(facts) == "S3_ENDPOINT=${{Uploads.ENDPOINT}}\nS3_BUCKET=${{Uploads.BUCKET}}\nS3_REGION=${{Uploads.REGION}}\nS3_FORCE_PATH_STYLE=true")
    }

    @Test func asksASilentStorageAgainSoon() throws {
        let well = try Self.bucket(["objects": 4]), silent = try Self.bucket([:]), restoring = try Self.bucket(["backup": ["restoreState": "running"]])
        #expect(BucketInfo.pause(well, failed: false) == .seconds(60))
        #expect(BucketInfo.pause(silent, failed: false) == .seconds(3))
        #expect(BucketInfo.pause(nil, failed: true) == .seconds(3) && BucketInfo.pause(well, failed: true) == .seconds(3))
        #expect(BucketInfo.pause(restoring, failed: false) == .seconds(2))
    }

    @Test func aBucketIsCreatedUntilThatFailed() {
        #expect(BucketInfo.creating(asking: true, asked: false, ServiceState(is: "down")))
        #expect(BucketInfo.creating(asking: false, asked: false, ServiceState(is: "none", doing: "queued")))
        #expect(BucketInfo.creating(asking: false, asked: true, ServiceState(is: "none")))
        #expect(!BucketInfo.creating(asking: false, asked: true, ServiceState(is: "down")))
        #expect(!BucketInfo.creating(asking: false, asked: false, ServiceState(is: "none")))
    }

    @Test func tellsDeletedThingsOfOneNameApart() throws {
        let now = Date(timeIntervalSince1970: 1_790_000_000), project = UUID().uuidString, other = UUID().uuidString
        func item(_ name: String, _ days: Double, kind: String = "service", in project: String) throws -> DeletedList.Item {
            try Self.json(DeletedList.Item.self, ["id": UUID().uuidString, "kind": kind, "name": name, "project": "Shop", "projectId": project,
                                                  "deletedAt": now.addingTimeInterval((days - 7) * 86400).formatted(.iso8601), "keptUntil": now.addingTimeInterval(days * 86400).formatted(.iso8601)])
        }
        let a = try item("worker", 6.5, in: project), b = try item("worker", 6.4, in: project), later = try item("worker", 5.9, in: project), away = try item("worker", 6.5, in: other)
        #expect(a.daysLeft(now: now) == 7 && later.daysLeft(now: now) == 6)
        #expect(a.hasTwin(in: [a, b], now: now) && b.hasTwin(in: [a, b, later], now: now))
        // The days to go tell these apart, and so does the project.
        #expect(!a.hasTwin(in: [a, later, away], now: now))
        let one = try item("Old shop", 3.2, kind: "project", in: project), two = try item("Old shop", 3.1, kind: "project", in: other)
        #expect(one.hasTwin(in: [one, two], now: now))
    }

    @Test func countsTheDayThatHasBegun() throws {
        let deleted = Date(timeIntervalSince1970: 1_790_000_000), id = UUID().uuidString
        let item = try Self.json(DeletedList.Item.self, ["id": id, "kind": "service", "name": "worker", "project": "Shop", "projectId": id,
                                                         "deletedAt": deleted.formatted(.iso8601), "keptUntil": deleted.addingTimeInterval(7 * 86400).formatted(.iso8601)])
        func after(_ hours: Double) -> Int { item.daysLeft(now: deleted.addingTimeInterval(hours * 3600)) }
        #expect([0, 0.01, 23, 25].map(after) == [7, 7, 7, 6])
        #expect([143, 145, 167].map(after) == [2, 1, 1])
        // The clock of this device is behind the server's.
        #expect(after(-0.1) == 7)
    }

    /// A rebuild that was broken off leaves the database without writes until it can be reached.
    @Test func doesNotSayThatADatabaseWithoutWritesRunsAsBefore() throws {
        func text(_ detail: String, readOnly: String? = nil) throws -> String? {
            var doc: [String: Any] = ["fromMajor": "16", "toMajor": "17", "sizeBytes": 1, "tables": 1, "rows": 1]
            doc["readOnly"] = readOnly
            let rebuild = try Self.json(DBRebuild.self, ["status": "failed", "step": "", "detail": detail, "doc": doc, "finishedAt": Date.now.addingTimeInterval(-7200).formatted(.iso8601)])
            guard case .failed(let text, _, _) = rebuild.state else { return nil }
            return text
        }
        #expect(try text("agent disconnected; the database takes no writes until it can be reached", readOnly: "agent disconnected")?.hasSuffix("takes no writes until it can be reached.") == true)
        #expect(try text("agent disconnected")?.hasSuffix("agent disconnected. The database runs as before.") == true)
    }

    @Test func namesWhatAServiceReceives() {
        let own = [ListedVariable(key: "PORT", value: "3000"), ListedVariable(key: "KEY", value: "", sealed: true)]
        let shared = VariableList.shared(variables: own, resolved: ["PORT": "3000", "STRIPE_KEY": "x", "SERVERA_PROJECT": "shop"], unreadable: ["KEY", "SMTP_PASSWORD"], provided: ["SERVERA_PROJECT"])
        #expect(shared == ["SMTP_PASSWORD", "STRIPE_KEY"])
        #expect(ProvidedVariables.title(shared: 2, provided: 9) == "2 shared, 9 from Servera")
        #expect(ProvidedVariables.title(shared: 0, provided: 9) == "9 from Servera" && ProvidedVariables.title(shared: 1, provided: 0) == "1 shared")
    }
}
