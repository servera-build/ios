import AppKit
import Observation
import SwiftUI

/// The picture behind the entrance's words (docs/design.md, "The entrance"): one field of dots with a
/// hollow in it. While the hollow is open it holds a question; while it fills, Servera works; the mark
/// is cast in it; the empty mould stays and is where the first folder goes. Every scene starts from
/// wherever the last one was, so nothing jumps, whatever really happens and whenever.
@MainActor
@Observable
final class MacStage: EntranceScene {
    enum Scene: Equatable {
        case welcome, form, setup, stopped, ready, drop, building, live, gone
        /// The empty mould beside words, before anything is poured into it.
        case mould
    }

    private(set) var scene: Scene = .gone
    /// How far what is carried over the window is over the place that takes it.
    private(set) var over = 0.0
    private(set) var carried = false
    private(set) var handBelow = false
    /// The page of the app that went live, once there is a picture of it.
    var page: CGImage? { didSet { changed?() } }

    @ObservationIgnored var changed: (() -> Void)?
    @ObservationIgnored var reduced = false
    /// Everything has arrived and the time stands: a picture of a moment (-macSetup).
    @ObservationIgnored var frozen = false
    /// What is asked for in the hollow is this tall: it opens far enough to hold it.
    @ObservationIgnored var content: CGFloat = 0 { didSet { if content != oldValue, scene == .form || scene == .welcome { contain() } } }

    // Everything that moves. Times are the system's.
    @ObservationIgnored private var born = 0.0
    @ObservationIgnored private var changedAt = -10.0
    /// With Reduce Motion: when the last change will be there to draw.
    @ObservationIgnored private var there = -10.0
    @ObservationIgnored private var last = 0.0
    @ObservationIgnored private var place = Travel()
    @ObservationIgnored private var m = Moves()
    @ObservationIgnored private var broken = false
    @ObservationIgnored private var dawn = 0.0
    @ObservationIgnored private var flow = 0.0
    @ObservationIgnored private var rings: [(start: Double, centre: KeyPath<MacStagePlan, CGPoint>, amp: Double, speed: Double, life: Double, from: Double)] = []
    @ObservationIgnored private var hand = CGPoint.zero

    private var now: Double { CACurrentMediaTime() }

    /// All that comes and goes, 0 to 1 each (`spare` is in points).
    private struct Moves {
        var spare = Tween(0), hover = Tween(0), opening = Tween(0), breath = Tween(0), pull = Tween(0), calm = Tween(0), top = Tween(0)
        var words = Tween(0), peakWords = Tween(0), liveWords = Tween(0)
        var presence = Tween(0), load = Tween(0), halt = Tween(0), red = Tween(0), arriving = Tween(0), streams = Tween(0)
        var wake = Tween(0), settle = Tween(0), seam = Tween(0), opened = Tween(0), solid = Tween(0), shrink = Tween(0), held = Tween(0)
        var reach = Tween(0), sink = Tween(0), fill = Tween(0), develop = Tween(0)
    }

    // MARK: Scenes

    /// The first light, or the scene at once where one is already under way.
    func enter(_ next: Scene) {
        guard next != scene else { return }
        let t = now, before = scene
        if before == .gone { reset(t) }
        scene = next
        changedAt = t
        if ![.drop, .building].contains(next) { carried = false }
        switch next {
        case .welcome, .form:
            clearBody(t)
            go(&m.calm, 0, over: 0.8)
            if before == .gone {
                move(next == .form ? \.form : \.ask, after: 0.7, over: 1.3, Ease.outLong)
                ring(\.askPoint, 0.5, speed: 900, life: 1.7, after: 0.62)
            } else {
                move(next == .form ? \.form : \.ask, over: 0.9)
            }
            contain()
        case .setup:
            guard before != .stopped else { return resume(t) }
            move(\.cast, over: 1.4)
            go(&m.spare, 0, over: 0.5)
            go(&m.words, 1, after: 0.1, over: 0.9, Ease.smooth)
            go(&m.calm, 0.8, over: 2)
            go(&m.presence, 1, over: 0)
            go(&m.arriving, 1, after: 0.3, over: 1.6, Ease.smooth)
            go(&m.streams, 1, over: 0)
            for tween in [\Moves.halt, \.red, \.wake, \.settle, \.seam, \.opened, \.solid, \.shrink, \.held] { m[keyPath: tween].set(0) }
            m.load.set(0)
            broken = false
        case .mould:
            clearBody(t)
            move(\.cast, over: before == .gone ? 1.4 : 0.9)
            go(&m.words, 1, over: 0.9, Ease.smooth)
            go(&m.calm, 0.8, over: 2)
            if before == .gone { ring(\.castPoint, 0.35, speed: 900, life: 1.7, after: 0.4) }
        case .stopped:
            if before != .setup {
                // Found stopped: the body is where it was left.
                move(\.cast, over: before == .gone ? 1.4 : 0.9)
                go(&m.words, 1, over: 0.9, Ease.smooth)
                go(&m.calm, 0.8, over: 1)
                go(&m.presence, 1, over: 0.5)
                go(&m.arriving, 1, over: 0.5)
            }
            go(&m.halt, 1, after: -0.1, over: 1, Ease.smooth)
            go(&m.red, 1, over: 0.9, Ease.smooth)
        case .ready:
            move(\.peak, over: 1)
            go(&m.words, 0, over: 0.6, Ease.smooth)
            go(&m.peakWords, 1, after: 0.95, over: 0.45, Ease.smooth)
            go(&m.calm, 0.25, over: 0.9)
            go(&m.shrink, 1, over: 1)
            go(&m.solid, 1, after: 0.2, over: 0.8, Ease.linear)
            go(&m.held, 0, after: 0.55, over: 0.5, Ease.out)
            ring(\.peakPoint, 1.2, speed: 760, life: 1.9, after: 0.95, from: -1)
        case .drop:
            clearBody(t)
            if before == .building {
                go(&m.opening, 0, over: 0.8)
                go(&m.fill, 0, over: 0)
                go(&m.liveWords, 0, over: 0.3)
            }
            move(\.drop, over: 1)
            go(&m.peakWords, 0, over: 0.5, Ease.smooth)
            go(&m.words, 0, over: 0.5)
            go(&m.calm, 0, after: 0.3, over: 0.8)
            go(&m.top, 1, after: 0.2, over: 0.7, Ease.smooth)
            go(&m.pull, 0.5, after: 0.9, over: 1.2, Ease.smooth)
            go(&m.breath, 1, after: 0.9, over: 1, Ease.smooth)
            m.sink.set(0)
            m.develop.set(0)
        case .building:
            carried = false
            go(&m.opening, 1, after: 0.15, over: 1.05)
            move(\.plateHollow, over: 1.2)
            go(&m.pull, 0, over: 0.6)
            go(&m.breath, 0, over: 0.5)
            go(&m.calm, 0.75, after: 0.4, over: 1)
            go(&m.reach, 0, over: 0.6)
            go(&m.liveWords, 1, after: 0.7, over: 0.6, Ease.smooth)
            m.fill.set(0)
            m.fill.go(1, at: t, after: reduced ? 0 : 0.25, over: reduced ? 0 : 1.65, Ease.linear)
            ring(\.platePoint, 0.6, speed: 620, life: 1.6, after: 0.15)
        case .live:
            go(&m.develop, 1, over: 1.3, Ease.linear)
            go(&m.calm, 0.45, over: 1)
            ring(\.platePoint, 0.8, speed: 700, life: 1.7, after: 0.2)
        case .gone:
            // Through: the hollow opens over everything, and the page is what is in it.
            move(\.all, over: 0.7)
            go(&m.words, 0, over: 0.3)
            clearBody(t)
        }
        changed?()
    }

    /// A new first light: nothing is left of the last time.
    private func reset(_ t: Double) {
        (born, last, flow, broken) = (t, t, 0, false)
        place = Travel()
        rings = []
        page = nil
        m = Moves()
    }

    private func clearBody(_ t: Double) {
        go(&m.words, 0, over: 0.5, Ease.smooth)
        go(&m.presence, 0, over: 0.4, Ease.smooth)
        go(&m.streams, 0, over: 0.4, Ease.smooth)
    }

    /// Trying again goes on from where it stopped.
    private func resume(_ t: Double) {
        go(&m.halt, 0, over: 0.8, Ease.smooth)
        go(&m.red, 0, over: 0.4, Ease.smooth)
        if broken {
            broken = false
            go(&m.seam, 0, over: 0.6)
            go(&m.settle, 0, over: 0.6)
        }
    }

    // MARK: The steps

    /// The mark itself stands where the dots were.
    func takenOver() { go(&m.presence, 0, over: 0) }

    /// How much of Linux is here.
    func downloaded(_ part: Double) {
        guard scene == .setup || scene == .stopped, abs(m.load.target - part) > 0.0005 else { return }
        go(&m.load, part, over: 1.1, Ease.linear)
        changed?()
    }

    /// A step begins: each sends one ring through the field.
    func begin(_ step: MacSetupStep) {
        let t = now
        changedAt = t
        if step > .download {
            go(&m.load, 1, over: 0.4)
            go(&m.streams, 0, over: 0.4)
            dawn = t
            if m.wake.target < 1 { go(&m.wake, 1, after: 0.1, over: 1.4); ring(\.castPoint, 0.2) }
        }
        if step >= .install, m.settle.target < 1 {
            go(&m.settle, 1, over: 1.1)
            go(&m.seam, 1, after: 0.9, over: 0.8, Ease.smooth)
            ring(\.castPoint, 0.2)
        }
        if step == .account {
            go(&m.seam, 1, over: 0)
            go(&m.opened, 1, over: 1.2)
            go(&m.held, 1, after: 0.5, over: 1.4, Ease.smooth)
        }
        changed?()
    }

    /// It stopped at a step: before the body is full its edge breaks, after that the seam glows red.
    func stop(at step: MacSetupStep) {
        broken = step > .download
        if broken {
            for tween in [\Moves.load, \.wake, \.settle, \.seam] { go(&m[keyPath: tween], 1, over: 0.5) }
            go(&m.opened, 0, over: 0.4)
            go(&m.streams, 0, over: 0.3)
        }
        enter(.stopped)
    }

    // MARK: The hand

    func hover(_ on: Bool) {
        go(&m.hover, on ? 1 : 0, over: 0.5, on ? Ease.out : Ease.smooth)
        changed?()
    }

    /// Something is carried over the window.
    func carry(_ at: CGPoint?, in size: CGSize) {
        guard scene == .drop else { return }
        if let at {
            hand = at
            if !carried {
                carried = true
                go(&m.reach, 1, over: 0.75, Ease.out)
            }
            let plan = MacStagePlan(size), side = at.y > plan.drop.y + (handBelow ? -20 : 20)
            over = plan.over(at)
            if side != handBelow { handBelow = side }
        } else if carried {
            carried = false
            over = 0
            go(&m.reach, 0, over: 0.4)
        }
        changed?()
    }

    /// The folder was let go here: its dots come out of it.
    func take(from point: CGPoint) {
        hand = point
        go(&m.sink, 1, over: 0.6)
        over = 0
        enter(.building)
    }

    // MARK: Moving

    /// A tween inside this stage; with Reduce Motion it is there at once, under the dissolve.
    private func go(_ tween: inout Tween, _ to: Double, after delay: Double = 0, over time: Double, _ curve: @escaping @Sendable (Double) -> Double = Ease.inOut) {
        if reduced {
            tween.go(to, at: now, after: 0.2, over: 0)
            there = now + 0.25
        } else { tween.go(to, at: now, after: delay, over: time, curve) }
    }

    /// The hollow travels between the plan's places: worked out from the plan each frame, it stays right
    /// while the window is resized.
    private struct Travel {
        var from = MacStagePlan.Hollow(), to: KeyPath<MacStagePlan, MacStagePlan.Hollow> = \.ask
        var way = Tween(0)

        func at(_ now: Double, _ plan: MacStagePlan) -> MacStagePlan.Hollow {
            let t = way.at(now), end = plan[keyPath: to]
            return .init(x: Ease.mix(from.x, end.x, t), y: Ease.mix(from.y, end.y, t), radius: Ease.mix(from.radius, end.radius, t))
        }
    }

    @ObservationIgnored private var plan = MacStagePlan(CGSize(width: 1440, height: 900))

    private func move(_ to: KeyPath<MacStagePlan, MacStagePlan.Hollow>, after delay: Double = 0, over time: Double,
                      _ curve: @escaping @Sendable (Double) -> Double = Ease.inOut) {
        var from = place.at(now, plan)
        // The first time it opens where it will be.
        if from.radius == 0 { from = plan[keyPath: to]; from.radius = 0 }
        place.from = from
        place.to = to
        place.way = Tween(0)
        go(&place.way, 1, after: delay, over: time, curve)
    }

    private func contain() {
        let base = plan[keyPath: place.to].radius, need = content > 0 ? hypot(Double(content) / 2, Double(plan.column) / 2) + 26 : 0
        let more = max(0, need - base)
        guard abs(more - m.spare.target) > 0.5 else { return }
        go(&m.spare, more, over: scene == .gone || place.way.at(now) == 0 ? 0 : 0.4)
        changed?()
    }

    private func ring(_ centre: KeyPath<MacStagePlan, CGPoint>, _ amp: Double, speed: Double = 760, life: Double = 1.5, after delay: Double = 0, from: Double = 14) {
        guard !reduced else { return }
        rings.append((now + delay, centre, amp, speed, life, from))
    }

    // MARK: Drawing

    var still: Bool { frozen || (reduced && now > max(changedAt + 0.9, there)) }

    func moving(at now: Double) -> Bool {
        now < changedAt + 5 || now < born + 4 || carried || scene == .building || m.halt.at(now) > 0 && m.halt.at(now) < 1
    }

    private static func angle(_ a: Double, _ b: Double, _ t: Double) -> Double {
        let d = (b - a + .pi).truncatingRemainder(dividingBy: 2 * .pi)
        return a + ((d < 0 ? d + 2 * .pi : d) - .pi) * t
    }

    func picture(size: CGSize, scale: CGFloat, dark: Bool, at time: Double) -> EntrancePicture? {
        guard born > 0 else { return nil }
        if plan.size != size { plan = MacStagePlan(size); contain() }
        let plan = plan, now = frozen ? 1e12 : time, t = time - born, calmly = reduced
        let ambient = frozen ? 9.4 : calmly ? 6 : t + 30
        let halted = m.halt.at(now)
        flow += max(0, min(0.1, time - last)) * (1 - halted)
        last = time

        var p = EntrancePicture()
        // With Reduce Motion one picture dissolves into the next.
        let veil = calmly && !frozen ? max(1 - Ease.smooth(Ease.seg(time, changedAt, changedAt + 0.2)), Ease.smooth(Ease.seg(time, changedAt + 0.22, changedAt + 0.55))) : 1
        p.set(size: size, scale: scale, time: ambient, dark: dark, shown: veil)

        var hollow = place.at(now, plan)
        let hovering = m.hover.at(now), reaching = m.reach.at(now), sinking = m.sink.at(now)
        hollow.radius += m.spare.at(now) + (calmly ? 0 : sin(ambient * 2 * .pi * 13 / 60) * 4.5 * m.breath.at(now)) + 7 * hovering
        let quiet = m.calm.at(now), centre = CGPoint(x: hollow.x, y: hollow.y)

        var field = EntrancePicture.Field()
        field.rest = Ease.mix(0.082, 0.036, quiet) * (1 - 0.35 * halted) * (1 + 0.35 * hovering)
        field.rim = Ease.mix(0.52, 0.27, quiet) * (1 - 0.4 * halted) * (1 + 0.35 * hovering + 0.25 * reaching)
        field.swell = 1 - halted
        field.pull = calmly ? 0 : m.pull.at(now)
        field.top = m.top.at(now)
        field.sun = -2.2 + (calmly ? 0 : 0.20 * sin(ambient * 0.31))
        if !frozen, !calmly, t < 2.6 {
            field.front = max(1500 * Ease.inOut(Ease.seg(t, 0.5, 2.6)) * max(1, Double(size.width) / 1440) + 160 * Ease.seg(t, 0.5, 0.7), hollow.radius + 260 * Ease.seg(t, 0.62, 0.9))
            field.point = 9 * Ease.out(Ease.seg(t, 0.12, 0.5)) * (1 - Ease.smooth(Ease.seg(t, 0.55, 0.85)))
        }
        p.set(hole: centre, radius: max(0, hollow.radius), field: field)
        p.set(opening: plan.plate.size, amount: m.opening.at(now))
        if reaching > 0.001 { p.set(carried: hand, scale: plan.folderScale, reach: reaching) }

        rings.removeAll { time > $0.start + $0.life }
        p.set(rings: frozen ? [] : rings.suffix(3).compactMap { ring in
            let s = time - ring.start
            guard s > 0 else { return nil }
            let from = ring.from < 0 ? plan.peak.radius - 20 : ring.from
            return .init(centre: plan[keyPath: ring.centre], radius: from + ring.speed * s * (1 - 0.16 * s / ring.life),
                         strength: ring.amp * Ease.smooth(1 - s / ring.life) * min(1, s * 9))
        })

        let step = m.words.at(now), peak = m.peakWords.at(now), live = m.liveWords.at(now), w = size.width, h = size.height
        if step > 0 {
            p.set(calm: .init(rect: CGRect(x: -900, y: -900, width: 900 + plan.margin + plan.words * 6.4, height: h + 1800), amount: step * 0.9, far: 260),
                  .init(rect: CGRect(x: -900, y: h - 44, width: w + 1800, height: 944), amount: step * 0.95, far: 70))
        } else {
            p.set(calm: .init(rect: CGRect(x: plan.peak.x - plan.words * 3, y: h * 0.80, width: plan.words * 6, height: h * 0.04), amount: peak * 0.95, far: 240),
                  .init(rect: plan.live.insetBy(dx: 0, dy: 8), amount: live, far: 190))
        }

        let here = m.presence.at(now)
        if here > 0 {
            let awake = m.wake.at(now), set = m.settle.at(now), cut = m.opened.at(now), full = m.solid.at(now), fin = m.shrink.at(now), redness = m.red.at(now)
            let turn = -2 + (frozen ? 9.4 : ambient - 30 - (dawn - born)) * 0.36, around = calmly ? -0.9 : turn - 0.75 * sin(turn)
            let az = Self.angle(Self.angle(around, -0.95, set), -0.7, fin)
            let el = Ease.mix(Ease.mix(-0.5 - 0.24 * (1 - cos(around)), -0.55, set), -0.45, fin)
            var b = EntrancePicture.Body()
            b.centre = centre
            b.seats = plan.body
            b.radius = Ease.mix(Double(plan.body), Double(plan.mark), fin) * (1 - (calmly ? 0 : 0.035 * m.held.at(now)))
            b.load = m.load.at(now)
            b.halt = halted
            b.wake = awake
            b.flat = dark ? 0.27 : 0.31
            b.coin = 0.8 * set * (1 - fin * 0.5)
            b.dim = (1 - 0.35 * halted) * here
            b.light = SIMD3(sin(az) * cos(el), sin(el), cos(az) * cos(el))
            b.solid = full
            b.red = redness
            b.seam = cut > 0 ? 1 : m.seam.at(now)
            b.open = cut
            b.lit = calmly && redness == 0 ? 0.75 : 0
            b.groove = broken && redness > 0 ? (dark ? 4.6 : 11) : 2.7
            let lamp = calmly ? (at: 1, strength: 0) : entranceLamp(frozen ? 9.4 : ambient)
            b.lamp = (lamp.at, lamp.strength * (1 - redness))
            p.set(body: b)
            let incoming = m.streams.at(now)
            if incoming > 0 {
                p.set(drift: .init(core: max(15, b.load.squareRoot() * b.radius * 1.03), far: hypot(w, h) * 0.62, flow: calmly ? 9 : frozen ? 29.4 : flow + 20,
                                   in: m.arriving.at(now), out: Ease.seg(b.load, 0.93, 1), dim: Ease.mix(1, 0.42, halted) * incoming * here,
                                   base: Ease.mix(1.86, 2.06, plan.k) - .pi, twist: plan.cast.radius))
            }
        }
        if scene == .building || scene == .live, m.develop.at(now) < 1 {
            let into = CGPoint(x: Ease.mix(hand.x, plan.plate.midX, sinking * 0.5), y: Ease.mix(hand.y, plan.plate.midY, sinking * 0.5))
            p.set(plate: plan.plate, from: into, fill: m.fill.at(now) , develop: page == nil ? 0 : m.develop.at(now))
        }
        return p
    }
}

private extension MacStagePlan {
    var askPoint: CGPoint { CGPoint(x: ask.x, y: ask.y) }
    var castPoint: CGPoint { CGPoint(x: cast.x, y: cast.y) }
    var peakPoint: CGPoint { CGPoint(x: peak.x, y: peak.y) }
    var platePoint: CGPoint { CGPoint(x: plate.midX, y: plate.midY) }
    /// The hollow a plate grows from.
    var plateHollow: Hollow { Hollow(x: drop.x, y: plate.midY, radius: drop.radius) }
    var all: Hollow { Hollow(x: size.width / 2, y: size.height / 2, radius: hypot(size.width, size.height) * 0.62) }
}
