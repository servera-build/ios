import SwiftUI

extension EnvironmentValues {
    /// Nobody answers: what was read before says nothing about how things are now, so whatever says that
    /// is grey and stands still (ADR 0101).
    @Entry var isAway = false
}

/// The time now, for what counts or ages: read again every so often, and standing still while nobody can
/// say that it goes on.
struct Ticking<Content: View>: View {
    var from = Date.now
    let every: TimeInterval
    @ViewBuilder let content: (Date) -> Content
    @State private var now = Date.now
    @Environment(\.isAway) private var away

    private struct Pace: Equatable { let every: TimeInterval; let away: Bool }

    var body: some View {
        content(now).task(id: Pace(every: every, away: away)) {
            guard !away else { return }
            while !Task.isCancelled {
                now = .now
                // On the second of what it counts.
                let past = max(0, Date.now.timeIntervalSince(from)).truncatingRemainder(dividingBy: every)
                try? await Task.sleep(for: .seconds(every - past + 0.01))
            }
        }
    }
}
