import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The dashboard's design tokens (web/src/index.css in servera-build/servera), for both appearances:
/// black and white, the accent the opposite of the background, colour only for state.
enum Theme {
    static let bg = dynamic(dark: 0x000000, light: 0xFFFFFF)
    static let bgSubtle = dynamic(dark: 0x0B0B0C, light: 0xF5F5F7)
    static let surface = dynamic(dark: 0x141415, light: 0xFFFFFF)
    static let surface2 = dynamic(dark: 0x1C1C1E, light: 0xF5F5F7)
    static let surface3 = dynamic(dark: 0x2C2C2E, light: 0xE8E8ED)
    static let border = dynamic(dark: 0xFFFFFF, darkAlpha: 0.09, light: 0x000000, lightAlpha: 0.08)
    static let borderStrong = dynamic(dark: 0xFFFFFF, darkAlpha: 0.16, light: 0x000000, lightAlpha: 0.14)
    static let fg = dynamic(dark: 0xF5F5F7, light: 0x1D1D1F)
    static let fgMuted = dynamic(dark: 0xAEAEB2, light: 0x58585D)
    static let fgSubtle = dynamic(dark: 0x8E8E93, light: 0x6E6E73)
    /// A text field's ground (--field).
    static let field = dynamic(dark: 0x1C1C1E, light: 0xFFFFFF)
    static let accent = dynamic(dark: 0xFFFFFF, light: 0x000000)
    static let accentFg = dynamic(dark: 0x000000, light: 0xFFFFFF)
    static let success = dynamic(dark: 0x30D158, light: 0x248A3D)
    static let warning = dynamic(dark: 0xFF9F0A, light: 0xA65F00)
    static let danger = dynamic(dark: 0xFF453A, light: 0xD70015)
    static let change = dynamic(dark: 0x0A84FF, light: 0x007AFF)
    /// The dots of a canvas: the text colour at 22%.
    static let canvasDot = dynamic(dark: 0xF5F5F7, darkAlpha: 0.22, light: 0x1D1D1F, lightAlpha: 0.22)

    /// The project canvas's dots (--canvas-dot) and lines (--edge).
    static let canvasDotPlain = dynamic(dark: 0xFFFFFF, darkAlpha: 0.11, light: 0x000000, lightAlpha: 0.1)
    static let edge = dynamic(dark: 0xFFFFFF, darkAlpha: 0.32, light: 0x000000, lightAlpha: 0.3)

    /// The floating panel's tint: a step up from the canvas, as the dashboard's panel is surface on bg.
    static let panelTint = dynamic(dark: 0x1C1C1E, darkAlpha: 0.88, light: 0xFFFFFF, lightAlpha: 0.9)

    // Chart series (--series-1, -2, -3, -7).
    static let series1 = dynamic(dark: 0x338CED, light: 0x257DE0)
    static let series2 = dynamic(dark: 0xE76624, light: 0xF47230)
    static let series3 = dynamic(dark: 0x00A888, light: 0x00B894)
    static let series7 = dynamic(dark: 0x9887EF, light: 0x6A4CE2)

    // Radii: --radius-control, --radius-card, --radius-panel.
    static let control: CGFloat = 10
    static let card: CGFloat = 14
    static let panel: CGFloat = 18

    private static func dynamic(dark: UInt32, darkAlpha: CGFloat = 1, light: UInt32, lightAlpha: CGFloat = 1) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark, alpha: darkAlpha) : UIColor(hex: light, alpha: lightAlpha)
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
