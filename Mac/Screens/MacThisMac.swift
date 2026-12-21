import SwiftUI

/// This Mac as a server of the installation (ADR 0088): one click asks for a join command, and
/// Servera Host runs it in a Linux VM on this Mac. The section shows where that stands.
struct MacThisMac: View {
    @Environment(Session.self) private var session
    @State private var host = HostClient.shared
    @State private var setting = false
    @State private var confirmRemove = false
    @State private var busy = false
    @State private var failure: String?
    /// Whether the installation was refused because it runs through a Cloudflare Tunnel (ADR 0086).
    var tunnel = false
    let reload: () async -> Void

    private var status: HostStatus? { host.status }
    private var mine: Bool {
        guard let url = status?.installationURL else { return true }
        return URL(string: url)?.host() == session.installation.server.host()
    }

    var body: some View {
        // The installation this Mac runs itself has a page of its own (MacHomePage).
        if session.installation.local == nil { section }
    }

    private var section: some View {
        DSSection(title: "This Mac",
                  info: "This Mac can be a server of the installation: a Linux VM on it runs services, and the installation reaches them through its servers with a public address. It serves while it is on and awake.") {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                line
                if let failure { DSProblemNote(summary: failure) }
            }
        }
        .dsDialog(isPresented: $setting) { MacUseThisMac(reload: reload) }
        .dsConfirm(isPresented: $confirmRemove, title: "Stop serving from this Mac?",
                   description: "Its VM and everything in it is deleted, and it leaves the installation.",
                   confirmLabel: "Remove", danger: true, loading: busy) { Task { await remove() } }
        .task {
            while !Task.isCancelled {
                await host.refresh()
                let moving = [.creating, .starting, .joining, .stopping, .removing].contains(status?.phase ?? .none)
                try? await Task.sleep(for: .seconds(moving ? 1 : 5))
            }
        }
    }

    @ViewBuilder private var line: some View {
        if host.agent == .requiresApproval {
            DSStatusLine(tone: .warning, line: "Allow Servera in Login Items",
                         detail: "Servera Host runs this Mac’s server in the background once you allow it.") {
                DSButton("Open Login Items") { host.openLoginItems() }
            }
        } else if let status, status.mode == .installation, status.phase != .none {
            DSStatusLine(tone: .neutral, line: "Runs a Servera of its own", detail: "A Mac is one or the other.") {
                // Signed in to it, its own page does this.
                if MacHome.shared.paired == nil { MacHomeRemove(home: .shared, bordered: true) }
            }
        } else if let status, status.phase != .none {
            if !mine {
                DSStatusLine(tone: .neutral, line: "A server of \(URL(string: status.installationURL ?? "")?.host() ?? "another installation")",
                             detail: resources(status)) {
                    DSButton("Remove", variant: .ghost) { confirmRemove = true }
                }
            } else {
                switch status.phase {
                case .running:
                    DSStatusLine(tone: .success, line: "Serving as \(status.nodeName ?? "this Mac")", detail: resources(status)) {
                        keepAwake(status)
                        DSButton("Stop", loading: busy) { Task { await run(false) } }
                        DSButton("Remove", variant: .ghost) { confirmRemove = true }
                    }
                case .stopped:
                    DSStatusLine(tone: .neutral, line: "Stopped", detail: "Its services are down until it starts again.") {
                        DSButton("Start", variant: .primary, loading: busy) { Task { await run(true) } }
                        DSButton("Remove", variant: .ghost) { confirmRemove = true }
                    }
                case .failed where status.joined:
                    DSStatusLine(tone: .danger, line: "Not running", detail: status.detail) {
                        DSButton("Start", variant: .primary, loading: busy) { Task { await run(true) } }
                        DSButton("Remove", variant: .ghost) { confirmRemove = true }
                    }
                case .failed:
                    DSStatusLine(tone: .danger, line: "Setting up stopped", detail: status.detail) {
                        DSButton("Try Again", variant: .primary) { setting = true }
                        DSButton("Remove", variant: .ghost) { confirmRemove = true }
                    }
                default:
                    HStack(alignment: .top, spacing: 12) {
                        DSSpinner().padding(.top, 2)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(status.detail).ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg)
                            Text(status.log.last ?? " ").ds(DS.Text.xs, design: .mono).foregroundStyle(DS.fgSubtle)
                                .lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
            }
        } else {
            DSStatusLine(tone: .neutral, line: "Not a server",
                         detail: tunnel ? "An installation behind a Cloudflare Tunnel runs on one server." : "Use this Mac’s spare CPU and memory for your services.") {
                if !tunnel { DSButton("Use This Mac", variant: .primary, icon: .laptop) { setting = true } }
            }
        }
    }

    private func keepAwake(_ status: HostStatus) -> some View {
        Toggle("Keep awake", isOn: Binding(get: { status.keepAwake }, set: { on in Task { failure = await host.setKeepAwake(on); await host.refresh() } }))
            .toggleStyle(.dsLabeled)
            .ds(DS.Text.body)
            .foregroundStyle(DS.fgMuted)
            .fixedSize()
            .dsTooltip("While it serves, this Mac does not sleep when idle. Closing the lid still sleeps a laptop.")
    }

    private func resources(_ s: HostStatus) -> String {
        [s.cpus.map { "\($0) vCPU" }, s.memoryGB.map { "\($0) GB memory" }, s.diskGB.map { "\($0) GB disk" }].compactMap { $0 }.joined(separator: " · ")
    }

    private func run(_ on: Bool) async {
        busy = true
        defer { busy = false }
        failure = await host.setRunning(on)
        await host.refresh()
    }

    /// The server leaves the installation first: one that still runs services or holds volumes
    /// cannot, and then its VM stays too.
    private func remove() async {
        busy = true
        defer { busy = false }
        failure = nil
        if mine, let id = status?.nodeID {
            do {
                try await session.client.delete("/nodes/\(id.uuidString)")
            } catch let error as APIError where error.status == 404 {
                // Already removed from the installation.
            } catch {
                failure = homeMessage(error)
                confirmRemove = false
                return
            }
        }
        failure = await host.remove()
        confirmRemove = false
        guard failure == nil else { return }
        // The helper stops and deletes the VM on its own; unregistered before it is done, it would
        // be stopped with the VM still running.
        for _ in 0..<300 {
            await host.refresh()
            if host.status?.phase != .removing { break }
            try? await Task.sleep(for: .seconds(1))
        }
        if host.status?.phase == HostStatus.Phase.none {
            await host.unregister()
        } else if host.status?.phase == .failed {
            failure = host.status?.detail
        }
        await reload()
    }
}

/// The resources the VM may take, and the one button.
private struct MacUseThisMac: View {
    @Environment(Session.self) private var session
    @Environment(\.dsDialogClose) private var close
    let reload: () async -> Void
    @State private var name = HostClient.defaultNodeName
    @State private var cpus = max(2, HostClient.cores / 2)
    @State private var memory = min(16, max(4, HostClient.memoryGB / 4))
    @State private var disk = 100
    @State private var keepAwake = true
    @State private var busy = false
    @State private var failure: String?

    private var nameValid: Bool { !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") } }

    var body: some View {
        DSDialog(title: "Use this Mac as a server",
                 description: "A Linux VM takes this much of the Mac. The first time, Ubuntu is downloaded.") {
            VStack(alignment: .leading, spacing: 20) {
                DSField(label: "Name", error: !name.isEmpty && !nameValid ? "Lowercase letters, digits and dashes" : nil) {
                    DSTextField("", text: $name, mono: true, invalid: !name.isEmpty && !nameValid, onSubmit: go)
                }
                HStack(alignment: .top, spacing: 16) {
                    DSField(label: "CPU", hint: "of \(HostClient.cores)") {
                        DSStepper(label: "CPU", value: $cpus, range: 1...max(1, HostClient.cores)) { "\($0) vCPU" }
                    }
                    DSField(label: "Memory", hint: "of \(HostClient.memoryGB) GB") {
                        DSStepper(label: "Memory", value: $memory, range: 2...max(2, HostClient.memoryGB - 4)) { "\($0) GB" }
                    }
                }
                DSField(label: "Disk", hint: "Taken as it fills, up to this") {
                    DSSelect(selection: $disk, options: [50, 100, 200, 500, 1000].map { ($0, $0 >= 1000 ? "1 TB" : "\($0) GB") })
                }
                Toggle("Keep this Mac awake while it serves", isOn: $keepAwake).toggleStyle(.dsLabeled)
                    .ds(DS.Text.body).foregroundStyle(DS.fg)
                if let failure { DSProblemNote(summary: failure) }
            }
        } footer: {
            DSButton("Cancel", variant: .ghost) { close?() }.keyboardShortcut(.cancelAction)
            DSButton("Use This Mac", variant: .primary, loading: busy) { go() }
                .keyboardShortcut(.defaultAction)
                .disabled(!nameValid)
        }
    }

    private func go() {
        guard nameValid, !busy else { return }
        busy = true
        failure = nil
        Task {
            defer { busy = false }
            let host = HostClient.shared
            do {
                guard try host.register() else {
                    // macOS asks for the person's OK in Login Items; the section says so.
                    close?()
                    return
                }
            } catch {
                failure = "Servera Host could not be registered: \(error.localizedDescription)"
                return
            }
            await host.refresh()
            // Already on its way (an answer the section had not shown yet): nothing to ask again.
            if let phase = host.status?.phase, ![.none, .failed].contains(phase) {
                close?()
                return
            }
            // Setting up again after a failure keeps the server it made.
            var node: (id: UUID, name: String, command: String)?
            if let st = host.status, st.phase == .failed, let id = st.nodeID {
                struct Token: Decodable, Sendable { let joinCommand: String }
                do {
                    let t: Token = try await session.client.post("/nodes/\(id.uuidString)/token", body: [String: String]())
                    node = (id, st.nodeName ?? name, t.joinCommand)
                } catch let error as APIError where error.status == 404 {
                    // The server was removed from the installation meanwhile: a new one.
                } catch {
                    failure = homeMessage(error)
                    return
                }
            }
            if node == nil {
                struct Body: Encodable, Sendable { let name: String; let noPublicAddress: Bool }
                do {
                    let join: NodeJoin = try await session.client.post("/nodes", body: Body(name: name, noPublicAddress: true))
                    node = (join.node.id, join.node.name, join.joinCommand)
                } catch {
                    failure = homeMessage(error)
                    return
                }
            }
            guard var node else { return }
            // Installations before v0.1.0-rc.32 named no version, and the installer's default,
            // `latest`, names only a stable release (ADR 0088).
            if !node.command.contains(" --version "),
               let v: HomeVersionInfo = try? await session.client.get("/system/version"),
               v.current.wholeMatch(of: /v?\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?/) != nil {
                node.command += " --version v" + v.current.trimmingPrefix("v")
            }
            let setup = HostSetup(installationURL: session.installation.server.absoluteString, nodeID: node.id, nodeName: node.name,
                                  joinCommand: node.command, cpus: cpus, memoryGB: memory, diskGB: disk, keepAwake: keepAwake)
            if let error = await host.setUp(setup) {
                failure = error
                return
            }
            await host.refresh()
            await reload()
            close?()
        }
    }
}
