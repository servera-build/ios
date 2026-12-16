import SwiftUI

/// The Servera mark: a circle split by an S-shaped road (docs/brand.md in servera-build/servera).
/// It takes the foreground style.
///
/// - `.open` plays the opening: the circle starts whole and the road opens through it, from where
///   you stand (lower left) to where it goes (upper right), as the dashboard's does.
/// - `.loop` is the loader: the road opens, rests, then closes again behind, as long as it shows.
///
/// Reduce Motion shows the mark open, still.
struct Mark: View {
    enum Motion { case still, open, loop }
    var motion: Motion = .still

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width, geo.size.height) / MarkGeometry.box
            ZStack {
                MarkShape(paths: MarkGeometry.halves).fill(.foreground)
                if motion != .still && !reduceMotion {
                    MarkCover(scale: scale, looping: motion == .loop)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The road's centre line drawn as a wide stroke, clipped to the road and the circle: its covered
/// stretch shrinks from the start to open the road.
private struct MarkCover: View {
    let scale: CGFloat
    let looping: Bool
    @State private var start: CGFloat = 0
    @State private var end: CGFloat = 1

    // The dashboard's curve: cubic-bezier(0.65, 0, 0.35, 1).
    private static let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.65, y: 0), endControlPoint: UnitPoint(x: 0.35, y: 1))

    var body: some View {
        MarkShape(paths: [MarkGeometry.centre])
            .trim(from: start, to: end)
            .stroke(.foreground, style: StrokeStyle(lineWidth: 6.8 * scale))
            .mask(MarkShape(paths: [MarkGeometry.road]).fill(.black))
            .mask(MarkShape(circle: true).fill(.black))
            .task {
                if looping { await loop() } else { await open() }
            }
    }

    /// Once: 250 ms, then the road opens over 1.1 s.
    private func open() async {
        try? await Task.sleep(for: .milliseconds(250))
        withAnimation(.timingCurve(Self.curve, duration: 1.1)) { start = 1 }
    }

    /// The loader's 2.4 s cycle: closed a moment, the road opens, rests open, closes again from the
    /// same end, like a road travelled, then the circle rests whole.
    private func loop() async {
        while !Task.isCancelled {
            start = 0
            end = 1
            try? await Task.sleep(for: .milliseconds(190))
            withAnimation(.timingCurve(Self.curve, duration: 0.91)) { start = 1 }
            try? await Task.sleep(for: .milliseconds(910 + 290))
            // Closing behind: the cover grows back from the start.
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                start = 0
                end = 0
            }
            withAnimation(.timingCurve(Self.curve, duration: 0.91)) { end = 1 }
            try? await Task.sleep(for: .milliseconds(910 + 100))
        }
    }
}

/// Paths of the mark, cropped as the dashboard crops it: the circle with a little air, in a square.
enum MarkGeometry {
    /// The visible box: 26 units of the 32-unit drawing, from 3 to 29.
    static let box: CGFloat = 26
    static let origin: CGFloat = 3

    static let halves: [Path] = MarkPaths.halves.map(SVGPath.parse)
    static let road: Path = SVGPath.parse(MarkPaths.road)
    static let centre: Path = SVGPath.parse(MarkPaths.centre)
}

private struct MarkShape: Shape {
    var paths: [Path] = []
    var circle = false

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / MarkGeometry.box
        let transform = CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -MarkGeometry.origin, y: -MarkGeometry.origin)
        if circle {
            return Path(ellipseIn: CGRect(x: 16 - 12.4, y: 16 - 12.4, width: 24.8, height: 24.8)).applying(transform)
        }
        var out = Path()
        for p in paths { out.addPath(p, transform: transform) }
        return out
    }
}

/// Reads the absolute SVG path commands the mark uses: M, L, C, A (circular, unrotated) and Z.
enum SVGPath {
    static func parse(_ d: String) -> Path {
        var path = Path()
        var tokens = Tokenizer(d)
        var command: Character = "M"
        var current = CGPoint.zero
        while let next = tokens.next() {
            switch next {
            case .command(let c):
                command = c
                if c == "Z" { path.closeSubpath() }
            case .number(let first):
                switch command {
                case "M":
                    current = CGPoint(x: first, y: tokens.number())
                    path.move(to: current)
                    command = "L"
                case "L":
                    current = CGPoint(x: first, y: tokens.number())
                    path.addLine(to: current)
                case "C":
                    let c1 = CGPoint(x: first, y: tokens.number())
                    let c2 = CGPoint(x: tokens.number(), y: tokens.number())
                    current = CGPoint(x: tokens.number(), y: tokens.number())
                    path.addCurve(to: current, control1: c1, control2: c2)
                case "A":
                    let r = first
                    _ = tokens.number() // ry: the mark's arcs are circular
                    _ = tokens.number() // rotation
                    let large = tokens.number() != 0
                    let sweep = tokens.number() != 0
                    let to = CGPoint(x: tokens.number(), y: tokens.number())
                    addArc(&path, from: current, to: to, radius: r, large: large, sweep: sweep)
                    current = to
                default:
                    break
                }
            }
        }
        return path
    }

    /// An SVG arc between two points of a circle, by its centre (SVG 1.1, appendix F.6.5).
    private static func addArc(_ path: inout Path, from p0: CGPoint, to p1: CGPoint, radius r: CGFloat, large: Bool, sweep: Bool) {
        let mid = CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2)
        let dx = p1.x - p0.x, dy = p1.y - p0.y
        let chord = (dx * dx + dy * dy).squareRoot()
        guard chord > 0 else { return }
        let rr = max(r, chord / 2)
        let h = (rr * rr - chord * chord / 4).squareRoot()
        // The centre is on the chord's perpendicular, on the side the flags choose.
        let sign: CGFloat = (large == sweep) ? -1 : 1
        let centre = CGPoint(x: mid.x - sign * h * dy / chord, y: mid.y + sign * h * dx / chord)
        let a0 = atan2(p0.y - centre.y, p0.x - centre.x)
        let a1 = atan2(p1.y - centre.y, p1.x - centre.x)
        // SVG's sweep 1 is clockwise on screen (y down), which is CoreGraphics' "not clockwise".
        path.addArc(center: centre, radius: rr, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: !sweep)
    }

    private enum Token { case command(Character), number(CGFloat) }

    private struct Tokenizer {
        private let chars: [Character]
        private var i = 0
        init(_ s: String) { chars = Array(s) }

        mutating func next() -> Token? {
            while i < chars.count, chars[i] == " " || chars[i] == "," { i += 1 }
            guard i < chars.count else { return nil }
            if chars[i].isLetter {
                defer { i += 1 }
                return .command(chars[i])
            }
            return .number(readNumber())
        }

        mutating func number() -> CGFloat {
            while i < chars.count, chars[i] == " " || chars[i] == "," { i += 1 }
            return readNumber()
        }

        private mutating func readNumber() -> CGFloat {
            let start = i
            if i < chars.count, chars[i] == "-" || chars[i] == "+" { i += 1 }
            var seenDot = false
            while i < chars.count, chars[i].isNumber || (chars[i] == "." && !seenDot) {
                if chars[i] == "." { seenDot = true }
                i += 1
            }
            return CGFloat(Double(String(chars[start..<i])) ?? 0)
        }
    }
}

/// The mark's two halves as one shape, to stroke as an outline (a project without a logo of its own).
struct MarkOutline: Shape {
    func path(in rect: CGRect) -> Path {
        MarkShape(paths: MarkGeometry.halves).path(in: rect)
    }
}
