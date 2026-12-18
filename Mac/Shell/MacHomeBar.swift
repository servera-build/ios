import SwiftUI

/// The home pages' places (HomeBar.tsx): Projects, Servers (the administrator's), Agents, Settings.
enum MacHomeTab: Hashable {
    case projects, servers, agents, settings
}

/// HomeBar.tsx: the bar of every page outside a project. Two rows, as the dashboard has them: the
/// toolbar (the logo, the workspace, search, status, account) and the tabs for the places. The
/// window's buttons sit in its first row, at its left.
struct MacHomeBar: View {
    let installation: Installation
    @Binding var tab: MacHomeTab
    let projects: [ProjectSummary]?
    let workspaceCounts: [UUID: Int]?
    var updateNote: String?
    let actions: MacShellActions
    @Environment(Session.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                MacLogoButton { tab = .projects }
                    .padding(.leading, -6)
                MacBarDivider().padding(.horizontal, 8)
                MacWorkspaceSwitcher(installation: installation, counts: workspaceCounts, actions: actions)
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    MacSearchButton(action: actions.search)
                    MacHealthButton(installation: installation, projects: projects, openProject: actions.openProject,
                                    openNode: actions.openNode)
                    MacAccountMenu(installation: installation, compact: true, side: .bottom, actions: actions)
                }
            }
            .frame(height: 56)
            DSUnderlineTabs(selection: $tab, options: tabs, size: DS.Text.lead, height: 44, spacing: 24,
                            dot: { $0 == .settings && updateNote != nil ? DS.change : nil },
                            aiDot: { $0 == .agents })
        }
        .macPageColumn()
        .macWindowDragArea()
        // bg-bg-subtle/85 over the page: nothing scrolls under the Mac's bar, so no blur is needed.
        .background(DS.bgSubtle.opacity(0.85))
        .background(DS.bg)
        .dsHairline(.bottom)
    }

    private var tabs: [(value: MacHomeTab, title: String)] {
        var list: [(value: MacHomeTab, title: String)] = [(.projects, "Projects")]
        if session.isAdmin { list.append((.servers, "Servers")) }
        list.append((.agents, "Agents"))
        list.append((.settings, "Settings"))
        return list
    }
}

/// What the window's bars can ask of the main view.
struct MacShellActions {
    var search: () -> Void = {}
    var shortcuts: () -> Void = {}
    var settings: (SetPane?) -> Void = { _ in }
    var newProject: () -> Void = {}
    var newWorkspace: () -> Void = {}
    var connectAnother: () -> Void = {}
    var signOut: () -> Void = {}
    var openProject: (UUID, UUID?) -> Void = { _, _ in }
    var openNode: (UUID) -> Void = { _ in }
    var home: () -> Void = {}
}

// MARK: - Workspace switcher

/// WorkspaceSwitcher.tsx: the workspace's name in the bar, its menu to switch, make one, or open
/// its settings.
struct MacWorkspaceSwitcher: View {
    let installation: Installation
    let counts: [UUID: Int]?
    let actions: MacShellActions
    @Environment(Session.self) private var session
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        let current = session.workspace
        Button { open.toggle() } label: {
            HStack(spacing: 10) {
                if let current, current.logo != nil {
                    MacWorkspaceLogo(address: current.logo, installation: installation, side: 24)
                }
                Text(current?.name ?? "Servera")
                    .ds(DS.Text.subtitle, .semibold, leading: .none)
                    .foregroundStyle(DS.fg)
                    .lineLimit(1)
                    .frame(maxWidth: 240, alignment: .leading)
                    .padding(.leading, current?.logo == nil ? 4 : 0)
                if !session.invitations.isEmpty { Circle().fill(DS.accent).frame(width: 6, height: 6) }
                DSIcon(.chevronsUpDown, size: 14).foregroundStyle(DS.fgSubtle)
            }
            .padding(.leading, 6).padding(.trailing, 8)
            .frame(height: 36)
            .fixedSize()
            .background(hovering || open ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Workspace: \(current?.name ?? "none")")
        .modifier(DSPresent(id: "workspaces", isPresented: $open,
                            kind: .attached(side: .bottom, align: .start, offset: 8, modal: true), anchored: true,
                            content: AnyView(MacWorkspaceMenu(installation: installation, counts: counts, actions: actions,
                                                              close: { open = false }).environment(session))))
        .padding(.leading, -6)
    }
}

private struct MacWorkspaceMenu: View {
    let installation: Installation
    let counts: [UUID: Int]?
    let actions: MacShellActions
    let close: () -> Void
    @Environment(Session.self) private var session

    var body: some View {
        let anyLogo = session.workspaces.contains { $0.logo != nil }
        VStack(alignment: .leading, spacing: 0) {
            if !session.workspaces.isEmpty {
                Text("Workspaces").ds(DS.Text.caption, .medium).foregroundStyle(DS.fgSubtle)
                    .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 8)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(session.workspaces) { w in
                            MacWorkspaceRow {
                                session.workspaceID = w.id
                                close()
                            } content: {
                                if w.logo != nil {
                                    MacWorkspaceLogo(address: w.logo, installation: installation, side: 36)
                                } else if anyLogo {
                                    Color.clear.frame(width: 36, height: 36)
                                }
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(w.name).ds(DS.Text.lead, .medium).foregroundStyle(DS.fg).lineLimit(1)
                                    let n = counts?[w.id] ?? 0
                                    Text(counts == nil ? " " : "\(n) \(n == 1 ? "project" : "projects")")
                                        .ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                                }
                                Spacer(minLength: 0)
                                if w.id == session.workspace?.id { DSIcon(.check, size: 16).foregroundStyle(DS.fg) }
                            }
                        }
                    }
                }
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: true)
            }
            DS.border.frame(height: 1).padding(.horizontal, 8).padding(.vertical, 8)
            if session.isAdmin {
                MacWorkspaceRow(action: { close(); actions.newWorkspace() }) {
                    DSIcon(.plus, size: 16).foregroundStyle(DS.fgMuted).frame(width: 36, height: 36)
                    Text("New Workspace").ds(DS.Text.lead, .medium).foregroundStyle(DS.fg)
                    Spacer(minLength: 0)
                }
            }
            MacWorkspaceRow(action: { close(); actions.settings(session.isWorkspaceAdmin ? .workspace : .members) }) {
                DSIcon(.settings2, size: 16).foregroundStyle(DS.fgMuted).frame(width: 36, height: 36)
                Text("Workspace Settings").ds(DS.Text.lead, .medium).foregroundStyle(DS.fg)
                Spacer(minLength: 0)
            }
        }
        .padding(8)
        .frame(width: 320)
        .dsMaterial(radius: DS.Radius.panel)
        .onExitCommand(perform: close)
    }
}

private struct MacWorkspaceRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) { content }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(minHeight: 52)
                .background(hovering ? DS.surface3.opacity(0.8) : .clear, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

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
            .frame(width: 240, height: 32)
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
            .frame(height: 32)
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

// MARK: - Account

/// AccountMenu: who is signed in, the appearance, the shortcuts, Sign Out; on the Mac also
/// Settings (⌘,) and the other installations this Mac is paired with.
struct MacAccountMenu: View {
    let installation: Installation
    var compact = true
    var side: DSSide = .bottom
    let actions: MacShellActions
    @Environment(AppModel.self) private var model
    @State private var open = false
    @State private var hovering = false
    @State private var appearance = MacAppearance.current

    private var name: String { installation.userName.isEmpty ? installation.userEmail : installation.userName }
    private var initials: String {
        name.split(whereSeparator: { " @.".contains($0) }).prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
    }

    var body: some View {
        Button { open.toggle() } label: {
            Text(initials.isEmpty ? "?" : initials)
                .ds(DS.Text.micro, .semibold, leading: .none)
                .foregroundStyle(DS.bg)
                .frame(width: 28, height: 28)
                .background(DS.fg, in: .circle)
                .frame(width: 36, height: 36)
                .background(hovering || open ? DS.surface2 : .clear, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .dsTooltip(compact ? name : nil, side: side == .bottom ? .bottom : .trailing)
        .accessibilityLabel("Account and appearance")
        .dsMenu(isPresented: $open, side: side, align: side == .bottom ? .end : .end, minWidth: 224, entries: entries)
    }

    private var entries: [DSMenuEntry] {
        var list: [DSMenuEntry] = [.label("Appearance")]
        for (a, icon) in [(MacAppearance.light, DSIcons.sun), (.dark, .moon), (.automatic, .monitor)] {
            list.append(.item(DSMenuItem(a.title, icon: icon, checked: appearance == a) {
                MacAppearance.current = a
                appearance = a
            }))
        }
        list.append(.separator("a"))
        list.append(.item(DSMenuItem("Settings", icon: .settings, shortcut: "⌘,") { actions.settings(nil) }))
        list.append(.item(DSMenuItem("Keyboard Shortcuts", icon: .keyboard, shortcut: "⌘/") { actions.shortcuts() }))
        list.append(.separator("b"))
        list.append(.label(installation.title))
        for other in model.installations where other.id != installation.id {
            list.append(.item(DSMenuItem(other.title, icon: .arrowRight) { model.select(other.id) }))
        }
        list.append(.item(DSMenuItem("Connect Another Installation…", icon: .plus) { actions.connectAnother() }))
        list.append(.separator("c"))
        list.append(.item(DSMenuItem(installation.isDemo ? "Leave Demo" : "Sign Out", icon: .logOut) { actions.signOut() }))
        return list
    }
}
