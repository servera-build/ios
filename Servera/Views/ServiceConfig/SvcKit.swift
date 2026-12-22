import SwiftUI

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
