import SwiftUI

/// A project seen from afar: its services where they stand on its map, and the lines between them.
/// Opening the project comes closer to the same picture (docs/design.md, "Projects").
struct ProjectMap: View {
    let services: [ServicePreview]
    let connections: [Connection]
    /// The pointer is on the card: its lines flow.
    var lively = false
    /// Opens a service straight from here; nil where a finger could not aim at it.
    var open: ((UUID) -> Void)?

    var body: some View {
        GeometryReader { geo in
            if services.isEmpty {
                // Nothing yet: the place the first service will take.
                RoundedRectangle(cornerRadius: Corner.control, style: .continuous)
                    .fill(.bg)
                    .overlay { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).strokeBorder(.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 4])) }
                    .overlay { Icon(.plus, size: 16).foregroundStyle(.fgSubtle) }
                    .frame(width: 116, height: 50)
                    .frame(width: geo.size.width, height: geo.size.height)
            } else {
                let picture = Picture(services, connections, in: geo.size)
                ZStack(alignment: .topLeading) {
                    Lines(lines: picture.lines, lively: lively)
                    ForEach(picture.nodes) { node in
                        MapNode(node: node, type: picture.type, open: open)
                            .frame(width: node.box.width, height: node.box.height)
                            .offset(x: node.box.minX, y: node.box.minY)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
        .accessibilityHidden(true)
    }

    struct Node: Identifiable {
        let service: ServicePreview
        let box: CGRect
        var id: UUID { service.id }

        /// The part above the volume, where the map has the name; type and mark shrink with the card.
        var face: CGFloat { service.volume == true ? (box.height * MapLayout.cardHeight / MapLayout.withVolume).rounded() : box.height }
        /// The size of a mark beside a name.
        var beside: CGFloat { min(16, max(12, box.width * 0.15), face * 0.68) }
        func fits(_ type: CGFloat, _ name: CGFloat) -> Bool { box.width >= beside + type / 2 + name + 10 }
    }

    /// The largest and the smallest a name is written, and how wide each name is then.
    private static let types: [CGFloat] = [11, 9.5]
    private static var widths: [String: [CGFloat]] = [:]
    private static func widths(of name: String) -> [CGFloat] {
        if let known = widths[name] { return known }
        let measured = types.map { ceil(NSAttributedString(string: name, attributes: [.font: UIFont.systemFont(ofSize: $0, weight: .medium)]).size().width) }
        widths[name] = measured
        return measured
    }

    /// Every card has its name, or none has: one name among many marks would look like the one that matters.
    static func type(of nodes: [Node]) -> CGFloat? {
        types.indices.first { i in nodes.allSatisfy { $0.fits(types[i], widths(of: $0.service.name)[i]) } }.map { types[$0] }
    }

    /// The map made small: the canvas's own geometry, then scaled, so a line leaves a card where it
    /// does there, and everything on whole points, so small cards stay sharp.
    private struct Picture {
        var nodes: [Node] = []
        var lines: [MapLine] = []
        /// How large names are written; nil is the marks alone.
        var type: CGFloat?

        init(_ services: [ServicePreview], _ connections: [Connection], in size: CGSize) {
            func room(_ side: CGFloat) -> CGFloat { min(24, side * 0.12) }
            guard size.width > 0, size.height > 0 else { return }
            let items = services.map(MapLayout.Item.init)
            let boxes = MapLayout.boxes(items, at: MapLayout.positions(items))
            let all = MapLayout.bounds(boxes.values)
            // One service does not fill the card: 0.4 is the largest a card gets.
            let scale = min((size.width - room(size.width) * 2) / all.width, (size.height - room(size.height) * 2) / all.height, 0.4)
            let dx = (size.width - all.width * scale) / 2, dy = (size.height - all.height * scale) / 2
            func x(_ v: CGFloat) -> CGFloat { (dx + (v - all.minX) * scale).rounded() }
            func y(_ v: CGFloat) -> CGFloat { (dy + (v - all.minY) * scale).rounded() }
            nodes = services.compactMap { s in
                boxes[s.id].map { b in Node(service: s, box: CGRect(x: x(b.minX), y: y(b.minY), width: (b.width * scale).rounded(), height: (b.height * scale).rounded())) }
            }
            type = ProjectMap.type(of: nodes)
            lines = connections.compactMap { c in
                guard let from = boxes[c.from], let to = boxes[c.to] else { return nil }
                var line = MapLine(from: from, to: to, gap: 0)
                line.from = CGPoint(x: x(line.from.x) + 0.5, y: y(line.from.y) + 0.5)
                line.to = CGPoint(x: x(line.to.x) + 0.5, y: y(line.to.y) + 0.5)
                line.bend = (line.across ? x(line.bend) : y(line.bend)) + 0.5
                return line
            }
        }
    }

    private struct Lines: View {
        let lines: [MapLine]
        let lively: Bool
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            if lively, !still, !lines.isEmpty {
                TimelineView(.animation) { time in
                    let phase = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9 * -6
                    drawn(.fgSubtle, phase: phase)
                }
            } else {
                drawn(.edge, phase: 0)
            }
        }

        private func drawn(_ ink: Ink, phase: CGFloat) -> some View {
            Path { path in for line in lines { path.addPath(line.path(radius: 4)) } }
                .stroke(ink, style: StrokeStyle(lineWidth: 1, dash: [3, 3], dashPhase: phase))
        }
    }
}

/// One service on a small map: its mark, its name where every card has room for all of its own ("postg…" says less
/// than the mark alone), and an edge in a colour only when it is down or on its way.
private struct MapNode: View {
    let node: ProjectMap.Node
    let type: CGFloat?
    let open: ((UUID) -> Void)?
    @State private var hovered = false

    var body: some View {
        if let open {
            Button { open(node.id) } label: { card.contentShape(.rect) }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .help("\(node.service.name) · \(state.label)")
        } else {
            card
        }
    }

    private var state: Word { node.service.word }
    @Environment(\.isAway) private var away

    private var card: some View {
        let s = node.service, size = node.box.size
        let word = state, failed = word.tone == .danger && !away, busy = word.busy && !away
        let off = word == Words.service("none") || word == Words.service("stopped")
        let face = node.face, icon = type == nil ? min(20, size.width * 0.6, face * 0.68) : node.beside
        let shape = RoundedRectangle(cornerRadius: max(5, min(9, size.height * 0.24)), style: .continuous)
        return VStack(spacing: 0) {
            HStack(spacing: (type ?? 0) / 2) {
                ServiceIcon(s, size: icon).saturation(off ? 0 : 1).opacity(off ? 0.5 : 1)
                if let type {
                    Text(s.name).font(.system(size: type, weight: .medium)).fixedSize().foregroundStyle(off ? .fgSubtle : .fg)
                }
            }
            .frame(width: size.width, height: face)
            if s.volume == true {
                Rectangle().fill(.surface2).overlay(alignment: .top) { Hairline() }
            }
        }
        .background(.surface)
        .clipShape(shape)
        .overlay { shape.strokeBorder(failed ? AnyShapeStyle(.danger.opacity(0.65)) : busy ? AnyShapeStyle(.warning.opacity(0.65)) : AnyShapeStyle(.borderStrong), lineWidth: 1) }
        .background { shape.stroke(.fg.opacity(hovered ? 0.12 : 0), lineWidth: 6) }
        .shadow(color: .black.opacity(0.1), radius: 3, y: 2)
        .animation(.surface, value: hovered)
    }
}
