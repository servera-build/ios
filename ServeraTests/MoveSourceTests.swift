import Foundation
import Testing
@testable import Servera

/// Where a project comes from: Railway or Dokploy, and what an installation from before the second one says.
@MainActor
struct MoveSourceTests {
    private func read(_ json: String) throws -> Migration { try APIClient.jsonDecoder.decode(Migration.self, from: Data(json.utf8)) }

    @Test func railwayAsBefore() throws {
        let old = try read(#"{"environments":[],"hasToken":true,"railwayProjectId":"a b","railwayProjectName":"shop"}"#)
        #expect(old.from == .railway && old.name == "shop" && old.address?.absoluteString == "https://railway.com/project/a%20b/settings")
        let new = try read(#"{"environments":[],"hasToken":true,"source":"railway","sourceProjectId":"x","sourceProjectName":"shop","railwayProjectId":"x","railwayProjectName":"shop"}"#)
        #expect(new.from == .railway && new.address?.absoluteString == "https://railway.com/project/x/settings")
    }

    @Test func dokploy() throws {
        let one = try read(#"{"environments":[],"hasToken":false,"source":"dokploy","sourceUrl":"https://dokploy.example.com","sourceProjectId":"p","sourceProjectName":"blog"}"#)
        #expect(one.from.name == "Dokploy" && one.name == "blog" && one.address?.absoluteString == "https://dokploy.example.com")
    }

    @Test func aPlaceFromALaterInstallation() throws {
        let one = try read(#"{"environments":[],"hasToken":false,"source":"coolify","sourceUrl":"https://coolify.example.com","sourceProjectId":"p","sourceProjectName":"blog"}"#)
        #expect(one.from.name == "Coolify" && one.name == "blog" && one.address?.absoluteString == "https://coolify.example.com")
    }

    @Test func otherValuesFromALaterInstallation() throws {
        func read<T: Decodable>(_ type: T.Type, _ value: String) throws -> T { try APIClient.jsonDecoder.decode([T].self, from: Data("[\"\(value)\"]".utf8))[0] }
        #expect(try read(Approval.State.self, "withdrawn") == .unknown && read(Approval.State.self, "allowed") == .allowed)
        #expect(try read(VariableChange.Kind.self, "moved") == .edited && read(VariableChange.Kind.self, "added") == .added)
        #expect(try read(TemplateDraft.Use.self, "derive") == .ask && read(TemplateDraft.Use.self, "keep") == .keep)
    }
}
