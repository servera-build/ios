import SwiftUI

/// The main window's places (the dashboard's Projects, Servers, Agents, Settings).
enum MacHomeTab: Hashable {
    case projects, servers, agents, thisMac, settings
}

/// What the window's sidebar and toolbar can ask of the main view.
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

/// The sidebar, a Mac sidebar in the dashboard's visual language: the workspace on top in the rows'
/// own inset, the places, the favourite projects and the rest, the account at the foot. Rows are the
/// dashboard's side list (32 points, a 16-point icon at 1.75 in one fixed frame), and the place in
/// view has its selected style, not the system's accent.
struct MacSidebar: View {
    let installation: Installation
    let projects: [ProjectSummary]?
    let counts: [UUID: Int]?
    @Binding var selection: MacNav?
    var updateAvailable = false
    let actions: MacShellActions
    let toggleStar: (ProjectSummary) -> Void
    @Environment(Session.self) private var session
    @Environment(\.openWindow) private var openWindow

    private var sorted: [ProjectSummary] {
        (projects ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @State private var home = MacHome.shared

    /// Where Back in Settings returns to: the place in view before Settings.
    @State private var back: MacNav = .projects

    var body: some View {
        VStack(spacing: 0) {
            if selection == .settings {
                settings
            } else {
                places
            }
            MacAccountRow(installation: installation, actions: actions)
                .padding(.horizontal, 10).padding(.vertical, 10)
                .dsHairline(.top)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        // The dashboard's chrome colour (bg-subtle), solid: not the system's material, which
        // shifts with the wallpaper.
        .background(DS.bgSubtle.ignoresSafeArea())
        .onChange(of: selection) { old, new in
            if new == .settings, let old, old != .settings { back = old }
        }
    }

    /// In Settings the sidebar is Settings' own list, under a row back to where you were.
    @ViewBuilder
    private var settings: some View {
        MacSidebarRow(selected: false, action: { selection = back }) {
            DSIcon(.chevronLeft, size: 16, stroke: 1.75).foregroundStyle(DS.fgSubtle)
            Text("Back").ds(DS.Text.body, .medium, leading: .none).foregroundStyle(DS.fg)
            Spacer(minLength: 4)
        }
        .keyboardShortcut("[", modifiers: .command)
        .help("Back (⌘[)")
        .accessibilityIdentifier("settings-back")
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 12)
        ScrollView {
            MacSettingsNav().padding(.horizontal, 10).padding(.bottom, 16)
        }
        .scrollIndicators(.never)
    }

    @ViewBuilder
    private var places: some View {
        MacWorkspaceRow(installation: installation, counts: counts, actions: actions)
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 12)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(spacing: 2) {
                    place(.projects, "Projects", .layoutGrid, trailing: projects.map { "\($0.count)" })
                    if session.isAdmin {
                        place(.servers, "Servers", .server, also: { if case .node = $0 { true } else { false } })
                    }
                    place(.agents, "Agents", .bot, ai: true)
                    if installation.local == nil { place(.settings, "Settings", .settings, dot: updateAvailable) }
                }
                let favorites = sorted.filter { $0.favorite == true }
                if !favorites.isEmpty {
                    VStack(spacing: 2) {
                        DSSideNavHeading("Favorites")
                        ForEach(favorites) { projectRow($0) }
                    }
                }
                let rest = sorted.filter { $0.favorite != true }
                VStack(spacing: 2) {
                    HStack(spacing: 0) {
                        DSSideNavHeading("All Projects")
                        MacSidebarAdd(action: actions.newProject)
                    }
                    ForEach(rest) { projectRow($0) }
                    if projects != nil && rest.isEmpty && favorites.isEmpty {
                        Text("No projects yet").ds(DS.Text.body).foregroundStyle(DS.fgSubtle)
                            .padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading).frame(height: 32)
                    }
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 16)
        }
        .scrollIndicators(.never)
        if installation.local != nil {
            VStack(spacing: 2) {
                place(.thisMac, "This Mac", .laptop, running: home.running)
                place(.settings, "Settings", .settings, dot: updateAvailable)
            }
            .padding(.horizontal, 10).padding(.vertical, 10)
        }
    }

    private func place(_ nav: MacNav, _ title: String, _ icon: DSIcons, trailing: String? = nil, ai: Bool = false,
                       dot: Bool = false, running: Bool? = nil, also: (MacNav) -> Bool = { _ in false }) -> some View {
        let on = selection == nav || selection.map(also) == true
        return MacSidebarRow(selected: on, action: { selection = nav }) {
            DSIcon(icon, size: 16, stroke: 1.75).foregroundStyle(on ? DS.fg : DS.fgSubtle)
            Text(title).ds(DS.Text.body, on ? .medium : .regular, leading: .none).foregroundStyle(on ? DS.fg : DS.fgMuted)
            if ai { DSAIDot() }
            if dot { Circle().fill(DS.change).frame(width: 6, height: 6) }
            Spacer(minLength: 4)
            if let running { Circle().fill(running ? DS.success : DS.fgSubtle).frame(width: 6, height: 6) }
            if let trailing {
                Text(trailing).ds(DS.Text.caption, leading: .none).monospacedDigit().foregroundStyle(DS.fgSubtle)
            }
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier("sidebar-\(title.lowercased())")
    }

    private func projectRow(_ project: ProjectSummary) -> some View {
        let on = selection == .project(project.id)
        return MacSidebarRow(selected: on, action: { selection = .project(project.id) }) {
            MacSidebarProjectMark(address: project.logo, installation: installation, selected: on)
            Text(project.name).ds(DS.Text.body, on ? .medium : .regular, leading: .none)
                .foregroundStyle(on ? DS.fg : DS.fgMuted).lineLimit(1)
            Spacer(minLength: 4)
            if project.failing > 0 {
                Circle().fill(DS.danger).frame(width: 6, height: 6).hoverTip("\(project.failing) failing")
            } else if project.deploying > 0 {
                DSStatusDot(tone: .warning, busy: true, size: 6).hoverTip("Deploying")
            }
        }
        .contextMenu {
            Button("Open in New Window") {
                openWindow(id: "project", value: MacProjectRef(installationID: installation.id, projectID: project.id))
            }
            Button(project.favorite == true ? "Remove from Favorites" : "Add to Favorites") { toggleStar(project) }
            Divider()
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Destination(installationID: installation.id, projectID: project.id).url.absoluteString,
                                               forType: .string)
            }
        }
        .accessibilityLabel(project.name)
    }
}

/// Shows or hides the sidebar: the panel mark, bare, as the dashboard's icon buttons are, with a
/// soft surface under the pointer. ⌃⌘S does the same from the View menu.
struct MacSidebarToggle: View {
    @Binding var columns: NavigationSplitViewVisibility
    @State private var hovering = false

    private var hidden: Bool { columns == .detailOnly }

    var body: some View {
        Button {
            // The button moves with the sidebar, out from under the pointer: no hover is left on it.
            hovering = false
            withAnimation(.snappy(duration: 0.25)) { columns = hidden ? .all : .detailOnly }
        } label: {
            DSIcon(.panelLeft, size: 16, stroke: 1.75)
                .foregroundStyle(hovering ? DS.fg : DS.fgSubtle)
                .frame(width: 28, height: 28)
                .background(hovering ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: hovering)
        .help(hidden ? "Show Sidebar (⌃⌘S)" : "Hide Sidebar (⌃⌘S)")
        .accessibilityLabel(hidden ? "Show Sidebar" : "Hide Sidebar")
        .accessibilityIdentifier("sidebar-toggle")
    }
}

/// A sidebar row: the dashboard's side-list item (h-8, px-2.5, gap 2.5, rounded-control). The place
/// in view is raised as the dashboard's chosen segment is (--segment, a one-point shadow and a
/// half-point ring), which reads on the sidebar's glass in both appearances; the pointer brings a
/// soft surface-2.
struct MacSidebarRow<Content: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) { content }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                            .fill(DS.segment)
                            .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
                            .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).strokeBorder(DS.border, lineWidth: 0.5))
                    } else if hovering {
                        RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.fg.opacity(0.05))
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: hovering)
        .animation(.dsHover, value: selected)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// A project's mark in the sidebar, bare in the icon frame: its logo, or the Servera mark's outline.
private struct MacSidebarProjectMark: View {
    let address: String?
    let installation: Installation
    let selected: Bool
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: 16, height: 16)
                    .clipShape(.rect(cornerRadius: DS.Radius.sm, style: .continuous))
            } else {
                MarkOutline()
                    .stroke(selected ? DS.fg : DS.fgSubtle, style: StrokeStyle(lineWidth: 1.75 * 16 / 24, lineJoin: .round))
                    .frame(width: 15, height: 15)
                    .frame(width: 16, height: 16)
            }
        }
        .task(id: address) {
            guard let address, !address.isEmpty else { image = nil; return }
            if let data = try? await installation.client().data(at: address) { image = NSImage(data: data) }
        }
    }
}

/// The section's +: a 24-point button whose glyph lines up with the counts above it.
private struct MacSidebarAdd: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            DSIcon(.plus, size: 14)
                .foregroundStyle(hovering ? DS.fg : DS.fgSubtle)
                .frame(width: 24, height: 24)
                .background(hovering ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.trailing, 5)
        .padding(.bottom, 6)
        .help("New Project (⇧⌘N)")
        .accessibilityLabel("New Project")
    }
}

// MARK: - Workspace

/// The workspace, as the first row: its logo or the mark in the icon frame, its name, and the
/// chevrons where the rows have their counts; a native menu to switch, make one or open its settings.
private struct MacWorkspaceRow: View {
    let installation: Installation
    let counts: [UUID: Int]?
    let actions: MacShellActions
    @Environment(Session.self) private var session
    @State private var hovering = false

    var body: some View {
        Menu {
            if !session.invitations.isEmpty {
                Section("Invitations") {
                    ForEach(session.invitations) { invitation in
                        Button("\(invitation.workspace ?? "A workspace")…") { actions.settings(.members) }
                    }
                }
            }
            Section("Workspaces") {
                ForEach(session.workspaces) { w in
                    Toggle(isOn: Binding(get: { w.id == session.workspace?.id }, set: { if $0 { session.workspaceID = w.id } })) {
                        let n = counts?[w.id] ?? 0
                        Text(w.name)
                        Text(counts == nil ? "" : "\(n) \(n == 1 ? "project" : "projects")")
                    }
                }
            }
            Divider()
            if session.isAdmin {
                Button("New Workspace…", systemImage: "plus", action: actions.newWorkspace)
            }
            Button("Workspace Settings", systemImage: "slider.horizontal.3") {
                actions.settings(session.isWorkspaceAdmin ? .workspace : .members)
            }
        } label: {
            HStack(spacing: 10) {
                Group {
                    if session.workspace?.logo != nil {
                        MacWorkspaceLogo(address: session.workspace?.logo, installation: installation, side: 16)
                    } else {
                        Mark(motion: .still).foregroundStyle(DS.fg).frame(width: 16, height: 16)
                    }
                }
                .frame(width: 16, height: 16)
                Text(session.workspace?.name ?? "Servera").ds(DS.Text.body, .medium, leading: .none).foregroundStyle(DS.fg).lineLimit(1)
                if !session.invitations.isEmpty { Circle().fill(DS.accent).frame(width: 6, height: 6) }
                Spacer(minLength: 4)
                DSIcon(.chevronsUpDown, size: 14).foregroundStyle(DS.fgSubtle)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(hovering ? DS.surface2.opacity(0.6) : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .contentShape(.rect)
        }
        .menuStyle(.button).toggleStyle(.automatic)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { hovering = $0 }
        .accessibilityLabel("Workspace: \(session.workspace?.name ?? "none")")
    }
}

/// A workspace's logo, when it has one.
struct MacWorkspaceLogo: View {
    let address: String?
    let installation: Installation
    var side: CGFloat = 24
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: side, height: side)
                    .clipShape(.rect(cornerRadius: side >= 36 ? DS.Radius.control : DS.Radius.sm, style: .continuous))
            }
        }
        .task(id: address) {
            guard let address, !address.isEmpty else { image = nil; return }
            if let data = try? await installation.client().data(at: address) { image = NSImage(data: data) }
        }
    }
}

// MARK: - Account

/// The account's mark: its picture filling the circle (ADR 0084), or the initials on the
/// foreground's circle as the dashboard's account menu draws them.
private struct MacAccountMark: View {
    let initials: String
    let size: CGFloat
    @Environment(Session.self) private var session: Session?
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image, session?.user?.avatar != nil {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: size, height: size)
                    .background(DS.surface3)
                    .clipShape(.circle)
            } else {
                Text(initials.isEmpty ? "?" : initials)
                    .ds(DS.Text.micro, .semibold, leading: .none)
                    .foregroundStyle(DS.bg)
                    .frame(width: size, height: size)
                    .background(DS.fg, in: .circle)
            }
        }
        .task(id: session?.user?.avatar) {
            guard let address = session?.user?.avatar, let client = session?.client else { image = nil; return }
            image = await AvatarImages.image(address, client: client)
        }
    }
}

/// Who is signed in, at the foot: the dashboard's initials circle and the name, a native menu with
/// the appearance, Settings, the shortcuts, the other installations and Sign Out.
struct MacAccountRow: View {
    let installation: Installation
    let actions: MacShellActions
    /// The avatar alone, at the foot of a project's rail (AccountMenu compact).
    var compact = false
    @Environment(AppModel.self) private var model
    @State private var hovering = false
    @State private var appearance = MacAppearance.current

    private var name: String { installation.userName.isEmpty ? installation.userEmail : installation.userName }
    private var initials: String {
        name.split(whereSeparator: { " @.".contains($0) }).prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
    }

    var body: some View {
        Menu {
            Section("\(name) · \(installation.title)") {
                Picker("Appearance", selection: Binding(get: { appearance }, set: { appearance = $0; MacAppearance.current = $0 })) {
                    Text("Light").tag(MacAppearance.light)
                    Text("Dark").tag(MacAppearance.dark)
                    Text("Automatic").tag(MacAppearance.automatic)
                }
                .pickerStyle(.inline)
            }
            Divider()
            Button("Settings") { actions.settings(nil) }.keyboardShortcut(",")
            Button("Keyboard Shortcuts", action: actions.shortcuts).keyboardShortcut("/")
            Divider()
            ForEach(model.installations.filter { $0.id != installation.id }) { other in
                Button(other.title) { model.select(other.id) }
            }
            Button("Connect Another Installation…", action: actions.connectAnother)
            Divider()
            Button(installation.isDemo ? "Leave Demo" : "Sign Out…", role: .destructive, action: actions.signOut)
        } label: {
            if compact {
                MacAccountMark(initials: initials, size: 28)
                    .frame(width: 40, height: 40)
                    .background(hovering ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                    .contentShape(.rect)
            } else {
            HStack(spacing: 10) {
                MacAccountMark(initials: initials, size: 24)
                    .padding(.horizontal, -4)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).ds(DS.Text.body, .medium, leading: .tight).foregroundStyle(DS.fg).lineLimit(1)
                    Text(installation.title).ds(DS.Text.micro, leading: .tight).foregroundStyle(DS.fgSubtle).lineLimit(1)
                }
                Spacer(minLength: 4)
                DSIcon(.chevronsUpDown, size: 14).foregroundStyle(DS.fgSubtle)
            }
            .padding(.horizontal, 10)
            .frame(height: 40)
            .background(hovering ? DS.surface2.opacity(0.6) : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .contentShape(.rect)
            }
        }
        .menuStyle(.button).toggleStyle(.automatic)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { hovering = $0 }
        .accessibilityLabel("Account and appearance")
    }
}
