#if os(iOS)
import SwiftUI

/// The row of keys over a phone's keyboard, with the way to put the keyboard away.
struct KeyRow<Keys: View>: View {
    @ViewBuilder var keys: Keys
    let hide: () -> Void

    init(@ViewBuilder _ keys: () -> Keys, hide: @escaping () -> Void) {
        self.keys = keys()
        self.hide = hide
    }

    var body: some View {
        HStack(spacing: 0) {
            // Tight enough that the narrowest phone shows all four arrows of a terminal.
            ScrollView(.horizontal) { HStack(spacing: 5) { keys }.padding(.horizontal, 10) }.scrollIndicators(.hidden)
            IconButton(.chevronDown, "Hide Keyboard", size: 20, action: hide).padding(.trailing, 4)
        }
        .frame(maxHeight: .infinity)
        // Over the keyboard there is no room for large type.
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
}

struct KeyCap: ButtonStyle {
    var on = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .type(.body, .medium)
            .foregroundStyle(on ? .accentFg : .fg)
            .padding(.horizontal, 10)
            .frame(minWidth: 40, minHeight: 38)
            .background { Capsule().fill(on ? .accent : .surface2) }
            .opacity(configuration.isPressed ? 0.5 : 1)
            .frame(minHeight: Size.target)
            .contentShape(.capsule)
            .animation(.press, value: configuration.isPressed)
    }
}
#endif
