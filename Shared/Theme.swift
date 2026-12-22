import SwiftUI

/// The design's colours as plain values, for the widgets and the screens that do not stand on the new
/// kit yet. A new page uses `Ink` (`.foregroundStyle(.fgMuted)`), which knows its ground.
enum Theme {
    static let bg = Ink.bg.color()
    static let bgSubtle = Ink.bgSubtle.color()
    static let surface = Ink.surface.color()
    static let surface2 = Ink.surface2.color()
    static let surface3 = Ink.surface3.color()
    static let border = Ink.border.color()
    static let borderStrong = Ink.borderStrong.color()
    static let fg = Ink.fg.color()
    static let fgMuted = Ink.fgMuted.color()
    static let fgSubtle = Ink.fgSubtle.color()
    /// A text field's ground (--field).
    static let field = Ink.field.color()
    static let accent = Ink.accent.color()
    static let accentFg = Ink.accentFg.color()
    static let success = Ink.success.color()
    static let warning = Ink.warning.color()
    static let danger = Ink.danger.color()
    static let change = Ink.change.color()
    /// The dots of a canvas: the text colour at 22%.
    static let canvasDot = Ink(Pair(Shade(0x1D1D1F, 0.22), Shade(0xF5F5F7, 0.22))).color()

    /// The project canvas's dots (--canvas-dot) and lines (--edge).
    static let canvasDotPlain = Ink.canvasDot.color()
    static let edge = Ink.edge.color()

    /// The floating panel's tint: a step up from the canvas, as the dashboard's panel is surface on bg.
    static let panelTint = Ink(Pair(Shade(0xFFFFFF, 0.9), Shade(0x1C1C1E, 0.88))).color()

    // Chart series (--series-1, -2, -3, -7).
    static let series1 = Ink.series1.color()
    static let series2 = Ink.series2.color()
    static let series3 = Ink.series3.color()
    static let series7 = Ink.series7.color()

    // Radii: --radius-control, --radius-card, --radius-panel.
    static let control: CGFloat = 10
    static let card: CGFloat = 14
    static let panel: CGFloat = 18
}
