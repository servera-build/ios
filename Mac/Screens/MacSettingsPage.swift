import SwiftUI

/// What Settings shows: one of the dashboard's panes, or one of this Mac's own.
enum MacSettingsItem: Hashable {
    case pane(SetPane)
    case mac(MacPane)
}

/// This Mac's own settings, each a page of its own under "This Mac".
enum MacPane: String, CaseIterable {
    case notifications, appearance, installations

    var title: String { rawValue.capitalized }

    var summary: String {
        switch self {
        case .notifications: "What this Mac shows, sealed so only it can read them, even while Servera is closed."
        case .appearance: "How Servera looks on this Mac."
        case .installations: "The installations this Mac is signed in to."
        }
    }

    var icon: DSIcons {
        switch self {
        case .notifications: .bell
        case .appearance: .sun
        case .installations: .server
        }
    }
}

/// The pane a screen, a link or a menu asked Settings to open on.
@MainActor
@Observable
final class MacSettingsState {
    static let shared = MacSettingsState()
    var pane: MacSettingsItem?
    /// Bumped to ask the main window in front to show Settings.
    var openRequest = 0

    /// Shows Settings in the main window in front, on a pane if one is given.
    /// The pane in view: the one chosen, else the first the session may see.
    func current(in session: Session) -> MacSettingsItem {
        pane ?? SetPane.onWeb(in: session).first.map(MacSettingsItem.pane) ?? .mac(.notifications)
    }

    func open(_ item: MacSettingsItem? = nil) {
        if let item { pane = item }
        NSApp.activate()
        MacActive.shared.ensureMain()
        openRequest += 1
    }
}

extension SetPane {
    /// The dashboard's icon for the pane (SettingsPage.tsx).
    var dsIcon: DSIcons {
        switch self {
        case .workspace: .layoutGrid
        case .members: .users
        case .registries: .package
        case .audit: .scrollText
        case .backups: .archive
        case .signin: .logIn
        case .github: .gitBranch
        case .cloudflare: .cloud
        case .notifications: .bell
        case .updates: .circleArrowUp
        case .account: .userRound
        case .phone: .bell
        case .cli: .keyboard
        case .tokens: .keyRound
        }
    }

    /// The panes the dashboard's Settings has (the phone's notifications and the CLI's sign-in
    /// page are not among them).
    @MainActor static func onWeb(in session: Session) -> [SetPane] {
        visible(in: session).filter { $0 != .phone && $0 != .cli }
    }
}

/// SettingsPage.tsx, as a page in the main window: the selected pane under its header. Its list
/// is the window's sidebar while Settings shows (MacSettingsNav).
struct MacSettingsPage: View {
    @Environment(Session.self) private var session
    @State private var state = MacSettingsState.shared

    private var current: MacSettingsItem { state.current(in: session) }

    var body: some View {
        ScrollView {
            pane.frame(maxWidth: 780, alignment: .leading).dsPageLeading()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 32).padding(.bottom, 96)
                .macPageColumn()
        }
        .background(DS.bg)
        // The panes name themselves in their header; the window's title is the place.
        .navigationTitle("Settings")
    }

    @ViewBuilder
    private var pane: some View {
        switch current {
        case .pane(let p):
            VStack(alignment: .leading, spacing: 0) {
                DSPageHeader(title: p.heading, summary: p.summary, level: 2)
                SetPaneView(pane: p)
                    .id(p)
            }
            .id(p)
            .transition(.opacity)
        case .mac(let p):
            VStack(alignment: .leading, spacing: 0) {
                DSPageHeader(title: p.title, summary: p.summary, level: 2)
                switch p {
                case .notifications: MacNotificationsSettings()
                case .appearance: MacAppearanceSettings()
                case .installations: MacInstallationsSettings()
                }
            }
            .id(p)
            .transition(.opacity)
        }
    }
}

/// Settings' list, as the window's sidebar shows it while Settings is in view: grouped by whose
/// settings they are, this Mac's own last, in the sidebar's own rows.
struct MacSettingsNav: View {
    @Environment(Session.self) private var session
    @State private var state = MacSettingsState.shared

    var body: some View {
        let panes = SetPane.onWeb(in: session)
        let current = state.current(in: session)
        VStack(alignment: .leading, spacing: 24) {
            ForEach(SetPane.Group.allCases, id: \.self) { group in
                let items = panes.filter { $0.group == group }
                if !items.isEmpty {
                    VStack(spacing: 2) {
                        DSSideNavHeading(group.rawValue)
                        ForEach(items) { p in row(p.title, p.dsIcon, .pane(p), current: current) }
                    }
                }
            }
            VStack(spacing: 2) {
                DSSideNavHeading("This Mac")
                ForEach(MacPane.allCases, id: \.self) { p in row(p.title, p.icon, .mac(p), current: current) }
            }
        }
    }

    private func row(_ title: String, _ icon: DSIcons, _ item: MacSettingsItem, current: MacSettingsItem) -> some View {
        let on = current == item
        return MacSidebarRow(selected: on, action: { state.pane = item }) {
            DSIcon(icon, size: 16, stroke: 1.75).foregroundStyle(on ? DS.fg : DS.fgSubtle)
            Text(title).ds(DS.Text.body, on ? .medium : .regular, leading: .none).foregroundStyle(on ? DS.fg : DS.fgMuted)
            Spacer(minLength: 4)
        }
        .accessibilityLabel(title)
    }
}
