import SwiftUI

// The pieces the Variables and Settings tabs are made of (settings/primitives.tsx), in the
// dashboard's look with the system's controls: a setting with its title and one line, an on/off
// setting that opens what it enables, an optional one that stays folded until used, a list of
// choices, a list of strings, a field, and the filter that hides what does not match.

/// A card's ground: one grouped surface with a hairline, as CardList draws it, for a single block.
extension View {
    @ViewBuilder
    func svcCard(padding: CGFloat = 16) -> some View {
        #if os(macOS)
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        #else
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface2.opacity(0.5), in: .rect(cornerRadius: Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
        #endif
    }
}

extension Binding where Value == JSONValue {
    /// A string setting; empty is no value.
    func text(_ path: String) -> Binding<String> {
        Binding<String>(get: { wrappedValue[path].string ?? "" }, set: { wrappedValue[path] = .text($0) })
    }

    /// A whole number setting typed as text; empty or not a number is no value.
    func integer(_ path: String) -> Binding<String> {
        Binding<String>(
            get: { wrappedValue[path].int.map(String.init) ?? "" },
            set: { wrappedValue[path] = Int($0.trimmingCharacters(in: .whitespaces)).map { .number(Double($0)) } ?? .null }
        )
    }

    /// A switch; off is false, as the dashboard writes it.
    func flag(_ path: String) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue[path] == .bool(true) }, set: { wrappedValue[path] = .bool($0) })
    }
}

#if os(macOS)
// MARK: - The Mac's look: the dashboard's service settings (settings/primitives.tsx).

#endif
