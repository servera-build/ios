import SwiftUI

/// The one main action of a screen: the accent (the opposite of the background), as the dashboard's
/// primary button.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        // The dashboard's primary button at its own size, where the change is made: never a bar.
        DSButtonStyle(variant: .primary, size: .md).makeBody(configuration: configuration)
        #else
        configuration.label
            .font(.ui.body.weight(.semibold))
            .foregroundStyle(Theme.accentFg)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.85 : 1), in: .rect(cornerRadius: Theme.card))
            .opacity(enabled ? 1 : 0.4)
        #endif
    }
}

/// Every other action: a quiet surface with a hairline, as the dashboard's secondary button.
struct SecondaryButtonStyle: ButtonStyle {
    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        DSButtonStyle(variant: .secondary, size: .md).makeBody(configuration: configuration)
        #else
        configuration.label
            .font(.ui.body.weight(.medium))
            .foregroundStyle(Theme.fg)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(configuration.isPressed ? Theme.surface3 : Theme.surface2, in: .rect(cornerRadius: Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
        #endif
    }
}

/// A card that sinks a little under the finger.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// Lays its children out in rows, each row centred, as a project card's service tiles wrap.
struct CenteredFlow: Layout {
    var spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.midX - row.width / 2
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.items.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(index)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

/// A screen that has nothing to show yet, or could not load: a title, a line, and at most one action.
struct ScreenMessage: View {
    let title: String
    let detail: String
    var action: (title: String, run: () -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.ui.title3.weight(.semibold))
                .foregroundStyle(Theme.fg)
            Text(detail)
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fgMuted)
                .multilineTextAlignment(.center)
            if let action {
                Button(action.title, action: action.run)
                    .buttonStyle(SecondaryButtonStyle())
                    .frame(maxWidth: 220)
                    .padding(.top, 20)
            }
        }
        .padding(32)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A grey block standing in for content that is on its way.
struct SkeletonBlock: View {
    var radius: CGFloat = 6
    @State private var dim = false

    var body: some View {
        #if os(macOS)
        // The Mac shows the mark loader instead of grey blocks, which flashed on quick loads: in a
        // block the size of a card, a small one; in a line of text, nothing.
        GeometryReader { geo in
            if geo.size.height >= 40 {
                DSMarkLoader(size: 20, minHeight: 0)
            }
        }
        .accessibilityHidden(true)
        #else
        RoundedRectangle(cornerRadius: radius)
            .fill(Theme.surface3)
            .opacity(dim ? 0.5 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever()) { dim = true }
            }
            .accessibilityHidden(true)
        #endif
    }
}
