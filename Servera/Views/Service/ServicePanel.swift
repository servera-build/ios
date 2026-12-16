import SwiftUI

/// What a service's panel works on: the service as the canvas has it, where it runs, and a way to
/// reload the canvas after an action.
struct ServiceContext {
    let installation: Installation
    let projectID: UUID
    let environmentID: UUID
    let item: CanvasService
    let reload: @MainActor () async -> Void

    var client: APIClient { installation.client() }
    var service: Service { item.service }
    var query: [String: String] { ["environment": environmentID.uuidString] }
}

enum PanelTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case deployments = "Deployments"
    case logs = "Logs"

    var id: String { rawValue }

    /// The tabs a kind of service has, in the dashboard's order (ServicePanel.tsx, sectionsFor).
    static func tabs(for kind: String) -> [PanelTab] {
        switch kind {
        case "bucket": [.overview]
        case "database": [.overview, .logs]
        default: [.overview, .deployments, .logs]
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
    var onClose: (() -> Void)?
    @State private var tab: PanelTab = .overview
    @State private var openDeployment: Deployment?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            tabBar
            Group {
                switch tab {
                case .overview:
                    OverviewTab(context: context, showTab: { tab = $0 }, openDeployment: { openDeployment = $0 })
                case .deployments:
                    DeploymentsTab(context: context, open: { openDeployment = $0 })
                case .logs:
                    LogsTab(context: context)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .sheet(item: $openDeployment) { deployment in
            DeploymentSheet(context: context, deployment: deployment)
        }
        .onChange(of: context.service.id) { tab = .overview }
        .task(id: request) { await apply(request) }
    }

    /// Shows what a notification or link asked for: its tab, and its deployment's sheet.
    private func apply(_ request: PanelRequest?) async {
        guard let request else { return }
        if let wanted = request.tab, PanelTab.tabs(for: context.service.kind).contains(wanted) { tab = wanted }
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
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(serviceKindLabel(context.item))
                        .foregroundStyle(Theme.fgMuted)
                        .lineLimit(1)
                        .fixedSize()
                    if let domain = context.item.domains?.first(where: \.openable), let url = domain.url {
                        Text("·").foregroundStyle(Theme.fgSubtle)
                        Link(destination: url) {
                            HStack(spacing: 3) {
                                Text(domain.hostname).lineLimit(1)
                                Image(systemName: "arrow.up.right.square").font(.caption)
                            }
                            .foregroundStyle(Theme.fg)
                        }
                    }
                }
                .font(.subheadline)
            }
            Spacer(minLength: 8)
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Theme.fgMuted)
                        .frame(width: 30, height: 30)
                        .background(Theme.fg.opacity(0.08), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    /// The tabs, in the dashboard's order, as the system's segmented control.
    private var tabBar: some View {
        Picker("Section", selection: $tab) {
            ForEach(PanelTab.tabs(for: context.service.kind)) { item in
                Text(item.rawValue).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}

/// A section's title, with something on its right when it has one.
struct SectionHeading<Aside: View>: View {
    let title: String
    @ViewBuilder var aside: Aside

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline.weight(.semibold))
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

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().controlSize(.mini).tint(primary ? Theme.accentFg : Theme.fg)
                } else if let systemImage {
                    Image(systemName: systemImage).font(.caption.weight(.semibold))
                }
                Text(title)
            }
            .font(.subheadline.weight(.medium))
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

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let toast {
                HStack(spacing: 8) {
                    Image(systemName: toast.failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(toast.failed ? Theme.danger : Theme.success)
                    Text(toast.text).foregroundStyle(Theme.fg)
                }
                .font(.subheadline.weight(.medium))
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
