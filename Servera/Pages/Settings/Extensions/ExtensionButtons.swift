import SwiftUI

/// A button of an extension: it asks first where it has something to ask, and works in place.
struct ExtensionButton: View {
    let screen: ExtensionScreen
    let button: ExtUI.Button
    let kind: PillStyle.Kind
    var scale: PillStyle.Scale = .regular
    let follow: (ExtUI.Open.Way) -> Void
    @Environment(Toasts.self) private var toasts

    var body: some View {
        WorkButton(button.label, button.danger ? .destructive : kind, scale, goesOn: screen.isWorking(button)) {
            if button.asks { screen.begin(button, toasts, follow) } else { await screen.run(button, toasts, follow) }
        }
        .modifier(Pressable(screen: screen, button: button))
    }
}

/// The rest of what can be done, behind ⋯; while one of it works, that is said in its place.
struct ExtensionMenu: View {
    let screen: ExtensionScreen
    let menu: [ExtUI.Button]
    let of: String
    let follow: (ExtUI.Open.Way) -> Void
    @Environment(Toasts.self) private var toasts

    var body: some View {
        if screen.isWorking(menu: menu) { Spinner(size: 16).frame(width: Size.target, height: Size.target).padding(.trailing, -10).padding(.vertical, -6) } else {
            RowMenu("More for \(of)") {
                ForEach(menu.filter { !$0.danger }) { item($0) }
                if menu.contains(where: \.danger), !menu.allSatisfy(\.danger) { Divider() }
                ForEach(menu.filter(\.danger)) { item($0) }
            }
            .modifier(Pressable(screen: screen, button: nil))
        }
    }

    private func item(_ button: ExtUI.Button) -> some View {
        Button(button.label, role: button.danger ? .destructive : nil) { screen.begin(button, toasts, follow) }
    }
}

/// An extension that does not answer has its buttons off: a press would wait for nobody.
struct Pressable: ViewModifier {
    let screen: ExtensionScreen
    let button: ExtUI.Button?
    @Environment(\.isAway) private var away
    func body(content: Content) -> some View { content.disabled(screen.ext?.answers != true || away || button.map(screen.isWorking) == true) }
}

extension ExtensionScreen {
    /// Opens its dialog, or does it.
    func begin(_ button: ExtUI.Button, _ toasts: Toasts, _ follow: @escaping (ExtUI.Open.Way) -> Void) {
        if button.asks { forget(button); asking = button } else { Task { await run(button, toasts, follow) } }
    }

    /// Presses it, says what it says when it is done, and goes where it leads.
    @discardableResult
    func run(_ button: ExtUI.Button, input: [String: JSONValue]? = nil, _ toasts: Toasts, _ follow: (ExtUI.Open.Way) -> Void) async -> ExtensionPressing.End? {
        let end = await press(button, input: input)
        if case .done(let say, let open)? = end {
            // Elsewhere, and never in a dialog of ours, it says whose words these are.
            if let say { if isInView { toasts.show(say) } else { toasts.show([ext?.name, say].compactMap { $0 }.joined(separator: ": "), news: true) } }
            // Who has gone on, or closed what was asked, is not taken away from where they are.
            if let open, open != page, isInView, !button.asks || asking?.id == button.id { follow(.page(open)) }
        } else if !isInView, let why = said[button.spot]?.text { toasts.fail([ext?.name, why].compactMap { $0 }.joined(separator: ": ")) }
        return end
    }
}

/// The dialog of a button, over the page.
struct ExtensionAsks: ViewModifier {
    let screen: ExtensionScreen
    let follow: (ExtUI.Open.Way) -> Void

    func body(content: Content) -> some View {
        @Bindable var screen = screen
        content.dialog(item: $screen.asking) { ExtensionDialog(screen: screen, button: $0, follow: follow) }
    }
}

/// What a button asks: a question, its fields, or both. Whose question it is, and whether anybody read its
/// code, is said by us in each.
struct ExtensionDialog: View {
    let screen: ExtensionScreen
    let follow: (ExtUI.Open.Way) -> Void
    @State private var button: ExtUI.Button
    /// The row it is about, as it was when it was pressed: it may go while the question stands.
    @State private var row: String?
    @State private var typed: [String: String]
    @State private var wrong: [String: String] = [:]
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts

    init(screen: ExtensionScreen, button: ExtUI.Button, follow: @escaping (ExtUI.Open.Way) -> Void) {
        self.screen = screen
        self.follow = follow
        _row = State(initialValue: screen.view?.row(of: button))
        _button = State(initialValue: button)
        _typed = State(initialValue: Dictionary(button.fields.map { ($0.id, $0.typed) }) { a, _ in a })
    }

    private var said: ExtensionScreen.Said? { screen.said[button.spot].flatMap { $0.by == button.id ? $0 : nil } }
    private var working: Bool { screen.isWorking(button) }
    /// It takes longer than a moment: it goes on by itself, and nobody has to wait for it here.
    private var goesOn: Bool { working && said != nil }

    var body: some View {
        DialogFrame(button.name, about: row, text: button.confirm) {
            VStack(alignment: .leading, spacing: 20) {
                if let ext = screen.ext { StandingLine(standing: ext.standing, name: ext.name).padding(.vertical, -8) }
                ForEach(button.fields) { field in
                    ExtensionField(field: field, typed: Binding(get: { typed[field.id] ?? "" }, set: { typed[field.id] = $0; wrong[field.id] = nil }),
                                   error: wrong[field.id], isFirst: field.id == button.fields.first?.id)
                }
                .disabled(working)
                if let said {
                    Text(said.text).type(.body).foregroundStyle(said.tone?.ink ?? .fgMuted).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                } else if screen.ext?.answers == false {
                    // It fell silent while this was open: that is why its button is off.
                    Text("It is not answering").type(.body).foregroundStyle(.warning)
                }
            }
        } footer: {
            Button(goesOn ? "Close" : "Cancel") { dismiss() }.dialogButton(leaves: true).disabled(working && !goesOn)
            WorkButton(button.submit ?? button.name, button.danger ? .danger : .primary, goesOn: working, action: press)
                .dialogButton()
                .disabled(screen.ext?.answers != true)
                // Return answers, except where something would be gone.
                .keyboardShortcut(button.danger ? nil : .defaultAction)
        }
        .environment(\.interactiveDismissOff, working && !goesOn)
        .interactiveDismissDisabled(working && !goesOn)
        // What was read here is not said again on the page.
        .onDisappear { screen.forget(button) }
    }

    private func press() async {
        wrong = [:]
        let input = button.fields.isEmpty ? nil : Dictionary(button.fields.map { ($0.id, $0.answer(typed[$0.id] ?? "")) }) { a, _ in a }
        let end = await screen.run(button, input: input, toasts, follow)
        // Closed in the meantime, it is said on the page.
        guard screen.asking?.id == button.id else { return }
        switch end {
        case .done?: screen.asking = nil
        case .failed(_, let fields)?: withAnimation(.panel) { wrong = fields }
        case .changed?:
            if let now = screen.view?.button(like: button) {
                for field in now.fields where typed[field.id] == nil { typed[field.id] = field.typed }
                // What is confirmed next is what stands here now.
                row = screen.view?.row(of: now)
                button = now
            } else {
                screen.asking = nil
                // Not as a failure: those are forgotten with the dialog that closes.
                toasts.show(ExtensionPressing.moved, tone: .warning)
            }
        case .unheard?, nil: break
        }
    }
}

/// One field of a form, in the app's own controls.
private struct ExtensionField: View {
    let field: ExtUI.Field
    @Binding var typed: String
    let error: String?
    let isFirst: Bool

    var body: some View {
        FormField(field.label, hint: hint, error: error, wants: field.wants(typed)) {
            switch field.kind {
            case "text": Field(field.label, text: $typed, wrong: error != nil, focusesFirst: isFirst)
            case "number":
                Field(field.label, text: $typed, wrong: error != nil, focusesFirst: isFirst)
                    #if os(iOS)
                    .keyboardType(field.least.map { $0 >= 0 } == true ? .decimalPad : .numbersAndPunctuation)
                    #endif
                    .frame(maxWidth: 160)
            case "lines": TextArea(field.label, text: $typed, wrong: error != nil)
            case "switch":
                Toggle(isOn: Binding(get: { typed == "true" }, set: { typed = $0 ? "true" : "" })) { Text(field.label) }.toggleStyle(.design).labelsHidden().accessibilityLabel(field.label)
            case "choice":
                PickerButton(field.label, selection: $typed, options: (field.required ? [] : [("", "None")]) + field.options.map { ($0.value, $0.label) }, asField: true)
            default: Text("This needs a newer version of the app").type(.body).foregroundStyle(.fgMuted)
            }
        }
    }

    private var hint: String? {
        guard !field.required, field.kind != "switch", field.kind != "choice", field.isKnown else { return nil }
        return "Optional"
    }
}
