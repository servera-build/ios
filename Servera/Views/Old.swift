import SwiftUI

// What the pages from before the new design still use. It goes with the last of them.

// MARK: - Dots

/// What a service's panel works on: the service as the canvas has it, where it runs, and a way to
/// reload the canvas after an action.
struct ServiceContext {
    let installation: Installation
    let projectID: UUID
    let environmentID: UUID
    let item: CanvasService
    let reload: @MainActor () async -> Void
    /// Opens another service of the project in the panel (a database just restored into a new one).
    var select: @MainActor (UUID) -> Void = { _ in }

    var client: APIClient { installation.client() }
    var service: Service { item.service }
    var query: [String: String] { ["environment": environmentID.uuidString] }
}

enum PanelTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case code = "Code"
    case deployments = "Deployments"
    case database = "Database"
    case backups = "Backups"
    case logs = "Logs"
    case terminal = "Terminal"
    case variables = "Variables"
    case settings = "Settings"

    var id: String { rawValue }

    /// The tabs a service has, in the dashboard's order (ServicePanel.tsx, sectionsFor).
    static func tabs(for item: CanvasService, projectAdmin: Bool = true) -> [PanelTab] {
        switch item.service.kind {
        case "bucket":
            return [.overview, .settings]
        case "database":
            var tabs: [PanelTab] = [.overview, .database]
            if item.service.standbyOf == nil { tabs.append(.backups) }
            tabs.append(.logs)
            if projectAdmin { tabs.append(.terminal) }
            return tabs + [.variables, .settings]
        default:
            var tabs: [PanelTab] = [.overview]
            if item.config?.source?.type == "code" { tabs.append(.code) }
            return tabs + [.deployments, .logs, .terminal, .variables, .settings]
        }
    }
}

/// A short note that rises from the bottom and leaves by itself, as the dashboard's toasts.
struct Toast: Equatable {
    let text: String
    var failed = false
}

struct ToastOverlay: ViewModifier {
    @Binding var toast: Toast?
    #if os(macOS)
    /// The Mac shows the dashboard's toasts, bottom right, from the window's root.
    @Environment(DSToasts.self) private var toasts: DSToasts?
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        if let toasts {
            content.onChange(of: toast) {
                guard let toast else { return }
                toasts.show(toast.text, tone: toast.failed ? .danger : .success)
                self.toast = nil
            }
        } else {
            bubble(content)
        }
        #else
        bubble(content)
        #endif
    }

    private func bubble(_ content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let toast {
                HStack(spacing: 8) {
                    Image(systemName: toast.failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(toast.failed ? Theme.danger : Theme.success)
                    Text(toast.text).foregroundStyle(Theme.fg)
                }
                .font(.ui.subheadline.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Theme.surface2, in: .capsule)
                .overlay(Capsule().strokeBorder(Theme.borderStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: toast) {
                    try? await Task.sleep(for: .seconds(3))
                    withAnimation { self.toast = nil }
                }
            }
        }
        .animation(.snappy, value: toast)
    }
}

/// What a project's screens share: where they are, and the environment in view.
struct ProjectContext {
    let installation: Installation
    let project: ProjectSummary
    let environmentID: UUID
    var client: APIClient { installation.client() }
    var environments: [EnvironmentSummary] { project.environments ?? [] }
    var environment: EnvironmentSummary? { environments.first { $0.id == environmentID } }
    var query: [String: String] { ["environment": environmentID.uuidString] }
}

extension View {
    func toast(_ toast: Binding<Toast?>) -> some View { modifier(ToastOverlay(toast: toast)) }
}

#if os(macOS)

extension DSIcons {
    /// The dashboard's icon for an SF Symbol name the shared views use.
    init?(symbol: String) {
        let map: [String: DSIcons] = [
            "iphone": .smartphone, "laptopcomputer": .laptop,
            "plus": .plus, "arrow.clockwise": .rotateCw, "arrow.counterclockwise": .rotateCcw, "arrow.up.right": .arrowUpRight, "arrow.up.right.square": .externalLink,
            "play.fill": .play, "arrow.uturn.backward": .undo2, "arrow.up.left.and.arrow.down.right": .expand,
            "archivebox": .archive, "trash": .trash, "text.alignleft": .scrollText, "sparkles": .sparkles,
            "plus.square": .squarePlus, "paperplane": .send, "link": .link, "line.3.horizontal.decrease": .listFilter,
            "flask": .flaskConical, "doc.text": .fileText, "doc.plaintext": .fileText, "checkmark.shield": .shieldCheck,
            "checkmark": .check, "arrow.up": .arrowUp, "arrow.down.circle": .circleArrowDown,
            "cloud": .cloud, "point.3.connected.trianglepath.dotted": .webhook, "envelope": .mail, "icloud": .cloud, "icloud.slash": .cloudOff, "key": .keyRound, "externaldrive": .hardDrive, "arrow.down.to.line": .download,
            "bell": .bell, "person": .userRound, "person.2": .users, "server.rack": .server, "lock": .lock,
        ]
        guard let icon = map[symbol] else { return nil }
        self = icon
    }
}
#endif

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
