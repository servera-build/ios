import SwiftUI

/// How something is, large, what else there is to know about it, and what can be done: in one line where
/// it fits; on a phone what else there is goes under the word, and the buttons under both as a last way.
struct StateHead<Title: View, Aside: View, Actions: View>: View {
    let tone: Tone
    var busy = false
    @ViewBuilder var title: Title
    @ViewBuilder var aside: Aside
    @ViewBuilder var actions: Actions
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            line(VStackLayout(alignment: .leading, spacing: 2))
            VStack(alignment: .leading, spacing: 16) {
                words(VStackLayout(alignment: .leading, spacing: 2))
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func line(_ layout: some Layout) -> some View {
        HStack(alignment: .top, spacing: 0) {
            words(layout).lineLimit(1)
            Spacer(minLength: 16)
            actions
        }
    }

    private func words(_ layout: some Layout) -> some View {
        HStack(alignment: .top, spacing: 14) {
            // As high as the buttons, so that both stand in the middle of the word beside them.
            Dot(tone, busy: busy, size: 12).frame(height: height)
            layout {
                title.frame(minHeight: height)
                aside
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("service-state")
    }

    private var height: CGFloat { size.isAccessibilitySize ? Size.button * 1.5 : Size.button }
}
