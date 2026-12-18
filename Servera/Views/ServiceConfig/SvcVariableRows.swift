import SwiftUI

/// "added", "edited" or "removed", in the colour of change: not deployed yet.
struct SvcChangeTag: View {
    let change: String

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Theme.change).frame(width: 6, height: 6)
            Text(change)
        }
        .font(.caption)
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
    @State private var revealed = false
    @State private var editing = false
    @State private var confirmSeal = false
    @State private var confirmDelete = false
    @State private var copied = false

    private var sealed: Bool { variable.isSealed }
    private var whole: Bool { !sealed && SvcRefs.whole(variable.value) != nil }
    /// Sealing guards a secret written here; a reference's secret lives where it points.
    private var canSeal: Bool { !sealed && !whole && !variable.value.isEmpty }

    var body: some View {
        row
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
                        .font(.subheadline.monospaced())
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if fromSealed {
                        Image(systemName: "lock")
                            .font(.caption2)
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
                        .font(.footnote)
                        .foregroundStyle(Theme.fgMuted)
                        .frame(width: 34, height: 34)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(revealed ? "Hide \(variable.key)" : "Show \(variable.key)")
            }
            Menu { actions } label: {
                Image(systemName: "ellipsis")
                    .font(.footnote.weight(.semibold))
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

    @ViewBuilder
    private var value: some View {
        if sealed {
            Label("Sealed", systemImage: "lock")
                .font(.footnote)
                .foregroundStyle(Theme.fgMuted)
        } else if whole {
            SvcReferenceChip(value: variable.value, resolved: resolved, references: references)
        } else if variable.value.isEmpty {
            Text("empty").font(.footnote.monospaced()).italic().foregroundStyle(Theme.fgSubtle)
        } else if revealed {
            SvcReferencedValue(value: variable.value, references: references)
                .font(.footnote.monospaced())
                .textSelection(.enabled)
        } else {
            Text("••••••••").font(.footnote.monospaced()).foregroundStyle(Theme.fgSubtle)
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
        editing = true
    }
}

/// A reference as what it points at: the service's mark and name and the variable, or the shared
/// or own variable; under it, the value it resolves to with its secret hidden. On the Mac that value
/// shows when the pointer rests on the chip, as the dashboard's tooltip does.
struct SvcReferenceChip: View {
    let value: String
    let resolved: String?
    let references: SvcReferenceSet
    @State private var hovering = false

    /// The resolved value under the chip, where no pointer rests on it.
    private static var valueUnder: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }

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
                            Image(systemName: ref.scope == "shared" ? "globe" : "curlybraces").font(.caption2).foregroundStyle(Theme.fgMuted)
                        }
                    }
                    .frame(width: 16, height: 16)
                    if let scope = ref.scope {
                        Text("\(svc?.name ?? (scope == "shared" ? "Shared" : scope)) ›").foregroundStyle(Theme.fgMuted).lineLimit(1)
                    }
                    Text(ref.key).font(.caption.monospaced()).lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(broken ? Theme.warning : Theme.fg)
                .padding(.vertical, 3)
                .padding(.leading, 4)
                .padding(.trailing, 8)
                .background(broken ? Theme.warning.opacity(0.14) : Theme.fg.opacity(0.07), in: .rect(cornerRadius: 6))
                #if os(macOS)
                .accessibilityIdentifier("ref-chip-\(path)")
                .onHover { inside in
                    guard !broken, resolved != nil else { return }
                    hovering = inside
                }
                .popover(isPresented: $hovering, arrowEdge: .bottom) {
                    Text(SvcRefs.masked(resolved ?? ""))
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.fg)
                        .textSelection(.enabled)
                        .frame(maxWidth: 420, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .accessibilityIdentifier("ref-chip-value")
                }
                #endif
                if broken {
                    Text("Points at no variable in this environment").font(.caption2).foregroundStyle(Theme.warning)
                } else if let resolved, Self.valueUnder {
                    Text(SvcRefs.masked(resolved)).font(.caption2.monospaced()).foregroundStyle(Theme.fgSubtle).lineLimit(1).truncationMode(.middle)
                }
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
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Text("Provided by Servera").font(.subheadline.weight(.medium))
                        Text("\(names.count)").font(.subheadline).foregroundStyle(Theme.fgSubtle)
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
                Text(name).font(.subheadline.monospaced()).foregroundStyle(Theme.fgMuted).lineLimit(1).truncationMode(.middle)
                Group {
                    if revealed {
                        Text(value.isEmpty ? "empty" : value).foregroundStyle(Theme.fg).italic(value.isEmpty).textSelection(.enabled)
                    } else {
                        Text("••••••••").foregroundStyle(Theme.fgSubtle)
                    }
                }
                .font(.footnote.monospaced())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye").font(.footnote).foregroundStyle(Theme.fgMuted).frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(revealed ? "Hide \(name)" : "Show \(name)")
            Button {
                UIPasteboard.general.string = value
                copied = true
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.footnote)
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
        let parsed = SvcDotenv.parse(text)
        let set = parsed.values.filter { current[$0.key] != $0.value }
        let remove = current.keys.filter { parsed.values[$0] == nil }.sorted()
        let changes = set.count + remove.count
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Edit all variables as a .env file. Paste one in to bulk import. Lines removed here are deleted.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                    TextEditor(text: $text, selection: $selection)
                        .font(.footnote.monospaced())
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
                        .font(.caption)
                        .foregroundStyle(Theme.fgMuted)
                    }
                    ForEach(parsed.errors, id: \.self) { error in
                        Text(error).font(.caption).foregroundStyle(Theme.danger)
                    }
                    Text(changes == 0 ? "No changes" : "\(set.count) to add or update, \(remove.count) to delete")
                        .font(.caption)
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
