import SwiftUI

/// Where the map looks: the point on the screen where its world begins, and how large it is drawn.
struct MapCamera: Equatable {
    var offset: CGPoint = .zero
    var scale: CGFloat = 1

    func world(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - offset.x) / scale, y: (p.y - offset.y) / scale) }

    /// The same view at another scale, about a point of the screen that stays where it is.
    func zoomed(to scale: CGFloat, about anchor: CGPoint) -> MapCamera {
        let scale = min(max(scale, 0.25), 1.75)
        let w = world(anchor)
        return MapCamera(offset: CGPoint(x: anchor.x - w.x * scale, y: anchor.y - w.y * scale), scale: scale)
    }

    /// Everything, in the middle of what the bars leave free, never larger than life.
    static func fitting(_ bounds: CGRect, in size: CGSize, clear room: EdgeInsets) -> MapCamera {
        let side = size.width * 0.06
        let free = CGRect(x: side, y: room.top, width: max(size.width - side * 2, 1), height: max(size.height - room.top - room.bottom, 1))
        guard bounds.width > 0, bounds.height > 0 else { return MapCamera(offset: CGPoint(x: free.midX, y: free.midY)) }
        let scale = min(max(min(free.width / bounds.width, free.height / bounds.height), 0.25), 1)
        return MapCamera(offset: CGPoint(x: free.midX - bounds.midX * scale, y: free.midY - bounds.midY * scale), scale: scale)
    }
}

/// Where the cards are right now: where the project has them, but for one held in the hand and those
/// just let go.
@MainActor
@Observable
final class MapCards {
    fileprivate(set) var held: UUID?
    fileprivate(set) var heldAt: CGPoint?
    /// Let go, and not yet read back from the server.
    fileprivate(set) var moved: [UUID: CGPoint] = [:]
    fileprivate(set) var hovered: UUID?
    @ObservationIgnored fileprivate var from: CGPoint?

    func positions(_ items: [MapLayout.Item]) -> [UUID: CGPoint] {
        var out = MapLayout.positions(items)
        for (id, p) in moved where out[id] != nil { out[id] = p }
        if let held, let heldAt { out[held] = heldAt }
        return out
    }
}

/// The project as a map (docs/design.md, "The map"): its services where they were put, and who uses
/// whom. Dots, lines and cards are one world under one camera: drag to look around, pinch to come
/// closer, and carry a card (hold it first, on a touch screen) to a new place.
struct ServiceMap: View {
    let project: ProjectModel
    let services: [CanvasService]
    /// What the bar and the pills cover.
    let room: EdgeInsets
    /// Counts up to show everything again.
    var refit = 0
    @State private var cards = MapCards()
    @State private var camera = MapCamera()
    @State private var size: CGSize = .zero
    /// Where the last fit put the camera: while it is still there, another size fits again.
    @State private var fit: MapCamera?
    @State private var pan: (camera: MapCamera, start: CGPoint)?
    @State private var pinch: MapCamera?
    #if os(macOS)
    @Environment(MacProjectCommands.self) private var commands: MacProjectCommands?
    #endif

    var body: some View {
        let world = worldBounds
        Color.clear
            .overlay(alignment: .topLeading) { MapDots(offset: camera.offset, scale: camera.scale).fill(.canvasDot).allowsHitTesting(false) }
            .overlay(alignment: .topLeading) {
                MapWorld(project: project, services: services, connections: project.connections, cards: cards, origin: world.origin, scale: camera.scale)
                    .frame(width: world.width, height: world.height, alignment: .topLeading)
                    .scaleEffect(camera.scale, anchor: .topLeading)
                    .offset(x: camera.offset.x + world.minX * camera.scale, y: camera.offset.y + world.minY * camera.scale)
            }
            .contentShape(.rect)
            .clipped()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { new in
                size = new
                if new.width > 0, fit == nil || camera == fit { showAll(nil) }
            }
            .onChange(of: room) { if camera == fit { showAll(nil) } }
            .onChange(of: refit) { showAll(.travel) }
            .onChange(of: services.map(MapLayout.Item.init)) { settle() }
            .simultaneousGesture(dragging)
            .simultaneousGesture(pinching)
            .onTapGesture(count: 2) { at in withAnimation(.panel) { camera = camera.zoomed(to: camera.scale * 1.6, about: at) } }
            .sensoryFeedback(.impact(weight: .medium), trigger: cards.held) { _, now in now != nil }
            .sensoryFeedback(.selection, trigger: cards.heldAt)
            #if os(macOS)
            // Two fingers or a wheel move the view; with ⌘ they come closer.
            .background(MacScrollCatcher { event, point in scrolled(event, at: point); return true })
            .overlay(alignment: .bottomLeading) { MapZoom(zoom: zoom) }
            .onChange(of: commands?.zoomRequest) {
                guard let request = commands?.zoomRequest else { return }
                commands?.zoomRequest = nil
                zoom(request.kind)
            }
            #endif
    }

    private var items: [MapLayout.Item] { services.map(MapLayout.Item.init) }

    /// The part of the world the cards and their lines take, with room for one that is carried out.
    private var worldBounds: CGRect {
        MapLayout.bounds(MapLayout.boxes(items, at: MapLayout.positions(items)).values).insetBy(dx: -1200, dy: -1200)
    }

    private func showAll(_ animation: Animation?) {
        guard size.width > 0 else { return }
        let target = MapCamera.fitting(MapLayout.bounds(MapLayout.boxes(items, at: cards.positions(items)).values), in: size, clear: room)
        fit = target
        if let animation { withAnimation(animation) { camera = target } } else { camera = target }
    }

    /// Forgets where cards were let go once the server has them there, and fits a project that was
    /// not moved about when a service came or went.
    private func settle() {
        for item in items { if let p = cards.moved[item.id], p == CGPoint(x: item.x, y: item.y) { cards.moved[item.id] = nil } }
        for id in cards.moved.keys where !items.contains(where: { $0.id == id }) { cards.moved[id] = nil }
        if camera == fit, cards.held == nil { showAll(.travel) }
    }

    // MARK: Hands

    /// One finger, or the pointer held down, moves the view, and it glides on a little when let go.
    private var dragging: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                if pinch != nil || cards.held != nil { pan = nil; return }
                if pan?.start != value.startLocation { pan = (camera, value.startLocation) }
                guard let pan else { return }
                camera.offset = CGPoint(x: pan.camera.offset.x + value.translation.width, y: pan.camera.offset.y + value.translation.height)
            }
            .onEnded { value in
                defer { pan = nil }
                guard pan != nil, pinch == nil else { return }
                let v = value.velocity
                guard hypot(v.width, v.height) > 200 else { return }
                withAnimation(.timingCurve(0.2, 0.7, 0.3, 1, duration: 0.6)) {
                    camera.offset.x += v.width * 0.18
                    camera.offset.y += v.height * 0.18
                }
            }
    }

    private var pinching: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinch == nil { pinch = camera; pan = nil }
                guard let pinch else { return }
                camera = pinch.zoomed(to: pinch.scale * value.magnification, about: value.startLocation)
            }
            .onEnded { _ in pinch = nil }
    }

    #if os(macOS)
    private func scrolled(_ event: NSEvent, at point: CGPoint) {
        if event.modifierFlags.contains(.command) {
            let factor = exp(-event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1))
            camera = camera.zoomed(to: camera.scale * factor, about: point)
        } else {
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            camera.offset.x += event.scrollingDeltaX * step
            camera.offset.y += event.scrollingDeltaY * step
        }
    }

    private func zoom(_ kind: MacProjectCommands.Zoom) {
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        switch kind {
        case .zoomIn: withAnimation(.surface) { camera = camera.zoomed(to: camera.scale * 1.25, about: middle) }
        case .zoomOut: withAnimation(.surface) { camera = camera.zoomed(to: camera.scale / 1.25, about: middle) }
        case .actualSize: withAnimation(.surface) { camera = camera.zoomed(to: 1, about: middle) }
        case .fit: showAll(.panel)
        }
    }
    #endif
}

#if os(macOS)
/// Zooming by hand, for a mouse without a wheel: it shows while the pointer is over the map.
private struct MapZoom: View {
    let zoom: (MacProjectCommands.Zoom) -> Void
    @State private var near = false

    var body: some View {
        HStack(spacing: 0) {
            IconButton(.minus, "Zoom Out", size: 16) { zoom(.zoomOut) }
            IconButton(.maximize, "Show Everything", size: 16) { zoom(.fit) }
            IconButton(.plus, "Zoom In", size: 16) { zoom(.zoomIn) }
        }
        .padding(4)
        .glass()
        .padding(16)
        .opacity(near ? 1 : 0)
        .animation(.surface, value: near)
        .background(MacHoverArea(inside: $near))
    }
}

/// Whether the pointer is anywhere over the view's superview: the whole map, not only the control.
private struct MacHoverArea: NSViewRepresentable {
    @Binding var inside: Bool

    func makeNSView(context: Context) -> Tracker { let view = Tracker(); view.changed = { inside = $0 }; return view }
    func updateNSView(_ view: Tracker, context: Context) {}

    final class Tracker: NSView {
        var changed: (Bool) -> Void = { _ in }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let content = window?.contentView else { return }
            content.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { changed(true) }
        override func mouseExited(with event: NSEvent) { changed(false) }
    }
}
#endif

/// The cards and the lines between them, in the world's own units. It does not know the camera, so
/// looking around costs nothing here.
private struct MapWorld: View {
    let project: ProjectModel
    let services: [CanvasService]
    let connections: [Connection]
    let cards: MapCards
    let origin: CGPoint
    let scale: CGFloat
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @State private var pulses: [UUID: [Double]] = [:]

    var body: some View {
        let items = services.map(MapLayout.Item.init)
        let boxes = MapLayout.boxes(items, at: cards.positions(items)).mapValues { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        let focus = cards.held ?? cards.hovered
        ZStack(alignment: .topLeading) {
            ForEach(connections, id: \.self) { line in
                if let from = boxes[line.from], let to = boxes[line.to] {
                    MapLineView(from: from, to: to, lit: focus != nil && (line.from == focus || line.to == focus))
                }
            }
            ForEach(services) { item in
                if let box = boxes[item.id] {
                    let held = cards.held == item.id
                    ServiceCard(item: item, installation: project.installation, pulse: pulses[item.id],
                                open: { route.open(service: item.id) }, openVolume: { route.open(volume: $0) })
                        .scaleEffect(held ? 1.03 : 1)
                        .shadow(color: .black.opacity(held ? 0.3 : 0), radius: 24, y: 14)
                        .animation(.settle, value: held)
                        .offset(x: box.minX, y: box.minY)
                        .zIndex(held ? 2 : 1)
                        .onHover { inside in if inside { cards.hovered = item.id } else if cards.hovered == item.id { cards.hovered = nil } }
                        .gesture(carrying(item.id, from: CGPoint(x: box.minX + origin.x, y: box.minY + origin.y)))
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }
        }
        .animation(cards.held == nil ? .timingCurve(0.22, 1, 0.36, 1, duration: 0.52) : nil, value: boxes)
        .task(id: project.environmentID) {
            while !Task.isCancelled {
                await readPulses()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    // MARK: Carrying a card

    #if os(macOS)
    /// The pointer moves a card at once; a click still opens it.
    private func carrying(_ id: UUID, from: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { carry(id, from: from, by: $0.translation) }
            .onEnded { _ in letGo() }
    }
    #else
    /// A short hold lifts a card, long enough that a drag over the map still moves the view.
    private func carrying(_ id: UUID, from: CGPoint) -> some Gesture {
        LongPressGesture(minimumDuration: 0.2, maximumDistance: 6)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { value in
                switch value {
                case .first(true): carry(id, from: from, by: .zero)
                case .second(true, let drag): carry(id, from: from, by: drag?.translation ?? .zero)
                default: break
                }
            }
            .onEnded { _ in letGo() }
    }
    #endif

    private func carry(_ id: UUID, from: CGPoint, by translation: CGSize) {
        if cards.held != id {
            cards.held = id
            cards.from = from
            cards.heldAt = from
        }
        let start = cards.from ?? from, dot = MapLayout.dot
        // Cards go from dot to dot, so they line up by themselves.
        let to = CGPoint(x: ((start.x + translation.width / scale) / dot).rounded() * dot, y: ((start.y + translation.height / scale) / dot).rounded() * dot)
        if to != cards.heldAt, translation != .zero { cards.heldAt = to }
    }

    /// Lets the card go where it is and keeps it there. Cards that only the screen had spread out are
    /// pinned where they are seen, so that they do not jump once the pile is broken up.
    private func letGo() {
        guard let held = cards.held else { return }
        let items = services.map(MapLayout.Item.init)
        let now = cards.positions(items)
        cards.held = nil
        cards.heldAt = nil
        cards.from = nil
        let saves = items.compactMap { item in now[item.id].flatMap { p in p == CGPoint(x: item.x, y: item.y) ? nil : (item.id, p) } }
        guard now[held] != nil, !saves.isEmpty else { return }
        for (id, p) in saves { cards.moved[id] = p }
        Task {
            do { for (id, p) in saves { try await project.move(id, to: p) } } catch {
                cards.moved = [:]
                toasts.fail(error)
            }
        }
    }

    // MARK: The last hour

    private struct Series: Decodable, Sendable {
        struct Line: Decodable, Sendable { let id: String; let values: [Double?]? }
        let series: [Line]?
    }

    private func readPulses() async {
        var query = project.query
        query["metric"] = "requests"
        query["since"] = "1h"
        guard let answer: Series = try? await project.client.get("/projects/\(project.id.uuidString)/observability", query: query) else { return }
        var out: [UUID: [Double]] = [:]
        for line in answer.series ?? [] {
            // The minute still running holds part of its requests: it would always look like a drop.
            let values = (line.values ?? []).dropLast().map { $0 ?? 0 }
            if values.count > 1, values.contains(where: { $0 > 0 }), let id = UUID(uuidString: line.id) { out[id] = values }
        }
        pulses = out
    }
}

/// A service using another: a dashed line with right angles, ending in an arrow at the one it uses.
/// It is quiet, and lit while the pointer is on a card it touches.
private struct MapLineView: View {
    let from: CGRect
    let to: CGRect
    let lit: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack(alignment: .topLeading) {
            if lit, !still {
                TimelineView(.animation) { time in
                    line(phase: time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8 * -10)
                }
            } else {
                line(phase: 0)
            }
            MapArrow(from: from, to: to).fill(lit ? .fg : .edge)
        }
        .zIndex(lit ? 0.5 : 0)
        .animation(.surface, value: lit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func line(phase: CGFloat) -> some View {
        MapPath(from: from, to: to).stroke(lit ? .fg : .edge, style: StrokeStyle(lineWidth: lit ? 1.5 : 1.25, dash: [5, 5], dashPhase: phase))
    }
}

private typealias TwoRects = AnimatablePair<CGRect.AnimatableData, CGRect.AnimatableData>

/// The line follows its cards while they glide.
private struct MapPath: Shape {
    var from: CGRect
    var to: CGRect
    var animatableData: AnimatablePair<CGRect.AnimatableData, CGRect.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set { from.animatableData = newValue.first; to.animatableData = newValue.second }
    }
    func path(in _: CGRect) -> Path { MapLine(from: from, to: to, gap: 4).path(radius: 12, short: MapLine.arrowLength) }
}

private struct MapArrow: Shape {
    var from: CGRect
    var to: CGRect
    var animatableData: AnimatablePair<CGRect.AnimatableData, CGRect.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set { from.animatableData = newValue.first; to.animatableData = newValue.second }
    }
    func path(in _: CGRect) -> Path { MapLine(from: from, to: to, gap: 4).arrow() }
}

/// The dots cards stand on, drawn for the screen from the camera, so they move with the cards.
private struct MapDots: Shape {
    var offset: CGPoint
    var scale: CGFloat

    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGFloat> {
        get { AnimatablePair(offset.animatableData, scale) }
        set { offset.animatableData = newValue.first; scale = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var gap = MapLayout.dot * scale
        // Far out, every other dot: the pattern stays a pattern instead of a grey wash.
        while gap < 9 { gap *= 2 }
        let radius = max(0.7 * scale, 0.5)
        func first(_ v: CGFloat) -> CGFloat { let r = v.truncatingRemainder(dividingBy: gap); return r > 0 ? r - gap : r }
        var path = Path()
        for y in stride(from: first(offset.y), through: rect.height + gap, by: gap) {
            for x in stride(from: first(offset.x), through: rect.width + gap, by: gap) {
                path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            }
        }
        return path
    }
}
