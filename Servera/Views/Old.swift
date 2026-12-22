import SwiftUI

// What the pages from before the new design still use. It goes with the last of them.

// MARK: - Dots

/// The canvas's dots, 20 world units apart, drawn for the screen from the camera. A shape, so an
/// animated camera moves them frame by frame with the cards above them.
struct DotsShape: Shape {
    var offset: CGPoint
    var scale: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(offset.x, offset.y), scale) }
        set {
            offset = CGPoint(x: newValue.first.first, y: newValue.first.second)
            scale = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var gap = 20 * scale
        // Far out, every other dot: the pattern stays a pattern instead of a grey wash.
        while gap < 9 { gap *= 2 }
        let radius = max(0.7 * scale, 0.5)
        var x0 = offset.x.truncatingRemainder(dividingBy: gap)
        if x0 > 0 { x0 -= gap }
        var y0 = offset.y.truncatingRemainder(dividingBy: gap)
        if y0 > 0 { y0 -= gap }
        var path = Path()
        var y = y0
        while y < rect.height + gap {
            var x = x0
            while x < rect.width + gap {
                #if os(macOS)
                // On a pixel's centre, as the dashboard's dots land: one crisp dot, not four faint ones.
                let cx = x.rounded(.down) + 0.5, cy = y.rounded(.down) + 0.5
                path.addEllipse(in: CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2))
                #else
                path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                #endif
                x += gap
            }
            y += gap
        }
        return path
    }
}

/// How a connection runs between two cards (ConnectionEdge.tsx, anchors).
enum EdgeRoute {
    private static let gap: CGFloat = 4
    private static let arrowLength: CGFloat = 7
    private static let arrowHalf: CGFloat = 4.5

    /// The line's corners in world units, where it ends, and which way it points there.
    static func route(from s: CGRect, to t: CGRect) -> (points: [CGPoint], tip: CGPoint, direction: CGVector) {
        let hGap = abs(t.midX - s.midX) - (s.width + t.width) / 2
        let vGap = abs(t.midY - s.midY) - (s.height + t.height) / 2
        if hGap >= vGap {
            let right = t.midX >= s.midX
            let top = max(s.minY, t.minY), bottom = min(s.maxY, t.maxY)
            let shared: CGFloat? = bottom - top >= 24 ? (top + bottom) / 2 : nil
            let start = CGPoint(x: right ? s.maxX + gap : s.minX - gap, y: shared ?? slide(s.minY, s.height, t.midY))
            let tip = CGPoint(x: right ? t.minX : t.maxX, y: shared ?? slide(t.minY, t.height, s.midY))
            let dir = CGVector(dx: right ? 1 : -1, dy: 0)
            let end = CGPoint(x: tip.x - dir.dx * arrowLength, y: tip.y)
            let midX = (start.x + end.x) / 2
            return ([start, CGPoint(x: midX, y: start.y), CGPoint(x: midX, y: end.y), end], tip, dir)
        }
        let down = t.midY >= s.midY
        let left = max(s.minX, t.minX), right = min(s.maxX, t.maxX)
        let shared: CGFloat? = right - left >= 24 ? (left + right) / 2 : nil
        let start = CGPoint(x: shared ?? slide(s.minX, s.width, t.midX), y: down ? s.maxY + gap : s.minY - gap)
        let tip = CGPoint(x: shared ?? slide(t.minX, t.width, s.midX), y: down ? t.minY : t.maxY)
        let dir = CGVector(dx: 0, dy: down ? 1 : -1)
        let end = CGPoint(x: tip.x, y: tip.y - dir.dy * arrowLength)
        let midY = (start.y + end.y) / 2
        return ([start, CGPoint(x: start.x, y: midY), CGPoint(x: end.x, y: midY), end], tip, dir)
    }

    /// As close to `toward` as the side allows, a quarter of the side away from its corners.
    private static func slide(_ start: CGFloat, _ length: CGFloat, _ toward: CGFloat) -> CGFloat {
        let margin = min(max(length * 0.25, 20), length / 2)
        return min(max(toward, start + margin), start + length - margin)
    }

    /// A polyline with its corners rounded.
    static func rounded(_ points: [CGPoint], radius: CGFloat) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for i in 1..<points.count {
            if i < points.count - 1 {
                let corner = points[i]
                let segment = min(hypot(corner.x - points[i - 1].x, corner.y - points[i - 1].y),
                                  hypot(points[i + 1].x - corner.x, points[i + 1].y - corner.y)) / 2
                path.addArc(tangent1End: corner, tangent2End: points[i + 1], radius: min(radius, segment))
            } else {
                path.addLine(to: points[i])
            }
        }
        return path
    }

    static func arrow(tip: CGPoint, direction d: CGVector) -> Path {
        let length = arrowLength, half = arrowHalf
        let base = CGPoint(x: tip.x - d.dx * length, y: tip.y - d.dy * length)
        var path = Path()
        path.move(to: tip)
        path.addLine(to: CGPoint(x: base.x - d.dy * half, y: base.y + d.dx * half))
        path.addLine(to: CGPoint(x: base.x + d.dy * half, y: base.y - d.dx * half))
        path.closeSubpath()
        return path
    }
}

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

/// A section's title, with something on its right when it has one.
struct SectionHeading<Aside: View>: View {
    let title: String
    @ViewBuilder var aside: Aside

    var body: some View {
        HStack {
            Text(title)
                .font(.ui.subheadline.weight(.semibold))
                .foregroundStyle(Theme.fg)
            Spacer()
            aside
        }
        .padding(.bottom, 10)
    }
}

extension SectionHeading where Aside == EmptyView {
    init(_ title: String) {
        self.title = title
        self.aside = EmptyView()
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

/// A picture the installation serves (a workspace's logo), in a small rounded square.
struct HomeRemoteImage: View {
    let address: String
    let installation: Installation
    var size: CGFloat = 22
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.surface3
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.border, lineWidth: 1))
        .accessibilityHidden(true)
        .task(id: address) {
            if let data = try? await installation.client().data(at: address) { image = UIImage(data: data) }
        }
    }
}

/// How many changes a canvas node says wait: each setting and variable, at least one when any.
func svcPendingCount(_ node: SvcPendingCanvas.Node) -> Int {
    guard let d = node.deployment, d.status != .removed, node.service.kind != "bucket" else { return 0 }
    let settings = node.settingsChanged == true
    let variables = node.variablesChanged == true
    guard settings || variables else { return 0 }
    return max(node.changes ?? 0, (settings ? 1 : 0) + (variables ? 1 : 0))
}

/// What a deploy of changes says: each failure by name, or what started.
func svcDeployToast(_ res: SvcDeployChangesResponse, names: [String]) -> Toast? {
    if let failure = res.failed?.first { return Toast(text: "\(failure.name): \(failure.error)", failed: true) }
    let started = res.deployments?.count ?? 0
    guard started > 0 else { return nil }
    return Toast(text: started == 1 ? "Deploying \(names.first ?? "")" : "Deploying \(started) services")
}

/// A small button with a mark and a word, as the dashboard's size="sm" buttons.
struct SmallButton: View {
    let title: String
    var systemImage: String?
    var primary = false
    var busy = false
    let action: () -> Void
    #if os(macOS)
    @Environment(\.kitInSettingsPage) var inSettingsPage
    #endif

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().controlSize(.mini).tint(primary ? Theme.accentFg : Theme.fg)
                } else if let systemImage {
                    Image(systemName: systemImage).font(.ui.caption.weight(.semibold))
                }
                Text(title)
            }
            .font(.ui.subheadline.weight(.medium))
            .foregroundStyle(primary ? Theme.accentFg : Theme.fg)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(primary ? Theme.accent : Theme.surface2, in: .rect(cornerRadius: Theme.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(primary ? .clear : Theme.border, lineWidth: 1))
            .fixedSize()
        }
        .buttonStyle(PressableStyle())
        .disabled(busy)
    }
}

extension View {
    func toast(_ toast: Binding<Toast?>) -> some View { modifier(ToastOverlay(toast: toast)) }
}

#if os(macOS)
extension SmallButton {
    /// The dashboard's size="sm" button: primary, or secondary with its icon; outlined in a
    /// service's settings, as every button there is.
    var macBody: some View {
        DSButton(title, variant: primary ? .primary : inSettingsPage ? .outline : .secondary, size: .sm,
                 icon: systemImage.flatMap(DSIcons.init(symbol:)), loading: busy, action: action)
    }
}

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

/// The colour of a deployment's state, as its dot shows it.
enum DeploymentTone {
    static func of(_ status: DeploymentStatus) -> Color {
        switch status {
        case .active: Theme.success
        case .queued, .building, .deploying: Theme.warning
        case .waiting, .moving: Theme.fgMuted
        case .failed, .crashed: Theme.danger
        default: Theme.fgSubtle
        }
    }

    static func label(_ status: DeploymentStatus) -> String {
        switch status {
        case .waiting: "Waiting"
        case .moving: "Moving"
        case .queued: "Queued"
        case .building: "Building"
        case .deploying: "Deploying"
        case .active: "Running"
        case .failed: "Failed"
        case .crashed: "Crashed"
        case .removed: "Removed"
        case .cancelled: "Cancelled"
        case .skipped: "Skipped"
        case .unknown: "Unknown"
        }
    }
}
