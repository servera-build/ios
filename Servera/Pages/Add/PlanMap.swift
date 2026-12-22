import SwiftUI

/// The project a Compose file becomes, before any of it exists: the cards, lines and dots of the map,
/// in the places they will have.
struct PlanMap: View {
    let services: [ComposeService]
    let positions: [String: [Double]]
    /// What the bar and the pill cover.
    let room: EdgeInsets
    let open: (String) -> Void
    @State private var camera = MapCamera()
    /// Where the last fit put the camera: while it is still there, another size fits again.
    @State private var fit: MapCamera?
    @State private var size: CGSize = .zero
    @State private var pan: (camera: MapCamera, start: CGPoint)?
    @State private var pinch: MapCamera?
    @State private var hovered: String?

    var body: some View {
        let boxes = boxes
        let world = MapLayout.bounds(boxes.values).insetBy(dx: -400, dy: -400)
        Color.clear
            .overlay(alignment: .topLeading) { PlanDots(offset: camera.offset, scale: camera.scale).fill(.canvasDot).allowsHitTesting(false) }
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(lines(boxes)) { line in PlanLine(from: line.from, to: line.to, lit: hovered == line.user || hovered == line.used) }
                    ForEach(services) { service in
                        if let box = boxes[service.name] {
                            PlannedCard(service: service) { open(service.name) }
                                .onHover { inside in if inside { hovered = service.name } else if hovered == service.name { hovered = nil } }
                                .offset(x: box.minX, y: box.minY)
                                .transition(.scale(scale: 0.92).combined(with: .opacity))
                        }
                    }
                }
                .offset(x: -world.minX, y: -world.minY)
                .frame(width: world.width, height: world.height, alignment: .topLeading)
                .animation(.travel, value: boxes)
                .scaleEffect(camera.scale, anchor: .topLeading)
                .offset(x: camera.offset.x + world.minX * camera.scale, y: camera.offset.y + world.minY * camera.scale)
            }
            .contentShape(.rect)
            .clipped()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { new in
                size = new
                if new.width > 0, fit == nil || camera == fit { showAll(nil) }
            }
            // Everything again when other services stand on the map, never for a keystroke.
            .onChange(of: services.map(\.name)) { old, _ in showAll(old.isEmpty ? nil : .travel) }
            .simultaneousGesture(dragging)
            .simultaneousGesture(pinching)
            .onTapGesture(count: 2) { at in withAnimation(.panel) { camera = camera.zoomed(to: camera.scale * 1.6, about: at) } }
            #if os(macOS)
            .background(MacScrollCatcher { event, point in scrolled(event, at: point); return true })
            #endif
    }

    private var boxes: [String: CGRect] {
        Dictionary(services.map { s in
            let at = positions[s.name] ?? []
            return (s.name, CGRect(x: at.first ?? 0, y: at.count > 1 ? at[1] : 0, width: MapLayout.cardWidth,
                                   height: (s.volumes ?? []).isEmpty ? MapLayout.cardHeight : MapLayout.withVolume))
        }, uniquingKeysWith: { a, _ in a })
    }

    private struct Line: Identifiable {
        let user: String, used: String
        let from: CGRect, to: CGRect
        var id: String { "\(user) \(used)" }
    }

    private func lines(_ boxes: [String: CGRect]) -> [Line] {
        services.flatMap { s in
            (s.uses ?? []).compactMap { used in
                guard let from = boxes[s.name], let to = boxes[used] else { return nil }
                return Line(user: s.name, used: used, from: from, to: to)
            }
        }
    }

    private func showAll(_ animation: Animation?) {
        guard size.width > 0 else { return }
        let target = MapCamera.fitting(MapLayout.bounds(boxes.values), in: size, clear: room)
        fit = target
        if let animation { withAnimation(animation) { camera = target } } else { camera = target }
    }

    // MARK: Hands, as on the map

    private var dragging: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                if pinch != nil { pan = nil; return }
                if pan?.start != value.startLocation { pan = (camera, value.startLocation) }
                guard let pan else { return }
                camera.offset = CGPoint(x: pan.camera.offset.x + value.translation.width, y: pan.camera.offset.y + value.translation.height)
            }
            .onEnded { value in
                defer { pan = nil }
                let v = value.velocity
                guard pan != nil, pinch == nil, hypot(v.width, v.height) > 200 else { return }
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
            camera = camera.zoomed(to: camera.scale * exp(-event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)), about: point)
        } else {
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            camera.offset.x += event.scrollingDeltaX * step
            camera.offset.y += event.scrollingDeltaY * step
        }
    }
    #endif
}

/// A line as the map draws its own; it follows its cards while they glide.
private struct PlanLine: View {
    let from: CGRect
    let to: CGRect
    let lit: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack(alignment: .topLeading) {
            if lit, !still {
                TimelineView(.animation) { time in
                    line(phase: time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8 * 10)
                }
            } else {
                line(phase: 0)
            }
            Way(from: from, to: to, arrow: true).fill(lit ? .fg : .edge)
        }
        .zIndex(lit ? 0.5 : 0)
        .animation(.surface, value: lit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func line(phase: CGFloat) -> some View {
        Way(from: from, to: to, arrow: false).stroke(lit ? .fg : .edge, style: StrokeStyle(lineWidth: lit ? 1.5 : 1.25, dash: [5, 5], dashPhase: phase))
    }

    private struct Way: Shape {
        var from: CGRect
        var to: CGRect
        let arrow: Bool

        var animatableData: AnimatablePair<CGRect.AnimatableData, CGRect.AnimatableData> {
            get { AnimatablePair(from.animatableData, to.animatableData) }
            set { from.animatableData = newValue.first; to.animatableData = newValue.second }
        }

        func path(in _: CGRect) -> Path {
            let way = MapLine(from: from, to: to, gap: 4)
            return arrow ? way.arrow(1) : way.path(radius: 12, short: MapLine.arrowLength, back: true)
        }
    }
}

/// The dots cards stand on.
private struct PlanDots: Shape {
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

/// A service that is not there yet, as its card will look (ServiceCard).
private struct PlannedCard: View {
    let service: ComposeService
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        let volumes = service.volumes ?? []
        Button(action: open) {
            VStack(spacing: 0) {
                card.zIndex(1)
                if let first = volumes.first { strip(first.path, more: volumes.count - 1) }
            }
        }
        .buttonStyle(CardPress())
        .frame(width: MapLayout.cardWidth)
        .onHover { hovered = $0 }
        .animation(.surface, value: hovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([service.shownName, service.line.text, reached?.label].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("planned-\(service.name)")
    }

    private var reached: (icon: Icons, label: String)? {
        guard service.build == nil else { return nil }
        return switch service.public {
        case "domain": (.globe, "Gets a domain")
        case "tcp": (.ethernetPort, "Gets a TCP proxy")
        default: nil
        }
    }

    private var card: some View {
        let line = service.line
        return HStack(spacing: 14) {
            service.icon(size: 28).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(service.shownName).font(.system(size: 16, weight: .semibold)).tracking(-0.16).foregroundStyle(.fg)
                Text(line.text).font(.system(size: 13)).foregroundStyle(line.warns ? .warning : .fgMuted).help(line.text)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let reached { Icon(reached.icon, size: 16).foregroundStyle(.fgSubtle).help(reached.label) }
        }
        .padding(.leading, 18)
        .padding(.trailing, 20)
        .frame(width: MapLayout.cardWidth, height: MapLayout.cardHeight)
        .background { RoundedRectangle(cornerRadius: Corner.card, style: .continuous).fill(.surface).depth(hovered ? .cardHover : .card, radius: Corner.card) }
        .contentShape(.rect(cornerRadius: Corner.card, style: .continuous))
    }

    private func strip(_ path: String, more: Int) -> some View {
        HStack(spacing: 8) {
            Icon(.hardDrive, size: 14)
            Text(path).lineLimit(1).truncationMode(.middle)
            if more > 0 { Text("+\(more)") }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .foregroundStyle(.fgMuted)
        .padding(.horizontal, 20)
        .frame(height: MapLayout.withVolume - MapLayout.cardHeight)
        .padding(.top, 20)
        .background(.surface2, in: .rect(bottomLeadingRadius: Corner.card, bottomTrailingRadius: Corner.card, style: .continuous))
        .padding(.top, -20)
    }
}
