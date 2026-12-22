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
    private static let across: CGFloat = 340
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

    /// Cards placed by hand when they were narrower can overlap now: the lower one moves down.
    private static func apart(_ placed: [(id: UUID, at: CGPoint)]) -> [UUID: CGPoint] {
        var done: [CGPoint] = []
        var out: [UUID: CGPoint] = [:]
        for (id, at) in placed.sorted(by: { ($0.at.y, $0.at.x) < ($1.at.y, $1.at.x) }) {
            var p = at
            var tries = 0
            while tries < 50, done.contains(where: { abs($0.x - p.x) < cardWidth + 24 && abs($0.y - p.y) < withVolume + 24 }) {
                p.y += 24
                tries += 1
            }
            done.append(p)
            out[id] = p
        }
        return out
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
        } else {
            let below = t.midY >= s.midY
            let left = max(s.minX, t.minX), right = min(s.maxX, t.maxX)
            let shared: CGFloat? = right - left >= 24 ? (left + right) / 2 : nil
            from = CGPoint(x: shared ?? Self.slide(s.minX, s.width, t.midX), y: below ? s.maxY + gap : s.minY - gap)
            to = CGPoint(x: shared ?? Self.slide(t.minX, t.width, s.midX), y: below ? t.minY : t.maxY)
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

    /// Right angles with round corners, `short` of its end by the arrow's length.
    func path(radius: CGFloat, short: CGFloat = 0) -> Path {
        let end = CGPoint(x: to.x - direction.dx * short, y: to.y - direction.dy * short)
        var points = [from]
        if across, abs(from.y - end.y) >= 0.5 {
            let mid = (from.x + end.x) / 2
            points += [CGPoint(x: mid, y: from.y), CGPoint(x: mid, y: end.y)]
        } else if !across, abs(from.x - end.x) >= 0.5 {
            let mid = (from.y + end.y) / 2
            points += [CGPoint(x: from.x, y: mid), CGPoint(x: end.x, y: mid)]
        }
        points.append(end)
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

    func arrow() -> Path {
        let d = direction, half: CGFloat = 4.5
        let base = CGPoint(x: to.x - d.dx * Self.arrowLength, y: to.y - d.dy * Self.arrowLength)
        var path = Path()
        path.move(to: to)
        path.addLine(to: CGPoint(x: base.x - d.dy * half, y: base.y + d.dx * half))
        path.addLine(to: CGPoint(x: base.x + d.dy * half, y: base.y - d.dx * half))
        path.closeSubpath()
        return path
    }
}
