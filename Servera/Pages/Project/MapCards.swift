import SwiftUI

/// The cards on the map: where each is seen, and what the hand and the keys are on. They move frame
/// by frame, and the lines between them with them.
@MainActor
@Observable
final class MapCards {
    /// Where each card is seen, in the world's units.
    private(set) var places: [UUID: CGPoint] = [:]
    private(set) var held: UUID?
    var hovered: UUID?
    var pressed: UUID?
    /// The card the keys are on, and whether that shows: only once keys were used.
    private(set) var focused: UUID?
    private(set) var ringed = false
    /// The one opened last: where the keys begin.
    @ObservationIgnored var last: UUID?

    private(set) var items: [MapLayout.Item] = []
    /// Let go, and not yet read back from the server.
    @ObservationIgnored private var moved: [UUID: CGPoint] = [:]
    /// Cards on their way to where they belong. Each has its own time: one that sets out does not stop another.
    @ObservationIgnored private var ways: [UUID: Way] = [:]
    private struct Way { let from, to: CGPoint; let start, seconds: Double }
    @ObservationIgnored private let clock = FrameClock()

    /// Whose lines are lit.
    var lit: UUID? { held ?? hovered ?? (ringed ? focused : nil) }

    func box(_ id: UUID) -> CGRect? {
        guard let p = places[id], let item = items.first(where: { $0.id == id }) else { return nil }
        return CGRect(x: p.x, y: p.y, width: MapLayout.cardWidth, height: item.height)
    }

    /// Where a card is or is on its way to.
    func goal(_ id: UUID) -> CGRect? {
        box(id).map { CGRect(origin: ways[id]?.to ?? $0.origin, size: $0.size) }
    }

    /// All of them, where they come to rest.
    var bounds: CGRect { MapLayout.bounds(items.compactMap { goal($0.id) }) }

    /// What is at a point of the world: a card, or the disk under one.
    func hit(_ p: CGPoint) -> (id: UUID, disk: Bool)? {
        for item in items.reversed() {
            guard let at = places[item.id], CGRect(x: at.x, y: at.y, width: MapLayout.cardWidth, height: item.height).contains(p) else { continue }
            return (item.id, p.y > at.y + MapLayout.cardHeight)
        }
        return nil
    }

    // MARK: From the server

    /// The services as they are now. Cards that stand somewhere else glide there; one in the hand
    /// stays in it.
    func read(_ next: [MapLayout.Item], over seconds: Double) {
        let first = items.isEmpty && places.isEmpty
        items = next
        for item in next { if moved[item.id] == CGPoint(x: item.x, y: item.y) { moved[item.id] = nil } }
        moved = moved.filter { id, _ in next.contains { $0.id == id } }
        let at = MapLayout.positions(next.map { item in moved[item.id].map { MapLayout.Item(id: item.id, x: $0.x, y: $0.y, volume: item.volume) } ?? item })
        places = places.filter { at[$0.key] != nil }
        ways = ways.filter { at[$0.key] != nil }
        if focused.map({ at[$0] == nil }) == true { focused = nil }
        if hovered.map({ at[$0] == nil }) == true { hovered = nil }
        glide(to: at.filter { $0.key != held }, over: first ? 0 : seconds)
    }

    // MARK: Moving

    private func glide(to targets: [UUID: CGPoint], over seconds: Double) {
        let start = CACurrentMediaTime()
        for (id, to) in targets where ways[id]?.to != to {
            ways[id] = nil
            guard let from = places[id], seconds > 0 else { if places[id] != to { places[id] = to }; continue }
            if from != to { ways[id] = Way(from: from, to: to, start: start, seconds: seconds) }
        }
        guard !ways.isEmpty else { return }
        clock.run { [weak self] now in
            guard let self else { return false }
            var next = self.places
            for (id, way) in self.ways {
                let t = min(max((now - way.start) / way.seconds, 0), 1), share = CGFloat(MapEye.curve.value(at: t))
                if next[id] != nil { next[id] = CGPoint(x: way.from.x + (way.to.x - way.from.x) * share, y: way.from.y + (way.to.y - way.from.y) * share) }
                if t >= 1 { self.ways[id] = nil }
            }
            self.places = next
            return !self.ways.isEmpty
        }
    }

    // MARK: In the hand

    func lift(_ id: UUID) {
        held = id
        pressed = nil
        ways[id] = nil
    }

    /// Cards go from dot to dot, so they line up by themselves.
    func carry(to p: CGPoint) {
        guard let held else { return }
        let dot = MapLayout.dot, to = CGPoint(x: (p.x / dot).rounded() * dot, y: (p.y / dot).rounded() * dot)
        if places[held] != to { places[held] = to }
    }

    /// Lets the card go where it is, or beside what is there already. What has to be saved: it, and
    /// with it any card that only the screen had spread out, so that none jumps once the pile is
    /// broken up.
    func drop(over seconds: Double) -> [UUID: CGPoint] {
        guard let id = held, let at = places[id] else { held = nil; return [:] }
        held = nil
        var now = Dictionary(uniqueKeysWithValues: items.compactMap { item in (ways[item.id]?.to ?? places[item.id]).map { (item.id, $0) } })
        now[id] = nil
        let rest = MapLayout.resting(at, among: now.values)
        now[id] = rest
        glide(to: [id: rest], over: seconds)
        let saves = now.filter { id, p in items.first { $0.id == id }.map { CGPoint(x: $0.x, y: $0.y) } != p }
        // It went nowhere: the others stay spread out on the screen only.
        guard saves[id] != nil else { return [:] }
        moved.merge(saves) { $1 }
        return saves
    }

    /// They could not be saved: they go back to where they were.
    func forget(_ ids: some Collection<UUID>) {
        for id in ids { moved[id] = nil }
        read(items, over: 0.32)
    }

    // MARK: The keys

    /// `loud`: it was the keys that led there.
    func focus(_ id: UUID?, loud: Bool) {
        if focused != id { focused = id }
        if ringed != (loud && id != nil) { ringed = loud && id != nil }
    }

    func step(_ way: MapLayout.Way) -> UUID? {
        guard let focused, ringed || last == nil else { return last.flatMap { places[$0] == nil ? nil : $0 } ?? MapLayout.reading(places).first }
        return MapLayout.next(way, from: focused, in: places)
    }

    func step(back: Bool) -> UUID? {
        let order = MapLayout.reading(places)
        guard let focused, let at = order.firstIndex(of: focused) else { return back ? order.last : order.first }
        let next = at + (back ? -1 : 1)
        return order.indices.contains(next) ? order[next] : nil
    }
}
