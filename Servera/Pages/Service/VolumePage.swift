import SwiftUI

/// A volume, by the word it is on: its usage, its backups, its settings.
struct VolumePage: View {
    let project: ProjectModel
    let item: CanvasService
    let volume: VolumeSummary
    let place: Place

    var body: some View {
        switch place.servicePlace {
        case .backups:
            BackupsOf(subject: BackupSubject(project, item, volume: volume)).id(volume.id)
        case .settings: VolumeSettings(project: project, item: item, volume: volume)
        default: VolumeUsagePage(project: project, item: item, volume: volume).id(volume.id)
        }
    }
}

/// A server a volume can stand on, as GET /nodes lists it.
struct VolumeServer: Decodable, Sendable, Identifiable, Equatable {
    struct Capacity: Decodable, Sendable, Equatable {
        let diskBytes: Double?
        let diskFree: Double?
    }
    let id: UUID
    let name: String
    let online: Bool?
    let schedulable: Bool?
    /// Reached from the internet; a server at home is not.
    let `public`: Bool?
    let capacity: Capacity?
    var lastSeenAt: Date?
}

// MARK: - Settings

/// Where a volume is mounted and on which server it stands; moving it, and deleting it.
private struct VolumeSettings: View {
    let project: ProjectModel
    let item: CanvasService
    let volume: VolumeSummary
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var type
    @State private var servers: [VolumeServer]?
    @State private var moving = false
    @State private var deleting = false

    var body: some View {
        let list = servers ?? [], here = list.first { $0.id == volume.nodeId }
        // The server moves a service with one volume only.
        let others = (item.volumes ?? []).count > 1 ? [] : list.filter { $0.id != volume.nodeId && $0.online == true && $0.schedulable != false }
        // A move copies the data: its deployment is on the new server already, and says each step.
        let move = item.deployment.flatMap { $0.status == .moving ? $0 : nil }
        let running = item.deployment?.status == .active || move != nil
        let admin = session.isWorkspaceAdmin
        Page {
            Groups {
                Pane {
                    Row("Mounted at") { Text(volume.mountPath ?? "").type(.body, mono: true).foregroundStyle(.fgMuted).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                    Row("Service", value: item.service.name) { route.open(service: item.id) }
                    Row("Server") {
                        HStack(spacing: 16) {
                            if let move {
                                Text(words(of: move, list)).type(.body).foregroundStyle(.warning).monospacedDigit().contentTransition(.numericText())
                            } else {
                                Text(here?.name ?? (volume.nodeId == nil ? "None yet" : "")).type(.body).foregroundStyle(.fgMuted).lineLimit(1)
                                if admin, !others.isEmpty { Button(volume.nodeId == nil ? "Choose…" : "Move…") { moving = true }.buttonStyle(.pill(.secondary, .small)) }
                            }
                        }
                    }
                }
                // A database keeps its data on it: the two are deleted together, in its own Settings.
                if admin, item.service.kind != "database" {
                    Pane {
                        if running, volume.nodeId != nil {
                            let large = type.isAccessibilitySize
                            let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 16))
                            layout {
                                Text("Delete Volume…").type(.body, .medium).foregroundStyle(.fgMuted).lineLimit(large ? 2 : 1)
                                if !large { Spacer(minLength: 0) }
                                Text("Stop \(item.service.name) first").type(.body).foregroundStyle(.fgMuted).lineLimit(large ? 3 : 1).truncationMode(.middle)
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, large ? 10 : 0)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: Size.row)
                            .accessibilityElement(children: .combine)
                        } else {
                            ActionRow("Delete Volume…", danger: true) { deleting = true }
                        }
                    }
                }
            }
        }
        .task { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(10)) } }
        .dialog(isPresented: $moving, size: .medium) { MoveVolumeDialog(project: project, item: item, stored: volume.nodeId != nil, from: here?.name, to: others) }
        .dialog(isPresented: $deleting, size: .small) { DeleteVolumeQuestion(project: project, item: item, volume: volume) }
    }

    private func load() async {
        if let fresh: [VolumeServer] = try? await project.client.get("/nodes") { servers = fresh } else if servers == nil { servers = [] }
    }

    private func words(of move: Deployment, _ list: [VolumeServer]) -> String {
        let to = list.first { $0.id == move.nodeId }?.name ?? "another server"
        return "Moving to \(to)" + (Self.copied(move.statusDetail).map { ", \(Int(($0 * 100).rounded()))%" } ?? "…")
    }

    /// How much of the data has been copied, read from "1.2 GB of 3.4 GB".
    static func copied(_ detail: String?) -> Double? {
        guard let m = (detail ?? "").firstMatch(of: /([\d.]+) (bytes|[KMGT]?B) of ([\d.]+) (bytes|[KMGT]?B)/), let done = Double(m.1), let total = Double(m.3) else { return nil }
        func unit(_ s: Substring) -> Double { ["KB": 1024, "MB": 1_048_576, "GB": 1_073_741_824, "TB": 1_099_511_627_776][String(s)] ?? 1 }
        return total > 0 ? min(1, done * unit(m.2) / (total * unit(m.4))) : nil
    }
}

private struct MoveVolumeDialog: View {
    let project: ProjectModel
    let item: CanvasService
    /// There is something to copy.
    let stored: Bool
    let from: String?
    let to: [VolumeServer]
    @State private var chosen: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts

    private struct Target: Encodable, Sendable { let nodeId: UUID }
    private struct Moved: Decodable, Sendable { let node: String; let deploymentId: String? }

    var body: some View {
        let target = to.first { $0.id == chosen } ?? to.first, name = item.service.name
        DialogFrame(stored ? "Move \(name)" : "Choose a Server") {
            VStack(alignment: .leading, spacing: 16) {
                FormField(stored ? "To" : "\(name) runs on") {
                    PickerButton(stored ? "To" : "Server", selection: Binding(get: { target?.id }, set: { chosen = $0 }), options: to.map { ($0.id, $0.public == false ? "\($0.name) (behind a router)" : $0.name) }, asField: true)
                }
                Text((stored ? "\(name) stops while its volume is copied and checked, then starts on \(target?.name ?? "it"). The old copy stays on \(from ?? "its server")." : "It starts there when it is deployed.")
                    + (target?.public == false ? " While \(target!.name) is off, \(name) is down." : ""))
                    .type(.body).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton(stored ? "Move" : "Choose", .primary) {
                guard let target else { return }
                let moved: Moved = try await project.client.call("POST", "/services/\(item.id.uuidString)/move", query: project.query, body: Target(nodeId: target.id))
                await project.loadServices()
                dismiss()
                if moved.deploymentId == nil { toasts.show("\(name) is on \(moved.node)") }
            }
            .disabled(target == nil)
            .keyboardShortcut(.defaultAction)
        }
    }
}

private struct DeleteVolumeQuestion: View {
    let project: ProjectModel
    let item: CanvasService
    let volume: VolumeSummary
    @State private var back: WayBack = .unknown
    @Environment(InstallationModel.self) private var installation
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let name = volume.name ?? "the volume"
        QuestionFrame("Delete \(name)?", text: "\(volume.nodeId == nil ? "Nothing is stored on it yet." : "\(item.service.name) starts without what it stored at \(volume.mountPath ?? "its path").") \(back.words)", action: "Delete", typing: back == .none ? name : nil) {
            guard let id = volume.id else { return }
            try await installation.deleting(id) {
                try await project.client.send("DELETE", "/services/\(item.id.uuidString)/volumes/\(id.uuidString)", query: project.query)
            }
            dismiss()
            route.settle { $0.leaveService() }
            installation.sayDeleted(id, name: name, keeps: back != .none, toasts: toasts)
            await project.loadServices()
        }
        .task { back = await installation.wayBack() }
    }
}
