import SwiftUI

/// ServicePanel.tsx on the Mac: a sheet beside the canvas, flat on the surface with a hairline and a
/// tight shadow; the service's mark, name and address; the underlined tabs; the tab's content.
struct MacServicePanel: View {
    let context: ServiceContext
    var request: PanelRequest?
    @Binding var tab: PanelTab
    var onClose: (() -> Void)?
    @State private var openDeployment: Deployment?

    private var tabs: [PanelTab] { PanelTab.tabs(for: context.item) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ServiceChangesBar(context: context)
            tabBar
            Group {
                switch tab {
                case .overview:
                    if context.service.kind == "bucket" {
                        MacBucketOverview(context: context)
                    } else {
                        MacOverviewTab(context: context, showTab: { tab = $0 }, openDeployment: { openDeployment = $0 })
                    }
                case .deployments: DeploymentsTab(context: context, open: { openDeployment = $0 })
                case .logs: MacServiceLogs(context: context)
                case .code: CodeTab(context: context)
                case .database: DatabaseTab(context: context)
                case .backups: BackupsTab(context: context)
                case .terminal: TerminalTab(context: context)
                case .variables: VariablesTab(context: context)
                case .settings: ServiceSettingsTab(context: context)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(DS.surface)
        // A deployment opens over the service (DeploymentsTab.tsx): the service dimmed behind it,
        // the deployment's panel 24 points in from its left edge, sliding in from the right.
        .overlay {
            if openDeployment != nil {
                Color.black.opacity(0.25)
                    .contentShape(.rect)
                    .onTapGesture { openDeployment = nil }
                    .transition(.opacity)
            }
        }
        .overlay {
            if let deployment = openDeployment {
                DeploymentSheet(context: context, deployment: deployment, back: { openDeployment = nil }, closePanel: {
                    openDeployment = nil
                    onClose?()
                })
                .id(deployment.id)
                .clipShape(.rect(cornerRadius: DS.Radius.panel, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous).strokeBorder(DS.borderStrong, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.55), radius: 30, x: -24)
                .padding(.leading, 24)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.dsSoft(DS.Motion.slideIn), value: openDeployment?.id)
        .task(id: request) { await apply(request) }
        .modifier(MacPanelDigits(tabs: tabs, select: { tab = $0 }))
        .macMenus(service: MacServiceFocus(context: context, tabs: tabs, select: { tab = $0 }, close: onClose),
                  token: "\(context.service.id)-\(context.item.deployment?.id.uuidString ?? "")-\(tabs.count)")
    }

    private var header: some View {
        HStack(spacing: 14) {
            // ServiceIcon size="lg": a 44-point box.
            ServiceIcon(context.item, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(context.service.name)
                    .ds(DS.Text.heading, .bold, design: .display, leading: .tight, tracking: -0.025)
                    .foregroundStyle(DS.fg)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(serviceKindLabel(context.item)).fixedSize()
                    if let domain = (context.item.domains ?? []).primary, let url = domain.url {
                        Text("·")
                        MacDomainLink(hostname: domain.hostname, url: url)
                    }
                }
                .ds(DS.Text.body)
                .foregroundStyle(DS.fgMuted)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let onClose {
                // Esc goes to the deployment over it while one is open.
                MacPanelClose(action: onClose, takesEscape: openDeployment == nil)
                    .padding(.trailing, -6)
            }
        }
        .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 16)
    }

    private var tabBar: some View {
        let changed: (PanelTab) -> Color? = { t in
            (t == .variables && context.item.variablesChanged == true) || (t == .settings && context.item.settingsChanged == true) ? DS.change : nil
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            DSUnderlineTabs(selection: $tab, options: tabs.map { ($0, $0.rawValue) }, size: DS.Text.lead, height: 44, spacing: 24,
                            dot: changed)
                .padding(.horizontal, 28)
        }
        .dsHairline(.bottom)
    }

    private func apply(_ request: PanelRequest?) async {
        guard let request else { return }
        if let wanted = request.tab, tabs.contains(wanted) { tab = wanted }
        if let id = request.deploymentID {
            struct Detail: Decodable, Sendable { let deployment: Deployment }
            if let detail: Detail = try? await context.client.get("/deployments/\(id.uuidString)") {
                openDeployment = detail.deployment
            }
        }
    }
}

/// The panel's close: a bare 24-point × at 1.75 in a 36-point target, muted until hovered.
private struct MacPanelClose: View {
    let action: () -> Void
    var takesEscape = true
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            DSIcon(.x, size: 24, stroke: 1.75)
                .foregroundStyle(hovering ? DS.fg : DS.fgMuted)
                .frame(width: 36, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .keyboardShortcut(takesEscape ? .cancelAction : nil)
        .accessibilityLabel("Close (Esc)")
        .dsTooltip("Close (Esc)", side: .bottom)
    }
}

/// An address that opens in the browser: the text colour, underlined on hover, a small ↗.
struct MacDomainLink: View {
    let hostname: String
    let url: URL
    var showsArrow = true
    @State private var hovering = false

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: 4) {
                Text(hostname).underline(hovering).foregroundStyle(DS.fg).lineLimit(1).truncationMode(.middle)
                if showsArrow { DSIcon(.externalLink, size: 12).foregroundStyle(DS.fgMuted) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Copy Address") { dsCopy(hostname) }
            Button("Open in Browser") { NSWorkspace.shared.open(url) }
        }
    }
}

extension View {
    /// The panel's frame (ServicePanel.tsx): the surface, rounded-panel, a hairline ring of
    /// border-strong and 0 30px 80px -20px of shadow.
    func macPanelFrame() -> some View {
        self
            .clipShape(.rect(cornerRadius: DS.Radius.panel, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous).strokeBorder(MacPanelShadow.edge, lineWidth: 1))
            .dsShadow(MacPanelShadow.shadow, radius: DS.Radius.panel)
    }
}

enum MacPanelShadow {
    /// The panel's half-point ring of border-strong, as a one-point line on a display without
    /// Retina: at half strength, so it reads as the dashboard's (light #CCC, dark #111).
    static let edge = Color.dynamic(light: RGBA(0, 0, 0, 0.18), dark: RGBA(1, 1, 1, 0.05))
    static let shadow: DynamicShadow = {
        let layer = [ShadowLayer(x: 0, y: 30, blur: 80, spread: -20, color: RGBA(0, 0, 0, 0.45))]
        return DynamicShadow(light: layer, dark: layer)
    }()

    /// The panel's width for a window: clamp(560px, 58vw, 1040px), wider for data and code.
    static func width(window: CGFloat, wide: Bool) -> CGFloat {
        wide ? min(max(640, window * 0.74), 1320) : min(max(560, window * 0.58), 1040)
    }
}

/// A panel over a panel's close: a 28-point round button on surface-2, its × muted until hovered.
struct MacRoundClose: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            DSIcon(.x, size: 14, stroke: 2)
                .foregroundStyle(hovering ? DS.fg : DS.fgMuted)
                .frame(width: 28, height: 28)
                .background(hovering ? DS.surface3 : DS.surface2, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Close")
        .dsTooltip("Close", side: .bottom)
    }
}
