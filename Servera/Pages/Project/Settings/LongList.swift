import SwiftUI

extension Array {
    /// The first eight, unless only one more would be left over.
    func firstOnes(all: Bool) -> ArraySlice<Element> { all || count <= 9 ? self[...] : prefix(8) }
}

/// The way to the rest of a list that shows its first ones.
struct MoreRow: View {
    let hidden: Int
    var what = "More"
    @Binding var all: Bool

    init<Element>(_ rows: [Element], all: Binding<Bool>) {
        hidden = rows.count - rows.firstOnes(all: all.wrappedValue).count
        _all = all
    }

    init(hidden: Int, what: String, all: Binding<Bool>) {
        self.hidden = hidden
        self.what = what
        _all = all
    }

    var body: some View {
        if hidden > 0 { ActionRow("Show \(Format.count(hidden)) \(what)", icon: .chevronDown) { withAnimation(.panel) { all = true } } }
    }
}

/// What a row's menu says before what it does: facts one looks up now and then, a line each.
struct MenuFacts: View {
    let lines: [String]
    init(_ lines: [String]) { self.lines = lines }
    var body: some View { if !lines.isEmpty { Section { ForEach(lines, id: \.self) { Text($0) } } } }
}

extension View {
    /// What can grow past a dialog's room scrolls in it. A phone's sheet does so by itself.
    @ViewBuilder
    func scrollsInDialog(height: CGFloat = 560) -> some View {
        #if os(macOS)
        NoTaller(height: height) { ScrollView { self }.scrollBounceBehavior(.basedOnSize) }
        #else
        self
        #endif
    }
}

#if os(macOS)
/// As tall as its content, up to a height.
private struct NoTaller: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.init(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: size.width, height: min(size.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(bounds.size))
    }
}
#endif
