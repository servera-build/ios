import SwiftUI

/// A page under the bar: it scrolls by itself, its content stands in one column in the middle, and
/// both ends clear the bar and the places at the foot, which it scrolls under.
struct Page<Content: View>: View {
    var width: PageWidth = .column
    /// What is in view in it: something else begins at its top.
    var showing: AnyHashable?
    @ViewBuilder var content: Content
    @Environment(\.isWide) private var wide
    @Environment(Toasts.self) private var toasts: Toasts?

    init(_ width: PageWidth = .column, showing: AnyHashable? = nil, @ViewBuilder content: () -> Content) {
        self.width = width
        self.showing = showing
        self.content = content()
    }

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: width.points ?? .infinity, alignment: .leading)
                .padding(.horizontal, wide ? 32 : 20)
                .padding(.top, wide ? 40 : 16)
                // Its end comes clear of the pill of changes.
                .padding(.bottom, 48 + (toasts?.above ?? 0))
                .frame(maxWidth: .infinity)
        }
        .modifier(BeginsAtTop(showing: showing))
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.automatic)
        .background(.bg)
    }
}

/// Something else in the same page is read from its top.
private struct BeginsAtTop: ViewModifier {
    let showing: AnyHashable?
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        if showing == nil { content } else {
            content.scrollPosition($position).onChange(of: showing) { position.scrollTo(edge: .top) }
        }
    }
}

/// A step inside a page: its name, with the way back before it.
struct Closer<Content: View>: View {
    let title: String
    /// An extension Servera has not read: its name carries the sign.
    var unreviewed = false
    let back: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.isWide) private var wide

    init(_ title: String, unreviewed: Bool = false, back: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.unreviewed = unreviewed
        self.back = back
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // On a phone the bar has the name and the way back.
            if wide {
                HStack(spacing: 6) {
                    IconButton(.chevronLeft, "Back", size: 20, action: back)
                    Text(title).type(.subtitle, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
                    if unreviewed { StandingMark(reviewed: false, size: 18, says: true).padding(.leading, 2) }
                }
                // The mark stands where the text under it starts.
                .padding(.leading, (20 - max(Size.button, Size.target)) / 2)
            }
            content
        }
    }
}

/// Settings, at any distance: the words of its panes on the left, the chosen one beside them. A
/// phone has no room for both: its list of words is a page of its own, and each pane one after it.
struct SettingsFrame<ID: Hashable, Content: View>: View {
    struct Item: Identifiable {
        let id: ID
        let label: String
    }

    let items: [Item]
    @Binding var selection: ID?
    /// What the chosen one shows, where that changes without another one being chosen.
    var showing: AnyHashable?
    /// Those that have an update to take.
    var updates: Set<ID>
    @ViewBuilder var content: (ID) -> Content
    @Environment(\.isWide) private var wide
    @Environment(\.isTight) private var tight
    @Namespace private var space

    init(_ items: [(id: ID, label: String)], selection: Binding<ID?>, showing: AnyHashable? = nil, updates: Set<ID> = [], @ViewBuilder content: @escaping (ID) -> Content) {
        self.items = items.map { Item(id: $0.id, label: $0.label) }
        _selection = selection
        self.showing = showing
        self.updates = updates
        self.content = content
    }

    var body: some View {
        if wide, items.count == 1, let only = items.first {
            // The one pane there is needs no word.
            Page { content(only.id) }
        } else if wide {
            let current = selection ?? items.first?.id
            Page(.frame, showing: showing) {
                HStack(alignment: .top, spacing: tight ? 40 : 56) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(items) { item in
                            Button { withAnimation(.panel) { selection = item.id } } label: {
                                Text(item.label)
                                    .type(.body, .medium)
                                    .foregroundStyle(item.id == current ? .fg : .fgMuted)
                                    .updateMark(updates.contains(item.id))
                                    .padding(.horizontal, 14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: 36)
                                    .background { if item.id == current { Capsule().fill(.surface2).matchedGeometryEffect(id: "pane", in: space) } }
                                    .contentShape(.capsule)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(item.id == current ? .isSelected : [])
                        }
                    }
                    .frame(width: 176)
                    if let current {
                        content(current).id(current).frame(maxWidth: .infinity, alignment: .leading).transition(.opacity)
                    }
                }
            }
        } else {
            Page {
                Pane {
                    ForEach(items) { item in Row(item.label, value: updates.contains(item.id) ? "Update" : nil) { selection = item.id } }
                }
            }
        }
    }
}

extension View {
    /// A word that leads to an update carries a small dot. It takes no room, so that nothing moves when it comes.
    func updateMark(_ on: Bool) -> some View {
        overlay(alignment: .topTrailing) {
            if on { Circle().fill(.change).frame(width: 6, height: 6).offset(x: 6, y: 2) }
        }
        .accessibilityValue(on ? "Update available" : "")
    }
}

extension Row where Trail == EmptyView, Lead == EmptyView {
    /// A row that leads to a page: `Row("Notifications") { … }`.
    init(_ title: String, value: String? = nil, open: @escaping () -> Void) {
        self.init(title, note: nil, tone: nil, value: value, chevron: true, action: open)
    }
}
