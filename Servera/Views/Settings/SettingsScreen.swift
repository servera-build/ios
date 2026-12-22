import SwiftUI

/// A pane of Settings, in the dashboard's order (SettingsPage.tsx): whose settings it holds, its
/// name in the list, its own title and the line under it.
enum SetPane: String, CaseIterable, Identifiable, Hashable {
    case workspace, members, registries, audit
    case backups, signin, github, cloudflare, notifications, updates
    case account, phone, cli, tokens

    var id: String { rawValue }

    enum Group: String, CaseIterable {
        case workspace = "Workspace"
        case installation = "Installation"
        case account = "Your account"
    }

    var group: Group {
        switch self {
        case .workspace, .members, .registries, .audit: .workspace
        case .backups, .signin, .github, .cloudflare, .notifications, .updates: .installation
        case .account, .phone, .cli, .tokens: .account
        }
    }

    var title: String {
        switch self {
        case .workspace: "General"
        case .members: "Members"
        case .registries: "Registries"
        case .audit: "Audit log"
        case .backups: "Backups"
        case .signin: "Sign-in"
        case .github: "Git providers"
        case .cloudflare: "Cloudflare"
        case .notifications: "Notifications"
        case .updates: "Updates"
        case .account: "Profile & security"
        case .phone: "Phone notifications"
        case .cli: "CLI Sign-in"
        case .tokens: "API Tokens"
        }
    }

    /// The pane's own title, when it says more than its name in the list.
    var heading: String { self == .workspace ? "Workspace settings" : title }

    var summary: String {
        switch self {
        case .workspace: "Changes here apply to everyone in this workspace."
        case .members: "Who is in this workspace, with which role, and who is invited."
        case .registries: "Credentials for private container images, used whenever a service pulls one."
        case .audit: "Every change made in this workspace, by whom and when."
        case .backups: "Copies of your databases, volumes and buckets that survive the loss of this server."
        case .signin: "How people sign in: with a password, or through your identity provider."
        case .github: "Where private repositories are built from, and deployed on every push."
        case .cloudflare: "Custom domains on Cloudflare, set up in one step that you confirm."
        case .notifications: "Where Servera tells you about failed deploys, offline servers and full disks."
        case .updates: "The version this installation runs, and the releases after it."
        case .account: "Your name, how you sign in, and where you are signed in."
        case .phone: "What this phone shows on its lock screen, sealed so only it can read them."
        case .cli: "Approve servera login on a computer with the code it shows."
        case .tokens: "Tokens for the CLI, CI and AI agents, each limited to what it needs."
        }
    }

    var icon: String {
        switch self {
        case .workspace: "square.grid.2x2"
        case .members: "person.2"
        case .registries: "shippingbox"
        case .audit: "scroll"
        case .backups: "archivebox"
        case .signin: "person.badge.key"
        case .github: "arrow.triangle.branch"
        case .cloudflare: "cloud"
        case .notifications: "bell"
        case .updates: "arrow.up.circle"
        case .account: "person.crop.circle"
        case .phone: "bell.badge"
        case .cli: "terminal"
        case .tokens: "key"
        }
    }

    /// Who sees the pane: the installation's to its administrators; the workspace's General and Audit
    /// log to its owners and admins, Members to everyone in it, Registries to those who deploy.
    @MainActor static func visible(in session: Session) -> [SetPane] {
        let workspace = session.workspace
        let manages = session.isWorkspaceAdmin && workspace != nil
        return allCases.filter { pane in
            switch pane {
            case .workspace, .audit: manages
            case .members: workspace != nil
            case .registries: workspace != nil && session.role != "viewer"
            case .backups, .signin, .github, .cloudflare, .notifications, .updates: session.isAdmin
            case .account, .phone, .cli, .tokens: true
            }
        }
    }
}

#if os(macOS)
#endif
