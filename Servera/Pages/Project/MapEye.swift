import SwiftUI

/// Where the map looks: the point on the screen where its world begins, and how large it is drawn.
struct MapCamera: Equatable {
    static let scales: ClosedRange<CGFloat> = 0.1...1.75

    var offset: CGPoint = .zero
    var scale: CGFloat = 1

    func world(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - offset.x) / scale, y: (p.y - offset.y) / scale) }
    func screen(_ r: CGRect) -> CGRect {
        CGRect(x: offset.x + r.minX * scale, y: offset.y + r.minY * scale, width: r.width * scale, height: r.height * scale)
    }

    /// The same view at another scale, about a point of the screen that stays where it is.
    func zoomed(to scale: CGFloat, about anchor: CGPoint) -> MapCamera {
        let scale = min(max(scale, Self.scales.lowerBound), Self.scales.upperBound)
        let w = world(anchor)
        return MapCamera(offset: CGPoint(x: anchor.x - w.x * scale, y: anchor.y - w.y * scale), scale: scale)
    }

    /// All of `bounds` in the middle of what the bars leave free, never larger than `largest`.
    static func fitting(_ bounds: CGRect, in size: CGSize, clear room: EdgeInsets, largest: CGFloat = 1) -> MapCamera {
        let free = CGRect(x: room.leading, y: room.top, width: max(size.width - room.leading - room.trailing, 1), height: max(size.height - room.top - room.bottom, 1))
        guard bounds.width > 0, bounds.height > 0 else { return MapCamera(offset: CGPoint(x: free.midX, y: free.midY)) }
        let scale = min(max(min(free.width / bounds.width, free.height / bounds.height), scales.lowerBound), largest)
        return MapCamera(offset: CGPoint(x: free.midX - bounds.midX * scale, y: free.midY - bounds.midY * scale), scale: scale)
    }

    /// On the way to another view. What stays in place while the scale changes stays in place all the
    /// way, so coming closer goes straight at what is looked at.
    func towards(_ to: MapCamera, _ t: CGFloat) -> MapCamera {
        guard abs(to.scale / scale - 1) > 0.02 else {
            return MapCamera(offset: CGPoint(x: offset.x + (to.offset.x - offset.x) * t, y: offset.y + (to.offset.y - offset.y) * t),
                             scale: scale + (to.scale - scale) * t)
        }
        let now = scale * pow(to.scale / scale, t)
        let share = (now - scale) / (to.scale - scale)
        return MapCamera(offset: CGPoint(x: offset.x + (to.offset.x - offset.x) * share, y: offset.y + (to.offset.y - offset.y) * share), scale: now)
    }
}

/// How near the map is, and with it how much a card says (docs/design.md, "The map").
enum MapDistance: Int, Comparable {
    case away, names, far, middle, near

    init(_ scale: CGFloat) {
        self = scale >= 0.8 ? .near : scale >= 0.55 ? .middle : scale >= Self.finger ? .far : scale >= 0.22 ? .names : .away
    }

    /// From here on a card is smaller than a finger.
    static let finger: CGFloat = 0.3
    static func < (a: MapDistance, b: MapDistance) -> Bool { a.rawValue < b.rawValue }
}

/// Calls back before each frame for as long as something moves.
@MainActor
final class FrameClock: NSObject {
    private var link: CADisplayLink?
    private var step: ((CFTimeInterval) -> Bool)?

    var runs: Bool { link != nil }

    /// `step` is given the time the frame will be seen at, and says whether there is more to come.
    func run(_ step: @escaping (CFTimeInterval) -> Bool) {
        self.step = step
        guard link == nil else { return }
        #if os(macOS)
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { _ = step(.greatestFiniteMagnitude); return }
        let link = screen.displayLink(target: self, selector: #selector(tick))
        #else
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        #endif
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        step = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        if step?(link.targetTimestamp) != true { stop() }
    }
}

/// The eye on the map. It moves frame by frame rather than by an animation, so a hand can take over
/// at any moment from exactly what is seen.
///
/// The cards are laid out at the size they are seen, never blown up, so their text is as sharp as
/// any. While the scale changes they are drawn again every few hundredths of it, and stretched by
/// the little in between.
@MainActor
@Observable
final class MapEye {
    private(set) var camera = MapCamera()
    /// The scale the cards are laid out at: the camera's, whenever it rests.
    private(set) var drawn: CGFloat = 1
    /// It has been pointed at something: before that there is nothing to show.
    private(set) var ready = false

    /// Less motion was asked for: it is there at once.
    @ObservationIgnored var still = false
    @ObservationIgnored private(set) var size: CGSize = .zero
    @ObservationIgnored private(set) var room = EdgeInsets()
    /// What there is to see, in the world's units.
    @ObservationIgnored var bounds: CGRect = .zero
    /// Where the last fit put it: while it is still there, nobody has looked around.
    @ObservationIgnored private var fitted: MapCamera?
    @ObservationIgnored private var goal: MapCamera?
    @ObservationIgnored private let clock = FrameClock()
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var refitting: Task<Void, Never>?

    private var untouched: Bool { fitted != nil && fitted == goal ?? camera }

    // MARK: The window

    /// The window's size, and what its bars cover. A turned phone, or a window a fifth larger or
    /// smaller, shows everything again; a smaller change does while nobody has looked around.
    func see(_ size: CGSize, clear room: EdgeInsets) {
        guard size.width > 0, size.height > 0 else { return }
        let was = self.size, roomWas = self.room
        self.size = size
        self.room = room
        if !ready { showAll(over: 0); ready = true; return }
        guard was != size || roomWas != room else { return }
        if untouched { showAll(over: 0); return }
        // What was in the middle stays there.
        set(MapCamera(offset: CGPoint(x: camera.offset.x + (size.width - was.width) / 2, y: camera.offset.y + (size.height - was.height) / 2), scale: camera.scale))
        guard abs(size.width / was.width - 1) > 0.2 || abs(size.height / was.height - 1) > 0.2 else { return }
        refitting?.cancel()
        refitting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { self?.showAll(over: 0.28) }
        }
    }

    // MARK: Looking

    func showAll(over seconds: Double) {
        let target = MapCamera.fitting(bounds, in: size, clear: room)
        fitted = target
        glide(to: target, over: seconds)
    }

    /// One card, near enough to read.
    func approach(_ box: CGRect, over seconds: Double) {
        glide(to: MapCamera.fitting(box, in: size, clear: room, largest: 0.8), over: seconds)
    }

    /// Moves just so far that a card is seen whole.
    func bring(_ box: CGRect, over seconds: Double) {
        guard size.width > 0 else { return }
        let seen = camera.screen(box)
        let free = CGRect(x: 16, y: room.top - 16, width: size.width - 32, height: size.height - room.top - room.bottom + 28)
        func shift(_ low: CGFloat, _ high: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
            low < from || high - low > to - from ? from - low : high > to ? to - high : 0
        }
        let dx = shift(seen.minX, seen.maxX, free.minX, free.maxX), dy = shift(seen.minY, seen.maxY, free.minY, free.maxY)
        guard dx != 0 || dy != 0 else { return }
        glide(to: MapCamera(offset: CGPoint(x: camera.offset.x + dx, y: camera.offset.y + dy), scale: camera.scale), over: seconds)
    }

    func isSeen(_ box: CGRect) -> Bool { CGRect(origin: .zero, size: size).contains(camera.screen(box)) }

    func zoom(by factor: CGFloat) {
        zoom(to: (goal ?? camera).scale * factor, about: CGPoint(x: size.width / 2, y: size.height / 2), over: 0.22)
    }

    func zoom(to scale: CGFloat, about point: CGPoint, over seconds: Double) { glide(to: camera.zoomed(to: scale, about: point), over: seconds) }

    // MARK: By hand

    /// A finger on the glass, or the pointer pressed: whatever moves stops there.
    func hold() {
        guard clock.runs else { return }
        clock.stop()
        goal = nil
        rest()
    }

    func pan(by d: CGSize) {
        hold()
        set(MapCamera(offset: CGPoint(x: camera.offset.x + d.width, y: camera.offset.y + d.height), scale: camera.scale))
    }

    func pinch(by factor: CGFloat, about point: CGPoint) {
        hold()
        set(camera.zoomed(to: camera.scale * factor, about: point))
    }

    /// Let go in motion: it runs on and slows down as a page does.
    func fling(_ velocity: CGSize) {
        guard !still, hypot(velocity.width, velocity.height) > 60 else { return }
        let from = camera.offset, start = CACurrentMediaTime(), slowing = 0.5
        clock.run { [weak self] now in
            guard let self else { return false }
            let left = exp(-max(now - start, 0) / slowing)
            let share = CGFloat(slowing * (1 - left))
            let next = MapCamera(offset: CGPoint(x: from.x + velocity.width * share, y: from.y + velocity.height * share), scale: self.camera.scale)
            self.set(next)
            return hypot(velocity.width, velocity.height) * left > 8 && self.camera == next
        }
    }

    // MARK: Moving

    private func glide(to target: MapCamera, over seconds: Double) {
        guard seconds > 0, !still, ready, camera != target else {
            clock.stop()
            goal = nil
            set(target, free: true)
            rest()
            return
        }
        let from = camera, start = CACurrentMediaTime()
        goal = target
        clock.run { [weak self] now in
            guard let self else { return false }
            let t = min(max((now - start) / seconds, 0), 1)
            self.set(t >= 1 ? target : from.towards(target, Self.curve.value(at: t)), free: true)
            if t >= 1 { self.goal = nil; self.rest() }
            return t < 1
        }
    }

    static let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.22, y: 1), endControlPoint: UnitPoint(x: 0.36, y: 1))

    /// `free` for a move that knows where it goes; a hand cannot push everything out of the window.
    private func set(_ next: MapCamera, free: Bool = false) {
        var next = next
        if !free, bounds.width > 0 {
            let seen = next.screen(bounds), edge: CGFloat = 72
            next.offset.x += max(0, edge - seen.maxX) - max(0, seen.minX - (size.width - edge))
            next.offset.y += max(0, room.top + 8 - seen.maxY) - max(0, seen.minY - (size.height - room.bottom - 8))
        }
        guard next != camera else { return }
        let scaled = next.scale != camera.scale
        camera = next
        guard scaled else { return }
        if abs(log(next.scale / drawn)) > 0.04 || MapDistance(next.scale) != MapDistance(drawn) { drawn = next.scale }
        resting?.cancel()
        resting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            if !Task.isCancelled { self?.rest() }
        }
    }

    private func rest() {
        resting?.cancel()
        if drawn != camera.scale { drawn = camera.scale }
    }
}
