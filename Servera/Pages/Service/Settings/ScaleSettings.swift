import SwiftUI

/// A server a service can run on (GET /nodes). Only an administrator of the installation is told
/// what it has.
struct ServerChoice: Decodable, Sendable, Identifiable {
    struct Capacity: Decodable, Sendable { let cpus: Double?; let memoryBytes: Double?; let memoryUsed: Double? }
    let id: UUID
    let name: String
    let online: Bool?
    let schedulable: Bool?
    let `public`: Bool?
    /// It builds for the others (ADR 0120).
    let buildServer: Bool?
    let capacity: Capacity?

    var isBehindRouter: Bool { `public` == false }

    /// What to know of it before something is moved to it.
    func about(admin: Bool) -> (hint: String?, disabled: Bool) {
        if online == false { return ("Offline", true) }
        if schedulable == false, !admin { return ("Takes no new services", true) }
        let all = capacity?.memoryBytes ?? 0
        let hints = [isBehindRouter ? "Behind a router" : nil, schedulable == false ? buildServer == true ? "Build server" : "Takes no new services" : nil,
                     all > 0 ? "\(Format.bytes(all - (capacity?.memoryUsed ?? 0))) of \(Format.bytes(all)) free" : nil].compactMap { $0 }
        return (hints.isEmpty ? nil : hints.joined(separator: " · "), false)
    }
}

/// Where it runs, how many of it, how much of the server each may take, and the volume it has there.
struct ScaleSettings: View {
    @Environment(ServiceSettings.self) private var settings
    @State private var servers: [ServerChoice]?
    @State private var failure: String?

    var body: some View {
        let cron = settings.isSet("deploy.cronSchedule")
        let answers = settings["source.type"].string == "code" && settings["source.mode"].string != "worker" && !cron
        Pane {
            ServerSetting(servers: servers, failure: failure, reload: load).anchored("server")
            if answers { ScaleToZeroSetting() }
            // A database has standbys instead, a schedule runs one at a time, and a function that scales by itself needs no number.
            if settings.item.service.kind == "app", !cron || settings.isSet("deploy.replicas"), !answers || settings["deploy.scale"].isNull {
                if settings.item.volumes?.isEmpty == false {
                    SettingRow("Replicas", hint: "A volume belongs to one replica at a time.", value: "1, because of its volume").anchored("deploy.replicas")
                } else {
                    NumberSetting(path: "deploy.replicas", prompt: "1", check: SettingCheck.whole(1...50), steps: 1...50)
                }
            }
            // A request takes next to nothing and keeps nothing: what is set is only there to be taken away.
            if !settings.onlySends || settings.isSet("deploy.resources.memoryMB") || settings.isSet("deploy.resources.cpus") { limits }
            if !settings.onlySends || settings.item.volumes?.isEmpty == false { VolumeSetting() }
        }
        .task(id: settings.item.deployment?.nodeId) { await load() }
    }

    private func load() async {
        do { servers = try await settings.client.get("/nodes"); failure = nil } catch is CancellationError {
        } catch { if servers == nil { failure = error.localizedDescription } }
    }

    /// The most a replica may take of its server. What it takes now, and what there is, stands over the choices.
    @ViewBuilder
    private var limits: some View {
        let item = settings.item, replicas = item.replicas ?? []
        let server = servers?.first { $0.id == (item.next ?? item.deployment)?.nodeId }
        let who = replicas.count > 1 ? "A replica uses up to" : "It uses"
        let memory = server?.capacity?.memoryBytes.flatMap { $0 > 0 ? $0 : nil }, cpus = server?.capacity?.cpus.flatMap { $0 > 0 ? $0 : nil }
        let memoryNow = replicas.compactMap(\.memoryBytes).max() ?? 0, cpuNow = (replicas.compactMap(\.cpuPercent).max() ?? 0) / 100
        let memoryThere = memory.map { "\(server!.name) has \(Format.bytes($0))." }, cpusThere = cpus.map { "\(server!.name) has \(SettingCheck.plain($0)) vCPU." }
        let hint = "For each replica. Without a limit it may use what the server has."
        NumberSetting(path: "deploy.resources.memoryMB", hint: hint, prompt: "No limit",
                      check: upTo(memory.map { $0 / 1_048_576 }, memoryThere, SettingCheck.memoryLimit, SettingCheck.memory),
                      offers: ["256 MB", "512 MB", "1 GB", "2 GB", "4 GB", "8 GB", "16 GB", "32 GB"].filter { SettingCheck.memory($0)! * 1_048_576 <= memory ?? .infinity },
                      offersNote: facts(memoryNow > 0 ? "\(who) \(Format.bytes(memoryNow)) now." : nil, memoryThere),
                      read: SettingCheck.memory, write: SettingCheck.memoryText)
        NumberSetting(path: "deploy.resources.cpus", hint: hint, prompt: "No limit",
                      check: upTo(cpus, cpusThere, SettingCheck.processorLimit, SettingCheck.processors),
                      offers: ["0.25 vCPU", "0.5 vCPU", "1 vCPU", "2 vCPU", "4 vCPU", "8 vCPU", "16 vCPU"].filter { SettingCheck.processors($0)! <= cpus ?? .infinity },
                      offersNote: facts(replicas.isEmpty ? nil : "\(who) \(Format.cores(cpuNow)) now.", cpusThere),
                      read: SettingCheck.processors, write: SettingCheck.processorText)
    }

    private func upTo(_ most: Double?, _ why: String?, _ check: @escaping SettingCheck.Check, _ read: @escaping (String) -> Double?) -> SettingCheck.Check {
        { text in check(text) ?? (most.map { (read(text) ?? 0) > $0 } == true ? why : nil) }
    }

    private func facts(_ parts: String?...) -> String? {
        let parts = parts.compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// The server it runs on. Another one is a move, which asks first and shows here how far it is (ADR 0090).
private struct ServerSetting: View {
    let servers: [ServerChoice]?
    let failure: String?
    let reload: () async -> Void
    @Environment(ServiceSettings.self) private var settings
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @State private var to: ServerChoice?
    @State private var problem: String?

    var body: some View {
        let latest = settings.item.next ?? settings.item.deployment
        if let failure {
            SettingRow("Server", note: failure, tone: .danger) { WorkButton("Try Again", .secondary, .small) { await reload() } }
        } else if let servers {
            let now = names(latest, servers)
            if latest?.status == .moving {
                Moving(to: now.isEmpty ? "another server" : now, detail: latest?.statusDetail)
            } else {
                resting(latest, servers, now)
            }
        } else {
            SettingRow("Server") { Skeleton(width: 96, height: 12) }
        }
    }

    @ViewBuilder
    private func resting(_ latest: Deployment?, _ servers: [ServerChoice], _ now: String) -> some View {
        let item = settings.item, admin = settings.session.isAdmin
        let before = item.next != nil && item.next?.nodeId != item.deployment?.nodeId ? names(item.deployment, servers) : ""
        let note = before.isEmpty ? nil : "It runs on \(before) until the new deployment is live"
        // With more than one volume it stays where it is.
        let others = (item.volumes ?? []).count > 1 ? [] : servers.filter { $0.id != latest?.nodeId && !$0.about(admin: admin).disabled }
        if !settings.isAdmin || others.isEmpty {
            SettingRow("Server", problem: problem, note: note, value: now.isEmpty ? "Chosen when it is deployed" : now,
                       action: admin ? latest?.nodeId.map { id in { route.open(server: id) } } : nil)
        } else {
            ChoiceRow(title: "Server", problem: problem, note: note, value: latest?.nodeId?.uuidString ?? "", shown: now.isEmpty ? nil : now,
                      dot: servers.first { $0.id == latest?.nodeId }.map { $0.online == false ? .neutral : .success }, prompt: "Chosen when it is deployed",
                      options: servers.map { let about = $0.about(admin: admin); return SettingChoice(id: $0.id.uuidString, label: $0.name, hint: about.hint, disabled: about.disabled) }) { id in
                problem = nil
                to = servers.first { $0.id.uuidString == id && $0.id != latest?.nodeId }
            }
            .dialog(item: $to, size: .small) { server in
                ScaleMove(server: server, from: now, deployed: latest != nil) { problem = $0 }.environment(settings)
            }
        }
    }

    /// The servers of a deployment; its replicas can be spread over several.
    private func names(_ deployment: Deployment?, _ servers: [ServerChoice]) -> String {
        guard let deployment else { return "" }
        let ids = deployment.replicaNodes.flatMap { $0.isEmpty ? nil : $0 } ?? [deployment.nodeId].compactMap { $0 }
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }.compactMap { id in servers.first { $0.id == id }?.name }.joined(separator: ", ")
    }
}

private struct ScaleMove: View {
    let server: ServerChoice
    let from: String
    let deployed: Bool
    /// What refuses it, a takeover or a port on the internet, is said under the setting.
    let refused: (String) -> Void
    @Environment(ServiceSettings.self) private var settings
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // One that was never deployed has nothing to copy.
        let volume = settings.item.volumes?.contains { $0.nodeId != nil } == true
        let what = volume
            ? "It stops while its volume is copied\(settings.isDatabase ? ", after a backup," : "") and checked, then starts on \(server.name). The old copy stays on \(from.isEmpty ? "the server it was on" : from)."
            : deployed ? "It is deployed again there, and runs here until that is live." : "It starts there when it is deployed."
        let router = server.isBehindRouter ? " \(server.name) is behind a router: while it is off, \(settings.name) is down, and it does not move by itself." : ""
        QuestionFrame(deployed ? "Move \(settings.name) to \(server.name)?" : "Run \(settings.name) on \(server.name)?", text: what + router,
                      action: deployed ? "Move" : "Choose", danger: false) {
            do {
                let _: JSONValue = try await settings.client.call("POST", "\(settings.path)/move", query: settings.query, body: ["nodeId": server.id])
                // Nothing is deployed that could show where it went.
                if !deployed { toasts.show("\(settings.name) will run on \(server.name)") }
                await settings.project.loadServices()
            } catch { refused(error.said) }
            dismiss()
        }
    }
}

/// The step a move is at, and how much of the volume is copied.
private struct Moving: View {
    let to: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Most steps name the server themselves.
            SettingRow("Server", note: detail, value: detail?.contains(to) == true ? "Moving" : "Moving to \(to)")
            if let share = moveProgress(detail) {
                GeometryReader { space in
                    Capsule().fill(.surface3).overlay(alignment: .leading) { Capsule().fill(.fg).frame(width: space.size.width * share) }
                }
                .frame(height: 4)
                .animation(.panel, value: share)
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                .accessibilityElement()
                .accessibilityLabel("Copied").accessibilityValue(Format.percent(share * 100))
            }
        }
    }
}

// MARK: - Scale to zero

/// A function that runs only while someone calls it, and how many of it (ADR 0067).
private struct ScaleToZeroSetting: View {
    @Environment(ServiceSettings.self) private var settings
    @State private var open = false

    var body: some View {
        let scale = settings["deploy.scale"], waits = settings.waiting("deploy.scale") != nil
        let before = settings.deployed?["deploy.scale"] ?? .null, turned = before.isNull != scale.isNull
        SwitchControlRow(title: "Scale to zero", hint: "An instance starts with a request and stops when nobody calls it. Otherwise it runs all the time.",
                         waiting: waits && turned ? ServiceSettings.notDeployed(before.isNull ? "off" : "on") : nil, isOn: !scale.isNull) { on in
            try await settings.save("deploy.scale", on ? .object(["minInstances": .number(0)]) : .null)
        }
        .anchored("deploy.scale")
        if !scale.isNull {
            SettingRow("Instances", waiting: waits && !turned ? ServiceSettings.notDeployed(words(before) == words(scale) ? nil : words(before).lowercased()) : nil,
                       value: words(scale), action: { open = true })
                .dialog(isPresented: $open) { InstancesDialog(scale: scale).environment(settings) }
        }
    }

    /// With the server's own numbers where none is set (ScaleConfig.Defaults).
    private func words(_ scale: JSONValue) -> String {
        let least = scale["minInstances"].int ?? 0, most = max(scale["maxInstances"].int.flatMap { $0 > 0 ? $0 : nil } ?? 3, least)
        return least == most ? "\(most)" : least == 0 ? "Up to \(most)" : "\(least) to \(most)"
    }
}

private struct InstancesDialog: View {
    private struct Entry { let key: String; let label: String; let prompt: String; var unit: String?; let range: ClosedRange<Int> }

    private static let entries = [
        [Entry(key: "minInstances", label: "Always running", prompt: "0", range: 0...10), Entry(key: "maxInstances", label: "At most", prompt: "3", range: 1...10)],
        [Entry(key: "concurrency", label: "Requests per instance", prompt: "50", range: 1...1000), Entry(key: "timeoutSeconds", label: "Request timeout", prompt: "60", unit: "s", range: 1...900)],
        [Entry(key: "pauseAfterSeconds", label: "Pause after", prompt: "60", unit: "s", range: 1...86_400), Entry(key: "stopAfterSeconds", label: "Stop after", prompt: "900", unit: "s", range: 1...604_800)],
    ]

    @State private var text: [String: String]
    /// Only how many of them is asked at once.
    @State private var more: Bool
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    init(scale: JSONValue) {
        // −1 is never.
        let text = (scale.object ?? [:]).compactMapValues(\.double).mapValues { $0 == -1 ? "Never" : $0 == 0 ? "" : SettingCheck.plain($0) }
        _text = State(initialValue: text)
        _more = State(initialValue: Self.entries.dropFirst().joined().contains { text[$0.key]?.isEmpty == false })
    }

    var body: some View {
        SettingForm("Instances", text: "Another one starts when each that runs has as many requests as it takes.") {
            let text = text
            try await settings.save("deploy.scale", .object(text.compactMapValues { typed in
                typed.isEmpty ? nil : .number(typed.lowercased() == "never" ? -1 : Double(typed))
            }.merging(["minInstances": .number(Double(text["minInstances"] ?? "") ?? 0)]) { $1 }))
            dismiss()
        } fields: {
            ForEach(more ? Self.entries.indices : 0..<1, id: \.self) { i in
                FieldRow {
                    ForEach(Self.entries[i], id: \.key) { entry in
                        FormInput(label: entry.label, text: Binding(get: { text[entry.key] ?? "" }, set: { text[entry.key] = $0 }), prompt: entry.prompt,
                                  unit: entry.unit, keys: .number, check: check(entry))
                    }
                }
            }
            if more {
                Text("A paused instance keeps its memory and answers at once, a stopped one starts anew. “Never” keeps one from pausing.")
                    .type(.caption).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
            } else {
                Button { withAnimation(.panel) { more = true } } label: {
                    HStack(spacing: 6) {
                        Text("Advanced").type(.body, .medium).foregroundStyle(.fgMuted)
                        Icon(.chevronDown, size: 16).foregroundStyle(.fgSubtle)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func check(_ entry: Entry) -> SettingCheck.Check {
        let whole = SettingCheck.whole(entry.range)
        return switch entry.key {
        case "pauseAfterSeconds": { $0.lowercased() == "never" ? nil : whole($0) }
        case "maxInstances":
            { typed in whole(typed) ?? (Int(typed).map { $0 < Int(text["minInstances"] ?? "") ?? 0 } == true ? "Fewer than always run." : nil) }
        default: whole
        }
    }
}
