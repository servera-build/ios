import SwiftUI

/// One variable on a phone: its name, its value in the open, and what the value can lead to as a list.
/// A new one takes a whole .env file as well.
struct VariableSheet: View {
    struct Of: Identifiable {
        let id = UUID()
        /// None: a new one.
        var key: String?
        var name = ""
    }

    let store: VariableStore
    let of: Of
    @State private var name: TypedText
    @State private var value: TypedText
    @State private var error: String?
    @State private var asked = false
    @State private var question: Question?
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    init(store: VariableStore, of: Of) {
        self.store = store
        self.of = of
        let v = of.key.flatMap { store.list?[$0] }
        // A value that is there is looked at first; one that is not is typed.
        let choosing = of.key.flatMap { store.problems[$0] }.flatMap { $0.fix == nil && $0.gone == nil ? $0.at : nil }
        _name = State(initialValue: TypedText(of.key ?? of.name, isName: true, start: of.key == nil && of.name.isEmpty ? .end : nil))
        _value = State(initialValue: TypedText(
            v?.value ?? "", start: choosing.map { .range($0) } ?? (v?.isSealed == true || (of.key == nil && !of.name.isEmpty) ? .end : nil),
            references: store.refs, service: store.own, name: of.key ?? of.name))
    }

    private var v: ListedVariable? { of.key.flatMap { store.list?[$0] } }

    var body: some View {
        if let question {
            QuestionFrame(question.title, text: question.text, action: question.action, danger: question.danger) {
                try await question.yes()
                dismiss()
            }
        } else {
            form
        }
    }

    private var form: some View {
        DialogFrame(of.key == nil ? "Add Variable" : v?.isSealed == true ? "Replace Value" : "Edit Variable") {
            VStack(alignment: .leading, spacing: 20) {
                if v?.isSealed == true {
                    Text(of.key!).type(.caption, .medium, mono: true).foregroundStyle(.fg)
                } else {
                    FormField("Name", error: asked ? refusal : nil) {
                        TypedField(label: "Name", typed: name, prompt: of.key == nil ? "NAME, or paste a .env file" : "NAME", wrong: asked && refusal != nil, weight: .medium, tall: true)
                            .accessibilityIdentifier("variable-key")
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Value").type(.body, .medium).foregroundStyle(.fg)
                        Spacer(minLength: 0)
                        // The keyboard of a phone hides its $.
                        if store.refs != nil, !value.offers { Button("Reference") { value.offer() }.buttonStyle(.plain).type(.body).foregroundStyle(.fgMuted).frame(height: 24).contentShape(.rect) }
                    }
                    TypedField(label: "Value", typed: value, prompt: v?.isSealed == true ? "New value" : "Value, or $ for a reference", wrong: error != nil, tall: true)
                        .coveredWhileAway()
                        .accessibilityIdentifier("variable-value")
                    if let error {
                        Text(error).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
                    } else if value.offers {
                        OfferList(typed: value, plain: true).frame(height: min(CGFloat(value.matches.count) * 44, 154))
                    } else if let v, let list = store.list, VariableList.same(value.text, v.value) {
                        LeadsTo(list: list, v: v, problem: store.problems[v.key]).coveredWhileAway()
                    }
                }
            }
        } footer: {
            Button(action: save) {
                HStack(spacing: 8) { if saving { Spinner(size: 14) }; Text(of.key == nil ? "Add" : "Save") }
            }
            .buttonStyle(.pill(.primary, .tall, fill: true))
            .environment(\.isWorking, saving)
            .disabled(saving || !changed || (asked && refusal != nil))
            .accessibilityIdentifier("variable-add")
        }
        .overlay(alignment: .topTrailing) {
            if let v {
                RowMenu("More for \(v.key)") { VariableFates(store: store, v: v, ask: { question = $0 }, done: { dismiss() }) }
                    .padding(.top, 24).padding(.trailing, 70)
            }
        }
        .animation(.surface, value: value.offers)
        #if os(iOS)
        // In large text the list would open behind the keyboard.
        .task(id: value.offers) {
            guard value.offers, (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
            value.reveal(below: 170)
        }
        #endif
        .onAppear(perform: wire)
        // Looked at and left: it is not in the open when the app comes back.
        .onChange(of: phase) { _, now in if now == .background, of.key != nil, !changed { dismiss() } }
    }

    /// Why the name cannot be, or the value.
    private var refusal: String? {
        let typed = name.text
        if typed != of.key, store.list?[typed] != nil { return "\(typed) exists already" }
        return VariableList.refusal(typed, value.text)
    }

    private var changed: Bool {
        guard let key = of.key, let v else { return !name.text.isEmpty }
        return v.isSealed ? !value.text.isEmpty : name.text != key || !VariableList.same(value.text, v.value)
    }

    private func wire() {
        name.onChange = {
            asked = false
            error = nil
            let typed = name.text
            // KEY=value, typed or pasted in one go, is both.
            if let equals = typed.firstIndex(of: "="), equals > typed.startIndex {
                let rest = String(typed[typed.index(after: equals)...])
                name.set(VariableList.asName(typed[..<equals].trimmingCharacters(in: .whitespaces)))
                if !rest.isEmpty { value.set(rest) }
                value.focus()
            }
            value.name = name.text
        }
        name.onEnter = { value.focus() }
        value.onEnter = save
        value.onChange = { error = nil }
        guard of.key == nil else { return }
        name.onPaste = { paste($0, single: name.text.isEmpty) }
        value.onPaste = { name.text.isEmpty && value.text.isEmpty && paste($0, single: true) }
    }

    /// One variable fills the fields; a whole file is added, and this is done.
    private func paste(_ text: String, single: Bool) -> Bool {
        guard let env = Dotenv.pasted(text) else { return false }
        if env.values.count == 1, single, let (key, held) = env.values.first {
            name.set(key)
            value.name = key
            value.set(held)
        } else {
            dismiss()
            // The question it may ask, and what it says, stand on the page.
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                store.paste(env)
            }
        }
        return true
    }

    private func save() {
        guard !saving else { return }
        asked = true
        guard changed else { return dismiss() }
        guard refusal == nil else { return }
        saving = true
        Task {
            do {
                if let key = of.key, let v {
                    let new = v.isSealed || VariableList.same(value.text, v.value) ? nil : value.text
                    if name.text != key { try await store.rename(key, to: name.text, value: new) } else { try await store.set(key, value.text) }
                } else {
                    try await store.addNow(name.text, value.text)
                }
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}
