import SwiftUI

/// "added", "edited" or "removed", in the colour of change: not deployed yet.
struct SvcChangeTag: View {
    let change: String

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Theme.change).frame(width: 6, height: 6)
            Text(change)
        }
        .font(.ui.caption)
        .foregroundStyle(Theme.change)
        .accessibilityLabel("\(change), not deployed yet")
    }
}

/// One variable: its name, its value hidden until the eye shows it (a reference shown as what it
/// points at, a sealed one never), what changed, and its actions in a menu. A tap edits it.
struct SvcVariableRow: View {
    let variable: SvcVariable
    let resolved: String?
    let fromSealed: Bool
    let change: String?
    let references: SvcReferenceSet
    let saving: Bool
    let patch: (SvcVariablesPatch) async -> Bool
    /// The Mac's name column (36 % of the list, as on the dashboard).
    var keyWidth: CGFloat?
    @State private var revealed = false
    @State private var hovering = false
    @State private var editing = false
    @State private var confirmSeal = false
    @State private var confirmDelete = false
    @State private var copied = false
    #if os(macOS)
    /// The dashboard edits a value in its row: the field, × and Save in place of the value.
    @State private var inline = false
    @State private var draft = ""
    @State private var savingInline = false
    #endif

    private var sealed: Bool { variable.isSealed }
    private var whole: Bool { !sealed && SvcRefs.whole(variable.value) != nil }
    /// Sealing guards a secret written here; a reference's secret lives where it points.
    private var canSeal: Bool { !sealed && !whole && !variable.value.isEmpty }

    var body: some View {
        Group {
            #if os(macOS)
            macRow
            #else
            row
            #endif
        }
        .sheet(isPresented: $editing) {
            SvcVariableSheet(purpose: .edit(key: variable.key, value: variable.value, sealed: sealed), references: references) { set in
                await patch(SvcVariablesPatch(set: set))
            }
        }
        .confirmationDialog("Seal \(variable.key)?", isPresented: $confirmSeal, titleVisibility: .visible) {
            Button("Seal Variable") { Task { _ = await patch(SvcVariablesPatch(seal: [variable.key])) } }
        } message: {
            Text("Deployments keep getting it, but nobody can read it again: not here, in the CLI or through the API. Copies of this environment and pull request previews leave it out. Sealing cannot be undone; you can still replace the value.")
        }
        .confirmationDialog("Delete \(variable.key)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Variable", role: .destructive) { Task { _ = await patch(SvcVariablesPatch(remove: [variable.key])) } }
        } message: {
            Text("It is gone from the next deployment.")
        }
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
    }

    private var row: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(variable.key)
                        .font(.ui.subheadline.monospaced())
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if fromSealed {
                        Image(systemName: "lock")
                            .font(.ui.caption2)
                            .foregroundStyle(Theme.fgSubtle)
                            .accessibilityLabel("References a sealed variable")
                    }
                    if let change { SvcChangeTag(change: change) }
                }
                value
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { startEditing() }
            if !sealed, !whole, !variable.value.isEmpty {
                Button {
                    revealed.toggle()
                } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                        .font(.ui.footnote)
                        .foregroundStyle(Theme.fgMuted)
                        .frame(width: 34, height: 34)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(revealed ? "Hide \(variable.key)" : "Show \(variable.key)")
            }
            Menu { actions } label: {
                Image(systemName: "ellipsis")
                    .font(.ui.footnote.weight(.semibold))
                    .foregroundStyle(Theme.fgMuted)
                    .frame(width: 34, height: 34)
                    .contentShape(.rect)
            }
            .accessibilityLabel("\(variable.key) actions")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
        .contextMenu { actions }
    }

    #if os(macOS)
    /// The dashboard's row: the name in its column, the value (shown on request), and on hover
    /// show-or-hide and the menu.
    @ViewBuilder
    private var macRow: some View {
        if inline { macEditRow } else { macViewRow }
    }

    /// The row while its value is edited (VariablesEditor.tsx): the name, the value's field with its
    /// references, × to leave it as it was, Save; Return saves, Escape cancels.
    private var macEditRow: some View {
        HStack(spacing: 16) {
            Text(variable.key)
                .font(.system(size: DS.Text.body, design: .monospaced))
                .foregroundStyle(DS.fg)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: keyWidth ?? 220, alignment: .leading)
            HStack(spacing: 8) {
                SvcValueField(placeholder: sealed ? "New value" : "Value", text: $draft, references: references,
                              autofocus: true, onSubmit: saveInline)
                DSIconButton(.x, label: "Cancel", size: .md, iconSize: 18) { inline = false }
                DSButton("Save", variant: .primary, loading: savingInline, action: saveInline)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
        .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        .onExitCommand { inline = false }
    }

    private func saveInline() {
        guard !savingInline else { return }
        if !sealed, draft == variable.value { inline = false; return }
        savingInline = true
        Task {
            let ok = await patch(SvcVariablesPatch(set: [variable.key: draft]))
            savingInline = false
            if ok { inline = false }
        }
    }

    private var macViewRow: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                Text(variable.key)
                    .font(.system(size: DS.Text.body, design: .monospaced))
                    .foregroundStyle(DS.fg)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .hoverTip(variable.key)
                if fromSealed {
                    DSIcon(.lock, size: 12).foregroundStyle(DS.fgSubtle).hoverTip("References a sealed variable")
                }
            }
            .frame(width: keyWidth ?? 220, alignment: .leading)
            value
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture { startEditing() }
            if let change { SvcChangeTag(change: change) }
            HStack(spacing: 2) {
                if !sealed, !whole, !variable.value.isEmpty {
                    DSIconButton(revealed ? .eyeOff : .eye, label: revealed ? "Hide \(variable.key)" : "Show \(variable.key)",
                                 size: .sm, iconSize: 14) { revealed.toggle() }
                }
                Menu { actions } label: {
                    DSIcon(.ellipsis, size: 16).foregroundStyle(DS.fgMuted).frame(width: 28, height: 28).contentShape(.rect)
                }
                .menuStyle(.button).toggleStyle(.automatic)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("\(variable.key) actions")
            }
            .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
        .background(hovering ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .contextMenu { actions }
    }
    #endif

    @ViewBuilder
    private var value: some View {
        if sealed {
            Label("Sealed", systemImage: "lock")
                .font(.ui.footnote)
                .foregroundStyle(Theme.fgMuted)
        } else if whole {
            SvcReferenceChip(value: variable.value, resolved: resolved, references: references)
                #if os(macOS)
                // The value it resolves to, secret hidden, as a help tag: the dashboard keeps rows one line high.
                .hoverTip(resolved.map(SvcRefs.masked) ?? "")
                #endif
        } else if variable.value.isEmpty {
            Text("empty").font(KitInset.centered ? .system(size: 13, design: .monospaced) : .ui.footnote.monospaced()).italic().foregroundStyle(Theme.fgSubtle)
        } else if revealed {
            SvcReferencedValue(value: variable.value, references: references)
                .font(KitInset.centered ? .system(size: 13, design: .monospaced) : .ui.footnote.monospaced())
                .textSelection(.enabled)
        } else {
            #if os(macOS)
            // The dashboard's eight bullets in its mono face: small dots, a character's width apart.
            HStack(spacing: 4.3) {
                ForEach(0..<8, id: \.self) { _ in Circle().frame(width: 3.5, height: 3.5) }
            }
            .foregroundStyle(DS.fgSubtle)
            .frame(height: 19)
            .accessibilityElement()
            .accessibilityLabel("Hidden value")
            #else
            Text("••••••••").font(KitInset.centered ? .system(size: 13, design: .monospaced) : .ui.footnote.monospaced()).foregroundStyle(Theme.fgSubtle)
            #endif
        }
    }

    @ViewBuilder
    private var actions: some View {
        Button(sealed ? "Replace Value" : "Edit", systemImage: "pencil") { startEditing() }
        if !sealed {
            Button("Copy", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = resolved ?? variable.value
                copied.toggle()
            }
        }
        if canSeal {
            Button("Seal…", systemImage: "lock") { confirmSeal = true }
        }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { confirmDelete = true }
    }

    private func startEditing() {
        #if os(macOS)
        // A sealed value is replaced, never shown: its field starts empty.
        draft = sealed ? "" : variable.value
        inline = true
        #else
        editing = true
        #endif
    }
}

/// A reference as what it points at: the service's mark and name and the variable, or the shared
/// or own variable; under it, the value it resolves to with its secret hidden.
struct SvcReferenceChip: View {
    let value: String
    let resolved: String?
    let references: SvcReferenceSet

    var body: some View {
        if let ref = SvcRefs.whole(value) {
            let path = (ref.scope.map { "\($0)." } ?? "") + ref.key
            let svc = ref.scope.flatMap { $0 == "shared" ? nil : references.service(named: $0) }
            let broken = references.refs != nil && !references.known.contains(path.lowercased())
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Group {
                        if let svc {
                            ServiceIcon(kind: svc.kind, template: svc.template, icon: svc.icon, sourceType: svc.sourceType,
                                        repo: svc.repo, image: nil, size: 14)
                        } else {
                            Image(systemName: ref.scope == "shared" ? "globe" : "curlybraces").font(.ui.caption2).foregroundStyle(Theme.fgMuted)
                        }
                    }
                    .frame(width: 16, height: 16)
                    if let scope = ref.scope {
                        Text("\(svc?.name ?? (scope == "shared" ? "Shared" : scope)) ›").foregroundStyle(Theme.fgMuted).lineLimit(1)
                    }
                    Text(ref.key).font(.ui.caption.monospaced()).lineLimit(1)
                }
                .font(.ui.caption)
                .foregroundStyle(broken ? Theme.warning : Theme.fg)
                .padding(.vertical, 3)
                .padding(.leading, 4)
                .padding(.trailing, 8)
                .background(broken ? Theme.warning.opacity(0.14) : Theme.fg.opacity(0.07), in: .rect(cornerRadius: 6))
                if broken {
                    Text("Points at no variable in this environment").font(.ui.caption2).foregroundStyle(Theme.warning)
                }
                #if os(iOS)
                if !broken, let resolved {
                    Text(SvcRefs.masked(resolved)).font(.ui.caption2.monospaced()).foregroundStyle(Theme.fgSubtle).lineLimit(1).truncationMode(.middle)
                }
                #endif
            }
        }
    }
}

/// A value with its ${{…}} references marked, amber when one points at nothing known.
struct SvcReferencedValue: View {
    let value: String
    let references: SvcReferenceSet

    var body: some View {
        Text(attributed).foregroundStyle(Theme.fg)
    }

    private var attributed: AttributedString {
        var out = AttributedString()
        for part in SvcRefs.split(value, known: references.refs == nil ? nil : references.known) {
            var piece = AttributedString(part.text)
            if part.ref {
                piece.backgroundColor = part.known ? Theme.fg.opacity(0.12) : Theme.warning.opacity(0.2)
                if !part.known { piece.foregroundColor = Theme.warning }
            }
            out += piece
        }
        return out
    }
}

/// The variables Servera sets on the service at every deploy, folded until opened; read-only,
/// referenced like any other.
struct SvcProvidedVariables: View {
    let names: [String]
    let values: [String: String]
    let filter: String
    let slug: String?
    @Binding var open: Bool

    var body: some View {
        let shown = filter.isEmpty ? names : names.filter { $0.lowercased().contains(filter) }
        let expanded = open || (!filter.isEmpty && !shown.isEmpty)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.25)) { open.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.ui.caption.weight(.semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Text("Provided by Servera").font(.ui.subheadline.weight(.medium))
                        Text("\(names.count)").font(.ui.subheadline).foregroundStyle(Theme.fgSubtle)
                    }
                    .foregroundStyle(Theme.fgMuted)
                    .frame(minHeight: 34)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(expanded ? .isSelected : [])
                SvcInfoButton(text: info)
            }
            if expanded {
                CardList {
                    ForEach(shown, id: \.self) { name in
                        SvcProvidedRow(name: name, value: values[name] ?? "")
                    }
                }
            }
        }
    }

    private var info: String {
        var text = "Set on every deploy. Reference one as ${{NAME}} here"
        if let slug { text += ", or as ${{\(slug).NAME}} from another service" }
        text += "."
        if names.contains(where: { $0.hasPrefix("RAILWAY_") }) { text += " The RAILWAY_ names are the same values, for apps imported from Railway." }
        return text
    }
}

private struct SvcProvidedRow: View {
    let name: String
    let value: String
    @State private var revealed = false
    @State private var copied = false

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fgMuted).lineLimit(1).truncationMode(.middle)
                Group {
                    if revealed {
                        Text(value.isEmpty ? "empty" : value).foregroundStyle(Theme.fg).italic(value.isEmpty).textSelection(.enabled)
                    } else {
                        Text("••••••••").foregroundStyle(Theme.fgSubtle)
                    }
                }
                .font(.ui.footnote.monospaced())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye").font(.ui.footnote).foregroundStyle(Theme.fgMuted).frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(revealed ? "Hide \(name)" : "Show \(name)")
            Button {
                UIPasteboard.general.string = value
                copied = true
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.ui.footnote)
                    .foregroundStyle(copied ? Theme.success : Theme.fgMuted).frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy \(name)")
            .sensoryFeedback(.success, trigger: copied) { _, new in new }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
    }
}

/// Every variable as a .env file: saving writes only what changed, and a line taken out deletes
/// its variable. Sealed values are not in the text and stay as they are.
struct SvcRawVariablesSheet: View {
    let variables: [SvcVariable]
    let references: SvcReferenceSet
    let save: (SvcVariablesPatch) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var saving = false
    @State private var picking = false
    @State private var started = false

    private var sealedKeys: [String] { variables.filter(\.isSealed).map(\.key) }
    private var current: [String: String] {
        Dictionary(variables.filter { !$0.isSealed }.map { ($0.key, $0.value) }, uniquingKeysWith: { $1 })
    }

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    #if os(macOS)
    /// The Mac's: a large editor that colours the file and lists references at the caret, what the
    /// save will do under it in words, and Cancel and Save Changes (⌘↩).
    private var macBody: some View {
        let parsed = SvcDotenv.parse(text)
        let set = parsed.values.filter { current[$0.key] != $0.value }
        let remove = current.keys.filter { parsed.values[$0] == nil }.sorted()
        let added = set.keys.filter { current[$0] == nil }.count
        let changes = set.count + remove.count
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Edit as Text").ds(DS.Text.title, .semibold).foregroundStyle(DS.fg)
                Text("Every variable as a .env file. Paste one in to add many; a line taken out deletes its variable. Type $ to reference another.")
                    .ds(DS.Text.body).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
            MacEnvEditor(text: $text, references: references)
                .background(DS.field, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
                .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
                .padding(.horizontal, 24)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(parsed.errors, id: \.self) { error in
                    HStack(spacing: 6) {
                        DSIcon(.triangleExclamationPoint, size: 13)
                        Text(error)
                    }
                    .ds(DS.Text.caption).foregroundStyle(DS.danger)
                }
                if !sealedKeys.isEmpty {
                    HStack(spacing: 6) {
                        DSIcon(.lock, size: 13)
                        Text("\(sealedKeys.count == 1 ? "\(sealedKeys[0]) is sealed: it is not listed and stays as it is." : "\(sealedKeys.count) sealed variables are not listed and stay as they are.") A line with a sealed name replaces its value.")
                    }
                    .ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                }
            }
            .padding(.horizontal, 24).padding(.top, 10)
            HStack(spacing: 8) {
                if changes == 0 {
                    Text("No changes").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
                } else {
                    HStack(spacing: 12) {
                        if added > 0 { Text("+\(added) new").foregroundStyle(DS.success) }
                        if set.count - added > 0 { Text("\(set.count - added) changed").foregroundStyle(DS.fg) }
                        if !remove.isEmpty { Text("−\(remove.count) deleted").foregroundStyle(DS.danger) }
                    }
                    .ds(DS.Text.caption, .medium).monospacedDigit()
                }
                Spacer(minLength: 8)
                DSButton("Cancel", variant: .ghost) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                DSButton("Save Changes", variant: .primary, loading: saving) {
                    Task {
                        saving = true
                        let ok = await save(SvcVariablesPatch(set: set, remove: remove))
                        saving = false
                        if ok { dismiss() }
                    }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(changes == 0 || !parsed.errors.isEmpty || saving)
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
        }
        .frame(minWidth: 760, idealWidth: 860, minHeight: 560, idealHeight: 660)
        .background(DS.surface)
        .onAppear {
            guard !started else { return }
            started = true
            text = SvcDotenv.serialize(current)
        }
    }
    #endif

    private var iosBody: some View {
        let parsed = SvcDotenv.parse(text)
        let set = parsed.values.filter { current[$0.key] != $0.value }
        let remove = current.keys.filter { parsed.values[$0] == nil }.sorted()
        let changes = set.count + remove.count
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Edit all variables as a .env file. Paste one in to bulk import. Lines removed here are deleted.")
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                    TextEditor(text: $text, selection: $selection)
                        .font(.ui.footnote.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(minHeight: 320)
                        .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                        .accessibilityLabel("Variables in .env format")
                    if !sealedKeys.isEmpty {
                        Label {
                            Text("\(sealedKeys.count == 1 ? "\(sealedKeys[0]) is sealed: it is not listed and stays as it is." : "\(sealedKeys.count) sealed variables are not listed and stay as they are.") A line with a sealed name replaces its value.")
                        } icon: {
                            Image(systemName: "lock")
                        }
                        .font(.ui.caption)
                        .foregroundStyle(Theme.fgMuted)
                    }
                    ForEach(parsed.errors, id: \.self) { error in
                        Text(error).font(.ui.caption).foregroundStyle(Theme.danger)
                    }
                    Text(changes == 0 ? "No changes" : "\(set.count) to add or update, \(remove.count) to delete")
                        .font(.ui.caption)
                        .foregroundStyle(Theme.fgMuted)
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .navigationTitle("Edit as Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save Changes") {
                        Task {
                            saving = true
                            let ok = await save(SvcVariablesPatch(set: set, remove: remove))
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(changes == 0 || !parsed.errors.isEmpty || saving)
                }
                if references.refs != nil {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Reference a Variable", systemImage: "curlybraces") { picking = true }
                    }
                }
            }
            .sheet(isPresented: $picking) {
                SvcReferencePicker(references: references) { path in insert("${{\(path)}}") }
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            text = SvcDotenv.serialize(current)
        }
    }

    /// Puts text at the caret, or at the end when the editor has none.
    private func insert(_ piece: String) {
        var at = text.endIndex
        if case .selection(let range)? = selection?.indices, range.upperBound <= text.endIndex {
            at = String.Index(utf16Offset: range.upperBound.utf16Offset(in: text), in: text)
        }
        let head = String(text[..<at]) + piece
        text = head + String(text[at...])
        selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: head.count))
    }
}
