import Foundation
import Testing
@testable import Servera

/// What a running database says it is, and the way to a newer release.
@MainActor
struct DatabaseVersionTests {
    private func read(_ json: String) throws -> DatabaseVersion { try APIClient.jsonDecoder.decode(DatabaseVersion.self, from: Data(json.utf8)) }

    /// A server from before MongoDB's versions says less, and offers nothing.
    @Test func mongoOfAnOlderServer() throws {
        let version = try read(#"{"version": "8.3.18", "image": "mongo:8"}"#)
        #expect(version.name == "MongoDB 8.3.18")
        guard case .other = version else { Issue.record("\(version)"); return }
    }

    @Test(arguments: [("8.0.29", "7.0", "8.0" as String?), ("8.0.29", "8.0", nil), ("9.0.9", "8.3", "9.0")])
    func unfinished(version: String, compatibility: String, to: String?) throws {
        let read = try read(#"{"version": "\#(version)", "image": "mongo:8.0", "compatibility": "\#(compatibility)", "upgrades": []}"#)
        guard case .mongo(let mongo) = read else { Issue.record("\(read)"); return }
        #expect(mongo.unfinished == to)
        #expect(read.name == "MongoDB \(version)")
    }

    /// The way back is not the same: MySQL converts its data, MongoDB leaves it until it is told.
    @Test func whatAnUpgradeDoes() throws {
        guard case .mongo(let mongo) = try read(#"{"version": "8.0.29", "compatibility": "8.0", "upgrades": ["9.0", "8.3"]}"#),
              case .mysql(let mysql) = try read(#"{"version": "8.4.9", "flavor": "mysql", "upgrades": ["9.7"]}"#) else { Issue.record("not read"); return }
        #expect(InPlaceUpgrade(mongo).steps(to: "9.0") == ["Nothing changes until you deploy it.", "Then it is backed up first.", "It restarts on MongoDB 9.0, with its data as it is.", "You can go back to 8.0 until you finish the upgrade."])
        #expect(InPlaceUpgrade(mysql).steps(to: "9.7") == ["Nothing changes until you deploy it.", "Then it is backed up first.", "It restarts on MySQL 9.7 and converts its data.", "The only way back is that backup, in a new database."])
    }
}
