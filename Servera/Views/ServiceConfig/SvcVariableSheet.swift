import SwiftUI

/// A variable added or edited in a sheet of its own: the name (for a new one), the value with its
/// references listed under it as they are typed, room down to the keyboard for them. A .env file
/// pasted into either field adds every variable in it. Service and shared variables both use it.
struct SvcVariableSheet: View {
    enum Purpose {
        /// A new variable, among these names.
        case new(existing: Set<String>)
        /// A variable's value: a sealed one is replaced, since it cannot be shown.
        case edit(key: String, value: String, sealed: Bool)
    }

    let purpose: Purpose
    var references = SvcReferenceSet()
    /// Saves these variables; true when they were saved.
    let save: ([String: String]) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var value = ""
    @State private var touched = false
    @State private var busy = false
    @State private var detent: PresentationDetent = .medium
    @State private var started = false
    /// The names there were when the sheet opened: the list reloads with the new one while the
    /// sheet is still closing, and that must not read as a clash.
    @State private var taken: Set<String>?
    /// Saved: nothing more to check while the sheet goes.
    @State private var saved = false
    @FocusState private var nameFocused: Bool

    private var isNew: Bool { if case .new = purpose { true } else { false } }
    private var trimmed: String { key.trimmingCharacters(in: .whitespaces) }

    private var keyError: String? {
        guard case .new(let current) = purpose, !saved else { return nil }
        let existing = taken ?? current
        if trimmed.isEmpty { return "Name is required" }
        if !SvcDotenv.isValidKey(trimmed) { return "Letters, digits and underscores, not starting with a digit" }
        if existing.contains(trimmed) { return "Exists already: edit it in the list" }
        return nil
    }

    private var title: String {
        switch purpose {
        case .new: "New Variable"
        case .edit(let key, _, _): key
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if isNew { nameField }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Value").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                        SvcValueField(placeholder: placeholder, text: $value, references: references,
                                      autofocus: !isNew, onSubmit: submit,
                                      onPasteEnv: isNew ? { set in pasted(set) } : nil)
                    }
                    if isNew {
                        Text(references.refs == nil ? "Paste a .env file to add many at once."
                                                    : "Type $ to reference another variable. Paste a .env file to add many at once.")
                            .font(.ui.caption)
                            .foregroundStyle(Theme.fgSubtle)
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save", action: submit)
                        .disabled(busy || (isNew && trimmed.isEmpty))
                        .accessibilityIdentifier("variable-add")
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        // References list under the value: give them the room.
        .onChange(of: value) { _, new in if new.contains("$") { detent = .large } }
        .onAppear {
            guard !started else { return }
            started = true
            if case .new(let existing) = purpose { taken = existing }
            if case .edit(_, let current, let sealed) = purpose { value = sealed ? "" : current }
            if isNew { nameFocused = true }
        }
        .interactiveDismissDisabled(busy)
    }

    private var placeholder: String {
        if case .edit(_, _, true) = purpose { return "New value (stays sealed)" }
        return "Value"
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Name").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            TextField("NEW_VARIABLE", text: $key, axis: .vertical)
                .font(.ui.subheadline.monospaced())
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .foregroundStyle(Theme.fg)
                .focused($nameFocused)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control)
                    .strokeBorder(touched && keyError != nil && !key.isEmpty ? Theme.danger : nameFocused ? Theme.fgSubtle : Theme.border, lineWidth: 1))
                .accessibilityLabel("New variable's name")
                .accessibilityIdentifier("variable-key")
                .onChange(of: key) { old, new in keyChanged(old: old, new: new) }
            if touched, let keyError, !key.isEmpty {
                Text(keyError).font(.ui.caption).foregroundStyle(Theme.danger)
            }
        }
    }

    /// Spaces become underscores; Return moves to the value; a pasted .env file adds every variable in it.
    private func keyChanged(old: String, new: String) {
        if new.contains("\n"), new.contains("=") {
            let parsed = SvcDotenv.parse(new)
            if parsed.values.count >= 2 {
                key = old
                pasted(parsed.values)
                return
            }
        }
        if new.hasSuffix("\n") {
            key = old
            touched = true
            nameFocused = false
            return
        }
        let cleaned = new.replacing(#/\s/#, with: "_")
        if cleaned != new { key = cleaned }
    }

    private func pasted(_ set: [String: String]) {
        Task {
            busy = true
            let ok = await save(set)
            busy = false
            if ok {
                saved = true
                dismiss()
            }
        }
    }

    private func submit() {
        let set: [String: String]
        switch purpose {
        case .new:
            touched = true
            guard keyError == nil else { return }
            set = [trimmed: value]
        case .edit(let key, _, _):
            set = [key: value]
        }
        Task {
            busy = true
            let ok = await save(set)
            busy = false
            if ok {
                saved = true
                dismiss()
            }
        }
    }
}
