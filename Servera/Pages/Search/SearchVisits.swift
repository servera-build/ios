import Foundation

/// Something that was opened, for Search to begin with. Only ids are kept, on this device: the names
/// come from what the person can see now, so nothing shows that was deleted or belongs to someone else.
struct SearchVisit: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case project, service, volume, server, pane }
    let kind: Kind
    let id: String
    /// What a service or a volume is in.
    var project: UUID?
    /// Named only when it is not the environment a project opens on.
    var environment: UUID?

    private init(_ kind: Kind, _ id: String, project: UUID? = nil, environment: UUID? = nil) {
        (self.kind, self.id, self.project, self.environment) = (kind, id, project, environment)
    }

    /// What a place opens, if it is something one goes back to. `opening` is the environment its
    /// project opens on.
    init?(_ place: Place, opening: UUID? = nil) {
        guard place.page == nil else { return nil }
        if let project = place.project {
            let environment = place.environment == opening ? nil : place.environment
            if let volume = place.volume {
                self.init(.volume, volume.uuidString, project: project, environment: environment)
            } else if let service = place.service {
                self.init(.service, service.uuidString, project: project, environment: environment)
            } else {
                self.init(.project, project.uuidString, environment: environment)
            }
        } else if place.home == .servers, let server = place.server {
            self.init(.server, server.uuidString)
        } else if place.home == .settings, let pane = place.pane {
            self.init(.pane, pane.rawValue)
        } else {
            return nil
        }
    }

    /// More than are shown: some of them will be gone, or be what is open.
    private static let most = 24
    private static func key(_ installation: UUID) -> String { "visits-\(installation.uuidString)" }

    static func read(_ installation: UUID) -> [SearchVisit] {
        UserDefaults.standard.data(forKey: key(installation)).flatMap { try? JSONDecoder().decode([SearchVisit].self, from: $0) } ?? []
    }

    /// The newest first, each once.
    static func with(_ visit: SearchVisit, _ list: [SearchVisit]) -> [SearchVisit] {
        Array(([visit] + list.filter { $0 != visit }).prefix(most))
    }

    static func note(_ visit: SearchVisit, on installation: UUID) {
        let list = read(installation)
        guard list.first != visit, let data = try? JSONEncoder().encode(with(visit, list)) else { return }
        UserDefaults.standard.set(data, forKey: key(installation))
    }
}
