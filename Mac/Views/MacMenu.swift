import SwiftUI

// A menu the app draws itself: its rows, and the keys every menu has.

/// Up and down walk, left and right turn what has several positions, Return and Space choose, Esc closes.
struct MacMenuKeys: ViewModifier {
    let close: () -> Void
    @State private var cursor = MacMenuCursor()
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .environment(cursor)
            .background(MacKeysKept())
            .onPreferenceChange(MacMenuOrder.self) { [cursor] in cursor.rows = $0 }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(.downArrow) { cursor.step(1) }
            .onKeyPress(.upArrow) { cursor.step(-1) }
            .onKeyPress(.leftArrow) { cursor.turn(-1) }
            .onKeyPress(.rightArrow) { cursor.turn(1) }
            .onKeyPress(.return) { cursor.press() }
            .onKeyPress(.space) { cursor.press() }
            .onKeyPress(.escape) { close(); return .handled }
            .onAppear { cursor.at = nil; focused = true }
    }
}

/// As high as its rows, and in a low window it scrolls, with the lit row in sight.
struct MacMenuScroll<Rows: View>: View {
    @ViewBuilder let rows: Rows
    @Environment(MacMenuCursor.self) private var cursor

    var body: some View {
        ScrollViewReader { proxy in
            UpTo(height: .infinity) { ScrollView { rows }.scrollBounceBehavior(.basedOnSize) }
                .onChange(of: cursor.at) { if let at = cursor.at { proxy.scrollTo(at) } }
        }
    }
}

/// The one row that is lit, by the pointer or by the arrows, as in the system's menus.
@MainActor
@Observable
final class MacMenuCursor {
    var at: String?
    /// The row Return was pressed on.
    private(set) var pressed: String?
    /// The way the lit one is turned, by one with several positions.
    @ObservationIgnored var turns: [String: (Int) -> Void] = [:]
    @ObservationIgnored var rows: [String] = []

    func step(_ by: Int) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let from = rows.firstIndex { $0 == at } ?? (by > 0 ? -1 : rows.count)
        at = rows[min(max(from + by, 0), rows.count - 1)]
        return .handled
    }

    func turn(_ by: Int) -> KeyPress.Result {
        guard let at, let turn = turns[at] else { return .ignored }
        turn(by)
        return .handled
    }

    func press() -> KeyPress.Result {
        guard let at, rows.contains(at), turns[at] == nil else { return .ignored }
        pressed = at
        return .handled
    }

    func done() { pressed = nil }
}

/// The rows from the top down.
struct MacMenuOrder: PreferenceKey {
    static let defaultValue: [String] = []
    static func reduce(value: inout [String], nextValue: () -> [String]) { value += nextValue() }
}

/// A row of the menu, as wide as the menu, with a quiet ground while it is the lit one.
struct MacMenuButton<Label: View>: View {
    let id: String
    let action: () -> Void
    @ViewBuilder let label: Label
    @Environment(MacMenuCursor.self) private var cursor

    var body: some View {
        Button(action: action) {
            label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(cursor.at == id ? AnyShapeStyle(.surface2) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Corner.xs, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .id(id)
        .onHover { inside in
            if inside { cursor.at = id } else if cursor.at == id { cursor.at = nil }
        }
        .onChange(of: cursor.pressed) {
            guard cursor.pressed == id else { return }
            cursor.done()
            action()
        }
        .preference(key: MacMenuOrder.self, value: [id])
    }
}

struct MacMenuRow: View {
    let id: String
    let title: String
    let keys: String?
    /// Where it leads out of the app, or that it is the one in view.
    let icon: Icons?
    let action: () -> Void

    /// `id`: where a name may be there twice.
    init(_ title: String, id: String? = nil, keys: String? = nil, icon: Icons? = nil, action: @escaping () -> Void) {
        self.id = id ?? title
        self.title = title
        self.keys = keys
        self.icon = icon
        self.action = action
    }

    var body: some View {
        MacMenuButton(id: id, action: action) {
            HStack {
                Text(title).type(.body).foregroundStyle(.fg).lineLimit(1)
                Spacer(minLength: 12)
                if let keys { Text(keys).type(.body).foregroundStyle(.fgSubtle).accessibilityHidden(true) }
                if let icon { Icon(icon, size: 16).foregroundStyle(.fgSubtle).accessibilityHidden(true) }
            }
        }
        .accessibilityAddTraits(icon == .check ? .isSelected : [])
    }
}
