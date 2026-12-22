import SwiftUI

/// The panes of a service's settings, by the names their addresses have. A database has so few
/// settings that they are one page: the first.
enum SettingPane: String, CaseIterable, Identifiable {
    case general, source, networking, deploy, scale, alerts
    var id: Self { self }
    /// Not Deploy: that is what the button beside it does.
    var label: String { self == .deploy ? "Running" : rawValue.capitalized }

    /// The name of the pane an address asks for, for the bar.
    static func title(_ section: String) -> String { of("app", section).pane.label }

    /// Where a database's one page has what is a pane of its own for an app.
    private static let inDatabase = ["database": "version", "networking": "public", "scale": "server", "storage": "volume", "alerts": "alerts"]

    /// Settings that are changed together, in a dialog behind one row or as one choice.
    private static let together = [
        "deploy.healthcheckCommand": "deploy.healthcheckPath", "deploy.healthcheckTimeout": "deploy.healthcheckPath", "deploy.liveness": "deploy.healthcheckPath",
        "deploy.scale.minInstances": "deploy.scale", "deploy.scale.maxInstances": "deploy.scale", "deploy.scale.concurrency": "deploy.scale",
        "deploy.scale.timeoutSeconds": "deploy.scale", "deploy.scale.pauseAfterSeconds": "deploy.scale", "deploy.scale.stopAfterSeconds": "deploy.scale",
        "deploy.maxRestarts": "deploy.restartPolicy", "build.dockerfilePath": "build.builder", "build.buildCommand": "build.builder",
        "build.staticDir": "build.builder", "build.spaFallback": "build.builder",
    ]

    /// Where an address leads (?section=networking&target=private): the pane, and the row in it to show.
    /// The names Settings had for its sections while it was one long page work too.
    static func of(_ kind: String, _ section: String?, target: String? = nil) -> (pane: SettingPane, row: String?) {
        let row = target.map { together[$0] ?? $0 }
        if section == "danger" { return (.general, row ?? "delete") }
        if kind == "database" { return (.general, row ?? section.flatMap { inDatabase[$0] }) }
        if section == "storage" { return (.scale, row ?? "volume") }
        if section == "build" { return (.source, row ?? "build.builder") }
        return (section.flatMap(SettingPane.init) ?? .general, row)
    }
}

/// A service's settings in one environment: what is saved, what is being saved, and what of it is not
/// deployed yet. The rows read and write it by path, as the server names a setting in a change
/// ("deploy.resources.memoryMB").
@MainActor
@Observable
final class ServiceSettings {
    let project: ProjectModel
    let session: Session
    let service: UUID
    /// The environment these are of: a save goes there, wherever the window is by then.
    let query: [String: String]
    /// The row an address led to, until it was shown.
    private(set) var target: String?
    /// Brings a row into view.
    @ObservationIgnored var scroll: (String) -> Void = { _ in }
    private(set) var failure: String?
    private var saved: JSONValue?
    private var edits: [Edit] = []
    private var last: Task<Void, Error>?
    private var held: CanvasService

    typealias Change = @MainActor (inout JSONValue) -> Void
    private struct Edit { let id = UUID(); let change: Change }

    init(project: ProjectModel, session: Session, item: CanvasService) {
        self.project = project
        self.session = session
        service = item.id
        held = item
        query = project.query
    }

    func show(_ row: String) { target = row }
    func shown() { target = nil }

    var client: APIClient { project.client }
    var item: CanvasService { project.item(service) ?? held }
    var path: String { "/services/\(service.uuidString)" }
    var name: String { item.service.name }
    var isDatabase: Bool { item.service.kind == "database" }

    /// Someone who may only look sees what the settings are.
    var canEdit: Bool { session.role != "viewer" }
    var isAdmin: Bool { session.isWorkspaceAdmin }

    /// The settings as saved, with what is being saved now already in them.
    var config: JSONValue? {
        guard var config = saved else { return nil }
        for edit in edits { edit.change(&config) }
        return config
    }

    subscript(path: String) -> JSONValue { config?[path] ?? .null }

    /// Those of the running deployment, or of the one on its way; none before the first.
    var deployed: JSONValue? {
        guard let deployment = item.next ?? item.deployment, deployment.status != .removed else { return nil }
        return deployment.config
    }

    // MARK: Reading and saving

    /// Read again whenever these change: someone else saved something, or a deployment took over.
    var version: [String] {
        [item.deployment?.id.uuidString ?? "", item.next?.id.uuidString ?? "", "\(item.changes ?? 0)", "\(item.settingsChanged == true)"]
    }

    func load() async {
        do {
            let config: JSONValue = try await client.get("\(path)/config", query: query)
            if edits.isEmpty { saved = config }
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if saved == nil { failure = error.localizedDescription }
        }
    }

    /// Saves one change. The settings are stored whole, so changes are saved one after another, each
    /// on what the server has then.
    func save(_ change: @escaping Change) async throws {
        let edit = Edit(change: change), before = last
        edits.append(edit)
        let task = Task {
            _ = await before?.result
            defer { edits.removeAll { $0.id == edit.id } }
            var config: JSONValue = try await client.get("\(path)/config", query: query)
            change(&config)
            SettingRules.clean(&config)
            SettingRules.putBack(&config, deployed: deployed)
            saved = try await client.call("PUT", "\(path)/config", query: query, body: config)
        }
        last = task
        try await Saving.hold { try await task.value }
        Task { await project.loadServices() }
    }

    func save(_ path: String, _ value: JSONValue) async throws {
        try await save { $0[path] = value }
    }

    // MARK: What is set, and what waits

    /// Whether a setting has a value of its own: a default someone wrote down is not one.
    func isSet(_ path: String) -> Bool { config.map { SettingRules.isSet($0, path) } ?? false }

    /// For settings that are saved and not deployed yet, what the mark beside them says. Before the
    /// first deployment everything waits, so nothing stands out.
    func waiting(_ paths: String...) -> String? {
        guard let config, let deployed else { return nil }
        let waiting = paths.filter { !SettingRules.same(config, deployed, $0) }
        guard let first = waiting.first else { return nil }
        return Self.notDeployed(waiting.count == 1 ? SettingRules.words(first, deployed[first]) : nil)
    }

    /// What the mark of a change says, with what runs now where that is one value.
    static func notDeployed(_ runs: String?) -> String { runs.map { "Not deployed yet · now \($0)" } ?? "Not deployed yet" }
}

/// How settings are written, and what the server does with one that is not set.
enum SettingRules {
    /// Where a set value says the same as none.
    private static let defaults: [String: JSONValue] = [
        "deploy.replicas": .number(1), "deploy.restartPolicy": .string("on-failure"), "deploy.maxRestarts": .number(10),
        "deploy.healthcheckTimeout": .number(300), "deploy.drainSeconds": .number(10), "deploy.shmSizeMB": .number(64),
        "backup.retentionDays": .number(14), "source.mode": .string("http"), "deploy.pageCheck": .bool(true),
    ]

    static let labels: [String: String] = [
        "source.repo": "Repository", "source.branch": "Branch", "source.rootDir": "Root directory", "source.watchPaths": "Watch paths",
        "source.autoDeploy": "Deploy on push", "source.waitForCI": "Wait for checks", "source.image": "Image",
        "build.builder": "Builder", "build.dockerfilePath": "Dockerfile path", "build.buildCommand": "Build command",
        "build.staticDir": "Directory to serve", "build.spaFallback": "Single-page app",
        "deploy.startCommand": "Start command", "deploy.preDeployCommand": "Pre-deploy command", "deploy.user": "User",
        "deploy.workingDir": "Working directory", "deploy.shmSizeMB": "Shared memory", "deploy.maxRestarts": "Maximum restarts",
        "deploy.replicas": "Replicas", "deploy.resources.cpus": "CPU limit", "deploy.resources.memoryMB": "Memory limit",
        "deploy.drainSeconds": "Draining", "deploy.overlapSeconds": "Overlap", "networking.port": "Port",
        "deploy.pageCheck": "Check pages before going live",
    ]

    private static let units: [String: String] = [
        "deploy.shmSizeMB": " MB", "deploy.healthcheckTimeout": "s", "deploy.drainSeconds": "s", "deploy.overlapSeconds": "s",
        "deploy.resources.memoryMB": " MB", "deploy.resources.cpus": " vCPU",
    ]

    private static let switches: Set = ["source.autoDeploy", "source.waitForCI", "build.spaFallback", "deploy.liveness"]

    private static func unset(_ path: String, _ value: JSONValue) -> Bool {
        switch value {
        case .null: true
        // One that is on by itself says something when it is off.
        case .bool(let on): !on && defaults[path] != .bool(true)
        case .string(let text): text.isEmpty
        // No overlap at all is a choice; any other zero is none.
        case .number(let n): n == 0 && path != "deploy.overlapSeconds"
        case .array(let list): list.isEmpty
        // A function that scales to zero says so with an object, however little is in it.
        case .object(let fields): fields.isEmpty && path != "deploy.scale"
        default: false
        }
    }

    /// Whether a switch is on; one that is on by itself needs nobody to say so.
    static func isOn(_ path: String, _ value: JSONValue) -> Bool { value.bool ?? (defaults[path] == .bool(true)) }

    static func isSet(_ config: JSONValue, _ path: String) -> Bool {
        let value = config[path]
        return !unset(path, value) && value != defaults[path]
    }

    static func same(_ a: JSONValue, _ b: JSONValue, _ path: String) -> Bool {
        (!isSet(a, path) && !isSet(b, path)) || a[path] == b[path]
    }

    /// A setting's value in words; nil when it is not set.
    static func words(_ path: String, _ value: JSONValue) -> String? {
        if defaults[path] == .bool(true) { return isOn(path, value) ? "on" : "off" }
        if switches.contains(path) { return value.bool == true ? "on" : "off" }
        guard !unset(path, value) else { return nil }
        switch value {
        case .number(let n): return SettingCheck.plain(n) + (units[path] ?? "")
        case .string(let text): return text
        case .array(let list): return list.compactMap(\.string).joined(separator: ", ")
        default: return nil
        }
    }

    /// A default that was edited and put back is written as the deployment has it (set to 10, or not
    /// set), so that it is no change. A switch that is on by itself is said to be on: the server takes
    /// silence for "leave it as it is".
    static func putBack(_ config: inout JSONValue, deployed: JSONValue?) {
        guard let deployed else { return }
        for path in defaults.keys where same(config, deployed, path) && (defaults[path] != .bool(true) || config[path].isNull) { config[path] = deployed[path] }
    }

    /// Drops what is empty or has no meaning for the source, and keeps the rest.
    static func clean(_ c: inout JSONValue) {
        func empty(_ path: String) -> Bool { (c[path].string ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        func drop(_ paths: String..., unless keep: Bool) {
            for path in paths where !keep || unset(path, c[path]) { c[path] = .null }
        }
        let type = c["source.type"].string ?? ""
        // A function can be a folder of a repository too (ADR 0067), and an upload is built like one.
        let fromRepo = type == "repo" || type == "code" && !empty("source.repo")
        let built = type == "repo" || type.isEmpty
        drop("source.repo", "source.branch", "source.watchPaths", unless: fromRepo)
        drop("source.rootDir", unless: fromRepo || built)
        drop("source.image", unless: type == "image")
        let pushes = fromRepo && c["source.autoDeploy"].bool == true
        c["source.autoDeploy"] = .bool(pushes)
        drop("source.waitForCI", unless: pushes)
        drop("build.builder", "build.dockerfilePath", "build.buildCommand", unless: built)
        drop("build.staticDir", "build.spaFallback", unless: built && c["build.builder"].string == "static")
        drop("deploy.startCommand", "deploy.preDeployCommand", "deploy.user", "deploy.workingDir", "deploy.shmSizeMB", "deploy.cronSchedule",
             "deploy.healthcheckPath", "deploy.healthcheckCommand", "deploy.healthcheckTimeout", "deploy.restartPolicy", "deploy.maxRestarts", "deploy.drainSeconds",
             "deploy.resources.cpus", "deploy.resources.memoryMB", "networking.port", "backup.schedule", "backup.retentionDays", unless: true)
        // Without a check of its own a new version is still waited for, until its port answers; nothing looks at it afterwards.
        drop("deploy.liveness", unless: !empty("deploy.healthcheckPath") || !empty("deploy.healthcheckCommand"))
        for section in ["build", "networking", "backup", "deploy", "deploy.resources"] where c[section].isNull { c[section] = .object([:]) }
    }
}
