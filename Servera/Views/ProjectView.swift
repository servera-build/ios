import SwiftUI

/// A project's services in one of its environments, on the canvas as the dashboard draws it. A
/// service opens in a sheet over the canvas, which keeps it in view above the sheet.
struct ProjectView: View {
    let installation: Installation
    let project: ProjectSummary
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var environmentID: UUID?
    @State private var services: [CanvasService]?
    @State private var connections: [Connection] = []
    @State private var failure: String?
    @State private var selectedID: UUID?
    @State private var detent: PresentationDetent = .medium
    @State private var canvasSize: CGSize = .zero
    @State private var panelWidth: CGFloat = 460
    @State private var moveFailed: String?
    /// What a notification or link asked the service's panel to show.
    @State private var panelRequest: PanelRequest?

    private var environments: [EnvironmentSummary] { project.environments ?? [] }
    private var environment: EnvironmentSummary? { environments.first { $0.id == environmentID } }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            content
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { canvasSize = $0 }
        .overlay(alignment: .trailing) { floatingPanel }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) { breadcrumb }
        }
        .sheet(isPresented: Binding(get: { !wide && selectedID != nil }, set: { if !$0 { selectedID = nil } })) {
            if let id = selectedID, let context = context(for: id) {
                ServicePanel(context: context, request: panelRequest, onClose: { selectedID = nil })
                    .presentationDetents([.medium, .large], selection: $detent)
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .presentationContentInteraction(.scrolls)
                    .presentationDragIndicator(.visible)
            }
        }
        .alert("Not moved", isPresented: Binding(get: { moveFailed != nil }, set: { if !$0 { moveFailed = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(moveFailed ?? "")
        }
        .animation(.spring(duration: 0.4, bounce: 0.12), value: selectedID == nil)
        .onChange(of: model.destination, initial: true) { follow() }
        .onChange(of: services?.map(\.id)) { follow() }
        .task(id: environmentID) {
            if environmentID == nil { environmentID = environments.first?.id; return }
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let services {
            if services.isEmpty {
                ScreenMessage(title: "No services", detail: "\(environment?.name ?? "This environment") runs nothing yet.")
            } else {
                ProjectCanvas(services: services, connections: connections, selectedID: $selectedID,
                              visibleWidth: wide && selectedID != nil ? canvasSize.width - panelWidth - 32 : nil,
                              visibleHeight: wide || selectedID == nil ? nil : detent == .large ? canvasSize.height * 0.12 : canvasSize.height * 0.46,
                              move: move)
                    .ignoresSafeArea(edges: .bottom)
            }
        } else if let failure {
            ScreenMessage(title: "Not loaded", detail: failure, action: ("Try Again", { Task { await load() } }))
        } else {
            VStack(spacing: 14) {
                ForEach(0..<3, id: \.self) { _ in ServiceNodeSkeleton().frame(width: 292) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// An iPad or an unfolded iPhone Duo: the service floats in a panel on the right, as the
    /// dashboard's; a narrower window opens it in a sheet from the bottom.
    private var wide: Bool { sizeClass == .regular && canvasSize.width >= 700 }

    @ViewBuilder
    private var floatingPanel: some View {
        if wide, let id = selectedID, let context = context(for: id) {
            ServicePanel(context: context, request: panelRequest, onClose: { selectedID = nil })
                .frame(width: panelWidth)
                .frame(maxHeight: .infinity)
                .modifier(GlassPanel())
                .overlay(alignment: .leading) { resizeHandle }
                .padding(.vertical, 16)
                .padding(.trailing, 16)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    /// The panel's left edge: drag it to make the panel wider or narrower.
    private var resizeHandle: some View {
        Capsule()
            .fill(Theme.fgSubtle.opacity(0.5))
            .frame(width: 4, height: 44)
            .frame(width: 20, height: 120)
            .contentShape(.rect)
            .offset(x: -10)
            .gesture(DragGesture(coordinateSpace: .global).onChanged { value in
                panelWidth = min(max(canvasSize.width - value.location.x - 16, 380), min(720, canvasSize.width * 0.6))
            })
            .accessibilityHidden(true)
    }

    /// "logo name / environment", as the dashboard's bar names a project; the environment is a menu.
    private var breadcrumb: some View {
        HStack(spacing: 8) {
            ProjectLogo(address: project.logo, installation: installation, size: 22)
            Text(project.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
            if let environment {
                Text("/").foregroundStyle(Theme.fgSubtle)
                if environments.count > 1 {
                    Menu {
                        Picker("Environment", selection: $environmentID) {
                            ForEach(environments) { env in
                                Text(env.name).tag(Optional(env.id))
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(environment.name)
                            Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                    }
                } else {
                    Text(environment.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                }
            }
        }
        .lineLimit(1)
    }

    /// A notification or link names this project: its environment first, then, once the canvas is
    /// in, its service, tab and deployment. Then the way is followed to its end.
    private func follow() {
        guard let destination = model.destination, destination.projectID == project.id else { return }
        if let env = destination.environmentID, env != environmentID, environments.contains(where: { $0.id == env }) {
            environmentID = env
            services = nil
            return
        }
        guard let services else { return }
        if let id = destination.serviceID, services.contains(where: { $0.id == id }) {
            panelRequest = PanelRequest(tab: destination.tab, deploymentID: destination.deploymentID)
            detent = destination.tab == nil ? .medium : .large
            selectedID = id
        }
        model.destination = nil
    }

    private func context(for id: UUID) -> ServiceContext? {
        guard let environmentID, let item = services?.first(where: { $0.id == id }) else { return nil }
        return ServiceContext(installation: installation, projectID: project.id, environmentID: environmentID, item: item,
                              reload: { await load() })
    }

    /// A card let go somewhere new: its place is the service's, for every environment and the dashboard.
    private func move(_ id: UUID, to point: CGPoint) {
        Task {
            do {
                try await installation.client().patch("/services/\(id.uuidString)",
                                                       body: ["canvasX": Double(point.x), "canvasY": Double(point.y)])
                await load()
            } catch {
                moveFailed = error.localizedDescription
                await load()
            }
        }
    }

    private func load() async {
        guard let environmentID else { return }
        do {
            let canvas: Canvas = try await installation.client().get("/projects/\(project.id.uuidString)/canvas",
                                                                      query: ["environment": environmentID.uuidString])
            services = canvas.services
            connections = canvas.connections ?? []
            failure = nil
        } catch let error as APIError where error.signedOut {
            model.forget(installation.id)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if services == nil { failure = error.localizedDescription }
        }
    }
}

/// A service as the canvas draws it: its mark and name, its address, and how it is doing.
struct ServiceNode: View {
    let item: CanvasService
    var selected = false

    var body: some View {
        let status = NodeStatus(item)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                ServiceIcon(item, size: 28)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.service.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Theme.fgMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                StatusDot(tone: status.tone, pulsing: status.busy)
                Text(status.label)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(status.tone == Theme.fgSubtle ? Theme.fgMuted : status.tone)
            }
            .padding(.top, 24)
            if status.failing, let detail = (item.next ?? item.deployment)?.statusDetail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.danger.opacity(0.9))
                    .lineLimit(2)
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card)
            .strokeBorder(selected ? Theme.accent : status.failing ? Theme.danger.opacity(0.55) : Theme.borderStrong,
                          lineWidth: selected ? 1.5 : 1))
        .shadow(color: .black.opacity(0.18), radius: 15, y: 10)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String? {
        if let host = item.domains?.first?.hostname { return host }
        if item.service.kind == "app", item.config?.source?.type == nil { return "No source yet" }
        return nil
    }
}

private struct ServiceNodeSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                SkeletonBlock(radius: 8).frame(width: 28, height: 28)
                SkeletonBlock().frame(width: 120, height: 14)
            }
            SkeletonBlock().frame(width: 80, height: 12).padding(.top, 28)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.borderStrong, lineWidth: 1))
    }
}

/// The floating panel's ground: Liquid Glass where the system has it, a thick material before it,
/// raised off the canvas by a hairline edge and a soft shadow so the two never run together.
private struct GlassPanel: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 26, *) {
                content
                    .clipShape(shape)
                    .glassEffect(.regular.tint(Theme.panelTint), in: shape)
            } else {
                content
                    .background(.thickMaterial, in: shape)
                    .background(Theme.panelTint, in: shape)
                    .clipShape(shape)
            }
        }
        .overlay(shape.strokeBorder(Theme.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 40, x: -8, y: 16)
    }
}
