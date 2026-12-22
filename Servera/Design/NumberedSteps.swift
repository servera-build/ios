import SwiftUI

/// Steps in their order: what to do somewhere else, or what is about to happen. While it happens, the
/// steps behind are ticked and `busy` says that the next one is under way.
struct NumberedSteps: View {
    let steps: [String]
    var done = 0
    var busy = false

    init(_ steps: [String]) { self.steps = steps }
    init(steps: [String], done: Int = 0, busy: Bool = false) { (self.steps, self.done, self.busy) = (steps, done, busy) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    // The number keeps the line, whatever stands in the circle.
                    Text("\(index + 1)").type(.caption, .medium).monospacedDigit().foregroundStyle(.fg)
                        .opacity(index < done || (busy && index == done) ? 0 : 1)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(.surface2, in: .circle)
                        .overlay {
                            if index < done { DrawnCheck(size: 12).foregroundStyle(.success) }
                            else if busy, index == done { Spinner(size: 12) }
                        }
                        .accessibilityHidden(done > 0 || busy)
                    LinkedText(step).type(.body).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(index < done ? "Done: \(step)" : step)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .animation(.surface, value: done)
    }
}
