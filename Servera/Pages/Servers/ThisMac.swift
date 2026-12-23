#if os(macOS)
import SwiftUI

// This Mac as a server of the installation (ADR 0088): Servera Host asks for a join command and runs
// it in a Linux VM on this Mac.

/// Where this Mac stands, on the page of servers, once it was asked to be one. Until then Add Server
/// offers it.
struct ThisMac: View {
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @State private var host = HostClient.shared
    @State private var setting = false
    @State private var removing = false
    @State private var sizing = false

    var body: some View {
        let status = host.status
        Group {
            // The installation this Mac runs itself has a page of its own.
            if model.installation.local == nil {
                if host.agent == .requiresApproval {
                    Pane {
                        Row("This Mac", lead: Dot(.warning), note: "Servera has to be allowed in Login Items.") {
                            Button("Open Login Items") { host.openLoginItems() }.buttonStyle(.pill(.secondary, .small))
                        }
                    }
                } else if let status, status.mode != .installation, status.phase != .none, status.serves(model.installation) {
                    Pane { if left(status, ServersModel.of(model.installation)) { goneLine(status) } else { line(status) } }
                }
            }
        }
        .dialog(isPresented: $setting, size: .large) {
            DialogFrame("Use This Mac") { ThisMacForm(servers: .of(model.installation)) } footer: {}
        }
        .dialog(isPresented: $sizing, size: .large) {
            if let now = status?.size { MacShareForm(now: now, runs: status?.phase == .running) }
        }
        .onChange(of: status?.sizeProblem) { _, why in if let why { toasts.fail(HostError(message: why)) } }
        .dialog(isPresented: $removing, size: .small) {
            StopServingDialog(text: "Its VM and everything in it is deleted, and it leaves this Servera.") { try await host.leave(ServersModel.of(model.installation)) }
        }
        .task {
            while !Task.isCancelled {
                await host.refresh()
                let moving = [.creating, .starting, .joining, .stopping, .removing].contains(host.status?.phase ?? .none)
                try? await Task.sleep(for: .seconds(moving ? 1 : 5))
            }
        }
    }

    private func goneLine(_ status: HostStatus) -> some View {
        let failed = status.phase == .failed
        return Row("This Mac", lead: Dot(failed ? .danger : .neutral),
                   note: failed ? "Not a server here any more, but still on this Mac: \(status.detail)" : "Not a server here any more. What it ran is still on this Mac.",
                   tone: failed ? .danger : nil) {
            Button("Remove…") { removing = true }.buttonStyle(.pill(.secondary, .small))
        }
    }

    @ViewBuilder
    private func line(_ status: HostStatus) -> some View {
        switch status.phase {
        case .running:
            Row("This Mac", lead: Dot(status.homeProblem == nil ? .success : .warning), note: status.homeProblem, value: status.nodeName) { menu(status) }
        case .stopped:
            Row("This Mac", lead: Dot(.neutral), note: "Stopped. Its services are down until it starts again.") { start; menu(status) }
        case .failed where status.joined:
            Row("This Mac", lead: Dot(.danger), note: "Not running: \(status.detail)", tone: .danger) { start; menu(status) }
        case .failed:
            Row("This Mac", lead: Dot(.danger), note: "Setting up stopped: \(status.detail)", tone: .danger) {
                Button("Try Again") { setting = true }.buttonStyle(.pill(.secondary, .small))
                menu(status)
            }
        default:
            Row("This Mac", lead: Dot(.warning, busy: true), note: [status.detail, status.log.last ?? ""].first { !$0.isEmpty })
        }
    }

    private var start: some View {
        WorkButton("Start", .secondary, .small) { try await run(true) }
    }

    private func menu(_ status: HostStatus) -> some View {
        RowMenu("More for this Mac") {
            if status.joined {
                Toggle("Keep Awake", isOn: Binding { status.keepAwake } set: { on in
                    Task {
                        if let error = await host.setKeepAwake(on) { toasts.fail(error) }
                        await host.refresh()
                    }
                })
            }
            if status.joined, let reaches = status.reachesHome {
                Toggle("Let Services Reach This Mac", isOn: Binding { reaches } set: { on in
                    Task {
                        if let error = await host.setReachesHome(on) { toasts.fail(error) }
                        await host.refresh()
                    }
                })
            }
            if status.joined, status.size != nil { Button("What It May Use…") { sizing = true } }
            if status.phase == .running { Button("Stop") { Task { do { try await run(false) } catch { toasts.fail(error) } } } }
            Divider()
            Button("Remove…", role: .destructive) { removing = true }
        }
    }

    private func run(_ on: Bool) async throws {
        if let error = await host.setRunning(on) { throw APIError(status: 0, message: error) }
        await host.refresh()
    }
}

/// It was taken off the installation's list, there or on another device, and is still set up here.
@MainActor
private func left(_ status: HostStatus, _ servers: ServersModel) -> Bool {
    guard let list = servers.list, let id = status.nodeID, [.running, .stopped].contains(status.phase) || (status.phase == .failed && status.joined) else { return false }
    return !list.contains { $0.id == id }
}

/// What the VM may take of this Mac, and the one button; or why this Mac cannot be a server here.
struct ThisMacForm: View {
    let servers: ServersModel
    @Environment(\.dismiss) private var dismiss
    @State private var host = HostClient.shared
    @State private var name = HostClient.defaultNodeName
    @State private var size = HostClient.share
    @State private var keepAwake = true
    @State private var removing = false

    private var valid: Bool { !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") } }

    var body: some View {
        Group {
            if let status = host.status, status.mode == .installation, status.phase != .none {
                taken("This Mac runs a Servera of its own. A Mac is one or the other.") {
                    // Signed in to it, its own page does this.
                    if MacHome.shared.paired == nil { MacHomeRemove(home: .shared).dialogButton() }
                }
            } else if let status = host.status, status.phase != .none, !status.serves(servers.installation) {
                taken("This Mac is a server of \(URL(string: status.installationURL ?? "")?.host() ?? "another Servera").") {
                    Button("Remove…") { removing = true }.dialogButton()
                }
            } else if let status = host.status, left(status, servers) {
                taken("This Mac was a server here before. Remove what is left of it first.") {
                    Button("Remove…") { removing = true }.dialogButton()
                }
            } else if let status = host.status, ![.none, .failed].contains(status.phase) || status.joined {
                taken("This Mac is a server already.") {}
            } else {
                form
            }
        }
        .dialog(isPresented: $removing, size: .small) {
            StopServingDialog(text: "Its VM and everything in it is deleted.") { try await host.leave(nil) }
        }
        .task {
            await host.refresh()
        }
    }

    private func taken(_ why: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(why).type(.body).foregroundStyle(.fgMuted)
            DialogActions {
                action()
                Button("Close") { dismiss() }.dialogButton(leaves: true)
            }
        }
    }

    private static let form = "Lowercase letters, digits and dashes"

    private var form: some View {
        VStack(alignment: .leading, spacing: 20) {
            FormField("Name", error: valid || name.isEmpty ? nil : Self.form, wants: valid ? nil : name.isEmpty ? "Enter a name" : Self.form) { Field("Name", text: $name, wrong: !valid && !name.isEmpty) }
            MacShare(size: $size)
            HStack {
                Text("Keep this Mac awake").type(.body, .medium).foregroundStyle(.fg)
                Spacer()
                Toggle(isOn: $keepAwake) { EmptyView() }.toggleStyle(.design).accessibilityLabel("Keep this Mac awake")
            }
            DialogActions {
                Button("Cancel") { dismiss() }.dialogButton(leaves: true)
                WorkButton("Use This Mac", .primary) { try await use() }.keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
    }

    private func use() async throws {
        do {
            // Else macOS asks for the person's word in Login Items; the page of servers says so.
            guard try host.register() else { return dismiss() }
        } catch {
            throw APIError(status: 0, message: "Servera Host could not be registered: \(error.localizedDescription)")
        }
        await host.refresh()
        // Already on its way, an answer this had not shown yet: nothing to ask again.
        if let phase = host.status?.phase, ![.none, .failed].contains(phase) { return dismiss() }
        // Setting up again after a failure keeps the server it made.
        var node: (id: UUID, name: String, command: String)?
        if let status = host.status, status.phase == .failed, let id = status.nodeID {
            do {
                let join: ServerJoin = try await servers.client.call("POST", "/nodes/\(id.uuidString)/token")
                node = (id, status.nodeName ?? name, join.joinCommand)
            } catch let error as APIError where error.status == 404 {
                // It was removed from the installation meanwhile: a new one.
            }
        }
        if node == nil {
            let join = try await servers.add(name, behindRouter: true)
            node = (join.node.id, join.node.name, join.joinCommand)
        }
        guard var node else { return }
        // Installations before v0.1.0-rc.32 named no version, and the installer's default,
        // `latest`, names only a stable release (ADR 0088).
        if !node.command.contains(" --version "), let v: HomeVersionInfo = try? await servers.client.get("/system/version"),
           v.current.wholeMatch(of: /v?\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?/) != nil {
            node.command += " --version v" + v.current.trimmingPrefix("v")
        }
        let setup = HostSetup(installationURL: servers.installation.server.absoluteString, nodeID: node.id, nodeName: node.name, joinCommand: node.command,
                              cpus: size.cpus, memoryGB: size.memoryGB, diskGB: size.diskGB, keepAwake: keepAwake)
        if let error = await host.setUp(setup) { throw APIError(status: 0, message: error) }
        await host.refresh()
        await servers.load()
        dismiss()
    }
}

/// How much of this Mac its server may use. `now` is what one that is made has: its disk only grows.
struct MacShare: View {
    @Binding var size: HostSize
    var now: HostSize?

    var body: some View {
        FieldRow {
            FormField("CPU") {
                PickerButton("CPU", selection: $size.cpus, options: Self.steps(Array(1...max(2, HostClient.cores)), size.cpus).map { ($0, "\($0) vCPU") }, asField: true)
            }
            FormField("Memory") {
                PickerButton("Memory", selection: $size.memoryGB, options: Self.memories(size.memoryGB, of: HostClient.memoryGB).map { ($0, "\($0) GB") }, asField: true)
            }
            FormField("Disk", hint: now == nil ? "Taken as it fills" : "It can only grow") {
                PickerButton("Disk", selection: $size.diskGB, options: Self.disks(size.diskGB, from: now?.diskGB).map { ($0, $0 >= 1000 ? "\($0 / 1000) TB" : "\($0) GB") }, asField: true)
            }
        }
    }

    /// The usual steps, and what is chosen whether it is one or not.
    nonisolated static func steps(_ usual: [Int], _ chosen: Int) -> [Int] { Set(usual + [chosen]).sorted() }
    nonisolated static func memories(_ chosen: Int, of mac: Int) -> [Int] {
        steps([2, 4, 6, 8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256].filter { $0 <= max(2, mac - 4) }, chosen)
    }
    nonisolated static func disks(_ chosen: Int, from now: Int?) -> [Int] { steps([50, 100, 200, 500, 1000, 2000].filter { $0 >= now ?? 0 }, chosen) }
}

/// Changes what the server on this Mac may use.
struct MacShareForm: View {
    let now: HostSize
    let runs: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var size: HostSize

    init(now: HostSize, runs: Bool) {
        (self.now, self.runs) = (now, runs)
        _size = State(initialValue: now)
    }

    var body: some View {
        DialogFrame("What It May Use", text: runs ? "It restarts, and its services are down for a minute." : nil) {
            MacShare(size: $size, now: now)
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton(runs ? "Change and Restart" : "Change", .primary) {
                if let error = await HostClient.shared.resize(size) { throw HostError(message: error) }
                await HostClient.shared.refresh()
                dismiss()
            }
            .disabled(size == now)
            .keyboardShortcut(.defaultAction)
        }
    }
}

extension HostStatus {
    /// It is a server of this installation, not of another.
    func serves(_ installation: Installation) -> Bool {
        guard let installationURL else { return true }
        return URL(string: installationURL)?.host() == installation.server.host()
    }
}

extension HostClient {
    /// The server leaves the installation first: one that still runs services or holds volumes cannot,
    /// and then its VM stays too. Before anything goes, this app must not need the VM any more (`LastWay`).
    func leave(_ servers: ServersModel?) async throws {
        try await MacHome.shared.letGo()
        if let servers, let id = status?.nodeID {
            do { try await servers.client.delete("/nodes/\(id.uuidString)") } catch let error as APIError where error.status == 404 {}
        }
        if let error = await remove() { throw MacHome.shared.refused(error) }
        // The helper stops and deletes the VM by itself; unregistered before it is done, it would be
        // stopped with the VM still running.
        for _ in 0..<300 {
            await refresh()
            if status?.phase != .removing { break }
            try? await Task.sleep(for: .seconds(1))
        }
        if status?.phase == HostStatus.Phase.none {
            await unregister()
        } else if status?.phase == .failed {
            throw MacHome.shared.refused(status?.detail ?? "Servera Host did not answer")
        }
        await servers?.load()
    }
}
#endif
