import SwiftUI

/// A project's services in one of its environments, drawn as the dashboard's canvas draws them: cards
/// on a dotted ground. A wide window (an iPad, an unfolded iPhone Duo) keeps the canvas's own
/// arrangement; a narrow one stacks the cards.
struct ProjectView: View {
    let installation: Installation
    let project: ProjectSummary
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var environmentID: UUID?
    @State private var services: [CanvasService]?
    @State private var failure: String?
    @State private var selectedID: UUID?

    private var environments: [EnvironmentSummary] { project.environments ?? [] }
    private var environment: EnvironmentSummary? { environments.first { $0.id == environmentID } }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            DottedGround().ignoresSafeArea()
            content
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) { breadcrumb }
        }
        // A narrow window opens a service as a screen of its own; a wide one beside the canvas, as
        // the dashboard's panel.
        .navigationDestination(item: sizeClass == .regular ? .constant(nil) : $selectedID) { id in
            if let context = context(for: id) {
                ServicePanel(context: context)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarBackground(Theme.bg, for: .navigationBar)
            }
        }
        .inspector(isPresented: Binding(get: { sizeClass == .regular && selectedID != nil },
                                        set: { if !$0 { selectedID = nil } })) {
            if let id = selectedID, let context = context(for: id) {
                ServicePanel(context: context, onClose: { selectedID = nil })
                    .inspectorColumnWidth(min: 400, ideal: 520, max: 680)
            }
        }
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
            } else if sizeClass == .regular, let layout = CanvasLayout(services) {
                CanvasBoard(layout: layout, services: services, node: node)
                    .refreshable { await load() }
            } else {
                stack(services)
            }
        } else if let failure {
            ScreenMessage(title: "Not loaded", detail: failure, action: ("Try Again", { Task { await load() } }))
        } else {
            ScrollView {
                VStack(spacing: 14) {
                    ForEach(0..<3, id: \.self) { _ in ServiceNodeSkeleton() }
                }
                .padding(16)
            }
            .scrollDisabled(true)
        }
    }

    private func stack(_ services: [CanvasService]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 292), spacing: 16, alignment: .top)], spacing: 14) {
                ForEach(services) { node($0) }
            }
            .padding(.horizontal, sizeClass == .regular ? 32 : 16)
            .padding(.vertical, 16)
            .frame(maxWidth: 1240)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await load() }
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

    private func context(for id: UUID) -> ServiceContext? {
        guard let environmentID, let item = services?.first(where: { $0.id == id }) else { return nil }
        return ServiceContext(installation: installation, projectID: project.id, environmentID: environmentID, item: item,
                              reload: { await load() })
    }

    private func node(_ item: CanvasService) -> some View {
        Button { selectedID = item.id } label: {
            ServiceNode(item: item, selected: selectedID == item.id)
        }
        .buttonStyle(PressableStyle())
    }

    private func load() async {
        guard let environmentID else { return }
        do {
            let canvas: Canvas = try await installation.client().get("/projects/\(project.id.uuidString)/canvas",
                                                                      query: ["environment": environmentID.uuidString])
            // In the canvas's reading order, row by row, so the stack reads as the dashboard lays it out.
            services = canvas.services.sorted { a, b in
                let ay = ((a.service.canvasY ?? 0) / 80).rounded(), by = ((b.service.canvasY ?? 0) / 80).rounded()
                if ay != by { return ay < by }
                if a.service.canvasX != b.service.canvasX { return (a.service.canvasX ?? 0) < (b.service.canvasX ?? 0) }
                return a.service.name.localizedStandardCompare(b.service.name) == .orderedAscending
            }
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

/// Where each card sits on the canvas, moved so the top-left card is at the origin. Nil when the
/// services have no arrangement of their own (none placed, or placed on top of each other).
struct CanvasLayout {
    static let nodeWidth: CGFloat = 292
    static let rowHeight: CGFloat = 190

    let origins: [UUID: CGPoint]
    let size: CGSize

    init?(_ services: [CanvasService]) {
        let placed = services.compactMap { item -> (UUID, CGPoint)? in
            guard let x = item.service.canvasX, let y = item.service.canvasY else { return nil }
            return (item.id, CGPoint(x: x, y: y))
        }
        guard placed.count == services.count, services.count > 1 else { return nil }
        let distinct = Set(placed.map { "\(Int($0.1.x / 40)),\(Int($0.1.y / 40))" })
        guard distinct.count == placed.count else { return nil }
        let minX = placed.map(\.1.x).min() ?? 0
        let minY = placed.map(\.1.y).min() ?? 0
        origins = Dictionary(uniqueKeysWithValues: placed.map { ($0.0, CGPoint(x: $0.1.x - minX, y: $0.1.y - minY)) })
        size = CGSize(width: (origins.values.map(\.x).max() ?? 0) + Self.nodeWidth,
                      height: (origins.values.map(\.y).max() ?? 0) + Self.rowHeight)
    }
}

/// The canvas as the project arranged it, scaled down to the window's width when it is wider.
private struct CanvasBoard<Node: View>: View {
    let layout: CanvasLayout
    let services: [CanvasService]
    let node: (CanvasService) -> Node

    var body: some View {
        GeometryReader { geometry in
            let margin: CGFloat = 40
            let scale = min(1, max(0.5, (geometry.size.width - margin * 2) / layout.size.width))
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    ForEach(services) { item in
                        let origin = layout.origins[item.id] ?? .zero
                        node(item)
                            .frame(width: CanvasLayout.nodeWidth)
                            .offset(x: origin.x, y: origin.y)
                    }
                }
                .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: layout.size.width * scale, height: layout.size.height * scale, alignment: .topLeading)
                .padding(margin)
                // Centred in the window, as the dashboard fits its canvas to the view.
                .frame(minWidth: geometry.size.width, minHeight: geometry.size.height * 0.8)
            }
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
