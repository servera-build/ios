import Foundation

/// What an environment would be as a template (GET /projects/{id}/template): the values to decide about.
struct TemplateDraft: Decodable, Sendable {
    enum Use: String, Codable, Sendable {
        case keep, generate, ask

        /// A suggestion this app does not know: asking saves nothing and makes nothing up.
        init(from decoder: Decoder) throws {
            self = Use(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .ask
        }

        var label: String {
            switch self {
            case .keep: "Keep"
            case .generate: "Generate New"
            case .ask: "Ask Each Time"
            }
        }
    }

    /// A variable by its service's slug; a shared one has none.
    struct Place: Decodable, Sendable, Hashable { let service: String; let key: String }

    /// A value, and every variable that holds it. Of a secret it is not said what it is.
    struct Value: Decodable, Sendable, Identifiable {
        let places: [Place]
        var value: String?
        let secret: Bool
        let suggested: Use

        var id: String { places.first.map { "\($0.service).\($0.key)" } ?? "" }
        var name: String { Self.each(places.map(\.key)) }
        var services: String { Self.each(places.map { $0.service.isEmpty ? "shared" : $0.service }) }
        /// Under its name: whose it is, and what it is where that is no secret.
        var note: String { [services, secret ? "" : value ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") }
        /// A secret is never kept, and nothing else is made anew.
        var uses: [Use] { secret ? [.generate, .ask] : [.keep, .ask] }

        /// What becomes of it. In another environment it may be a secret, or no longer one.
        func use(_ chosen: [String: Use]) -> Use { chosen[id].flatMap { uses.contains($0) ? $0 : nil } ?? suggested }

        private static func each(_ names: [String]) -> String {
            var seen = Set<String>()
            return names.filter { seen.insert($0).inserted }.joined(separator: ", ")
        }
    }

    let values: [Value]
}

/// Saves an environment as a template (POST /projects/{id}/template).
struct SaveTemplate: Encodable, Sendable {
    struct Value: Encodable, Sendable, Hashable { let service: String; let key: String; let use: TemplateDraft.Use }

    static let longestName = 60, longestDescription = 200

    let environmentId: UUID
    let name: String
    let description: String?
    let values: [Value]

    init(environment: UUID, name: String, description: String, draft: TemplateDraft, chosen: [String: TemplateDraft.Use]) {
        environmentId = environment
        self.name = name.trimmed
        self.description = description.isBlank ? nil : description.trimmed
        values = draft.values.flatMap { value in value.places.map { Value(service: $0.service, key: $0.key, use: value.use(chosen)) } }
    }
}
