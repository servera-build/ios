import SwiftUI

/// A service's use of another, from the canvas answer: `from` reads a variable `to` provides.
struct Connection: Decodable, Sendable, Hashable {
    let from: UUID
    let to: UUID
    let keys: [String]
}

/// Where the canvas looks: the screen point of the world's origin, and how large the world is drawn.
struct Camera: Equatable {
    var offset: CGPoint = .zero
    var scale: CGFloat = 1

    func screen(_ p: CGPoint) -> CGPoint { CGPoint(x: offset.x + p.x * scale, y: offset.y + p.y * scale) }
    func world(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - offset.x) / scale, y: (p.y - offset.y) / scale) }

    /// The same view, zoomed to `scale` about a screen point that stays where it is.
    func zoomed(to scale: CGFloat, about anchor: CGPoint) -> Camera {
        let w = world(anchor)
        return Camera(offset: CGPoint(x: anchor.x - w.x * scale, y: anchor.y - w.y * scale), scale: scale)
    }
}

/// The project's canvas as the dashboard draws it: the cards where the project placed them, on dots,
/// joined by dashed lines from a service to the services it uses. Dots, lines and cards are one
/// world under one camera, so they move as one: drag to look around, pinch to zoom, touch and hold
/// a card to move it along the dots. A tap opens the service.
struct ProjectCanvas: View {
    let services: [CanvasService]
    let connections: [Connection]
    @Binding var selectedID: UUID?
    /// The part of the canvas not under the service's panel, from the left: a selected card is
    /// centred in it.
    var visibleWidth: CGFloat?
    /// The part of the canvas not under the service's sheet, from the top: a selected card is
    /// centred in it.
    var visibleHeight: CGFloat?
    /// What the bottom bar covers: the controls sit above it.
    var bottomInset: CGFloat = 0
    /// What a panel over the canvas's left side covers (the Mac's move from Railway): the project is
    /// fitted and centred to its right.
    var leadingInset: CGFloat = 0
    let move: (UUID, CGPoint) -> Void
    /// A service's volume, opened from the strip under its card.
    var openVolume: (UUID, SvcVolume) -> Void = { _, _ in }
    /// The service whose volume is open beside the canvas (the Mac): centred as a selected one is.
    var volumeServiceID: UUID?
    /// Arranges the cards by their connections (the Mac's canvas control); `refit` fits them after.
    var arrange: (() -> Void)?
    var refit = 0

    static let nodeWidth: CGFloat = 292
    nonisolated static let grid: CGFloat = 20
    private static let minScale: CGFloat = 0.1
    private static let maxScale: CGFloat = 1.75

    @State private var camera = Camera()
    @State private var fitted = false
    /// Where the last fit put the camera: while it is still there, a new size fits again.
    @State private var lastFit: Camera?
    @State private var heights: [UUID: CGFloat] = [:]
    @State private var size: CGSize = .zero
    /// The card held up to move, and where it is now, on the grid.
    @State private var lifted: UUID?
    @State private var liftedAt: CGPoint?
    /// Where the held card was when it was lifted: the drag is measured from there.
    @State private var liftOrigin: CGPoint?
    /// Where a moved card was let go, until the canvas says the same.
    @State private var moved: [UUID: CGPoint] = [:]
    /// The drag in progress: the camera and finger it started from. A new finger, or one that
    /// stays after a pinch, starts afresh, so nothing is left half-done.
    @State private var panStart: (camera: Camera, translation: CGSize, location: CGPoint)?
    @State private var pinchStart: Camera?
    /// The card under the pointer (the Mac): its lines light up, as on the dashboard.
    @State private var hovered: UUID?
    #if os(macOS)
    /// The project window's commands: ⌘+, ⌘− and ⌘0 zoom the canvas from the View menu.
    @Environment(MacProjectCommands.self) private var macCommands: MacProjectCommands?
    #endif

    var body: some View {
        let boxes = boxes(layout())
        let world = worldBounds(boxes)
        Color.clear
            .overlay(alignment: .topLeading) {
                DotsShape(offset: camera.offset, scale: camera.scale)
                    .fill(Theme.canvasDotPlain)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    EdgeLayer(connections: connections, boxes: boxes, origin: world.origin, focus: selectedID ?? lifted ?? hovered,
                              fadeOthers: selectedID != nil && lifted == nil)
                    ForEach(services) { item in
                        if let box = boxes[item.id] {
                            node(item, box: box, origin: world.origin)
                        }
                    }
                }
                .frame(width: world.width, height: world.height, alignment: .topLeading)
                .scaleEffect(camera.scale, anchor: .topLeading)
                .offset(x: camera.offset.x + world.minX * camera.scale, y: camera.offset.y + world.minY * camera.scale)
            }
            .contentShape(.rect)
            .clipped()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { new in
                size = new
                if !services.isEmpty, new.width > 0, !fitted || untouched { fit(animated: false) }
            }
            .onChange(of: bottomInset) { if untouched { fit(animated: false) } }
            .onChange(of: leadingInset) {
                if let id = selectedID ?? volumeServiceID { center(on: id) } else if untouched || !fitted { fit(animated: true) }
            }
            .simultaneousGesture(dragGesture)
            .simultaneousGesture(pinchGesture)
            .onTapGesture(count: 2) { location in
                withAnimation(.smooth(duration: 0.35)) {
                    camera = camera.zoomed(to: min(camera.scale * 1.6, Self.maxScale), about: location)
                }
            }
            .onTapGesture { if selectedID != nil { selectedID = nil } }
            .overlay(alignment: .bottomLeading) { controls }
            .onChange(of: selectedID) { _, id in if let id { center(on: id) } }
            .onChange(of: volumeServiceID) { _, id in if let id { center(on: id) } }
            .onChange(of: visibleHeight) { if let id = selectedID ?? volumeServiceID { center(on: id) } }
            .onChange(of: visibleWidth) { if let id = selectedID ?? volumeServiceID { center(on: id) } }
            .onChange(of: services.count) { if !fitted { fit(animated: false) } }
            .onChange(of: services.map(\.service.canvasX)) { reconcile() }
            .onChange(of: refit) { fit(animated: true) }
            .onChange(of: services.map(\.service.canvasY)) { reconcile() }
            .sensoryFeedback(.selection, trigger: selectedID)
            .sensoryFeedback(.impact(weight: .medium), trigger: lifted) { _, new in new != nil }
            .sensoryFeedback(.selection, trigger: liftedAt)
            #if os(macOS)
            // A mouse wheel or two fingers on a trackpad move the view; with ⌘ they zoom. Not over
            // the service's panel, which scrolls itself.
            .background(MacScrollCatcher { event, point in
                if let visibleWidth, point.x > visibleWidth + 16 { return false }
                scrolled(event, at: point)
                return true
            })
            .onChange(of: macCommands?.zoomRequest) {
                guard let request = macCommands?.zoomRequest else { return }
                macCommands?.zoomRequest = nil
                zoom(request.kind)
            }
            #endif
    }

    #if os(macOS)
    private func scrolled(_ event: NSEvent, at point: CGPoint) {
        if event.modifierFlags.contains(.command) {
            let factor = exp(-event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1))
            camera = camera.zoomed(to: min(max(camera.scale * factor, Self.minScale), Self.maxScale), about: point)
            return
        }
        let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        camera.offset.x += event.scrollingDeltaX * step
        camera.offset.y += event.scrollingDeltaY * step
    }

    private func zoom(_ kind: MacProjectCommands.Zoom) {
        let width = visibleWidth ?? size.width
        let anchor = CGPoint(x: width / 2, y: (visibleHeight ?? size.height) / 2)
        withAnimation(.smooth(duration: 0.3)) {
            switch kind {
            case .zoomIn: camera = camera.zoomed(to: min(camera.scale * 1.25, Self.maxScale), about: anchor)
            case .zoomOut: camera = camera.zoomed(to: max(camera.scale / 1.25, Self.minScale), about: anchor)
            case .actualSize: camera = camera.zoomed(to: 1, about: anchor)
            case .fit: fit(animated: false)
            }
        }
    }
    #endif

    // MARK: Cards

    private func node(_ item: CanvasService, box: CGRect, origin: CGPoint) -> some View {
        let selected = selectedID == item.id
        let isLifted = lifted == item.id
        let dimmed = lifted == nil && selectedID != nil && !selected && !neighbours.contains(item.id)
        return ServiceNode(item: item, selected: selected || isLifted, openVolume: { openVolume(item.id, $0) })
            .frame(width: Self.nodeWidth)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[item.id] = $0 }
            .scaleEffect(isLifted ? 1.03 : 1)
            .shadow(color: .black.opacity(isLifted ? 0.35 : 0), radius: 24, y: 14)
            .opacity(dimmed ? 0.45 : 1)
            .animation(.smooth(duration: 0.25), value: dimmed)
            .animation(.spring(duration: 0.3, bounce: 0.25), value: isLifted)
            .offset(x: box.minX - origin.x, y: box.minY - origin.y)
            .zIndex(isLifted ? 2 : selected ? 1 : 0)
            .onTapGesture { selectedID = item.id }
            #if os(macOS)
            .onHover { inside in
                if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
            }
            #endif
            .gesture(liftGesture(for: item.id, origin: box.origin))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Open") { selectedID = item.id }
    }

    private var neighbours: Set<UUID> {
        guard let id = selectedID else { return [] }
        return Set(connections.flatMap { c in c.from == id ? [c.to] : c.to == id ? [c.from] : [] })
    }

    // MARK: Gestures

    /// A short hold lifts a card, as on the Home Screen: quick enough to feel direct, long enough
    /// that a drag across the canvas still moves the view. The card is lifted the moment the hold
    /// is recognised, before it moves, and from then this gesture carries it along the dots.
    private func liftGesture(for id: UUID, origin: CGPoint) -> some Gesture {
        #if os(macOS)
        // A mouse moves a card at once, as on the dashboard: a click still opens it.
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { drag in
                lift(id, at: origin)
                let start = liftOrigin ?? origin
                let x = start.x + drag.translation.width / camera.scale
                let y = start.y + drag.translation.height / camera.scale
                let snapped = CGPoint(x: (x / Self.grid).rounded() * Self.grid, y: (y / Self.grid).rounded() * Self.grid)
                if snapped != liftedAt { liftedAt = snapped }
            }
            .onEnded { _ in drop() }
        #else
        LongPressGesture(minimumDuration: 0.2, maximumDistance: 6)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { value in
                switch value {
                case .first(true):
                    lift(id, at: origin)
                case .second(true, let drag):
                    lift(id, at: origin)
                    let start = liftOrigin ?? origin
                    let t = drag?.translation ?? .zero
                    let x = start.x + t.width / camera.scale
                    let y = start.y + t.height / camera.scale
                    let snapped = CGPoint(x: (x / Self.grid).rounded() * Self.grid, y: (y / Self.grid).rounded() * Self.grid)
                    if snapped != liftedAt { liftedAt = snapped }
                default:
                    break
                }
            }
            .onEnded { _ in drop() }
        #endif
    }

    private func lift(_ id: UUID, at origin: CGPoint) {
        guard lifted != id else { return }
        lifted = id
        liftedAt = origin
        liftOrigin = origin
        panStart = nil
    }

    /// Lets a held card go where it is: on the grid, saved for the dashboard too.
    private func drop() {
        guard let id = lifted else { return }
        let origin = layout()[id] ?? .zero
        let landed = liftedAt ?? origin
        moved[id] = landed
        lifted = nil
        liftedAt = nil
        liftOrigin = nil
        let saved = services.first { $0.id == id }.map { CGPoint(x: $0.service.canvasX ?? 0, y: $0.service.canvasY ?? 0) }
        if saved != landed { move(id, landed) }
    }

    /// One drag for everything a finger does on the canvas: it moves a held card along the dots,
    /// or the view. It starts afresh whenever its start is not this finger's, so it never sticks.
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if pinchStart != nil || lifted != nil { panStart = nil; return }
                if panStart == nil || panStart?.location != value.startLocation {
                    panStart = (camera, value.translation, value.startLocation)
                }
                guard let start = panStart else { return }
                camera.offset = CGPoint(x: start.camera.offset.x + value.translation.width - start.translation.width,
                                        y: start.camera.offset.y + value.translation.height - start.translation.height)
            }
            .onEnded { value in
                defer { panStart = nil }
                if lifted != nil {
                    // The card's own gesture lets it go; should that one be cancelled, this does.
                    Task { @MainActor in drop() }
                    return
                }
                guard panStart != nil, pinchStart == nil else { return }
                // Glide on with the finger's speed, slowing as a scroll view does.
                let v = value.velocity
                guard hypot(v.width, v.height) > 200 else { return }
                withAnimation(.timingCurve(0.2, 0.7, 0.3, 1, duration: 0.6)) {
                    camera.offset.x += v.width * 0.18
                    camera.offset.y += v.height * 0.18
                }
            }
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil { pinchStart = camera; panStart = nil }
                guard let start = pinchStart else { return }
                let scale = min(max(start.scale * value.magnification, Self.minScale), Self.maxScale)
                camera = start.zoomed(to: scale, about: value.startLocation)
            }
            .onEnded { _ in pinchStart = nil }
    }

    #if os(macOS)
    /// React Flow's Controls, as the dashboard shows them: a column of 26-point buttons in one
    /// hairline group, 15 points from the canvas's corner.
    private var controls: some View {
        VStack(spacing: 0) {
            MacCanvasControl(icon: .plus, label: "Zoom In (⌘+)") { zoom(.zoomIn) }
            MacCanvasControl(icon: .minus, label: "Zoom Out (⌘−)") { zoom(.zoomOut) }
            MacCanvasControl(icon: .scan, label: "Fit View (⌘9)") { fit(animated: true) }
            if let arrange, services.count >= 2 {
                MacCanvasControl(icon: .layoutDashboard, label: "Arrange by connections", filled: true, action: arrange)
            }
        }
        .background(DS.surface)
        .clipShape(.rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.border, lineWidth: 1))
        .dsShadow(DS.shadowSm, radius: 8)
        .padding(15)
        .padding(.bottom, bottomInset)
    }
    #else
    private var controls: some View {
        HStack(spacing: 10) {
            #if os(macOS)
            // The dashboard's canvas controls: zoom out, in, and fit.
            controlButton("minus", "Zoom Out (⌘−)") { zoom(.zoomOut) }
            controlButton("plus", "Zoom In (⌘+)") { zoom(.zoomIn) }
            if let arrange, services.count >= 2 {
                controlButton("rectangle.3.group", "Arrange by connections", action: arrange)
            }
            #endif
            controlButton("arrow.up.left.and.arrow.down.right", "Fit the canvas") { fit(animated: true) }
        }
        .padding(16)
        .padding(.bottom, bottomInset)
    }
    #endif

    private func controlButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.ui.body.weight(.medium))
                .foregroundStyle(Theme.fg)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .modifier(GlassCircle())
        .accessibilityLabel(label)
        .help(label)
    }

    // MARK: Layout

    /// Where each card is: as the project placed it, cards that share a spot spread on a grid
    /// (canvasLayout.ts), a card just moved where it was let go, a card held where the finger is.
    private func layout() -> [UUID: CGPoint] {
        var out: [UUID: CGPoint] = [:]
        var taken = Set<String>()
        var slot = 0
        for item in services {
            var p = CGPoint(x: item.service.canvasX ?? 0, y: item.service.canvasY ?? 0)
            let key = { (p: CGPoint) in "\(Int(p.x.rounded())):\(Int(p.y.rounded()))" }
            if taken.contains(key(p)) {
                repeat {
                    p = CGPoint(x: CGFloat(slot % 4) * (Self.nodeWidth + 48), y: CGFloat(slot / 4) * 210)
                    slot += 1
                } while taken.contains(key(p))
            }
            taken.insert(key(p))
            out[item.id] = moved[item.id] ?? p
        }
        return out
    }

    private func boxes(_ positions: [UUID: CGPoint]) -> [UUID: CGRect] {
        var out: [UUID: CGRect] = [:]
        for (id, p) in positions {
            let origin = id == lifted ? (liftedAt ?? p) : p
            out[id] = CGRect(origin: origin, size: CGSize(width: Self.nodeWidth, height: heights[id] ?? 140))
        }
        return out
    }

    /// The part of the world the cards and lines take, with room around it for a held card.
    private func worldBounds(_ boxes: [UUID: CGRect]) -> CGRect {
        guard let first = boxes.values.first else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return boxes.values.reduce(first) { $0.union($1) }.insetBy(dx: -400, dy: -400)
    }

    /// Forgets where cards were let go once the canvas has them there.
    private func reconcile() {
        for item in services {
            if let p = moved[item.id], p == CGPoint(x: item.service.canvasX ?? 0, y: item.service.canvasY ?? 0) {
                moved[item.id] = nil
            }
        }
    }

    /// The whole project in view, as the dashboard opens it: 12% around, never larger than life.
    /// Not moved since the last fit, and no card selected: a new size or inset fits again, so a
    /// rotation or an unfolded iPhone Duo still shows the whole project.
    private var untouched: Bool { selectedID == nil && volumeServiceID == nil && lastFit != nil && camera == lastFit }

    /// The whole project, centred in what the bars leave in view, as the dashboard opens it.
    private func fit(animated: Bool) {
        let rects = Array(boxes(layout()).values)
        guard let first = rects.first, size.width > 0 else { return }
        let bounds = rects.dropFirst().reduce(first) { $0.union($1) }
        let left = min(leadingInset, (visibleWidth ?? size.width) - 320)
        let width = (visibleWidth ?? size.width) - max(left, 0)
        let height = visibleHeight ?? max(size.height - bottomInset, 1)
        let scale = min(max(min(width * 0.86 / bounds.width, height * 0.86 / bounds.height), Self.minScale), 1)
        let target = Camera(offset: CGPoint(x: max(left, 0) + width / 2 - bounds.midX * scale, y: height / 2 - bounds.midY * scale), scale: scale)
        fitted = true
        lastFit = target
        if animated { withAnimation(.smooth(duration: 0.45)) { camera = target } } else { camera = target }
    }

    /// The selected card in the middle of what the panel or sheet leaves in view, as the dashboard
    /// centres it beside its panel.
    private func center(on id: UUID) {
        guard let box = boxes(layout())[id], size.width > 0 else { return }
        let height = visibleHeight ?? size.height
        let right = max(visibleWidth ?? size.width, 320)
        let left = max(min(leadingInset, right - 320), 0)
        let width = right - left
        let scale = min(max(camera.scale, min(1, width * 0.85 / Self.nodeWidth)), 1.15)
        let target = Camera(offset: CGPoint(x: left + width / 2 - box.midX * scale, y: height / 2 - box.midY * scale), scale: scale)
        withAnimation(.spring(duration: 0.55, bounce: 0.1)) { camera = target }
    }
}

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
        var gap = ProjectCanvas.grid * scale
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

// MARK: - Lines

/// The connections, in world units inside the world layer, so they move with the cards: a dashed,
/// right-angled line from the service that uses to the service used, ending in an arrow
/// (ConnectionEdge.tsx). Lines of the selected card are lit and flow; the rest fade.
private struct EdgeLayer: View {
    let connections: [Connection]
    let boxes: [UUID: CGRect]
    let origin: CGPoint
    let focus: UUID?
    /// A selected card's lines stand out by fading the rest; a held card's only light up, so the
    /// whole map stays in view while it moves.
    var fadeOthers = true

    var body: some View {
        TimelineView(.animation(paused: focus == nil)) { timeline in
            let phase = CGFloat(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8) * -10
            ZStack(alignment: .topLeading) {
                ForEach(connections, id: \.self) { c in
                    if let s = boxes[c.from], let t = boxes[c.to] {
                        let touches = focus != nil && (c.from == focus || c.to == focus)
                        let route = EdgeRoute.route(from: s.offsetBy(dx: -origin.x, dy: -origin.y), to: t.offsetBy(dx: -origin.x, dy: -origin.y))
                        let color = touches ? Theme.fg : Theme.edge
                        ZStack(alignment: .topLeading) {
                            EdgeRoute.rounded(route.points, radius: 5)
                                .stroke(color, style: StrokeStyle(lineWidth: touches ? 1.5 : 1.25, dash: [5, 5],
                                                                  dashPhase: touches ? phase : 0))
                            EdgeRoute.arrow(tip: route.tip, direction: route.direction)
                                .fill(color)
                        }
                        .opacity(fadeOthers && focus != nil && !touches ? 0.12 : 1)
                        .animation(.smooth(duration: 0.25), value: touches)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

/// Liquid Glass where the system has it, a material circle before it.
private struct GlassCircle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(), in: .circle)
        } else {
            content
                .background(.regularMaterial, in: .circle)
                .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
        }
    }
}

#if os(macOS)
/// One of the canvas's controls: a 12-point glyph in a 26-point square over a hairline.
private struct MacCanvasControl: View {
    let icon: DSIcons
    let label: String
    /// React Flow fills its controls' glyphs (fill: currentColor): a lucide icon among them shows solid.
    var filled = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                if filled { DSIconShape(icon: icon).fill() }
                DSIcon(icon, size: 12, stroke: 3.5)
            }
            .frame(width: 12, height: 12)
                .foregroundStyle(DS.fg)
                .frame(width: 26, height: 26)
                .background(hovering ? DS.surface2 : DS.surface)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .dsTooltip(label, side: .trailing)
        .accessibilityLabel(label)
    }
}
#endif
