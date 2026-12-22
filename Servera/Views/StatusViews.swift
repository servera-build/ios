import SwiftUI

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

/// A dot in its tone, with a soft halo, as the canvas cards show state.
struct StatusDot: View {
    let tone: Color
    var pulsing = false
    @State private var dim = false

    var body: some View {
        ZStack {
            Circle().fill(tone.opacity(0.25)).frame(width: 14, height: 14)
            // pulse-dot: down to 35% and 80% and back, 1.4 seconds a beat.
            Circle().fill(tone).frame(width: 8, height: 8)
                .opacity(pulsing && dim ? 0.35 : 1)
                .scaleEffect(pulsing && dim ? 0.8 : 1)
        }
        .frame(width: 18, height: 18)
        .onAppear {
            guard pulsing else { return }
            withAnimation(.easeInOut(duration: 0.7).repeatForever()) { dim = true }
        }
    }
}

/// How far a move's copy got, from its step ("Copying the data to mac: 72.1 MB of 118.0 MB",
/// ADR 0090; lib/status.ts moveProgress): 0 to 1, or nil when the step says no amounts.
func moveProgress(_ detail: String?) -> Double? {
    guard let detail, let m = detail.firstMatch(of: /([\d.]+) (bytes|KB|MB|GB) of ([\d.]+) (bytes|KB|MB|GB)/) else { return nil }
    let unit: [Substring: Double] = ["bytes": 1, "KB": 1024, "MB": 1_048_576, "GB": 1_073_741_824]
    guard let a = Double(m.1), let b = Double(m.3), let ua = unit[m.2], let ub = unit[m.4], b * ub > 0 else { return nil }
    return min(1, a * ua / (b * ub))
}
