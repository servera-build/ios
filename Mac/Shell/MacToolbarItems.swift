import SwiftUI

// MARK: - Search

/// The bar's search field: a quiet field with ⌘K, opening the palette.
struct MacSearchButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                DSIcon(.search, size: 14)
                Text("Search").ds(DS.Text.body, leading: .none)
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    DSKbd("⌘")
                    DSKbd("K")
                }
            }
            .foregroundStyle(hovering ? DS.fgMuted : DS.fgSubtle)
            .padding(.leading, 12).padding(.trailing, 6)
            .frame(width: 240, height: 28)
            .background(hovering ? DS.surface2 : DS.surface2.opacity(0.7), in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Search projects and services")
    }
}

// MARK: - Status

/// HealthButton: one status for the whole installation, its issues on click.
struct MacHealthButton: View {
    let installation: Installation
    let projects: [ProjectSummary]?
    let openProject: (UUID, UUID?) -> Void
    let openNode: (UUID) -> Void
    @Environment(Session.self) private var session
    @Environment(LiveChanges.self) private var live
    @State private var nodes: [HomeNodeGlance]?
    @State private var open = false
    @State private var hovering = false

    private var failing: [ProjectSummary] { (projects ?? []).filter { $0.failing > 0 } }
    private var offline: [HomeNodeGlance] { (nodes ?? []).filter { $0.online == false } }
    private var loading: Bool { projects == nil || (session.isAdmin && nodes == nil) }

    var body: some View {
        let issues = failing.count + offline.count
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(loading ? DS.fgSubtle : issues > 0 ? DS.danger : DS.success)
                    .frame(width: 8, height: 8)
                    .background(Circle().fill(loading ? .clear : issues > 0 ? DS.dangerSoft : DS.successSoft).padding(-3))
                Text(loading ? "Status" : issues > 0 ? "\(issues) \(issues == 1 ? "issue" : "issues")" : "Operational")
                    .ds(DS.Text.body, .medium, leading: .none)
            }
            .foregroundStyle(hovering || open ? DS.fg : DS.fgMuted)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(hovering || open ? DS.surface2 : .clear, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(issues > 0 ? "\(issues) issues" : "Status: operational")
        .dsPopover(isPresented: $open, side: .bottom, align: .end, width: 340) {
            if issues == 0 {
                VStack(spacing: 0) {
                    DSIcon(.circleCheck, size: 28).foregroundStyle(DS.success)
                    Text("All systems operational").ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg).padding(.top, 10)
                    Text("\(projects?.count ?? 0) projects · \(nodes?.count ?? 0) \(nodes?.count == 1 ? "server" : "servers") online")
                        .ds(DS.Text.caption).foregroundStyle(DS.fgMuted).padding(.top, 4)
                }
                .padding(.horizontal, 24).padding(.vertical, 28)
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !failing.isEmpty {
                            issueGroup("Projects") {
                                ForEach(failing) { p in failingProject(p) }
                            }
                        }
                        if !offline.isEmpty {
                            issueGroup("Servers") {
                                ForEach(offline) { n in
                                    MacPopoverRow(action: { open = false; openNode(n.id) }) {
                                        DSIcon(.server, size: 16).foregroundStyle(DS.fgMuted)
                                        Text(n.name).ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
                                        Spacer(minLength: 0)
                                        Text("Offline").ds(DS.Text.caption).foregroundStyle(DS.danger)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task {
            #if DEBUG
            try? await Task.sleep(for: .seconds(2))
            if UserDefaults.standard.string(forKey: "macOpenPanel") == "status" { open = true }
            #endif
        }
        .task(id: session.isAdmin) {
            guard session.isAdmin else { nodes = []; return }
            while !Task.isCancelled {
                if let list: [HomeNodeGlance] = try? await installation.client().get("/nodes") { nodes = list }
                await LiveChanges.wait(live, seconds: 30)
            }
        }
    }

    private func issueGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).ds(DS.Text.micro, .semibold).foregroundStyle(DS.fgSubtle)
                .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 4)
            content()
        }
        .padding(.horizontal, 6).padding(.bottom, 4)
    }

    private func failingProject(_ p: ProjectSummary) -> some View {
        let broken = (p.preview ?? []).filter { $0.status == "failed" || $0.status == "crashed" }
        return VStack(alignment: .leading, spacing: 4) {
            Button { open = false; openProject(p.id, nil) } label: {
                Text(p.name).ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
            }
            .buttonStyle(.plain)
            ForEach(broken) { s in
                MacFailingService(name: s.name, status: s.status ?? "") { open = false; openProject(p.id, s.id) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

private struct MacFailingService: View {
    let name: String
    let status: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle().fill(DS.danger).frame(width: 6, height: 6)
                Text(name).ds(DS.Text.caption).lineLimit(1)
                Spacer(minLength: 0)
                Text(status).ds(DS.Text.caption).foregroundStyle(DS.danger)
                DSIcon(.arrowRight, size: 12)
            }
            .foregroundStyle(hovering ? DS.fg : DS.fgMuted)
            .padding(.vertical, 2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A row in a popover: rounded, surface-2 on hover.
struct MacPopoverRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) { content }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(hovering ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

