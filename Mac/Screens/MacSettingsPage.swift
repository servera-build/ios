import SwiftUI

/// What Settings shows: one of the dashboard's panes, or this Mac's own.
enum MacSettingsItem: Hashable {
    case pane(SetPane)
    case thisMac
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

/// SettingsPage.tsx, as a page in the main window: a side list grouped by whose settings they are,
/// and the selected pane under its header. This Mac's own settings come last.
struct MacSettingsPage: View {
    @Environment(Session.self) private var session
    @State private var state = MacSettingsState.shared

    private var panes: [SetPane] { SetPane.onWeb(in: session) }
    private var current: MacSettingsItem { state.pane ?? panes.first.map(MacSettingsItem.pane) ?? .thisMac }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 56) {
                nav.frame(width: 210)
                pane.frame(maxWidth: 780, alignment: .leading).dsPageLeading()
            }
            .padding(.top, 32).padding(.bottom, 96)
            .macPageColumn()
        }
        .background(DS.bg)
        // The panes name themselves in their header; the window's title is the place.
        .navigationTitle("Settings")
    }

    private var nav: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(SetPane.Group.allCases, id: \.self) { group in
                let items = panes.filter { $0.group == group }
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        DSSideNavHeading(group.rawValue)
                        ForEach(items) { p in
                            DSSideNavItem(title: p.title, icon: p.dsIcon, selected: current == .pane(p)) {
                                state.pane = .pane(p)
                            }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                DSSideNavHeading("This Mac")
                DSSideNavItem(title: "Notifications", icon: .bell, selected: current == .thisMac) { state.pane = .thisMac }
            }
        }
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
        case .thisMac:
            VStack(alignment: .leading, spacing: 0) {
                DSPageHeader(title: "This Mac", summary: "What this Mac tells you, and the installations it is connected to.", level: 2)
                MacThisMacPane()
            }
        }
    }
}
