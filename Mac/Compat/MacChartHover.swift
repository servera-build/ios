#if os(macOS)
import Charts
import SwiftUI

extension View {
    /// A chart is read under the pointer on the Mac, as the dashboard's charts are on hover:
    /// `moved` gets how far across the plot the pointer is (0 to 1), `ended` when it leaves.
    func macPlotHover(moved: @escaping (CGFloat) -> Void, ended: @escaping () -> Void) -> some View {
        modifier(MacPlotHover(moved: moved, ended: ended))
    }

    /// The date under the pointer becomes the selection; leaving clears it. `range` is the time axis.
    func macHoverSelection(_ selected: Binding<Date?>, range: ClosedRange<Date>?) -> some View {
        macPlotHover { fraction in
            guard let range else { return }
            selected.wrappedValue = range.lowerBound.addingTimeInterval(range.upperBound.timeIntervalSince(range.lowerBound) * fraction)
        } ended: {
            selected.wrappedValue = nil
        }
    }
}

/// A chart's overlay does not receive hover: the plot's frame is measured there, and the chart
/// itself reads the pointer.
private struct MacPlotHover: ViewModifier {
    let moved: (CGFloat) -> Void
    let ended: () -> Void
    @State private var plot: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Color.clear
                        .onAppear { plot = proxy.plotFrame.map { geo[$0] } ?? .zero }
                        .onChange(of: geo.size) { plot = proxy.plotFrame.map { geo[$0] } ?? .zero }
                }
                .allowsHitTesting(false)
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    guard plot.width > 0 else { return }
                    moved(min(max((point.x - plot.minX) / plot.width, 0), 1))
                case .ended:
                    ended()
                }
            }
    }
}
#endif
