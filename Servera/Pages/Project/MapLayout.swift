import SwiftUI

/// Where a project's cards stand, the same as in the dashboard (canvasLayout.ts): on the map itself
/// and on the small one a project's card shows.
enum MapLayout {
    static let cardWidth: CGFloat = 280
    static let cardHeight: CGFloat = 80
    /// A card with its volume under it.
    static let withVolume: CGFloat = 113
    /// The dots of the map; cards move from one to the next.
    static let dot: CGFloat = 20
    private static let across: CGFloat = 360
    private static let down: CGFloat = 180

    struct Item: Hashable, Sendable {
        let id: UUID
        let x: Double
        let y: Double
        let volume: Bool
        var height: CGFloat { volume ? MapLayout.withVolume : MapLayout.cardHeight }
    }

    /// Services that were never placed share a spot (a project made by a script puts them all at the
    /// same one): they are spread on a grid, on the screen only, until someone moves a card.
    static func positions(_ items: [Item]) -> [UUID: CGPoint] {
        struct Spot: Hashable { let x: Int, y: Int; init(_ p: CGPoint) { x = Int(p.x.rounded()); y = Int(p.y.rounded()) } }
        var out: [(id: UUID, at: CGPoint)] = []
        var taken = Set<Spot>()
        var slot = 0
        for item in items {
            var p = CGPoint(x: item.x, y: item.y)
            if taken.contains(Spot(p)) {
                repeat {
                    p = CGPoint(x: CGFloat(slot % 4) * across, y: CGFloat(slot / 4) * down)
                    slot += 1
                } while taken.contains(Spot(p))
            }
            taken.insert(Spot(p))
            out.append((item.id, p))
        }
        return apart(out)
    }

    /// Whether two cards, whatever hangs under them, would have less than a dot between them.
    private static func collide(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < cardWidth + dot && abs(a.y - b.y) < withVolume + dot }

    /// Cards placed by hand when they were narrower can overlap now: the lower one moves down.
    private static func apart(_ placed: [(id: UUID, at: CGPoint)]) -> [UUID: CGPoint] {
        var done: [CGPoint] = []
        var out: [UUID: CGPoint] = [:]
        for (id, at) in placed.sorted(by: { ($0.at.y, $0.at.x) < ($1.at.y, $1.at.x) }) {
            var p = at
            var tries = 0
            while tries < 50, done.contains(where: { collide($0, p) }) {
                p.y += dot
                tries += 1
            }
            done.append(p)
            out[id] = p
        }
        return out
    }

    /// Where a card that was let go comes to rest: there, or in the nearest free place beside what is
    /// there already.
    static func resting(_ at: CGPoint, among others: some Collection<CGPoint>) -> CGPoint {
        let near = others.filter { abs($0.x - at.x) < 3 * across && abs($0.y - at.y) < 3 * down }
        guard near.contains(where: { collide($0, at) }) else { return at }
        var best = at, least = CGFloat.infinity
        for x in stride(from: -across, through: across, by: dot) {
            for y in stride(from: -down, through: down, by: dot) where hypot(x, y) < least {
                let p = CGPoint(x: at.x + x, y: at.y + y)
                if !near.contains(where: { collide($0, p) }) { (best, least) = (p, hypot(x, y)) }
            }
        }
        return best
    }

    // MARK: From card to card

    enum Way { case left, right, up, down }

    /// Row by row from the top, each from the left. Cards less than half a card apart stand in one row.
    static func reading(_ places: [UUID: CGPoint]) -> [UUID] {
        var rows: [[(id: UUID, at: CGPoint)]] = []
        for (id, at) in places.sorted(by: { ($0.value.y, $0.value.x) < ($1.value.y, $1.value.x) }) {
            if let first = rows.last?.first, at.y - first.at.y < cardHeight / 2 { rows[rows.count - 1].append((id, at)) } else { rows.append([(id, at)]) }
        }
        return rows.flatMap { $0.sorted { $0.at.x < $1.at.x }.map(\.id) }
    }

    /// The card an arrow leads to: the nearest that way, one straight ahead before one off to the
    /// side. Left and right stay near the row; up and down take whatever the next row has.
    static func next(_ way: Way, from: UUID, in places: [UUID: CGPoint]) -> UUID? {
        guard let here = places[from] else { return nil }
        let level = way == .left || way == .right
        var best: (id: UUID, cost: CGFloat)?
        for id in reading(places) {
            guard let at = places[id] else { continue }
            let dx = at.x - here.x, dy = at.y - here.y
            let ahead = switch way { case .left: -dx; case .right: dx; case .up: -dy; case .down: dy }
            let aside = abs(level ? dy : dx)
            if level ? ahead <= 0 || aside > ahead : ahead < cardHeight / 2 { continue }
            let cost = ahead + 2 * aside
            if best == nil || cost < best!.cost { best = (id, cost) }
        }
        return best?.id
    }

    static func boxes(_ items: [Item], at positions: [UUID: CGPoint]) -> [UUID: CGRect] {
        var out: [UUID: CGRect] = [:]
        for item in items {
            guard let p = positions[item.id] else { continue }
            out[item.id] = CGRect(x: p.x, y: p.y, width: cardWidth, height: item.height)
        }
        return out
    }

    static func bounds(_ boxes: some Collection<CGRect>) -> CGRect {
        guard let first = boxes.first else { return .zero }
        return boxes.dropFirst().reduce(first) { $0.union($1) }
    }
}

extension MapLayout.Item {
    init(_ item: CanvasService) {
        self.init(id: item.id, x: item.service.canvasX ?? 0, y: item.service.canvasY ?? 0, volume: !(item.volumes ?? []).isEmpty)
    }

    init(_ preview: ServicePreview) {
        self.init(id: preview.id, x: preview.canvasX ?? 0, y: preview.canvasY ?? 0, volume: preview.volume == true)
    }
}

/// The way of a line between two cards (connectionPath.ts): from the sides that face each other, the
/// ends sliding toward one another, straight where the cards share enough of a side.
struct MapLine: Equatable {
    var from: CGPoint
    var to: CGPoint
    /// It leaves and enters at the sides, instead of above and below.
    var across: Bool
    /// Where it bends: midway between the cards, so that lines from both sides run as one.
    var bend: CGFloat

    /// Room between a card and the start of its line; the arrow touches the card it points at.
    init(from s: CGRect, to t: CGRect, gap: CGFloat) {
        let hGap = abs(t.midX - s.midX) - (s.width + t.width) / 2
        let vGap = abs(t.midY - s.midY) - (s.height + t.height) / 2
        across = hGap >= vGap
        if across {
            let right = t.midX >= s.midX
            let top = max(s.minY, t.minY), bottom = min(s.maxY, t.maxY)
            let shared: CGFloat? = bottom - top >= 24 ? (top + bottom) / 2 : nil
            from = CGPoint(x: right ? s.maxX + gap : s.minX - gap, y: shared ?? Self.slide(s.minY, s.height, t.midY))
            to = CGPoint(x: right ? t.minX : t.maxX, y: shared ?? Self.slide(t.minY, t.height, s.midY))
            bend = ((right ? s.maxX : s.minX) + to.x) / 2
        } else {
            let below = t.midY >= s.midY
            let left = max(s.minX, t.minX), right = min(s.maxX, t.maxX)
            let shared: CGFloat? = right - left >= 24 ? (left + right) / 2 : nil
            from = CGPoint(x: shared ?? Self.slide(s.minX, s.width, t.midX), y: below ? s.maxY + gap : s.minY - gap)
            to = CGPoint(x: shared ?? Self.slide(t.minX, t.width, s.midX), y: below ? t.minY : t.maxY)
            bend = ((below ? s.maxY : s.minY) + to.y) / 2
        }
    }

    /// As close to `toward` as the side allows, a quarter of the side away from its corners.
    private static func slide(_ start: CGFloat, _ length: CGFloat, _ toward: CGFloat) -> CGFloat {
        let margin = min(max(length * 0.25, 20), length / 2)
        return min(max(toward, start + margin), start + length - margin)
    }

    /// Which way it points where it ends.
    var direction: CGVector {
        across ? CGVector(dx: to.x >= from.x ? 1 : -1, dy: 0) : CGVector(dx: 0, dy: to.y >= from.y ? 1 : -1)
    }

    /// Right angles with round corners, `short` of its end by the arrow's length. `back`: drawn from
    /// its end, so that its dashes line up with those of others that end there.
    func path(radius: CGFloat, short: CGFloat = 0, back: Bool = false) -> Path {
        let end = CGPoint(x: to.x - direction.dx * short, y: to.y - direction.dy * short)
        var points = [from]
        if across, abs(from.y - end.y) >= 0.5 {
            points += [CGPoint(x: bend, y: from.y), CGPoint(x: bend, y: end.y)]
        } else if !across, abs(from.x - end.x) >= 0.5 {
            points += [CGPoint(x: from.x, y: bend), CGPoint(x: end.x, y: bend)]
        }
        points.append(end)
        if back { points.reverse() }
        var path = Path()
        path.move(to: points[0])
        for i in 1..<points.count {
            guard i < points.count - 1 else { path.addLine(to: points[i]); break }
            let corner = points[i]
            let before = hypot(corner.x - points[i - 1].x, corner.y - points[i - 1].y), after = hypot(points[i + 1].x - corner.x, points[i + 1].y - corner.y)
            path.addArc(tangent1End: corner, tangent2End: points[i + 1], radius: min(radius, before / 2, after / 2))
        }
        return path
    }

    static let arrowLength: CGFloat = 7

    func arrow(_ size: CGFloat = 1) -> Path {
        let d = direction, half: CGFloat = 4.5 * size, length = Self.arrowLength * size
        let base = CGPoint(x: to.x - d.dx * length, y: to.y - d.dy * length)
        var path = Path()
        path.move(to: to)
        path.addLine(to: CGPoint(x: base.x - d.dy * half, y: base.y + d.dx * half))
        path.addLine(to: CGPoint(x: base.x + d.dy * half, y: base.y - d.dx * half))
        path.closeSubpath()
        return path
    }
}
