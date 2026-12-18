import AppKit
import SwiftUI

// The pieces the generated tokens are made of (Tokens.generated.swift), and the text, shadow and
// surface helpers every Mac component draws with. See docs/mac-design.md.

/// A colour as CSS writes it: red, green, blue and alpha, each 0...1, in sRGB.
struct RGBA: Sendable {
    let r, g, b, a: CGFloat
    init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
}

extension Color {
    /// A colour that follows the window's appearance, as the dashboard's tokens follow its theme.
    static func dynamic(light: RGBA, dark: RGBA) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark.nsColor : light.nsColor
        })
    }
}

/// One layer of a CSS box-shadow.
struct ShadowLayer: Sendable {
    let x, y, blur, spread: CGFloat
    let color: RGBA
}

/// A box-shadow for each appearance.
struct DynamicShadow: Sendable {
    let light: [ShadowLayer]
    let dark: [ShadowLayer]
    func layers(_ scheme: ColorScheme) -> [ShadowLayer] { scheme == .dark ? dark : light }
}

/// A button's size, as the dashboard's Button sizes it.
struct ButtonMetrics: Sendable {
    let height, padding, gap, radius, text: CGFloat
}

// MARK: - Text

/// The dashboard's line heights (Tailwind's leading-*), as multiples of the text size.
enum DSLeading: CGFloat {
    /// The page's own (body), which every block inherits unless it says otherwise.
    case normal = 1.45
    case none = 1
    case tight = 1.25
    case snug = 1.375
    case relaxed = 1.625
    /// leading-[1.75]: the agent prompt.
    case loose = 1.75
}

enum DSFontDesign {
    case sans, display, mono
}

/// Text as the dashboard sets it: a size from the type scale, a weight, the page's tracking (tighter
/// for headings), and the CSS line box, so a line of text takes the same height in both apps.
struct DSTextStyle: ViewModifier {
    let size: CGFloat
    var weight: Font.Weight = .regular
    var design: DSFontDesign = .sans
    var leading: DSLeading = .normal
    /// Letter spacing in em; nil uses the page's (or a heading's).
    var tracking: CGFloat?

    func body(content: Content) -> some View {
        let font: Font = design == .mono
            ? .system(size: size, weight: weight, design: .monospaced)
            : .system(size: size, weight: weight)
        // Each line takes the CSS line box (size × line-height). Taller than the font's own, Core
        // Text spreads the extra above and below as CSS does; shorter, CSS keeps the glyphs centred
        // where Core Text would trim the top, so the frame is trimmed evenly instead.
        let box = size * leading.rawValue
        let natural = Self.naturalLineHeight(size: size, mono: design == .mono)
        let em = tracking ?? (design == .display ? DS.Text.headingTracking : design == .mono ? 0 : DS.Text.tracking)
        return content
            .font(font)
            .tracking(size * em)
            .lineHeight(box >= natural ? .exact(points: box) : nil)
            .padding(.vertical, box >= natural ? 0 : (box - natural) / 2)
    }

    /// The height AppKit gives one line of the system font at this size.
    static func naturalLineHeight(size: CGFloat, mono: Bool) -> CGFloat {
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : NSFont.systemFont(ofSize: size)
        return font.ascender - font.descender + font.leading
    }
}

extension View {
    /// Text in the dashboard's type: `.ds(DS.Text.body, .medium)`.
    func ds(_ size: CGFloat, _ weight: Font.Weight = .regular, design: DSFontDesign = .sans,
            leading: DSLeading = .normal, tracking: CGFloat? = nil) -> some View {
        modifier(DSTextStyle(size: size, weight: weight, design: design, leading: leading, tracking: tracking))
    }
}

// MARK: - Shadows and surfaces

/// Draws a CSS box-shadow behind a rounded shape: blur as CSS blurs, spread by growing or shrinking
/// the shape that casts it.
struct DSShadowModifier: ViewModifier {
    let shadow: DynamicShadow
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.background {
            ZStack {
                ForEach(Array(shadow.layers(scheme).enumerated()), id: \.offset) { _, layer in
                    if layer.blur == 0 {
                        // A ring: a hairline drawn just outside the shape.
                        RoundedRectangle(cornerRadius: radius + layer.spread, style: .continuous)
                            .stroke(Color(nsColor: layer.color.nsColor), lineWidth: layer.spread)
                            .padding(-layer.spread / 2)
                    } else {
                        RoundedRectangle(cornerRadius: max(0, radius + layer.spread), style: .continuous)
                            .fill(Color.black)
                            .padding(-layer.spread)
                            .shadow(color: Color(nsColor: layer.color.nsColor), radius: layer.blur / 2, x: layer.x, y: layer.y)
                            // Only the shadow shows: the shape itself is masked out below.
                            .mask {
                                Rectangle().padding(-200)
                                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).blendMode(.destinationOut))
                                    .compositingGroup()
                            }
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

extension View {
    func dsShadow(_ shadow: DynamicShadow, radius: CGFloat) -> some View {
        modifier(DSShadowModifier(shadow: shadow, radius: radius))
    }

    /// Anything that floats over the page (dialogs, menus, popovers, the palette): its surface, a
    /// hairline of --border-strong and the deep --shadow-lg (--shadow-float).
    func dsFloating(radius: CGFloat, fill: Color = DS.surface) -> some View {
        self
            .background(fill, in: .rect(cornerRadius: radius, style: .continuous))
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(DS.borderStrong, lineWidth: 1))
            .dsShadow(DS.shadowLg, radius: radius)
    }

    /// The menus' and popovers' material: translucent and blurred, as bg-material with
    /// backdrop-blur-xl.
    func dsMaterial(radius: CGFloat, ring: Bool = true) -> some View {
        self
            // The material over the page's own colour: what the dashboard's translucent menus show
            // over its pages, without the Mac's greyer system blur.
            .background {
                ZStack {
                    DS.bg
                    DS.material
                }
                .clipShape(.rect(cornerRadius: radius, style: .continuous))
            }
            .overlay {
                if ring { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(DS.borderStrong, lineWidth: 1) }
            }
            .dsShadow(DS.shadowLg, radius: radius)
    }

    /// The page's own line box (body's line-height, 1.45 of the size) for every text below that
    /// does not set its own: the shared views' system-sized text then sits in the dashboard's lines.
    func dsPageLeading() -> some View {
        lineHeight(.multiple(factor: DS.Text.lineHeight))
    }

    /// A hairline (--border) along one edge, as border-b / border-t draw it.
    func dsHairline(_ edge: Edge, color: Color = DS.border) -> some View {
        overlay(alignment: edge.alignment) {
            color.frame(width: edge.isHorizontal ? nil : 1, height: edge.isHorizontal ? 1 : nil)
        }
    }
}

private extension Edge {
    var isHorizontal: Bool { self == .top || self == .bottom }
    var alignment: Alignment {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}

/// The blur behind a translucent material (backdrop-filter).
struct DSVisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .withinWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

// MARK: - Motion

extension Animation {
    /// --ease-out-soft over a duration, the dashboard's ease for things that appear.
    static func dsSoft(_ duration: Double) -> Animation {
        let e = DS.Motion.easeOutSoft
        return .timingCurve(e.x1, e.y1, e.x2, e.y2, duration: duration)
    }

    /// Tailwind's transition default: 150 ms, ease (colours on hover and press).
    static let dsHover = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.15)
}

// MARK: - Numbers, as the dashboard writes them (web/src/lib/format.ts)

enum DSFormat {
    private static let units = ["B", "KB", "MB", "GB", "TB"]

    /// bytes(): 1024-based, no decimals for bytes, `digits` for the rest ("179.0 MB").
    static func bytes(_ n: Double?, digits: Int = 1) -> String {
        guard let n, n.isFinite else { return "—" }
        var v = n
        var i = 0
        while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
        return i == 0 ? "\(Int(v)) \(units[0])" : String(format: "%.\(digits)f %@", v, units[i])
    }

    static func megabytes(_ mb: Double) -> String { bytes(mb * 1024 * 1024) }

    /// relativeTime(): en-GB short, rounded to the nearest unit ("7 min ago", "yesterday",
    /// "2 days ago"), a date after 30 days ("4 Mar 2026").
    static func relative(_ date: Date?, now: Date = .now) -> String {
        guard let date else { return "—" }
        let diff = (date.timeIntervalSince(now)).rounded()
        let a = abs(diff)
        func say(_ n: Double, _ unit: String, _ plural: String? = nil) -> String {
            let v = Int(n.rounded())
            let word = abs(v) == 1 ? unit : (plural ?? unit)
            return v < 0 ? "\(-v) \(word) ago" : "in \(v) \(word)"
        }
        if a < 10 { return "just now" }
        if a < 60 { return say(diff, "sec") }
        if a < 3600 { return say(diff / 60, "min") }
        if a < 86_400 { return say(diff / 3600, "hr") }
        if a < 86_400 * 30 {
            let days = Int((diff / 86_400).rounded())
            switch days {
            case 0: return "today"
            case -1: return "yesterday"
            case 1: return "tomorrow"
            default: return say(Double(days), "day", "days")
            }
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "en_GB")))
    }

    /// percent(): "<0.1%" for a sliver, else `digits` decimals.
    static func percent(_ n: Double, digits: Int = 1) -> String {
        guard n.isFinite else { return "—" }
        if n > 0 && n < 0.1 { return "<0.1%" }
        return String(format: "%.\(digits)f%%", n)
    }
}
