import SwiftUI

/// The installation's Settings: the words of its panes, and the one in view. On a phone the words are
/// a page, and each pane opens from it.
struct SettingsPage: View {
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(\.isWide) private var wide

    var body: some View {
        let place = route.seen(at: 0)
        SettingsFrame(SettingsPane.words(for: session).map { ($0, $0.label) }, selection: Binding(
            get: { wide ? place.pane?.parent ?? place.pane : nil },
            set: { route.open(settings: $0) })) { pane in
                // Tokens and Agents open from You, Sign-In and the Activity Log from People.
                if let inner = place.pane, inner.parent == pane {
                    Closer(inner.label) { route.open(settings: pane) } content: { PaneContent(pane: inner) }
                } else {
                    PaneContent(pane: pane)
                }
            }
    }
}

/// A pane as a page of its own: a phone's.
struct SettingsPanePage: View {
    let pane: SettingsPane
    var body: some View { Page { PaneContent(pane: pane) } }
}

struct PaneContent: View {
    let pane: SettingsPane
    @Environment(Session.self) private var session

    var body: some View {
        // A link can lead to a pane that is not this person's.
        if session.user != nil, pane.parent == nil, pane != .thisMac, !SettingsPane.words(for: session).contains(pane) {
            EmptyState("\(pane.label) is for administrators", text: "Ask an administrator of this Servera to change it.")
        } else { content }
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .you: YouPane()
        case .notifications: NotificationsPane()
        case .backups: InstallationBackupsPane()
        case .domains: DomainsPane()
        case .sources: SourcesPane()
        case .people: PeoplePane()
        case .updates: UpdatesPane()
        case .tokens: TokensPane()
        case .agents: AgentsPane()
        case .signIn: SignInPane()
        case .activity: ActivityPane()
        case .thisMac: ThisMacPane()
        }
    }
}

extension SettingsPane {
    /// The panes this person has something to set in.
    @MainActor
    static func words(for session: Session) -> [SettingsPane] {
        let member = session.workspace != nil
        return allCases.filter { pane in
            guard pane.parent == nil else { return false }
            switch pane {
            case .backups, .domains, .updates: return session.isAdmin
            case .sources: return session.isAdmin || (member && session.role != "viewer")
            case .people: return member
            case .thisMac:
                #if os(macOS)
                return session.installation.local != nil
                #else
                return false
                #endif
            default: return true
            }
        }
    }
}
