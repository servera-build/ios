import SwiftUI
import Foundation

/// One stroke of a lucide icon.
enum DSIconElement: Sendable {
    case path(String)
    case circle(CGFloat, CGFloat, CGFloat)
    case ellipse(CGFloat, CGFloat, CGFloat, CGFloat)
    /// x, y, width, height, corner radius
    case rect(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
}

/// A dashboard icon: lucide's strokes on its 24-unit grid, scaled to `size` with the stroke scaling
/// alongside, as an SVG does in the browser (`size-4` with the default stroke is a 16-point icon
/// with a 1.33-point line). Always drawn in a square frame of its size, so labels beside icons line
/// up whatever the glyph.
struct DSIcon: View {
    let icon: DSIcons
    var size: CGFloat = 16
    /// lucide's stroke-width, in grid units (the dashboard's default is 2).
    var stroke: CGFloat = 2

    init(_ icon: DSIcons, size: CGFloat = 16, stroke: CGFloat = 2) {
        self.icon = icon
        self.size = size
        self.stroke = stroke
    }

    var body: some View {
        DSIconShape(icon: icon)
            .stroke(style: StrokeStyle(lineWidth: stroke * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The icons' name in the new pages.
typealias Icons = DSIcons

/// An icon of the design: lucide's, with a line of 1.75, growing with the reader's text size.
struct Icon: View {
    let icon: Icons
    var size: CGFloat = Size.icon
    var stroke: CGFloat = 1.75
    #if !os(macOS)
    @ScaledMetric(relativeTo: .body) private var scale = 1
    #endif

    init(_ icon: Icons, size: CGFloat = Size.icon, stroke: CGFloat = 1.75) {
        self.icon = icon
        self.size = size
        self.stroke = stroke
    }

    var body: some View {
        #if os(macOS)
        DSIcon(icon, size: size, stroke: stroke)
        #else
        DSIcon(icon, size: size * min(scale, 1.4), stroke: stroke)
        #endif
    }
}

extension DSIcons {
    /// For the system's own menus, which show pictures and no views.
    @MainActor var image: Image { image(18) }

    @MainActor func image(_ size: CGFloat) -> Image {
        let drawing = ImageRenderer(content: DSIcon(self, size: size, stroke: 1.75))
        drawing.scale = 3
        #if os(macOS)
        guard let picture = drawing.nsImage else { return Image(nsImage: NSImage()) }
        picture.isTemplate = true
        return Image(nsImage: picture)
        #else
        return Image(uiImage: drawing.uiImage?.withRenderingMode(.alwaysTemplate) ?? UIImage())
        #endif
    }
}

/// The icon's outline in a rectangle, from lucide's 24-unit grid.
struct DSIconShape: Shape {
    let icon: DSIcons

    func path(in rect: CGRect) -> Path {
        let unit = DSIconCache.shared.path(icon)
        let scale = min(rect.width, rect.height) / 24
        return unit.applying(CGAffineTransform(scaleX: scale, y: scale).concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

/// Parsed icons, kept: each is parsed once.
final class DSIconCache: @unchecked Sendable {
    static let shared = DSIconCache()
    private var paths: [DSIcons: Path] = [:]
    private let lock = NSLock()

    func path(_ icon: DSIcons) -> Path {
        lock.withLock {
            if let found = paths[icon] { return found }
            var path = Path()
            for element in icon.elements {
                switch element {
                case .path(let d): path.addPath(DSSVGPath.parse(d))
                case .circle(let cx, let cy, let r): path.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
                case .ellipse(let cx, let cy, let rx, let ry): path.addEllipse(in: CGRect(x: cx - rx, y: cy - ry, width: 2 * rx, height: 2 * ry))
                case .rect(let x, let y, let w, let h, let r):
                    path.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerSize: CGSize(width: r, height: r), style: .circular)
                }
            }
            paths[icon] = path
            return path
        }
    }
}

/// An SVG path's `d`, as lucide writes it: M L H V C S Q T A Z, absolute and relative.
enum DSSVGPath {
    static func parse(_ d: String) -> Path {
        var path = Path()
        var tokens = Tokenizer(d)
        var current = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint?
        var lastQuad: CGPoint?
        var command: Character = "M"

        while let next = tokens.nextCommandOrNumber() {
            if case .command(let c) = next { command = c } else { tokens.pushBack() }
            let relative = command.isLowercase
            func point() -> CGPoint {
                let x = tokens.number(), y = tokens.number()
                return relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            }
            switch command.uppercased().first! {
            case "M":
                current = point(); start = current
                path.move(to: current)
                command = relative ? "l" : "L" // further pairs are lines
                lastControl = nil; lastQuad = nil
            case "L":
                current = point(); path.addLine(to: current)
                lastControl = nil; lastQuad = nil
            case "H":
                let x = tokens.number(); current.x = relative ? current.x + x : x
                path.addLine(to: current); lastControl = nil; lastQuad = nil
            case "V":
                let y = tokens.number(); current.y = relative ? current.y + y : y
                path.addLine(to: current); lastControl = nil; lastQuad = nil
            case "C":
                let c1 = point(), c2 = point(), end = point()
                path.addCurve(to: end, control1: c1, control2: c2)
                current = end; lastControl = c2; lastQuad = nil
            case "S":
                let c1 = lastControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let c2 = point(), end = point()
                path.addCurve(to: end, control1: c1, control2: c2)
                current = end; lastControl = c2; lastQuad = nil
            case "Q":
                let c = point(), end = point()
                path.addQuadCurve(to: end, control: c)
                current = end; lastQuad = c; lastControl = nil
            case "T":
                let c = lastQuad.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let end = point()
                path.addQuadCurve(to: end, control: c)
                current = end; lastQuad = c; lastControl = nil
            case "A":
                let rx = tokens.number(), ry = tokens.number(), rotation = tokens.number()
                let large = tokens.flag(), sweep = tokens.flag()
                let end = point()
                addArc(&path, from: current, to: end, rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep)
                current = end; lastControl = nil; lastQuad = nil
            case "Z":
                path.closeSubpath(); current = start
                lastControl = nil; lastQuad = nil
            default:
                return path
            }
        }
        return path
    }

    /// An elliptical arc in endpoint form (SVG 1.1, F.6.5), as cubic curves.
    private static func addArc(_ path: inout Path, from p0: CGPoint, to p1: CGPoint, rx: CGFloat, ry: CGFloat,
                               rotation: CGFloat, large: Bool, sweep: Bool) {
        var rx = abs(rx), ry = abs(ry)
        guard rx > 0, ry > 0, p0 != p1 else { path.addLine(to: p1); return }
        let phi = rotation * .pi / 180
        let cosP = cos(phi), sinP = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosP * dx + sinP * dy, y1 = -sinP * dx + cosP * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coef = sqrt(max(0, num / den))
        if large == sweep { coef = -coef }
        let cx1 = coef * rx * y1 / ry, cy1 = -coef * ry * x1 / rx
        let cx = cosP * cx1 - sinP * cy1 + (p0.x + p1.x) / 2
        let cy = sinP * cx1 + cosP * cy1 + (p0.y + p1.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let theta1 = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var delta = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }
        let segments = max(1, Int(ceil(abs(delta) / (.pi / 2))))
        let step = delta / CGFloat(segments)
        let t = 4 / 3 * tan(step / 4)
        var theta = theta1
        func pointAt(_ a: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * cos(a) * cosP - ry * sin(a) * sinP, y: cy + rx * cos(a) * sinP + ry * sin(a) * cosP)
        }
        func derivative(_ a: CGFloat) -> CGPoint {
            CGPoint(x: -rx * sin(a) * cosP - ry * cos(a) * sinP, y: -rx * sin(a) * sinP + ry * cos(a) * cosP)
        }
        for i in 0..<segments {
            let a1 = theta, a2 = theta + step
            let s = pointAt(a1), e = i == segments - 1 ? p1 : pointAt(a2)
            let d1 = derivative(a1), d2 = derivative(a2)
            path.addCurve(to: e, control1: CGPoint(x: s.x + t * d1.x, y: s.y + t * d1.y),
                          control2: CGPoint(x: e.x - t * d2.x, y: e.y - t * d2.y))
            theta = a2
        }
    }

    private enum Token { case command(Character), number }

    private struct Tokenizer {
        let chars: [Character]
        var index = 0
        var previous = 0
        init(_ s: String) { chars = Array(s) }

        mutating func skip() {
            while index < chars.count, chars[index] == " " || chars[index] == "," || chars[index] == "\n" { index += 1 }
        }

        mutating func nextCommandOrNumber() -> Token? {
            skip()
            previous = index
            guard index < chars.count else { return nil }
            let c = chars[index]
            if c.isLetter && c != "e" && c != "E" { index += 1; return .command(c) }
            return .number
        }

        mutating func pushBack() { index = previous }

        mutating func number() -> CGFloat {
            skip()
            let begin = index
            if index < chars.count, chars[index] == "-" || chars[index] == "+" { index += 1 }
            var seenDot = false, seenExp = false
            while index < chars.count {
                let c = chars[index]
                if c.isNumber { index += 1 }
                else if c == "." && !seenDot && !seenExp { seenDot = true; index += 1 }
                else if (c == "e" || c == "E") && !seenExp { seenExp = true; index += 1
                    if index < chars.count, chars[index] == "-" || chars[index] == "+" { index += 1 } }
                else { break }
            }
            return CGFloat(Double(String(chars[begin..<index])) ?? 0)
        }

        /// An arc's flag: a single 0 or 1, which may run into the next number ("a2 2 0 012 2").
        mutating func flag() -> Bool {
            skip()
            guard index < chars.count else { return false }
            let c = chars[index]; index += 1
            return c == "1"
        }
    }
}
