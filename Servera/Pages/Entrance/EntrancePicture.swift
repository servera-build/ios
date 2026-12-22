import SwiftUI
import simd

/// Everything one frame of the entrance is drawn from (EntranceField.metal reads it field by field).
/// Distances are points, from the view's top left.
struct EntrancePicture {
    private typealias Four = SIMD4<Float>

    private var screen = Four(), ink = Four(), bad = Four(0, 0, 0, 1)
    private var hole = Four(0, 0, 0, Float(Self.fieldPitch)), rect = Four(), fold = Four()
    private var wave0 = Four(), wave1 = Four(), wave2 = Four()
    private var calmA = Four(), calmB = Four(), calmBy = Four()
    private var field = Four(), field2 = Four(0, 0, 1e5, 0)
    private var body = Four(0, 0, 0, Float(Self.bodyPitch)), body1 = Four(), body2 = Four(), light = Four(), seam = Four(), lamp = Four()
    private var drift = Four(), drift2 = Four()
    private var plate = Four(), plate1 = Four(), plate2 = Four(Float(Self.platePitch), Float(Self.plateCorner), 0, 0)
    private var folder = Four(0.36, 0.71, 0.93, 1)

    static let fieldPitch: CGFloat = 6, bodyPitch: CGFloat = 4, platePitch: CGFloat = 6, plateCorner: CGFloat = 14

    /// What of it there is to draw.
    private(set) var showsDrift = false, showsBody = false, showsPlate = false
    var showsLine: Bool { showsBody && seam.x > 0 && seam.y < 1 }
    /// The radius the body's dots were laid out for, and the plate's size: the renderer makes them once.
    private(set) var bodySeats: CGFloat = 0
    private(set) var plateSeats: CGSize = .zero

    // MARK: Saying it

    mutating func set(size: CGSize, scale: CGFloat, time: Double, dark: Bool, shown: Double = 1) {
        screen = Four(Float(size.width), Float(size.height), Float(scale), Float(time))
        ink = dark ? Four(0.961, 0.961, 0.969, 1) : Four(0.114, 0.114, 0.122, 0)
        bad = dark ? Four(1, 0.271, 0.227, Float(shown)) : Four(0.843, 0, 0.082, Float(shown))
    }

    struct Field {
        /// How loud it is far from the hollow, and on its rim.
        var rest = 0.082, rim = 0.52
        /// Slow swells through it, and a pull into the hollow.
        var swell = 1.0, pull = 0.0
        /// Where the light on the rim comes from, in radians.
        var sun = -2.2
        /// How much it fades under the bar.
        var top = 0.0
        /// How far the first light has come, and the size of the point it starts from.
        var front = 1e5, point = 0.0
    }

    mutating func set(hole centre: CGPoint, radius: Double, field f: Field) {
        hole = Four(Float(centre.x), Float(centre.y), Float(radius), hole.w)
        field = Four(Float(f.rest), Float(f.rim), Float(f.pull), Float(f.sun))
        field2 = Four(Float(f.swell), Float(f.top), Float(f.front), Float(f.point))
    }

    /// The hollow on its way to a plate of this size.
    mutating func set(opening size: CGSize, amount: Double) {
        rect = Four(Float(size.width / 2 + 15), Float(size.height / 2 + 15), 26, Float(amount))
    }

    /// What is carried over the field opens it too.
    mutating func set(carried at: CGPoint, scale: Double, reach: Double) {
        fold = Four(Float(at.x), Float(at.y), Float(84 * scale * reach), Float(150 * reach))
    }

    struct Ring { var centre: CGPoint, radius: Double, strength: Double }

    mutating func set(rings: [Ring]) {
        func four(_ i: Int) -> Four {
            guard rings.indices.contains(i) else { return .zero }
            return Four(Float(rings[i].centre.x), Float(rings[i].centre.y), Float(rings[i].radius), Float(rings[i].strength))
        }
        (wave0, wave1, wave2) = (four(0), four(1), four(2))
    }

    /// Words stand here: the field goes quiet under them, `far` points around.
    struct Calm { var rect: CGRect = .zero, amount = 0.0, far = 1.0 }

    mutating func set(calm a: Calm, _ b: Calm = Calm()) {
        calmA = Four(Float(a.rect.minX), Float(a.rect.minY), Float(a.rect.maxX), Float(a.rect.maxY))
        calmB = Four(Float(b.rect.minX), Float(b.rect.minY), Float(b.rect.maxX), Float(b.rect.maxY))
        calmBy = Four(Float(a.amount), Float(a.far), Float(b.amount), Float(b.far))
    }

    struct Body {
        var centre: CGPoint = .zero, radius = 1.0
        /// The radius its dots are laid out for.
        var seats: CGFloat = 1
        /// 0 to 1 each: how full it is, held, lit as a ball, and solid.
        var load = 1.0, halt = 0.0, wake = 0.0, solid = 0.0
        var flat = 0.27, coin = 0.0, dim = 1.0
        var light = SIMD3<Double>(-0.6, -0.5, 0.6)
        var red = 0.0
        /// The S: where it will open, how far it is open, lit from end to end, and how wide the cut is.
        var seam = 0.0, open = 0.0, lit = 0.0, groove = 2.7
        /// The light on its way along the S, and how strong it is.
        var lamp = (at: 0.0, strength: 0.0)
    }

    mutating func set(body b: Body) {
        let scale = Double(max(screen.z, 1)), x = (b.centre.x * scale).rounded() / scale, y = (b.centre.y * scale).rounded() / scale
        showsBody = true
        bodySeats = b.seats
        body = Four(Float(x), Float(y), Float(b.radius), body.w)
        body1 = Four(Float(b.seats / b.radius), Float(b.load), Float(b.halt), Float(b.wake))
        body2 = Four(Float(b.solid), Float(b.flat), Float(b.coin), Float(b.dim))
        light = Four(Float(b.light.x), Float(b.light.y), Float(b.light.z), Float(b.red))
        seam = Four(Float(b.seam), Float(b.open), Float(b.lit), Float(b.groove))
        lamp = Four(Float(b.lamp.at), Float(b.lamp.strength), Float(MarkTexture.extent), 0)
    }

    struct Drift { var core = 15.0, far = 1000.0, flow = 0.0, `in` = 1.0, out = 0.0, dim = 1.0, base = -1.1, twist = 200.0 }

    /// What is downloaded streams into the body: set after it.
    mutating func set(drift d: Drift) {
        showsDrift = true
        drift = Four(Float(d.core), Float(d.far), Float(d.flow), Float(d.in * 1.02))
        drift2 = Four(Float(d.out * 1.1 - 0.05), Float(d.dim), Float(d.base), Float(d.twist))
    }

    /// The dots of what was dropped, on their way to a plate and then to the page it serves.
    mutating func set(plate r: CGRect, from: CGPoint, fill: Double, develop: Double) {
        showsPlate = true
        plateSeats = r.size
        plate = Four(Float(r.midX), Float(r.midY), Float(r.width / 2), Float(r.height / 2))
        plate1 = Four(Float(from.x), Float(from.y), Float(fill), Float(develop))
    }
}

/// The curves of the entrance, on plain numbers: each frame is worked out from the time alone.
enum Ease {
    static func seg(_ t: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
    static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    static func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
    static func out(_ x: Double) -> Double { 1 - pow(1 - x, 4) }
    static func outLong(_ x: Double) -> Double { 1 - pow(1 - x, 5) }
    static func inOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    static func linear(_ x: Double) -> Double { x }
}

/// A number on its way somewhere: asked for any moment, turned round at any moment.
struct Tween {
    private var from: Double, to: Double, start = 0.0, time = 0.0
    private var curve: @Sendable (Double) -> Double = Ease.inOut

    init(_ value: Double) { (from, to) = (value, value) }

    func at(_ now: Double) -> Double {
        time <= 0 ? (now >= start ? to : from) : Ease.mix(from, to, curve(Ease.seg(now, start, start + time)))
    }

    var target: Double { to }

    mutating func go(_ to: Double, at now: Double, after delay: Double = 0, over time: Double, _ curve: @escaping @Sendable (Double) -> Double = Ease.inOut) {
        from = at(now)
        self.to = to
        start = now + delay
        self.time = time
        self.curve = curve
    }

    mutating func set(_ value: Double) { self = Tween(value) }
}

/// Light that runs along the S: a pass, a rest, a pass. It never adds up to anything.
func entranceLamp(_ time: Double) -> (at: Double, strength: Double) {
    let x = (time / 3.6).truncatingRemainder(dividingBy: 1), s = Ease.seg(x, 0, 0.74)
    return (Ease.mix(-0.12, 1.35, s * 0.55 + Ease.smooth(s) * 0.45), Ease.smooth(Ease.seg(x, 0, 0.1)) * (1 - Ease.smooth(Ease.seg(x, 0.66, 0.8))))
}
