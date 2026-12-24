import SwiftUI

/// The values a saved template was saved without, asked for before it is created.
struct AskedValuesDialog: View {
    let add: AddModel
    let template: SavedTemplate
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @State private var next = (id: "", count: 0)
    @State private var returns = 0
    @State private var problem: String?

    var body: some View {
        DialogFrame(template.name, text: "It was saved without these values. One left empty can be set later.") {
            #if os(macOS)
            // A field's edge is drawn around it, where the scrolling part would cut it.
            DialogScroll { fields.padding(.vertical, 2) }.padding(.vertical, -2)
            #else
            fields
            #endif
            if let problem { Text(problem).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).padding(.top, 16) }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Create", .primary) {
                // The Return that opened this may still be held down: it must not answer it too.
                if Self.held { return }
                do {
                    try await add.makeSaved(template, values)
                    dismiss()
                } catch { withAnimation(.surface) { problem = error.said } }
            }
            .keyboardShortcut(.defaultAction)
            .environment(\.returns, returns)
        }
        #if os(macOS)
        .onAppear { if let first = template.asks.first { focus(first.id) } }
        #endif
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(template.asks) { ask in
                let text = Binding { values[ask.id] ?? "" } set: { values[ask.id] = $0; problem = nil }
                FormField(ask.key, hint: ask.hint) {
                    if ask.secret, text.wrappedValue.contains(where: \.isNewline) {
                        HiddenLines(label: ask.key, text: text)
                    } else {
                        ValueField(label: ask.key, text: text, secret: ask.secret, asked: next.id == ask.id ? next.count : 0,
                                   paste: { pasted in withAnimation(.panel) { text.wrappedValue = Self.lines(pasted) } }, enter: { enter(after: ask) })
                    }
                }
            }
        }
    }

    /// As it was copied, with the line ends a key file has.
    static func lines(_ pasted: String) -> String { pasted.replacing("\r\n", with: "\n").replacing("\r", with: "\n") }

    private func focus(_ id: String) { next = (id, next.count + 1) }

    /// Return goes to the next one; an empty one is an answer too, so from the last it goes on.
    private func enter(after ask: SavedTemplate.Ask) {
        if Self.held { return }
        guard let at = template.asks.firstIndex(of: ask) else { return }
        if let following = template.asks[(at + 1)...].first(where: { !($0.secret && values[$0.id]?.contains(where: \.isNewline) == true) }) { focus(following.id) } else { returns += 1 }
    }

    private static var held: Bool {
        #if os(macOS)
        if let event = NSApp.currentEvent, event.type == .keyDown { event.isARepeat } else { false }
        #else
        false
        #endif
    }
}

/// A secret of several lines, which dots cannot show: how many there are.
private struct HiddenLines: View {
    let label: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 0) {
            Text("\(text.trimmed.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count) lines").type(.body).foregroundStyle(.fg).accessibilityLabel("\(label), hidden")
            Spacer(minLength: 0)
            IconButton(.x, "Remove") { withAnimation(.panel) { text = "" } }.padding(.trailing, 4)
        }
        .padding(.leading, 14)
        .frame(minHeight: Size.field)
        .modifier(FieldGround(focused: false))
    }
}
