import AppKit
import SwiftUI

// MarkField.tsx, for the Mac: the Servera mark as a field of dots rising from the bottom like a
// planet, dithered into the dot grid, with a slow band of light crossing it every 11 seconds. The
// same values as the dashboard's (GAP, DOT, the Bayer matrix, the glow, the mark's place, the band),
// still for Reduce Motion and while the window is hidden.

/// MarkBackdrop: the faint light where the mark rises, under the field, filling its parent.
struct MacMarkBackdrop: View {
    var body: some View {
        ZStack {
            // radial-gradient(60% 70% at 50% 100%, fg 6%, transparent), on the lower 70%.
            GeometryReader { proxy in
                let h = proxy.size.height * 0.7
                SwiftUI.Canvas { ctx, size in
                    let w = size.width
                    let top = size.height - h
                    ctx.translateBy(x: w / 2, y: top + h)
                    ctx.scaleBy(x: w * 0.6, y: h * 0.7)
                    let circle = Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2))
                    ctx.fill(circle, with: .radialGradient(Gradient(colors: [DS.fg.opacity(0.06), DS.fg.opacity(0)]),
                                                          center: .zero, startRadius: 0, endRadius: 1))
                }
                .clipShape(Rectangle().offset(y: proxy.size.height * 0.3))
            }
            MacMarkField()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct MacMarkField: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @State private var field: MarkFieldModel?
    @State private var visible = true

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // Read here, in the body, so a field built later redraws the view: read only inside the
            // timeline's drawing, it was not watched, and the first field never showed.
            let current = field
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !visible)) { timeline in
                SwiftUI.Canvas { ctx, _ in
                    guard let field = current, field.size == size else { return }
                    ctx.draw(Image(decorative: field.base, scale: field.scale), in: CGRect(origin: .zero, size: size))
                    guard !reduceMotion else { return }
                    let ms = timeline.date.timeIntervalSinceReferenceDate * 1000
                    field.drawBand(&ctx, time: ms)
                }
            }
            // Built for each size and ink, once the view is on screen.
            .task(id: MarkFieldKey(size: size, dark: scheme == .dark, scale: displayScale)) {
                let key = MarkFieldKey(size: size, dark: scheme == .dark, scale: displayScale)
                field = key.size.width > 0 && key.size.height > 0 ? MarkFieldModel(size: key.size, dark: key.dark, scale: key.scale) : nil
            }
        }
        .background(MacOcclusionReader(visible: $visible))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct MarkFieldKey: Equatable {
    let size: CGSize
    let dark: Bool
    let scale: CGFloat
}

/// The field for one size and ink: its still dots drawn once, and the dots the band lights.
struct MarkFieldModel {
    /// An ordered (Bayer) dither threshold, 0...1, for a 4×4 cell.
    static let bayer: [CGFloat] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { (CGFloat($0) + 0.5) / 16 }
    static let gap: CGFloat = 9
    static let dot: CGFloat = 2

    let size: CGSize
    let scale: CGFloat
    let base: CGImage
    let ink: (r: CGFloat, g: CGFloat, b: CGFloat)
    let boost: CGFloat
    let dots: [(x: CGFloat, y: CGFloat, level: CGFloat)]

    init(size: CGSize, dark: Bool, scale: CGFloat) {
        self.size = size
        self.scale = min(scale, 2)
        // The ink is the page's text colour (--fg).
        ink = dark ? (245 / 255, 245 / 255, 247 / 255) : (29 / 255, 29 / 255, 31 / 255)
        // Light dots on a dark page read weaker than dark dots on a light one at the same alpha.
        boost = (ink.r + ink.g + ink.b) * 255 > 382 ? 1.5 : 1

        let width = Int(size.width), height = Int(size.height)
        let mask = Self.mask(width: width, height: height)
        var dots: [(x: CGFloat, y: CGFloat, level: CGFloat)] = []
        let s = self.scale
        let context = CGContext(data: nil, width: Int(size.width * s), height: Int(size.height * s), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Top-left origin, in points, as the canvas draws.
        context.translateBy(x: 0, y: size.height * s)
        context.scaleBy(x: s, y: -s)
        var gy = 0
        var y = Self.gap / 2
        while y < size.height {
            var gx = 0
            var x = Self.gap / 2
            while x < size.width {
                let inside = CGFloat(mask[Int(y) * width + Int(x)]) / 255
                // Brighter towards the bottom, where the mark rises; dithered into dots or none.
                let glow = pow(y / size.height, 2.2)
                let level = inside * (0.55 + 0.45 * glow) + (1 - inside) * glow * 0.18
                let t = Self.bayer[(gy % 4) * 4 + (gx % 4)]
                let on = level > t * 0.9
                let alpha = (on ? 0.07 + level * 0.3 : 0.055) * boost
                context.setFillColor(red: ink.r, green: ink.g, blue: ink.b, alpha: alpha)
                context.fill(CGRect(x: x - Self.dot / 2, y: y - Self.dot / 2, width: Self.dot, height: Self.dot))
                if on && inside > 0.5 { dots.append((x, y, level)) }
                x += Self.gap
                gx += 1
            }
            y += Self.gap
            gy += 1
        }
        base = context.makeImage()!
        self.dots = dots
    }

    /// The mark, large and low: its circle's top third shows above the bottom edge. One byte of
    /// coverage per point, as the canvas's red channel.
    static func mask(width: Int, height: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height)
        let w = CGFloat(width), h = CGFloat(height)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.translateBy(x: 0, y: h)
            context.scaleBy(x: 1, y: -1)
            let size = max(w * 0.95, h * 1.35)
            context.translateBy(x: w / 2 - size / 2, y: h * 0.58)
            context.scaleBy(x: size / 26, y: size / 26)
            context.translateBy(x: -3, y: -3)
            context.setFillColor(gray: 1, alpha: 1)
            for half in MarkGeometry.halves {
                context.addPath(half.cgPath)
                context.fillPath()
            }
        }
        return bytes
    }

    /// A soft diagonal band of light that crosses the mark every 11 seconds.
    func drawBand(_ ctx: inout GraphicsContext, time: Double) {
        let phase = CGFloat((time / 11000).truncatingRemainder(dividingBy: 1)) * 1.6 - 0.3
        for d in dots {
            let along = (d.x / size.width) * 0.7 + (d.y / size.height) * 0.3
            let lit = max(0, 1 - abs(along - phase) / 0.12)
            if lit > 0.02 {
                let color = Color(.sRGB, red: ink.r, green: ink.g, blue: ink.b, opacity: lit * 0.32 * d.level * boost)
                ctx.fill(Path(CGRect(x: d.x - Self.dot / 2, y: d.y - Self.dot / 2, width: Self.dot, height: Self.dot)), with: .color(color))
            }
        }
    }
}

/// Whether the window is on screen at all (document.hidden), so animations can stop when it is not.
struct MacOcclusionReader: NSViewRepresentable {
    @Binding var visible: Bool

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.changed = { visible = $0 }
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.changed = { if visible != $0 { visible = $0 } }
    }

    final class ReaderView: NSView {
        var changed: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window,
                                                              queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.changed?(self?.window?.occlusionState.contains(.visible) ?? false)
                }
            }
            changed?(window.occlusionState.contains(.visible))
        }
    }
}
