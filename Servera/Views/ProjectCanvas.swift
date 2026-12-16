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

/// The project's canvas as the dashboard draws it: the cards where the project placed them, on dots
/// that move with the view, joined by dashed lines from a service to the services it uses. Drag to
/// look around, pinch to zoom, touch and hold a card to move it; a tap opens the service.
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
    let move: (UUID, CGPoint) -> Void

    static let nodeWidth: CGFloat = 292
    static let grid: CGFloat = 20
    private static let minScale: CGFloat = 0.25
    private static let maxScale: CGFloat = 1.75

    @State private var camera = Camera()
    @State private var fitted = false
    @State private var heights: [UUID: CGFloat] = [:]
    @State private var size: CGSize = .zero
    @State private var dragging: (id: UUID, translation: CGSize)?
    @State private var lifted: UUID?
    @State private var moved: [UUID: CGPoint] = [:]
    @State private var pan: CGSize = .zero
    /// A pinch took over this drag: its movement is the pinch's now.
    @State private var panBlocked = false
    @State private var pinchStart: Camera?

    var body: some View {
        let positions = layout()
        let view = livecamera
        ZStack(alignment: .topLeading) {
            Dots(camera: view)
            Edges(connections: connections, boxes: boxes(positions), camera: view, focus: selectedID ?? lifted)
            ForEach(services) { item in
                node(item, at: positions[item.id] ?? .zero, camera: view)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .clipped()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { new in
            size = new
            if !fitted, !services.isEmpty, new.width > 0 { fit(animated: false) }
        }
        .gesture(panGesture.simultaneously(with: pinchGesture))
        .onTapGesture(count: 2) { location in
            withAnimation(.smooth(duration: 0.35)) {
                camera = camera.zoomed(to: min(camera.scale * 1.6, Self.maxScale), about: location)
            }
        }
        .onTapGesture { if selectedID != nil { selectedID = nil } }
        .overlay(alignment: .bottomLeading) { controls }
        .onChange(of: selectedID) { _, id in if let id { center(on: id) } }
        .onChange(of: visibleHeight) { if let id = selectedID { center(on: id) } }
        .onChange(of: visibleWidth) { if let id = selectedID { center(on: id) } }
        .onChange(of: services.count) { if !fitted { fit(animated: false) } }
        .sensoryFeedback(.selection, trigger: selectedID)
        .sensoryFeedback(.impact(weight: .medium), trigger: lifted) { _, new in new != nil }
    }

    /// The camera with the pan in progress.
    private var livecamera: Camera {
        var c = camera
        c.offset.x += pan.width
        c.offset.y += pan.height
        return c
    }

    // MARK: Cards

    private func node(_ item: CanvasService, at origin: CGPoint, camera view: Camera) -> some View {
        let isDragging = dragging?.id == item.id
        let translation = isDragging ? dragging!.translation : .zero
        let point = view.screen(origin)
        let selected = selectedID == item.id
        let dimmed = selectedID != nil && !selected && !neighbours.contains(item.id)
        return ServiceNode(item: item, selected: selected || lifted == item.id)
            .frame(width: Self.nodeWidth)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[item.id] = $0 }
            .scaleEffect(lifted == item.id ? 1.04 : selected ? 1.02 : 1)
            .shadow(color: .black.opacity(lifted == item.id ? 0.35 : 0), radius: 24, y: 14)
            .opacity(dimmed ? 0.45 : 1)
            .scaleEffect(view.scale, anchor: .topLeading)
            .offset(x: point.x + translation.width, y: point.y + translation.height)
            .zIndex(isDragging || lifted == item.id ? 2 : selected ? 1 : 0)
            .animation(.smooth(duration: 0.25), value: selected)
            .animation(.smooth(duration: 0.25), value: dimmed)
            .animation(.spring(duration: 0.3, bounce: 0.25), value: lifted)
            .onTapGesture { selectedID = item.id }
            .gesture(moveGesture(for: item.id, origin: origin))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Open") { selectedID = item.id }
    }

    private var neighbours: Set<UUID> {
        guard let id = selectedID else { return [] }
        return Set(connections.flatMap { c in c.from == id ? [c.to] : c.to == id ? [c.from] : [] })
    }

    /// Touch and hold lifts a card; dragging moves it, and it lands on the grid when let go.
    private func moveGesture(for id: UUID, origin: CGPoint) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { value in
                switch value {
                case .second(true, let drag):
                    if lifted != id { lifted = id }
                    dragging = (id, drag?.translation ?? .zero)
                default:
                    break
                }
            }
            .onEnded { value in
                guard case .second(true, let drag) = value else { lifted = nil; return }
                let t = drag?.translation ?? .zero
                let world = CGPoint(x: origin.x + t.width / camera.scale, y: origin.y + t.height / camera.scale)
                let snapped = CGPoint(x: (world.x / Self.grid).rounded() * Self.grid, y: (world.y / Self.grid).rounded() * Self.grid)
                withAnimation(.spring(duration: 0.3, bounce: 0.2)) {
                    moved[id] = snapped
                    dragging = nil
                    lifted = nil
                }
                if snapped != origin { move(id, snapped) }
            }
    }

    // MARK: Looking around

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard dragging == nil, lifted == nil, !panBlocked else { return }
                pan = value.translation
            }
            .onEnded { value in
                defer { pan = .zero; panBlocked = false }
                guard dragging == nil, lifted == nil, !panBlocked else { return }
                pan = .zero
                camera.offset.x += value.translation.width
                camera.offset.y += value.translation.height
                // Let it glide on, as a scroll view does.
                let fling = CGSize(width: (value.predictedEndTranslation.width - value.translation.width) * 0.5,
                                   height: (value.predictedEndTranslation.height - value.translation.height) * 0.5)
                withAnimation(.smooth(duration: 0.5)) {
                    camera.offset.x += fling.width
                    camera.offset.y += fling.height
                }
            }
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil {
                    // What the fingers dragged so far stays; from here the pinch moves the view.
                    camera.offset.x += pan.width
                    camera.offset.y += pan.height
                    pan = .zero
                    panBlocked = true
                    pinchStart = camera
                }
                let start = pinchStart ?? camera
                let scale = min(max(start.scale * value.magnification, Self.minScale), Self.maxScale)
                camera = start.zoomed(to: scale, about: value.startLocation)
            }
            .onEnded { _ in pinchStart = nil }
    }

    private var controls: some View {
        Button {
            fit(animated: true)
        } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.fg)
                .frame(width: 44, height: 44)
        }
        .modifier(GlassCircle())
        .padding(16)
        .accessibilityLabel("Fit the canvas")
    }

    // MARK: Layout

    /// Where each card is drawn: as the project placed it, with cards that share a spot spread on a
    /// grid (canvasLayout.ts), and a card just moved where it was let go.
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
            var origin = p
            if let d = dragging, d.id == id {
                origin.x += d.translation.width / camera.scale
                origin.y += d.translation.height / camera.scale
            }
            out[id] = CGRect(origin: origin, size: CGSize(width: Self.nodeWidth, height: heights[id] ?? 140))
        }
        return out
    }

    /// The whole project in view, as the dashboard opens it: 12% around, never larger than life.
    private func fit(animated: Bool) {
        let rects = Array(boxes(layout()).values)
        guard let first = rects.first, size.width > 0 else { return }
        let bounds = rects.dropFirst().reduce(first) { $0.union($1) }
        let height = visibleHeight ?? size.height
        let scale = min(max(min(size.width * 0.76 / bounds.width, height * 0.76 / bounds.height), Self.minScale), 1)
        let target = Camera(offset: CGPoint(x: size.width / 2 - bounds.midX * scale, y: height / 2 - bounds.midY * scale), scale: scale)
        fitted = true
        if animated { withAnimation(.smooth(duration: 0.45)) { camera = target } } else { camera = target }
    }

    /// The selected card in the middle of what the sheet leaves in view, as the dashboard centres it
    /// beside its panel.
    private func center(on id: UUID) {
        guard let box = boxes(layout())[id], size.width > 0 else { return }
        let height = visibleHeight ?? size.height
        let width = max(visibleWidth ?? size.width, 320)
        let scale = min(max(camera.scale, min(1, width * 0.85 / Self.nodeWidth)), 1.15)
        let target = Camera(offset: CGPoint(x: width / 2 - box.midX * scale, y: height / 2 - box.midY * scale), scale: scale)
        withAnimation(.spring(duration: 0.55, bounce: 0.1)) { camera = target }
    }
}

// MARK: - Dots

/// The canvas's dots: 20 world units apart, growing and moving with the view (React Flow's dots).
private struct Dots: View {
    let camera: Camera

    var body: some View {
        SwiftUI.Canvas { context, size in
            var gap = ProjectCanvas.grid * camera.scale
            // Far out, every other dot: the pattern stays a pattern instead of a grey wash.
            while gap < 9 { gap *= 2 }
            let radius = max(0.7 * camera.scale, 0.5)
            let startX = camera.offset.x.truncatingRemainder(dividingBy: gap) - gap
            let startY = camera.offset.y.truncatingRemainder(dividingBy: gap) - gap
            var path = Path()
            var y = startY
            while y < size.height + gap {
                var x = startX
                while x < size.width + gap {
                    path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                    x += gap
                }
                y += gap
            }
            context.fill(path, with: .color(Theme.canvasDotPlain))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Edges

/// The connections: a dashed, right-angled line from the service that uses to the service used,
/// ending in an arrow (ConnectionEdge.tsx). Lines that touch the selected card are lit and flow;
/// the rest fade.
private struct Edges: View {
    let connections: [Connection]
    let boxes: [UUID: CGRect]
    let camera: Camera
    let focus: UUID?

    var body: some View {
        TimelineView(.animation(paused: focus == nil)) { timeline in
            SwiftUI.Canvas { context, _ in
                let phase = CGFloat(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8) * -10
                for c in connections {
                    guard let s = boxes[c.from], let t = boxes[c.to] else { continue }
                    let touches = focus != nil && (c.from == focus || c.to == focus)
                    let faded = focus != nil && !touches
                    let route = Self.route(from: s, to: t)
                    let line = Self.rounded(route.points.map(camera.screen), radius: 5 * camera.scale)
                    let color = touches ? Theme.fg : Theme.edge
                    var ctx = context
                    ctx.opacity = faded ? 0.12 : 1
                    ctx.stroke(line, with: .color(color),
                               style: StrokeStyle(lineWidth: (touches ? 1.5 : 1.25) * max(camera.scale, 0.6),
                                                  dash: [5 * camera.scale, 5 * camera.scale],
                                                  dashPhase: touches ? phase * camera.scale : 0))
                    ctx.fill(Self.arrow(tip: camera.screen(route.tip), direction: route.direction, scale: camera.scale), with: .color(color))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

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

    static func arrow(tip: CGPoint, direction d: CGVector, scale: CGFloat) -> Path {
        let length = arrowLength * scale, half = arrowHalf * scale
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
