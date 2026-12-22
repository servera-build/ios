import SwiftUI

/// A deploy as its card shows it: while it is at work, and for a moment after, so its end is seen.
enum RingPhase: Equatable {
    case work, live, held, failed, gone

    /// How long an end stays: the words and the check of a good one, the light of one that failed or was
    /// held back, and its way out.
    var lasts: Double {
        switch self {
        case .work: .infinity
        case .live: 6
        case .held, .failed: 4.8
        case .gone: 0.32
        }
    }
}

/// The deploys of a map's services, from one reading of the server to the next.
@MainActor
@Observable
final class DeployMoments {
    private struct Moment: Equatable { let deployment: UUID; let phase: RingPhase }
    private var moments: [UUID: Moment] = [:]
    @ObservationIgnored private var ends: [UUID: Task<Void, Never>] = [:]

    /// What a card shows with this reading, before `read` has kept it: it never shows a moment between.
    func phase(_ item: CanvasService, seen: Bool) -> RingPhase? { Self.next(moments[item.id], item, seen: seen)?.phase }

    /// `seen`: an end that comes while nobody looks waits until somebody does.
    func read(_ services: [CanvasService], seen: Bool) {
        for item in services {
            let was = moments[item.id], now = Self.next(was, item, seen: seen)
            if now != was { set(item.id, now) }
        }
        for id in moments.keys where !services.contains(where: { $0.id == id }) { set(id, nil) }
    }

    private static func next(_ was: Moment?, _ item: CanvasService, seen: Bool) -> Moment? {
        if let id = atWork(item) { return Moment(deployment: id, phase: .work) }
        guard let was else { return nil }
        if was.phase == .work, seen { return Moment(deployment: was.deployment, phase: outcome(item, of: was.deployment)) }
        // It went live and broke at once: that is what there is to say.
        if was.phase == .live, CardFace.line(of: item, installation: nil)?.tone == .danger { return Moment(deployment: was.deployment, phase: .gone) }
        return was
    }

    private func set(_ service: UUID, _ moment: Moment?) {
        ends[service]?.cancel()
        ends[service] = nil
        moments[service] = moment
        guard let moment, moment.phase != .work else { return }
        ends[service] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(moment.phase.lasts))
            guard !Task.isCancelled else { return }
            self?.set(service, moment.phase == .live ? Moment(deployment: moment.deployment, phase: .gone) : nil)
        }
    }

    /// The deployment that is being worked on. One that waits for the checks stands still, so it is none.
    private static func atWork(_ item: CanvasService) -> UUID? {
        guard let doing = item.condition.doing, doing != "waiting" else { return nil }
        return (item.next ?? item.deployment)?.id
    }

    /// What a deploy came to; gone when it was cancelled, or another took its place.
    private static func outcome(_ item: CanvasService, of deployment: UUID) -> RingPhase {
        if let failed = item.failed, failed.id == deployment { return Words.held(failed.statusDetail) == nil ? .failed : .held }
        guard let now = item.deployment, now.id == deployment else { return .gone }
        switch now.status {
        case .active: return .live
        case .failed, .crashed: return .failed
        default: return .gone
        }
    }
}

extension ShapeStyle where Self == Ink {
    /// The light of work, of what went well and of what did not: brighter than the words' colours,
    /// for lines and dots only (the dashboard's --work, --live and --failed).
    static var workLight: Ink { Ink(Pair(Shade(0xFF9500), Shade(0xFF9F0A))) }
    static var liveLight: Ink { Ink(Pair(Shade(0x34C759), Shade(0x30D158))) }
    static var failedLight: Ink { Ink(Pair(Shade(0xFF3B30), Shade(0xFF453A))) }
}

/// A deploy on its card: an amber light travels round the edge at one speed. When it is live, green
/// runs on from the light's head once around until the ring is closed; when it fails the light comes
/// to rest where it is, in red, and in its own amber when it is held back. Core Animation draws it, so it costs the app nothing and runs on
/// evenly whatever else the app does.
struct DeployRing {
    let phase: RingPhase
    /// How large the card is drawn.
    let scale: CGFloat
    /// Among many cards: a third of the lines, and the same light.
    let many: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var pixels
}

#if os(macOS)
extension DeployRing: NSViewRepresentable {
    final class RingView: NSView {
        let ring = RingLayer()
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> RingView {
        let view = RingView()
        view.wantsLayer = true
        view.layer?.masksToBounds = false
        view.layer?.addSublayer(view.ring)
        return view
    }

    func updateNSView(_ view: RingView, context: Context) { view.ring.show(phase, scale: scale, many: many, pixels: pixels, dark: scheme == .dark) }
}
#else
extension DeployRing: UIViewRepresentable {
    final class RingView: UIView {
        let ring = RingLayer()
    }

    func makeUIView(context: Context) -> RingView {
        let view = RingView()
        view.isUserInteractionEnabled = false
        view.layer.addSublayer(view.ring)
        return view
    }

    func updateUIView(_ view: RingView, context: Context) { view.ring.show(phase, scale: scale, many: many, pixels: pixels, dark: scheme == .dark) }
}
#endif

/// The ring in a card's own units, a hair outside its edge.
final class RingLayer: CALayer {
    private static let lap = 2.8, tail = 0.3
    /// Where on its way the light begins.
    private static let start = 0.42

    private let light = CALayer()
    private let closing = CAShapeLayer()
    private var rays: [CAShapeLayer] = []
    private var phase: RingPhase?

    override init() {
        super.init()
        actions = ["transform": NSNull(), "contentsScale": NSNull(), "sublayers": NSNull()]
        anchorPoint = .zero
        light.anchorPoint = .zero
        addSublayer(light)
        addSublayer(closing)
        closing.fillColor = nil
        closing.opacity = 0
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    func show(_ next: RingPhase, scale: CGFloat, many: Bool, pixels: CGFloat, dark: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        if rays.isEmpty { light(up: many ? 7 : 20) }
        let ink = { (ink: Ink) in ink.pair(.page).shade(dark ? .dark : .light).color.cgColor }
        for line in rays + [closing] {
            line.lineWidth = 2 * max(1, 0.8 / min(1, scale))
            line.contentsScale = pixels * max(1, scale)
        }
        closing.strokeColor = ink(.liveLight)
        if phase != next { turn(to: next) }
        phase = next
        let color = ink(next == .failed ? .failedLight : .workLight)
        for ray in rays where ray.strokeColor != color {
            if next == .failed, let was = ray.strokeColor { ray.add(Self.basic("strokeColor", from: was as Any, to: color as Any, over: 0.2), forKey: "colour") }
            ray.strokeColor = color
        }
    }

    /// A line cannot fade along its length, so the light is many: each shorter and further back than
    /// the one below it, adding a little strength. Together they rise softly at the head and trail
    /// off behind it.
    private func light(up count: Int) {
        let whole = Edge.length
        for i in 0..<count {
            let strength = (Double(i) + 0.5) / Double(count)
            let start = 0.014 * strength, length = Self.tail * (1 - pow(strength, 0.6))
            let ray = CAShapeLayer()
            ray.path = Edge.path
            ray.fillColor = nil
            ray.opacity = Float(0.96 / (Double(count) - 0.96 * Double(i)))
            // The pattern begins at the ray, not at the path: its phase makes up for that.
            ray.lineDashPattern = [NSNumber(value: length * whole), NSNumber(value: (1 - length) * whole)]
            ray.setValue(-start * whole, forKey: "at")
            light.addSublayer(ray)
            rays.append(ray)
        }
    }

    private func turn(to next: RingPhase) {
        let whole = Edge.length
        switch next {
        case .work:
            removeAllAnimations()
            light.removeAllAnimations()
            closing.removeAllAnimations()
            closing.opacity = 0
            add(Self.basic("opacity", from: 0, to: 1, over: 0.32), forKey: "in")
            for ray in rays {
                let own = ray.value(forKey: "at") as? Double ?? 0
                let lap = Self.basic("lineDashPhase", from: own + Self.start * whole, to: own + (Self.start + 1) * whole, over: Self.lap, CAMediaTimingFunction(name: .linear))
                lap.repeatCount = Float.infinity
                ray.add(lap, forKey: "lap")
            }
        case .live:
            let at = rest(gliding: 0)
            light.add(Self.basic("opacity", from: 1, to: 0, over: 0.26), forKey: "out")
            closing.path = Edge.path(from: -at)
            closing.opacity = 1
            // It leaves as fast as the light travelled, and arrives gently.
            closing.add(Self.basic("strokeEnd", from: 0, to: 1, over: 0.72, CAMediaTimingFunction(controlPoints: 0.45, 0.14, 0.2, 1)), forKey: "close")
            leave(over: 0.7, after: 1.8)
        case .held, .failed:
            _ = rest(gliding: 0.36)
            leave(over: 0.6, after: 4.2)
        case .gone:
            if phase == .work { _ = rest(gliding: 0) }
            // One that closed has left already.
            if phase != .live { leave(over: 0.3, after: 0) }
        }
    }

    /// Stops the light, at once or gently, and says where on its way it was.
    private func rest(gliding seconds: Double) -> Double {
        let whole = Edge.length
        guard let first = rays.first, let seen = first.presentation()?.lineDashPhase, phase == .work else {
            // Nothing travelled here: there is no way to end.
            light.opacity = 0
            return 0
        }
        let at = (Double(seen) - (first.value(forKey: "at") as? Double ?? 0)) / whole
        let to = at + seconds / Self.lap / 2
        for ray in rays {
            let own = ray.value(forKey: "at") as? Double ?? 0
            ray.removeAnimation(forKey: "lap")
            ray.lineDashPhase = own + to * whole
            if seconds > 0 {
                ray.add(Self.basic("lineDashPhase", from: own + at * whole, to: own + to * whole, over: seconds, CAMediaTimingFunction(controlPoints: 0.33, 0.66, 0.66, 1)), forKey: "rest")
            }
        }
        return at
    }

    private func leave(over seconds: Double, after wait: Double) {
        let out = Self.basic("opacity", from: 1, to: 0, over: seconds, CAMediaTimingFunction(name: .easeInEaseOut))
        out.beginTime = convertTime(CACurrentMediaTime(), from: nil) + wait
        add(out, forKey: "leave")
    }

    private static func basic(_ key: String, from: Any, to: Any, over seconds: Double, _ curve: CAMediaTimingFunction = CAMediaTimingFunction(name: .easeOut)) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: key)
        (a.fromValue, a.toValue, a.duration, a.timingFunction) = (from, to, seconds, curve)
        a.fillMode = .both
        a.isRemovedOnCompletion = false
        return a
    }

    /// The card's edge, a hair outside it, drawn against the clock from its upper left: a dash that
    /// starts at the light's head then has its tail behind it.
    private enum Edge {
        static let points: [CGPoint] = {
            let box = CGRect(x: -1, y: -1, width: MapLayout.cardWidth + 2, height: MapLayout.cardHeight + 2), corner = Corner.card + 1
            var points: [CGPoint] = []
            RoundedRectangle(cornerRadius: corner, style: .continuous).path(in: box).forEach { part in
                switch part {
                case .move(let p), .line(let p): points.append(p)
                case .curve(let p, let a, let b):
                    let from = points.last ?? p
                    for i in 1...16 {
                        let t = CGFloat(i) / 16, u = 1 - t
                        points.append(CGPoint(x: u * u * u * from.x + 3 * u * u * t * a.x + 3 * u * t * t * b.x + t * t * t * p.x,
                                              y: u * u * u * from.y + 3 * u * u * t * a.y + 3 * u * t * t * b.y + t * t * t * p.y))
                    }
                case .quadCurve(let p, _): points.append(p)
                case .closeSubpath: break
                }
            }
            if let first = points.first, let last = points.last, hypot(first.x - last.x, first.y - last.y) < 0.01 { points.removeLast() }
            let turn = zip(points, points.dropFirst() + points.prefix(1)).reduce(CGFloat(0)) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
            // On a ground whose y runs down, a positive turn is with the clock.
            if turn > 0 { points.reverse() }
            let begin = CGPoint(x: box.minX + corner, y: box.minY)
            let first = points.indices.min { hypot(points[$0].x - begin.x, points[$0].y - begin.y) < hypot(points[$1].x - begin.x, points[$1].y - begin.y) } ?? 0
            return Array(points[first...] + points[..<first])
        }()

        /// How far along the way each point is.
        static let along: [Double] = {
            var sum = 0.0
            return points.indices.map { i in
                if i > 0 { sum += Double(hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)) }
                return sum
            }
        }()

        static let length: Double = {
            guard let first = points.first, let last = points.last else { return 1 }
            return along[along.count - 1] + Double(hypot(first.x - last.x, first.y - last.y))
        }()

        nonisolated(unsafe) static let path: CGPath = {
            let path = CGMutablePath()
            path.addLines(between: points)
            path.closeSubpath()
            return path
        }()

        /// Once around with the clock, from a share of the way.
        static func path(from share: Double) -> CGPath {
            let at = (share - share.rounded(.down)) * length
            let next = along.firstIndex { $0 > at } ?? 0
            let before = (next + points.count - 1) % points.count
            let a = points[before], b = points[next]
            let t = CGFloat((at - along[before]) / max(0.001, Double(hypot(b.x - a.x, b.y - a.y))))
            let begin = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            let path = CGMutablePath()
            path.addLines(between: [begin] + points.indices.map { points[(before - $0 + 2 * points.count) % points.count] } + [begin])
            return path
        }
    }
}
