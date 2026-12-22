import SwiftUI

/// What a running database says it is.
enum DatabaseVersion: Decodable, Sendable {
    case postgres(DBPGVersion), redis(DBRedisVersion), mysql(DBMySQLVersion), other(Plain)

    struct Plain: Decodable, Sendable { let version: String; let image: String?; let support: DBSupportWindow? }
    private enum Keys: String, CodingKey { case targets, flavor, modules }

    init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: Keys.self)
        if keys.contains(.targets) { self = .postgres(try DBPGVersion(from: decoder)) }
        else if keys.contains(.flavor) { self = .mysql(try DBMySQLVersion(from: decoder)) }
        else if keys.contains(.modules) { self = .redis(try DBRedisVersion(from: decoder)) }
        else { self = .other(try Plain(from: decoder)) }
    }

    /// "PostgreSQL 17.12", "Valkey 9.0.1"
    var name: String {
        switch self {
        case .postgres(let v): "PostgreSQL \(v.version)"
        case .redis(let v): "\(v.server == "redis" ? "Redis" : "Valkey") \(v.version)"
        case .mysql(let v): "\(v.product) \(v.version)"
        case .other(let v): "MongoDB \(v.version)"
        }
    }

    var image: String? {
        switch self {
        case .postgres(let v): v.image
        case .redis(let v): v.image
        case .mysql(let v): v.image
        case .other(let v): v.image
        }
    }

    var support: DBSupportWindow? {
        switch self {
        case .postgres(let v): v.support
        case .redis(let v): v.support
        case .mysql(let v): v.support
        case .other(let v): v.support
        }
    }
}

extension DBMySQLVersion {
    var product: String { flavor == "mariadb" ? "MariaDB" : "MySQL" }
}

struct DatabasePooling: Codable, Sendable, Equatable {
    var enabled: Bool
    var poolSize: Int?
}

/// Everything the Database pane of one service reads and changes.
@MainActor
@Observable
final class DatabaseSettings {
    let project: ProjectModel
    var item: CanvasService

    private(set) var version: DatabaseVersion?
    private(set) var versionFailure: String?
    private(set) var extensions: [DBExtension]?
    private(set) var extensionsFailure: String?
    private(set) var standby: DBStandby?
    private(set) var standbyFailure: String?
    private(set) var pooling: DatabasePooling?
    private(set) var rotation: DBPasswordRotation?
    /// Raised to read the version again, and to follow a reset of the password.
    private(set) var asks = 0
    private(set) var asked = 0

    init(_ project: ProjectModel, _ item: CanvasService) {
        self.project = project
        self.item = item
    }

    var service: Service { item.service }
    var engine: String? { service.template.flatMap(DataDesk.engine(of:)) }
    var isStandby: Bool { service.standbyOf != nil }
    var running: Bool { item.deployment?.status == .active }
    private var path: String { "/services/\(service.id.uuidString.lowercased())" }

    /// The version is asked again when another deployment runs.
    var reads: String { "\(service.id) \(item.deployment?.id.uuidString ?? "") \(running) \(asks)" }

    var rebuild: DBRebuild? { if case .postgres(let v) = version { v.rebuild } else { nil } }

    /// Another image is chosen, and the database runs the old one until it is deployed.
    var imageWaits: String? {
        let runs = (item.next ?? item.deployment)?.config?["source.image"].string
        guard let runs, !runs.isEmpty, let chosen = item.config?.source?.image, !chosen.isEmpty, chosen != runs else { return nil }
        return chosen
    }

    // MARK: Reading

    private func get<T: Decodable & Sendable>(_ what: String) async throws -> T { try await project.client.get("\(path)/\(what)", query: project.query) }

    private func call<T: Decodable & Sendable>(_ method: String, _ what: String, _ body: some Encodable & Sendable = Empty()) async throws -> T {
        try await project.client.call(method, "\(path)/\(what)", query: project.query, body: body)
    }

    func again() { asks += 1 }

    /// The version and the extensions, and every two seconds how far a rebuild is.
    func follow() async {
        guard running, !isStandby else { return }
        if engine == "postgres" { Task { await loadExtensions() } }
        repeat {
            do {
                version = try await get("database/version")
                versionFailure = nil
            } catch where dbCancelled(error) { return } catch {
                if version == nil { versionFailure = error.localizedDescription }
            }
            guard rebuild?.isWorking == true else { return }
            try? await Task.sleep(for: .seconds(2))
        } while !Task.isCancelled
    }

    func loadExtensions() async {
        do {
            extensions = try await get("database/extensions")
            extensionsFailure = nil
        } catch where dbCancelled(error) {} catch { if extensions == nil { extensionsFailure = error.localizedDescription } }
    }

    func followStandby() async {
        guard engine == "postgres", !isStandby else { return }
        while !Task.isCancelled {
            await loadStandby()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    func loadStandby() async {
        do {
            standby = try await get("standby")
            standbyFailure = nil
        } catch where dbCancelled(error) {} catch { if standby == nil { standbyFailure = error.localizedDescription } }
    }

    func loadPooling() async {
        guard engine == "postgres", !isStandby else { return }
        struct Config: Decodable, Sendable {
            struct Database: Decodable, Sendable { let pooling: DatabasePooling? }
            let database: Database?
        }
        if let config: Config = try? await get("config") { pooling = config.database?.pooling ?? DatabasePooling(enabled: false) }
    }

    /// The last reset, which is remembered until Servera restarts, and how far one is.
    func followPassword() async {
        guard !isStandby else { return }
        repeat {
            if let read: DBPasswordRotation = try? await get("database/password-rotation") { rotation = read }
            guard rotation?.status == "running" else { return }
            try? await Task.sleep(for: .seconds(1.5))
        } while !Task.isCancelled
    }

    func variables() async throws -> [String: String] {
        struct Variables: Decodable, Sendable { let resolved: [String: String]? }
        return try await (get("variables") as Variables).resolved ?? [:]
    }

    // MARK: Changing

    func setPooling(_ next: DatabasePooling) async throws {
        let before = pooling
        pooling = next
        do { pooling = try await call("PUT", "pooling", next) } catch { pooling = before; throw error }
    }

    func resetPassword() async throws {
        rotation = try await call("POST", "database/reset-password")
        asked += 1
    }

    /// The same database in a newer image, or MySQL in a later version: both wait for a deploy.
    func updateImage(to version: String? = nil) async throws {
        struct Update: Encodable { let version: String? }
        try await project.client.send("POST", "\(path)/database/update-image", query: project.query, body: Update(version: version))
        await project.loadServices()
    }

    func rebuild(version: String?, image: String?, keep: Bool) async throws -> DBRebuild {
        struct Ask: Encodable { let version: String?; let image: String?; let collation: String }
        let started: DBRebuild = try await call("POST", "database/rebuild", Ask(version: version, image: image, collation: keep ? "keep" : "codepoint"))
        again()
        return started
    }

    func endRebuild(back: Bool) async throws {
        let _: DBRebuild = try await call("POST", "database/rebuild/\(back ? "rollback" : "finish")")
        again()
        await project.loadServices()
    }

    /// Whether it waits for a deploy.
    func set(_ ext: DBExtension, installed: Bool) async throws -> Bool {
        struct Ask: Encodable { let name: String; let install: Bool }
        struct Answer: Decodable, Sendable { let pendingDeploy: Bool? }
        let answer: Answer = try await call("POST", "database/extensions", Ask(name: ext.name, install: installed))
        await loadExtensions()
        if answer.pendingDeploy == true { await project.loadServices() }
        return answer.pendingDeploy == true
    }

    func addStandby() async throws {
        standby = try await call("POST", "standby")
        await project.loadServices()
    }

    func removeStandby() async throws {
        standby = try await call("DELETE", "standby")
        await project.loadServices()
    }

    func setTakeover(_ automatic: Bool) async throws {
        struct Ask: Encodable { let automatic: Bool }
        standby = try await call("POST", "standby/takeover", Ask(automatic: automatic))
    }

    func promote() async throws {
        struct Ask: Encodable { let confirmName: String }
        try await project.client.send("POST", "\(path)/standby/promote", query: project.query, body: Ask(confirmName: service.name))
        await loadStandby()
        await project.loadServices()
    }
}

extension CanvasService {
    /// Differs once something of it waits for a deploy, or no longer does.
    var waiting: String { "\(pending) \(config?.source?.image ?? "") \(next?.id.uuidString ?? "")" }
}

/// On a phone its owner is asked first (ADR 0075). A no leaves everything as it is.
func owner(_ reason: String) async throws {
    #if os(iOS)
    guard await OwnerCheck.confirm(reason) else { throw CancellationError() }
    #endif
}

/// What is about to happen, in order. While it does, the steps behind are ticked and `busy` says that
/// the next one is under way.
struct NumberedSteps: View {
    let steps: [String]
    var done = 0
    var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 12) {
                    Group {
                        if index < done { DrawnCheck(size: 12).foregroundStyle(.success) }
                        else if busy, index == done { Spinner(size: 12) }
                        else { Text("\(index + 1)").type(.caption, .medium).monospacedDigit().foregroundStyle(.fg) }
                    }
                    .frame(width: 20, height: 20)
                    .background(.surface2, in: .circle)
                    .accessibilityHidden(true)
                    Text(step).type(.body).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(index < done ? "Done: \(step)" : step)
                }
            }
        }
        .animation(.surface, value: done)
    }
}

/// Why something in a dialog did not work.
struct Trouble: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).transition(.opacity)
    }
}
