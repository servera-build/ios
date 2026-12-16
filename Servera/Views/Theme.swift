import SwiftUI
import UIKit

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

/// The dotted ground of a canvas: 1 pt dots every 11 pt, as the dashboard draws it.
struct DottedGround: View {
    var spacing: CGFloat = 11

    var body: some View {
        SwiftUI.Canvas { context, size in
            let dot = Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2))
            var y = spacing / 2
            while y < size.height {
                var x = spacing / 2
                while x < size.width {
                    context.fill(dot.offsetBy(dx: x, dy: y), with: .color(Theme.canvasDot))
                    x += spacing
                }
                y += spacing
            }
        }
        .accessibilityHidden(true)
    }
}

/// How a service is doing, said with a word and a coloured dot, never the colour alone.
struct NodeStatus: Equatable {
    let label: String
    let tone: Color
    var busy = false
    var failing = false

    /// As the canvas says it (lib/status.ts): a newer deployment on its way is the card's state; a
    /// cron job's live deployment is its schedule; an asleep app or idle function waits for a request.
    init(_ item: CanvasService) {
        let current = item.next ?? item.deployment
        let resting = item.next == nil && current?.status == .active
        if resting, item.asleep == true { self.init(label: "Asleep", tone: Theme.fgSubtle); return }
        if resting, item.idle == true { self.init(label: "Idle", tone: Theme.fgSubtle); return }
        if resting, !(item.config?.deploy?.cronSchedule ?? "").isEmpty { self.init(label: "Scheduled", tone: Theme.success); return }
        switch current?.status {
        case .active?: self.init(label: "Running", tone: Theme.success)
        case .waiting?: self.init(label: "Waiting", tone: Theme.fgMuted, busy: true)
        case .queued?: self.init(label: "Queued", tone: Theme.warning, busy: true)
        case .building?: self.init(label: "Building", tone: Theme.warning, busy: true)
        case .deploying?: self.init(label: "Deploying", tone: Theme.warning, busy: true)
        case .failed?: self.init(label: "Failed", tone: Theme.danger, failing: true)
        case .crashed?: self.init(label: "Crashed", tone: Theme.danger, failing: true)
        case .removed?: self.init(label: "Stopped", tone: Theme.fgSubtle)
        case .cancelled?: self.init(label: "Cancelled", tone: Theme.fgSubtle)
        case .skipped?: self.init(label: "Skipped", tone: Theme.fgSubtle)
        case .unknown?: self.init(label: "Unknown", tone: Theme.fgSubtle)
        case nil: self.init(label: "Not deployed", tone: Theme.fgSubtle)
        }
    }

    init(label: String, tone: Color, busy: Bool = false, failing: Bool = false) {
        self.label = label
        self.tone = tone
        self.busy = busy
        self.failing = failing
    }
}

/// A dot in its tone, with a soft halo, as the canvas cards show state.
struct StatusDot: View {
    let tone: Color
    var pulsing = false
    @State private var dim = false

    var body: some View {
        ZStack {
            Circle().fill(tone.opacity(0.25)).frame(width: 14, height: 14)
            Circle().fill(tone).frame(width: 8, height: 8)
                .opacity(pulsing && dim ? 0.35 : 1)
        }
        .frame(width: 18, height: 18)
        .onAppear {
            guard pulsing else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever()) { dim = true }
        }
    }
}
