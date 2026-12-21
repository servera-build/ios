import SwiftUI

/// A project's services in one of its environments, on the canvas as the dashboard draws it. A
/// service opens in a sheet over the canvas, which keeps it in view above the sheet.
struct ProjectView: View {
    /// Changes made elsewhere wake the loop below (the Mac); without, it polls.
    @Environment(LiveChanges.self) private var live: LiveChanges?
    let installation: Installation
    let project: ProjectSummary
    @Environment(AppModel.self) private var model
    #if os(macOS)
    @Environment(MacProjectCommands.self) private var macCommands: MacProjectCommands?
    #endif
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Binding var environmentID: UUID?
    @State private var services: [CanvasService]?
    @State private var connections: [Connection] = []
    @State private var failure: String?
    @State private var selectedID: UUID?
    /// A service's volume, open in its own sheet (VolumePanel.tsx).
    @State private var openVolume: VolumeRequest?

    struct VolumeRequest: Identifiable {
        let serviceID: UUID
        let volume: SvcVolume
        var id: UUID { volume.id }
    }
    /// When the canvas last changed width: a sheet that ends then was ended by the system (an
    /// unfolded Duo), not by a swipe, and the service stays open.
    @State private var resizedAt = Date.distantPast
    @State private var followAttempts = 0
    @State private var panelTab: PanelTab = .overview
    @State private var detent: PresentationDetent = .medium
    @State private var canvasSize: CGSize = .zero
    @State private var bottomInset: CGFloat = 0
    #if os(macOS)
    @State private var panelWidth: CGFloat = 540
    #else
    @State private var panelWidth: CGFloat = 460
    #endif
    @State private var moveFailed: String?
    /// What a notification or link asked the service's panel to show.
    @State private var panelRequest: PanelRequest?
    #if os(macOS)
    /// Where the cards were before Arrange, for Undo; and a count that refits the canvas.
    @State private var macArranged: [String: CGPoint]?
    @State private var macRefit = 0
    #endif

    private var environments: [EnvironmentSummary] { project.environments ?? [] }

    /// Something on the canvas waits for a state no event announces: a domain's certificate or
    /// check, or a service at work.
    private var waiting: Bool {
        (services ?? []).contains { item in
            NodeStatus(item).busy || (item.domains ?? []).contains { d in
                let state = d.dns?.state
                return state == nil || state == "ready" || state == "unchecked"
            }
        }
    }
    private var environment: EnvironmentSummary? { environments.first { $0.id == environmentID } }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            content
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            if abs(size.width - canvasSize.width) > 40 { resizedAt = .now }
            canvasSize = size
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
        .overlay(alignment: .trailing) { floatingPanel }
        // Closed by a swipe on a narrow screen. Unfolding a Duo also ends the sheet, before the size class
        // says the screen is wide: the service stays open, and moves to the floating panel.
        .sheet(isPresented: Binding(get: { !wide && selectedID != nil },
                                    set: { if !$0, !wide, Date().timeIntervalSince(resizedAt) > 1.5 { selectedID = nil } })) {
            if let id = selectedID, let context = context(for: id) {
                ServicePanel(context: context, request: panelRequest, tab: $panelTab, onClose: { selectedID = nil })
                    .presentationDetents([.medium, .large], selection: $detent)
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .presentationContentInteraction(.scrolls)
                    .presentationDragIndicator(.visible)
            }
        }
        #if !os(macOS)
        .sheet(item: $openVolume, onDismiss: { Task { await load() } }) { request in
            if let context = context(for: request.serviceID) {
                SvcVolumeSheet(context: context, volume: request.volume)
            }
        }
        #endif
        .alert("Not moved", isPresented: Binding(get: { moveFailed != nil }, set: { if !$0 { moveFailed = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(moveFailed ?? "")
        }
        .animation(.spring(duration: 0.4, bounce: 0.12), value: selectedID == nil)
        #if os(macOS)
        .animation(.spring(duration: 0.4, bounce: 0.12), value: openVolume?.id)
        #endif
        .onChange(of: model.destination, initial: true) { follow() }
        .onChange(of: selectedID) {
            panelTab = .overview
            #if os(macOS)
            // A service picked on the canvas takes the panel's place from a volume.
            if selectedID != nil { openVolume = nil }
            #endif
        }
        .onChange(of: services?.map(\.id)) { follow() }
        .task(id: environmentID) {
            if environmentID == nil { environmentID = environments.first?.id; return }
            while !Task.isCancelled {
                await load()
                // A certificate being issued or a domain being checked sends no change: while one
                // waits, the canvas is read as often as the dashboard reads it.
                await LiveChanges.wait(live, seconds: waiting ? 3 : 10, project: project.id)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let services {
            if services.isEmpty {
                #if os(macOS)
                ScreenMessage(title: "This project is empty", detail: "\(environment?.name ?? "This environment") runs nothing yet.",
                              action: macCommands.map { commands in ("Add to Project", { commands.showPalette(addOnly: true) }) })
                #else
                ScreenMessage(title: "No services", detail: "\(environment?.name ?? "This environment") runs nothing yet.")
                #endif
            } else {
                ProjectCanvas(services: services, connections: connections, selectedID: $selectedID,
                              visibleWidth: wide && panelOpen ? canvasSize.width - visiblePanelWidth - 32 : nil,
                              visibleHeight: wide || selectedID == nil ? nil : detent == .large ? canvasSize.height * 0.12 : canvasSize.height * 0.46,
                              bottomInset: bottomInset, leadingInset: macLeadingInset, move: move,
                              openVolume: { id, volume in
                                  #if os(macOS)
                                  selectedID = nil
                                  #endif
                                  openVolume = VolumeRequest(serviceID: id, volume: volume)
                              },
                              volumeServiceID: macVolumeServiceID,
                              arrange: macArrangeAction, refit: macRefit)
                    .ignoresSafeArea(edges: .bottom)
                    #if os(macOS)
                    .overlay(alignment: .bottom) { macArrangedNotice }
                    #endif
                    .overlay(alignment: .topLeading) {
                        if let context = projectContext {
                            PendingChangesBar(context: context, services: services, reload: { await load() })
                                .padding(12)
                        }
                    }
            }
        } else if let failure {
            ScreenMessage(title: "Not loaded", detail: failure, action: ("Try Again", { Task { await load() } }))
        } else {
            #if os(macOS)
            DSMarkLoader()
            #else
            VStack(spacing: 14) {
                ForEach(0..<3, id: \.self) { _ in ServiceNodeSkeleton().frame(width: 292) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif
        }
    }

    /// An iPad or an unfolded iPhone Duo: the service floats in a panel on the right, as the
    /// dashboard's; a narrower window opens it in a sheet from the bottom.
    /// Room for the floating panel beside the canvas: an iPad, an unfolded Duo (still a compact size
    /// class), a phone on its side.
    #if os(macOS)
    private var wide: Bool { true }
    /// The Mac panel's width (MacPanelShadow), for the canvas to keep its cards beside it.
    private var macPanelWidth: CGFloat {
        min(canvasSize.width - 24, MacPanelShadow.width(window: canvasSize.width + 68, wide: panelTab == .database || panelTab == .code))
    }
    #else
    private var wide: Bool { canvasSize.width >= 700 }
    #endif

    @ViewBuilder
    private var floatingPanel: some View {
        #if os(macOS)
        // The dashboard's sheet beside the canvas: 12 points in from its edges, clamp(560, 58vw,
        // 1040) wide (wider for data and code), flat on the surface.
        // A volume opens in the same place as a service (VolumePanel.tsx), one at a time.
        if let request = openVolume, let context = context(for: request.serviceID) {
            MacVolumePanel(context: context, volume: request.volume,
                           onClose: { openVolume = nil; Task { await load() } },
                           openService: { openVolume = nil; selectedID = request.serviceID })
                .id(request.id)
                .frame(width: macPanelWidth)
                .frame(maxHeight: .infinity)
                .macPanelFrame()
                .padding(12)
                .transition(.offset(x: 32).combined(with: .opacity).animation(.dsSoft(DS.Motion.slideIn)))
        } else if let id = selectedID, let context = context(for: id) {
            MacServicePanel(context: context, request: panelRequest, tab: $panelTab, onClose: { selectedID = nil })
                .frame(width: macPanelWidth)
                .frame(maxHeight: .infinity)
                .macPanelFrame()
                .padding(12)
                .transition(.offset(x: 32).combined(with: .opacity).animation(.dsSoft(DS.Motion.slideIn)))
        }
        #else
        if wide, let id = selectedID, let context = context(for: id) {
            ServicePanel(context: context, request: panelRequest, tab: $panelTab, onClose: { selectedID = nil })
                .frame(width: panelWidth)
                .frame(maxHeight: .infinity)
                .modifier(GlassPanel())
                .overlay(alignment: .leading) { resizeHandle }
                .padding(.vertical, 16)
                .padding(.trailing, 16)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }
        #endif
    }

    private var macVolumeServiceID: UUID? {
        #if os(macOS)
        openVolume?.serviceID
        #else
        nil
        #endif
    }

    /// Whether a panel covers the canvas's right side: a service, or on the Mac a volume.
    private var panelOpen: Bool {
        #if os(macOS)
        selectedID != nil || openVolume != nil
        #else
        selectedID != nil
        #endif
    }

    private var visiblePanelWidth: CGFloat {
        #if os(macOS)
        macPanelWidth
        #else
        panelWidth
        #endif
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
        // A service just created may not be on the canvas yet: look again for a few seconds.
        if let id = destination.serviceID, !services.contains(where: { $0.id == id }), followAttempts < 6 {
            followAttempts += 1
            Task {
                try? await Task.sleep(for: .seconds(1))
                await load()
            }
            return
        }
        followAttempts = 0
        if let id = destination.serviceID, services.contains(where: { $0.id == id }) {
            panelRequest = PanelRequest(tab: destination.tab, deploymentID: destination.deploymentID)
            detent = destination.tab == nil ? .medium : .large
            selectedID = id
        }
        model.destination = nil
    }

    private var projectContext: ProjectContext? {
        environmentID.map { ProjectContext(installation: installation, project: project, environmentID: $0) }
    }

    private func context(for id: UUID) -> ServiceContext? {
        guard let environmentID, let item = services?.first(where: { $0.id == id }) else { return nil }
        return ServiceContext(installation: installation, projectID: project.id, environmentID: environmentID, item: item,
                              reload: { await load() }, select: { id in Task { await load(); selectedID = id } })
    }

    /// A card let go somewhere new: its place is the service's, for every environment and the dashboard.
    #if os(macOS)
    private var macArrangeAction: (() -> Void)? { { Task { await macArrange() } } }
    private var macLeadingInset: CGFloat { macCommands?.canvasLeadingInset ?? 0 }
    #else
    private var macArrangeAction: (() -> Void)? { nil }
    private var macLeadingInset: CGFloat { 0 }
    private var macRefit: Int { 0 }
    #endif

    #if os(macOS)
    private struct ArrangeAnswer: Decodable, Sendable {
        struct Point: Decodable, Sendable { let x: Double; let y: Double }
        let before: [String: Point]
    }

    /// POST /projects/{id}/arrange (ArrangeButton in ProjectCanvas.tsx): the server lays the cards
    /// out by their connections; the view fits them, and Undo puts each card back.
    private func macArrange() async {
        guard let environmentID else { return }
        do {
            let answer: ArrangeAnswer = try await installation.client().call("POST", "/projects/\(project.id.uuidString)/arrange",
                                                                               query: ["environment": environmentID.uuidString])
            await load()
            macRefit += 1
            withAnimation(.snappy) { macArranged = answer.before.mapValues { CGPoint(x: $0.x, y: $0.y) } }
        } catch {
            moveFailed = error.localizedDescription
        }
    }

    private func macUndoArrange() async {
        guard let before = macArranged else { return }
        withAnimation(.snappy) { macArranged = nil }
        for (id, point) in before {
            try? await installation.client().patch("/services/\(id)", body: ["canvasX": Double(point.x), "canvasY": Double(point.y)])
        }
        await load()
        macRefit += 1
    }

    /// "Arranged by connections", with Undo, for a few seconds.
    @ViewBuilder private var macArrangedNotice: some View {
        if macArranged != nil {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
                Text("Arranged by connections").foregroundStyle(Theme.fg)
                Button("Undo") { Task { await macUndoArrange() } }
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.fg)
                    .underline()
            }
            .font(.ui.subheadline.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Theme.surface2, in: .capsule)
            .overlay(Capsule().strokeBorder(Theme.borderStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task {
                try? await Task.sleep(for: .seconds(8))
                withAnimation(.snappy) { macArranged = nil }
            }
        }
    }
    #endif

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
            // A service deleted from its own panel takes the panel with it.
            if let id = selectedID, !canvas.services.contains(where: { $0.id == id }) { selectedID = nil }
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

/// The ring round a card at work (index.css, .node-busy): a 2-point arc of amber fading out
/// both ways, once round the edge every 1.8 seconds.
struct NodeBusyRing: View {
    var body: some View {
        // Drawn afresh each frame: a gradient shape whose angle changes every frame is handed to a
        // layer that eases between old and new values, so the arc jumped back and forth.
        TimelineView(.animation) { timeline in
            NodeBusyArc(turn: timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8)
        }
        .padding(-2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The arc at one moment of its turn: two points outside the card, corners concentric with its.
private struct NodeBusyArc: View {
    let turn: Double

    var body: some View {
        let gradient = Gradient(stops: [Gradient.Stop(color: .clear, location: 0), Gradient.Stop(color: Theme.warning, location: 70.0 / 360),
                                        Gradient.Stop(color: .clear, location: 150.0 / 360), Gradient.Stop(color: .clear, location: 1)])
        let radius = CGFloat(Theme.card) + 1
        let angle = Angle.degrees(turn * 360 - 90)
        return SwiftUI.Canvas { context, size in
            let path = RoundedRectangle(cornerRadius: radius).path(in: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1))
            context.stroke(path, with: .conicGradient(gradient, center: CGPoint(x: size.width / 2, y: size.height / 2), angle: angle),
                           lineWidth: 2)
        }
    }
}

/// Minutes and seconds since a time, counting each second (useElapsed).
struct NodeElapsed: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let s = max(0, Int(timeline.date.timeIntervalSince(since)))
            Text(String(format: "%d:%02d", s / 60, s % 60))
                .nodeFont(mac: (12, .regular, false), ios: .caption)
                .monospaced()
                .opacity(0.8)
        }
    }
}

/// A service as the canvas draws it: its mark and name, its address, and how it is doing.
struct ServiceNode: View {
    let item: CanvasService
    var selected = false
    /// Opens the service's volume, from the strip under the card (VolumePanel.tsx).
    var openVolume: ((SvcVolume) -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            card.zIndex(1)
            if let summary = item.volumes?.first, let volume = summary.volume { strip(volume) }
        }
    }

    /// The volume, hanging under the card: a tap opens it, the card above opens the service.
    private func strip(_ volume: SvcVolume) -> some View {
        let changed = pendingChanges > 0 && !NodeStatus(item).busy
        return Button { openVolume?(volume) } label: {
            HStack(spacing: 10) {
                Image(systemName: "externaldrive").font(.ui.subheadline)
                Text(volume.name).nodeFont(mac: (13, .regular, false), ios: .subheadline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if let used = volume.usedBytes, used > 0 {
                    #if os(macOS)
                    Text(DSFormat.bytes(Double(used), digits: 0)).ds(DS.Text.micro, design: .mono).monospacedDigit()
                    #else
                    Text(formatBytes(Double(used))).font(.ui.caption.monospaced()).monospacedDigit()
                    #endif
                }
            }
            .foregroundStyle(Theme.fgMuted)
            .padding(.horizontal, 20)
            .padding(.top, 16 + 10)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Opaque, as the dashboard's (fg 3% over the ground): the dots stay behind it.
            .background(UnevenRoundedRectangle(bottomLeadingRadius: Theme.card, bottomTrailingRadius: Theme.card)
                .fill(Theme.fg.opacity(0.03))
                .background(UnevenRoundedRectangle(bottomLeadingRadius: Theme.card, bottomTrailingRadius: Theme.card).fill(Theme.bg)))
            .overlay(UnevenRoundedRectangle(bottomLeadingRadius: Theme.card, bottomTrailingRadius: Theme.card)
                .strokeBorder(changed ? Theme.change.opacity(0.35) : Theme.borderStrong, lineWidth: 1))
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .padding(.top, -16)
        .accessibilityLabel("\(volume.name), volume at \(volume.mountPath)")
        .accessibilityHint("Opens the volume")
        .accessibilityIdentifier("volume-strip")
    }

    @ViewBuilder
    private var card: some View {
        let status = NodeStatus(item)
        // Edited since the live deployment (pending.ts): the card turns blue until a deploy, unless
        // one is already on its way.
        let changes = pendingChanges
        let changed = changes > 0 && !status.busy
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: NodeCardMetrics.iconGap) {
                ServiceIcon(item, size: 28)
                    #if os(macOS)
                    .frame(height: 32)
                    #endif
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.service.name)
                        .nodeFont(mac: (15, .semibold, true), ios: .body.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .nodeFont(mac: (13, .regular, false), ios: .subheadline)
                            .foregroundStyle(Theme.fgMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            // Clear of the Edited tag.
            .padding(.trailing, changed ? 52 : 0)
            HStack(spacing: 10) {
                if changed {
                    Image(systemName: "exclamationmark.circle")
                        .font(.ui.subheadline.weight(.medium))
                        .foregroundStyle(Theme.change)
                    Text(changes == 1 ? "1 Change" : "\(changes) Changes")
                        .nodeFont(mac: (13, .medium, false), ios: .subheadline.weight(.medium))
                        .foregroundStyle(Theme.change)
                } else {
                    StatusDot(tone: status.tone, pulsing: status.busy)
                    Text(status.label)
                        .nodeFont(mac: (13, .medium, false), ios: .subheadline.weight(.medium))
                        .foregroundStyle(status.tone == Theme.fgSubtle ? Theme.fgMuted : status.tone)
                    // How long it has been building or starting (useElapsed): minutes and seconds.
                    if status.busy, let current = item.next ?? item.deployment {
                        NodeElapsed(since: current.buildStartedAt ?? current.createdAt)
                            .foregroundStyle(status.tone)
                    }
                }
                // Works, but something needs a person: amber and still, unlike work in progress.
                if let count = item.attention?.count, count > 0 {
                    Spacer(minLength: 8)
                    HStack(spacing: 4) {
                        #if os(macOS)
                        // AttentionMark: a 15-point triangle and the count in caption semibold.
                        DSIcon(.triangleExclamationPoint, size: 15)
                        Text("\(count)").ds(DS.Text.caption, .semibold, leading: .none).monospacedDigit()
                        #else
                        Image(systemName: "exclamationmark.triangle")
                        Text("\(count)").monospacedDigit()
                        #endif
                    }
                    #if os(iOS)
                    .font(.ui.footnote.weight(.semibold))
                    #endif
                    .foregroundStyle(Theme.warning)
                    .accessibilityLabel(count == 1 ? "1 item needs attention" : "\(count) items need attention")
                }
            }
            #if os(macOS)
            .frame(minHeight: (item.attention?.count ?? 0) > 0 ? 21 : 19)
            #endif
            .padding(.top, NodeCardMetrics.statusGap)
            if status.failing, let detail = (item.next ?? item.deployment)?.statusDetail, !detail.isEmpty {
                Text(detail)
                    .font(.ui.caption)
                    .foregroundStyle(Theme.danger.opacity(0.9))
                    .lineLimit(2)
                    .padding(.top, 8)
            }
            // A move's step, while it copies the data (ADR 0090).
            if let d = item.next ?? item.deployment, d.status == .moving, let detail = d.statusDetail, !detail.isEmpty {
                Text(detail)
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
                    .lineLimit(2)
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: Theme.card))
        // At work (node-busy): an amber arc running round the card's edge.
        .overlay { if status.busy { NodeBusyRing() } }
        .background {
            if changed { RoundedRectangle(cornerRadius: Theme.card).fill(Theme.change.opacity(0.09)) }
        }
        .overlay(alignment: .topTrailing) {
            if changed {
                Text("Edited")
                    .font(.ui.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.change, in: .rect(cornerRadius: 6))
                    .padding(14)
            }
        }
        #if os(macOS)
        // The dashboard keeps the card's own border (red while it fails, violet when changed) and
        // rings a selected card outside it in the accent.
        .overlay(RoundedRectangle(cornerRadius: Theme.card)
            .strokeBorder(changed ? Theme.change.opacity(0.55) : status.failing ? Theme.danger.opacity(0.55) : Theme.borderStrong, lineWidth: 1))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: Theme.card + 1.5).strokeBorder(Theme.accent, lineWidth: 1.5).padding(-1.5)
            }
        }
        #else
        .overlay(RoundedRectangle(cornerRadius: Theme.card)
            .strokeBorder(selected ? Theme.accent : changed ? Theme.change.opacity(0.55) : status.failing ? Theme.danger.opacity(0.55) : Theme.borderStrong,
                          lineWidth: selected ? 1.5 : 1))
        #endif
        .nodeShadow(selected: selected)
        .animation(.smooth(duration: 0.3), value: changed)
        .accessibilityElement(children: .combine)
        .accessibilityHint(changed ? "Changes wait for a deploy" : "")
    }

    /// How many changes wait for the next deploy: settings and variables, as the server counts them.
    private var pendingChanges: Int {
        guard let d = item.deployment, d.status != .removed, item.service.kind != "bucket" else { return 0 }
        let settings = item.settingsChanged ?? false
        let variables = item.variablesChanged ?? false
        guard settings || variables else { return 0 }
        return max(item.changes ?? 0, (settings ? 1 : 0) + (variables ? 1 : 0))
    }

    private var subtitle: String? {
        if let host = (item.domains ?? []).primary?.hostname ?? item.domains?.first?.hostname { return host }
        if item.service.kind == "app", item.config?.source?.type == nil { return "No source yet" }
        return nil
    }
}

/// The card's type and spacing: the dashboard's on the Mac (ProjectCanvas.tsx), the phone's own.
private enum NodeCardMetrics {
    #if os(macOS)
    static let statusGap: CGFloat = 28
    static let iconGap: CGFloat = 18
    #else
    static let statusGap: CGFloat = 24
    static let iconGap: CGFloat = 14
    #endif
}

private extension View {
    /// The Mac's size and weight (tight lines for the title), or the phone's font.
    @ViewBuilder
    func nodeFont(mac: (size: CGFloat, weight: Font.Weight, tight: Bool), ios: Font) -> some View {
        #if os(macOS)
        self.ds(mac.size, mac.weight, leading: mac.tight ? .tight : .normal)
        #else
        self.font(ios)
        #endif
    }

    /// The card's shadow: 0 10px 30px -16px rgb(0 0 0 / .35), deeper when selected, on the Mac.
    @ViewBuilder
    func nodeShadow(selected: Bool) -> some View {
        #if os(macOS)
        let rest = [ShadowLayer(x: 0, y: 10, blur: 30, spread: -16, color: RGBA(0, 0, 0, 0.35))]
        let lifted = [ShadowLayer(x: 0, y: 24, blur: 60, spread: -18, color: RGBA(0, 0, 0, 0.5))]
        self.dsShadow(DynamicShadow(light: selected ? lifted : rest, dark: selected ? lifted : rest), radius: Theme.card)
        #else
        self.shadow(color: .black.opacity(0.18), radius: 15, y: 10)
        #endif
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
