import SwiftUI

/// The installation's Settings: the words of its panes, and the one in view. On a phone the words are
/// a page, and each pane opens from it.
struct SettingsPage: View {
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(\.isWide) private var wide

    var body: some View {
        let place = route.seen(at: 0)
        SettingsFrame(SettingsPane.words(for: session).map { ($0, $0.label) }, selection: Binding(
            get: { wide ? place.pane?.parent ?? place.pane : nil },
            set: { route.open(settings: $0) }), showing: [place.pane?.rawValue, place.extensionID?.uuidString, place.extensionPages?.last], updates: model.needs?.updates ?? []) { pane in
                // Tokens and Agents open from You; Administrators, Sign-In and the Activity Log from People.
                if let inner = place.pane, inner.parent == pane {
                    Closer(inner.label) { route.open(settings: pane) } content: { PaneContent(pane: inner) }
                } else if pane == .extensions, wide, let id = place.extensionID {
                    ExtensionPage(id: id, page: place.extensionPages?.last ?? Place.firstPage).id([id.uuidString, place.extensionPages?.last])
                } else {
                    PaneContent(pane: pane)
                }
            }
    }
}

/// A pane as a page of its own: a phone's.
struct SettingsPanePage: View {
    let pane: SettingsPane
    @State private var pull = PullToRead()

    var body: some View {
        if pane != .thisMac {
            page.environment(pull).refreshable { await pull.read?() }
        } else { page }
    }

    private var page: some View { Page { PaneContent(pane: pane) } }
}

/// How the pane in view reads itself again. Only the page around it scrolls, and so only that can be pulled.
@MainActor
@Observable
final class PullToRead {
    @ObservationIgnored fileprivate(set) var read: (() async -> Void)?
    func reads() async { await read?() }
}

private struct ReadsAgain: ViewModifier {
    let read: () async -> Void
    @Environment(PullToRead.self) private var pull: PullToRead?
    func body(content: Content) -> some View { content.onAppear { pull?.read = read } }
}

extension View {
    /// What pulling the page down does.
    func readsAgain(_ read: @escaping () async -> Void) -> some View { modifier(ReadsAgain(read: read)) }
}

struct PaneContent: View {
    let pane: SettingsPane
    @Environment(Session.self) private var session

    var body: some View {
        // A link can lead to a pane that is not this person's.
        if !isTheirs {
            EmptyState(pane == .sources ? "Viewers cannot open this" : "Only administrators can open this")
        } else { content }
    }

    private var isTheirs: Bool {
        guard session.user != nil, pane.parent == nil else { return true }
        return switch pane {
        // People says itself what somebody in no workspace has there, Extensions what an older server lacks.
        case .thisMac, .people: true
        case .extensions: session.isAdmin
        default: SettingsPane.words(for: session).contains(pane)
        }
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .you: YouPane()
        case .notifications: NotificationsPane()
        case .backups: InstallationBackupsPane()
        case .domains: DomainsPane()
        case .sources: SourcesPane()
        case .extensions: ExtensionsPane()
        case .people: PeoplePane()
        case .updates: UpdatesPane()
        case .agents: AgentsPane()
        case .administrators: AdministratorsPane()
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
            case .extensions: return session.isAdmin && session.knowsExtensions == true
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
