import SwiftUI

/// What a running database says it is.
enum DatabaseVersion: Decodable, Sendable {
    case postgres(DBPGVersion), redis(DBRedisVersion), mysql(DBMySQLVersion), mongo(DBMongoVersion), other(Plain)

    struct Plain: Decodable, Sendable { let version: String; let image: String?; let support: DBSupportWindow? }
    private enum Keys: String, CodingKey { case targets, flavor, modules, compatibility }

    init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: Keys.self)
        if keys.contains(.targets) { self = .postgres(try DBPGVersion(from: decoder)) }
        else if keys.contains(.flavor) { self = .mysql(try DBMySQLVersion(from: decoder)) }
        else if keys.contains(.modules) { self = .redis(try DBRedisVersion(from: decoder)) }
        else if keys.contains(.compatibility) { self = .mongo(try DBMongoVersion(from: decoder)) }
        else { self = .other(try Plain(from: decoder)) }
    }

    /// "PostgreSQL 17.12", "Valkey 9.0.1"
    var name: String {
        switch self {
        case .postgres(let v): "PostgreSQL \(v.version)"
        case .redis(let v): "\(v.server == "redis" ? "Redis" : "Valkey") \(v.version)"
        case .mysql(let v): "\(v.product) \(v.version)"
        case .mongo(let v): "MongoDB \(v.version)"
        case .other(let v): "MongoDB \(v.version)"
        }
    }

    var image: String? {
        switch self {
        case .postgres(let v): v.image
        case .redis(let v): v.image
        case .mysql(let v): v.image
        case .mongo(let v): v.image
        case .other(let v): v.image
        }
    }

    var support: DBSupportWindow? {
        switch self {
        case .postgres(let v): v.support
        case .redis(let v): v.support
        case .mysql(let v): v.support
        case .mongo(let v): v.support
        case .other(let v): v.support
        }
    }
}

extension DBMySQLVersion {
    var product: String { flavor == "mariadb" ? "MariaDB" : "MySQL" }
}

extension DBMongoVersion {
    /// "9.0" while the data of a MongoDB 9.0.9 is still in an older format: the upgrade to finish.
    var unfinished: String? {
        let series = version.split(separator: ".").prefix(2).joined(separator: ".")
        return compatibility == series ? nil : series
    }
}

/// An upgrade on the data as it is: what it can go to, and what the deploy does after the backup.
struct InPlaceUpgrade: Sendable {
    let product: String
    let upgrades: [String]
    let does: @Sendable (_ to: String) -> [String]

    init(_ v: DBMySQLVersion) {
        let product = v.product
        self.product = product
        upgrades = v.upgrades
        does = { ["It restarts on \(product) \($0) and converts its data.", "The only way back is that backup, in a new database."] }
    }

    init(_ v: DBMongoVersion) {
        let now = v.compatibility
        product = "MongoDB"
        upgrades = v.upgrades
        does = { ["It restarts on MongoDB \($0), with its data as it is.", "You can go back to \(now) until you finish the upgrade."] }
    }

    func steps(to: String) -> [String] { ["Nothing changes until you deploy it.", "Then it is backed up first."] + does(to) }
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

    /// The same database in a newer image, or MySQL and MongoDB in a later version: both wait for a deploy.
    func updateImage(to version: String? = nil) async throws {
        struct Update: Encodable { let version: String? }
        try await project.client.send("POST", "\(path)/database/update-image", query: project.query, body: Update(version: version))
        await project.loadServices()
    }

    /// Moves a MongoDB's data to the format of the release that runs: the one before cannot open it any more.
    func finishUpgrade() async throws {
        struct Ask: Encodable { let action: String }
        let _: DBActionResult = try await call("POST", "database/actions", Ask(action: "finish-upgrade"))
        again()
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

/// On a phone its owner is asked first (ADR 0075), after the dialog that said what follows. A no leaves
/// everything as it is.
func owner(_ reason: String) async throws {
    #if os(iOS)
    guard await OwnerCheck.confirm(reason, asked: true) else { throw CancellationError() }
    #endif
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
