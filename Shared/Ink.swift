import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// What the generated tokens are made of (DesignTokens.generated.swift): colours that know the ground they
// stand on, shadows, the type scale and motion. See docs/design.md.

/// One colour in sRGB: 0xRRGGBB and how opaque it is.
struct Shade: Sendable, Hashable {
    let hex: UInt32
    let alpha: Double

    init(_ hex: UInt32, _ alpha: Double = 1) {
        self.hex = hex
        self.alpha = alpha
    }

    var color: Color {
        Color(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

/// A colour in the light and in the dark.
struct Pair: Sendable, Hashable {
    let light: Shade
    let dark: Shade

    init(_ light: Shade, _ dark: Shade) {
        self.light = light
        self.dark = dark
    }

    func shade(_ scheme: ColorScheme) -> Shade { scheme == .dark ? dark : light }
}

/// What a view stands on. A field, a raised button and a segmented control take the step that reads
/// there: on a pane they are a step on from the page, and on what floats another.
enum Ground: Sendable {
    case page, pane, over, overPane

    /// The ground of a pane that stands on this one.
    var withPane: Ground { self == .over || self == .overPane ? .overPane : .pane }
}

extension EnvironmentValues {
    @Entry var ground: Ground = .page
}

/// A colour of the design (`.foregroundStyle(.fgMuted)`), right for the appearance and the ground it
/// is drawn on.
struct Ink: ShapeStyle, Sendable, Hashable {
    let page: Pair
    let pane: Pair
    let over: Pair
    let overPane: Pair

    init(_ page: Pair, pane: Pair? = nil, over: Pair? = nil, overPane: Pair? = nil) {
        self.page = page
        self.pane = pane ?? page
        self.over = over ?? page
        self.overPane = overPane ?? pane ?? over ?? page
    }

    func pair(_ ground: Ground) -> Pair {
        switch ground {
        case .page: page
        case .pane: pane
        case .over: over
        case .overPane: overPane
        }
    }

    func resolve(in environment: EnvironmentValues) -> Color {
        pair(environment.ground).shade(environment.colorScheme).color
    }

    /// As a `Color` that follows the appearance, where a style cannot be used: AppKit, UIKit, a tint.
    func color(on ground: Ground = .page) -> Color {
        let pair = pair(ground)
        #if canImport(UIKit)
        return Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(pair.dark.color) : UIColor(pair.light.color) })
        #else
        return Color(nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(pair.dark.color) : NSColor(pair.light.color)
        })
        #endif
    }
}

/// A shadow as CSS layers it, for each appearance.
struct Depth: Sendable {
    struct Layer: Sendable {
        let x, y, blur, spread: CGFloat
        let color: Shade
    }

    let light: [Layer]
    let dark: [Layer]
}

/// The steps of the type scale; how large each is belongs to the platform (Type.swift).
enum TypeStep: Sendable {
    case micro, caption, body, lead, subtitle, title, heading, display, hero
}

/// One curve in, one out, five times (docs/design.md, "Motion").
enum Motion {
    struct Curve: Sendable {
        let x1, y1, x2, y2: Double
        init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
            self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2
        }

        func over(_ seconds: Double) -> Animation { .timingCurve(x1, y1, x2, y2, duration: seconds) }
    }

    /// How long the second half of a double click may take: what just came under the pointer does not
    /// take it for a press.
    static let doubleClick: TimeInterval = 0.5
}

extension Animation {
    /// A press, a hover.
    static var press: Animation { Motion.easeOutSoft.over(Motion.pressTime) }
    /// Something small appears or changes: a menu, a marker, a row.
    static var surface: Animation { Motion.easeOutSoft.over(Motion.surfaceTime) }
    /// A larger piece comes in.
    static var panel: Animation { Motion.easeOutSoft.over(Motion.panelTime) }
    /// Coming closer, and going back.
    static var travel: Animation { Motion.easeOutSoft.over(Motion.travelTime) }
    /// It is done: a small overshoot.
    static var settle: Animation { Motion.easeSettle.over(Motion.settleTime) }
    /// What leaves goes faster than it came.
    static var leave: Animation { Motion.easeInSoft.over(0.14) }
}
