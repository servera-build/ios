import SwiftUI

/// Where everything of the entrance stands in a window of this size. Middles lie on the field's lattice,
/// so that the hollow is the same on every side.
struct MacStagePlan: Equatable {
    struct Hollow: Equatable { var x = 0.0, y = 0.0, radius = 0.0 }

    let size: CGSize
    /// 0 in a small window, 1 from a laptop's on.
    let k: Double
    /// The words of a step: how large, and how far from the window's edge.
    let words: CGFloat, title: CGFloat, dropTitle: CGFloat, liveTitle: CGFloat, margin: CGFloat
    /// How wide a form is: the dashboard's, in a small window a little less.
    let column: CGFloat
    let ask: Hollow, form: Hollow, cast: Hollow, peak: Hollow, drop: Hollow
    /// The radius of the body while it is made, and once it is the mark.
    let body: CGFloat, mark: CGFloat
    let plate: CGRect
    /// The words under the plate.
    let live: CGRect
    /// The mark's place in the bar.
    let logo = CGPoint(x: 110.5, y: 26), logoRadius: CGFloat = 20 * 12.4 / MarkGeometry.box
    let folderScale: Double

    init(_ size: CGSize) {
        self.size = size
        let w = Double(size.width), h = Double(size.height), bar = Double(Size.bar), g = Double(EntrancePicture.fieldPitch), pp = Double(EntrancePicture.platePitch)
        let k = Ease.seg(min(w, h * 1.52), 900, 1200), k2 = Ease.seg(min(w, h * 1.6), 1200, 1600)
        self.k = k
        func snap(_ v: Double, _ middle: Double) -> Double { ((v - middle) / g).rounded() * g + middle }
        func hollow(_ x: Double, _ y: Double, _ r: Double) -> Hollow { Hollow(x: snap(x, w / 2), y: snap(y, h / 2), radius: r) }
        words = CGFloat(Ease.mix(40, 46, k) + 2 * k2)
        title = CGFloat(Ease.mix(32, 36, k) + 6 * k2)
        dropTitle = CGFloat(Ease.mix(28, 34, k) + 4 * k2)
        liveTitle = CGFloat(Ease.mix(30, 38, k) + 4 * k2)
        column = CGFloat((Ease.mix(320, 360, k) / 2).rounded() * 2)
        margin = CGFloat((Ease.mix(44, 64, k) + 24 * k2).rounded())
        ask = hollow(w / 2, h / 2, min(h * Ease.mix(0.445, 0.405, k), w * 0.36))
        form = hollow(w / 2, h / 2, min(h * Ease.mix(0.455, 0.42, k), w * 0.37))
        cast = hollow(w * Ease.mix(0.725, 0.70, k), h * Ease.mix(0.475, 0.485, k), min(h * Ease.mix(0.335, 0.355, k), w * 0.245))
        drop = hollow(w / 2, bar + (h - bar) * 0.5, min((h - bar) * 0.40, w * 0.36))
        let bp = Double(EntrancePicture.bodyPitch)
        let b = (cast.radius * 0.865 / bp).rounded() * bp + bp / 2
        body = CGFloat(b)
        let m = min(b, (h * 0.262).rounded())
        mark = CGFloat(m)
        peak = hollow(w / 2, h * 0.385, m / 0.865)
        let pw = (min(w * 0.70, (h - bar) * 0.605 * 1.6, 860) / (pp * 2)).rounded() * pp * 2, ph = (pw / 1.6 / (pp * 2)).rounded() * pp * 2
        let line = Ease.mix(88, 102, k), gap = Ease.mix(24, 30, k)
        let y = (bar + (h - bar - ph - gap - line) * 0.5 + ph / 2).rounded()
        plate = CGRect(x: drop.x - pw / 2, y: y - ph / 2, width: pw, height: ph)
        live = CGRect(x: drop.x - pw / 2, y: y + ph / 2 + gap, width: pw, height: line)
        folderScale = Ease.mix(0.86, 1, k)
    }

    /// How far something carried is over the place that takes it, 0 to 1.
    func over(_ p: CGPoint) -> Double {
        let e = 40 * folderScale * (1 - k), d = hypot(p.x - drop.x, p.y - drop.y)
        return 1 - Ease.smooth(Ease.seg(d, drop.radius * 0.86 + e, drop.radius * 1.16 + e))
    }
}
