import SwiftUI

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

/// What the panel was asked to show when it opens: a tab, a deployment's sheet.
struct PanelRequest: Equatable {
    var tab: PanelTab?
    var deploymentID: UUID?
    let nonce = UUID()
}

/// The dashboard's service panel: the service's mark, name and address over its tabs.
struct ServicePanel: View {
    let context: ServiceContext
    var request: PanelRequest?
    /// The tab in view, kept by whoever shows the panel: the sheet that holds it can rebuild it (a
    /// keyboard closing does), and the person must stay where they were.
    @Binding var tab: PanelTab
    var onClose: (() -> Void)?
    @State private var openDeployment: Deployment?
    @Namespace private var tabSpace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            tabBar
            ServiceChangesBar(context: context)
            Group {
                switch tab {
                case .overview:
                    #if os(macOS)
                    // A bucket's own Overview (BucketTab.tsx); the iPhone keeps the app's for now.
                    if context.service.kind == "bucket" {
                        MacBucketOverview(context: context)
                    } else {
                        OverviewTab(context: context, showTab: { tab = $0 }, openDeployment: { openDeployment = $0 })
                    }
                    #else
                    OverviewTab(context: context, showTab: { tab = $0 }, openDeployment: { openDeployment = $0 })
                    #endif
                case .deployments:
                    DeploymentsTab(context: context, open: { openDeployment = $0 })
                case .logs:
                    #if os(macOS)
                    MacServiceLogs(context: context)
                    #else
                    LogsTab(context: context)
                    #endif
                case .code:
                    CodeTab(context: context)
                case .database:
                    DatabaseTab(context: context)
                case .backups:
                    BackupsTab(context: context)
                case .terminal:
                    TerminalTab(context: context)
                case .variables:
                    VariablesTab(context: context)
                case .settings:
                    ServiceSettingsTab(context: context)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .sheet(item: $openDeployment) { deployment in
            DeploymentSheet(context: context, deployment: deployment)
        }
        .task(id: request) { await apply(request) }
        #if os(macOS)
        // The Service menu works on the service open here: redeploy, restart, its tabs (⌥⌘1…).
        .modifier(MacPanelDigits(tabs: PanelTab.tabs(for: context.item), select: { tab = $0 }))
        .macMenus(service: MacServiceFocus(context: context, tabs: PanelTab.tabs(for: context.item), select: { tab = $0 }, close: onClose),
                  token: "\(context.service.id)-\(context.item.deployment?.id.uuidString ?? "")-\(PanelTab.tabs(for: context.item).count)")
        #endif
    }

    /// Shows what a notification or link asked for: its tab, and its deployment's sheet.
    private func apply(_ request: PanelRequest?) async {
        guard let request else { return }
        if let wanted = request.tab, PanelTab.tabs(for: context.item).contains(wanted) { tab = wanted }
        if let id = request.deploymentID {
            struct Detail: Decodable, Sendable { let deployment: Deployment }
            if let detail: Detail = try? await context.client.get("/deployments/\(id.uuidString)") {
                openDeployment = detail.deployment
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            ServiceIcon(context.item, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(context.service.name)
                    .font(.ui.title2.weight(.bold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(serviceKindLabel(context.item))
                        .foregroundStyle(Theme.fgMuted)
                        .lineLimit(1)
                        .fixedSize()
                    if let domain = (context.item.domains ?? []).primary, let url = domain.url(context.installation) {
                        Text("·").foregroundStyle(Theme.fgSubtle)
                        Link(destination: url) {
                            HStack(spacing: 3) {
                                Text(domain.hostname).lineLimit(1)
                                Image(systemName: "arrow.up.right.square").font(.ui.caption)
                            }
                            .foregroundStyle(Theme.fg)
                        }
                    }
                }
                .font(.ui.subheadline)
            }
            Spacer(minLength: 8)
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.ui.footnote.weight(.bold))
                        .foregroundStyle(Theme.fgMuted)
                        .frame(width: 30, height: 30)
                        .background(Theme.fg.opacity(0.08), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                #if os(macOS)
                // Esc closes the panel, as on the dashboard; a sheet in front keeps its own Esc.
                .keyboardShortcut(.cancelAction)
                .help("Close (Esc)")
                #endif
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    /// The tabs, in the dashboard's order: a row of pills that scrolls when they do not fit, the
    /// chosen one filled, as the system's own filter rows.
    #if os(macOS)
    /// Whether the tab holds changes waiting for a deploy: variables or settings (lib/pending.ts).
    private func changed(_ item: PanelTab) -> Bool {
        let service = context.item
        guard let d = service.deployment, d.status != .removed, service.service.kind != "bucket" else { return false }
        switch item {
        case .variables: return service.variablesChanged == true
        case .settings: return service.settingsChanged == true
        default: return false
        }
    }
    #endif

    private var tabBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PanelTab.tabs(for: context.item)) { item in
                        Button {
                            withAnimation(.snappy(duration: 0.25)) { tab = item }
                        } label: {
                            HStack(spacing: 6) {
                                Text(item.rawValue)
                                #if os(macOS)
                                // Changes wait for a deploy here (ServicePanel.tsx).
                                if changed(item) {
                                    Circle().fill(Theme.change).frame(width: 6, height: 6).accessibilityLabel("changed")
                                }
                                #endif
                            }
                                .font(.ui.subheadline.weight(.medium))
                                .foregroundStyle(tab == item ? Theme.accentFg : Theme.fgMuted)
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .background {
                                    if tab == item {
                                        Capsule().fill(Theme.accent).matchedGeometryEffect(id: "tab", in: tabSpace)
                                    } else {
                                        Capsule().fill(Theme.fg.opacity(0.06))
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .id(item)
                        .accessibilityIdentifier("panel-tab-\(item.slug)")
                        .accessibilityAddTraits(tab == item ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 20)
            }
            .onChange(of: tab) { withAnimation { proxy.scrollTo(tab, anchor: .center) } }
            .sensoryFeedback(.selection, trigger: tab)
        }
        .padding(.bottom, 10)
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
