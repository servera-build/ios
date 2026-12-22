#if os(iOS)
import SwiftUI

/// The picture of a phone's first screen: a point of light becomes a ring, the field stands up behind
/// it, and in its hollow the mark is cast, dot by dot, and opens. After that it only breathes.
@MainActor
final class PhoneStage: EntranceScene {
    var changed: (() -> Void)?
    var page: CGImage? { nil }
    var reduced = false { didSet { changed?() } }
    /// The camera's page lies over it.
    var covered = false { didSet { changed?() } }
    /// Where the mark may stand, and where the words do.
    var room = CGRect.zero { didSet { if room != oldValue { changed?() } } }
    var words = CGRect.zero { didSet { if words != oldValue { changed?() } } }
    private var born = 0.0

    func begin() {
        guard born == 0 else { return }
        born = CACurrentMediaTime()
        changed?()
    }

    /// The next time it shows is a first time again.
    func end() { born = 0 }

    var still: Bool { covered || reduced && CACurrentMediaTime() > born + 0.6 }
    func moving(at now: Double) -> Bool { now < born + 6 }

    func picture(size: CGSize, scale: CGFloat, dark: Bool, at now: Double) -> EntrancePicture? {
        guard born > 0, room.width > 0 else { return nil }
        let t = reduced ? 60 : now - born, seg = Ease.seg
        let g = Double(EntrancePicture.fieldPitch), bp = Double(EntrancePicture.bodyPitch), w = Double(size.width), h = Double(size.height)
        func snap(_ v: Double, _ middle: Double) -> Double { ((v - middle) / g).rounded() * g + middle }
        let centre = CGPoint(x: snap(room.midX, w / 2), y: snap(room.midY, h / 2))
        let open = min(Double(min(room.width * 0.38, room.height * 0.45)), 210)
        let body = max(6, ((open * 0.80) / bp).rounded() * bp + bp / 2)

        var p = EntrancePicture()
        p.set(size: size, scale: scale, time: reduced ? 6 : t + 30, dark: dark, shown: reduced ? Ease.smooth(seg(now - born, 0, 0.35)) : 1)
        let breath = reduced ? 0 : sin(t * 2 * .pi * 13 / 60) * 2.5 * Ease.smooth(seg(t, 3, 5))
        let radius = open * Ease.outLong(seg(t, 0.6, 1.8))
        var f = EntrancePicture.Field()
        f.rest = 0.075
        // The clock stands on quiet ground.
        f.top = h > w ? 1 : 0
        f.sun = -2.2 + (reduced ? 0 : 0.2 * sin(t * 0.31))
        if t < 2.4 {
            f.point = 8 * Ease.out(seg(t, 0.1, 0.45)) * (1 - Ease.smooth(seg(t, 0.5, 0.8)))
            f.front = max((hypot(w, h) + 200) * Ease.inOut(seg(t, 0.45, 2.3)) + 120 * seg(t, 0.45, 0.65), radius + 160 * seg(t, 0.55, 0.85))
        }
        p.set(hole: centre, radius: max(0, radius + breath), field: f)
        if t < 2.3 {
            let s = t - 0.55
            if s > 0 {
                p.set(rings: [.init(centre: centre, radius: 12 + 620 * s * (1 - 0.16 * s / 1.6), strength: 0.5 * Ease.smooth(max(0, 1 - s / 1.6)) * min(1, s * 9))])
            }
        }
        // The field ends where the words begin: above them, or beside them.
        let beside = words.minX > room.midX
        let quiet = CGRect(x: beside ? words.minX - 20 : 0, y: beside ? 0 : words.minY + 6, width: w, height: h)
        p.set(calm: .init(rect: quiet, amount: 1, far: 90),
              .init(rect: CGRect(x: 0, y: h - 40, width: w, height: 80), amount: 1, far: 60))

        if t > 0.9 {
            let load = Ease.smooth(seg(t, 0.95, 2.5)), wake = Ease.inOut(seg(t, 2.3, 3.5)), settle = Ease.inOut(seg(t, 3.0, 4.2)), cut = Ease.inOut(seg(t, 3.3, 4.6))
            let turn = -2 + max(0, t - 2.4) * 0.36, around = reduced ? -0.9 : turn - 0.75 * sin(turn)
            var b = EntrancePicture.Body()
            b.centre = centre
            (b.radius, b.seats) = (body, CGFloat(body))
            (b.load, b.wake) = (load, wake)
            b.flat = dark ? 0.27 : 0.31
            b.coin = 0.55 * settle
            let el = Ease.mix(-0.5 - 0.24 * (1 - cos(around)), -0.55, 0.4 * settle)
            b.light = SIMD3(sin(around) * cos(el), sin(el), cos(around) * cos(el))
            (b.seam, b.open) = (cut > 0 ? 1 : 0, cut)
            b.lit = reduced ? 0.75 : 0
            if !reduced, cut > 0.9 {
                let lamp = entranceLamp(t)
                b.lamp = (lamp.at, lamp.strength * seg(t, 4.4, 5))
            }
            p.set(body: b)
            if t < 2.6 {
                // The dots come from no farther than the words, which rise while they arrive.
                let far = max(open + 40, hypot(max(0, words.minX - centre.x), max(0, words.minY - centre.y)))
                p.set(drift: .init(core: max(8, load.squareRoot() * body * 1.03), far: far, flow: 20 + t, in: seg(t, 0.95, 1.5), out: seg(load, 0.93, 1),
                                   dim: 1 - seg(t, 2.4, 2.6), base: -1.1, twist: open))
            }
        }
        return p
    }
}
#endif
