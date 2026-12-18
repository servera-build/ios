import SwiftUI

/// Shared variables, per environment (SharedVariablesSection.tsx): the one in view first, any other
/// a tap away.
struct ProjSharedVariablesSection: View {
    let context: ProjectContext
    let environments: [ProjEnvironment]
    @State private var envID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ProjSectionHeader(title: "Shared Variables",
                              info: "Every service in the environment receives these. A service variable with the same name wins; reference one with ${{shared.NAME}}. Changes apply on the next deploy.")
            if environments.count > 1 {
                ProjChips {
                    ForEach(environments) { e in
                        ProjChip(title: e.name, on: (envID ?? context.environmentID) == e.id) { envID = e.id }
                    }
                }
            }
            let env = environments.first { $0.id == (envID ?? context.environmentID) } ?? environments.first
            if let env {
                ProjVariablesEditor(context: context, environment: env).id(env.id)
            }
        }
    }
}

/// The variables of one environment, edited as the dashboard's VariablesEditor edits them: add one
/// (or paste a .env file to add many), reveal, copy, edit, seal or delete each, or edit them all as text.
struct ProjVariablesEditor: View {
    let context: ProjectContext
    let environment: ProjEnvironment
    @State var variables: Loadable<[ProjVariable]> = .loading
    @State private var filter = ""
    @State private var searching = false
    @State private var adding = false
    @State var saving = false
    @State private var revealed: Set<String> = []
    @State private var editing: ProjVariable?
    @State private var sealing: ProjVariable?
    @State private var deleting: ProjVariable?
    @State var asText = false
    @State var toast: Toast?

    #if os(macOS)
    /// The Mac's add row and list, as the service's Variables (VariablesEditor.tsx).
    @State var references = SvcReferenceSet()
    @State var newKey = ""
    @State var newValue = ""
    @State var newError: String?
    @State var listWidth: CGFloat = 640
    #endif

    var path: String { "/projects/\(context.project.id.uuidString)/shared-variables" }
    var query: [String: String] { ["environment": environment.id.uuidString] }

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    private var iosBody: some View {
        LoadableView(state: variables, skeletonRows: 3, retry: load) { list in
            let sorted = list.sorted { $0.key < $1.key }
            let shown = filter.isEmpty ? sorted : sorted.filter { $0.key.localizedCaseInsensitiveContains(filter) }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    if searching || !filter.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundStyle(Theme.fgSubtle)
                            TextField("Filter variables", text: $filter)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .font(.ui.subheadline)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                    } else {
                        Spacer()
                    }
                    if list.count > 8, !searching, filter.isEmpty {
                        Button { searching = true } label: { Image(systemName: "magnifyingglass") }
                            .foregroundStyle(Theme.fgMuted)
                            .accessibilityLabel("Search variables")
                    }
                    SmallButton(title: "Edit as Text", systemImage: "doc.text") { asText = true }
                    Button { adding = true } label: {
                        Image(systemName: "plus")
                            .font(.ui.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accentFg)
                            .frame(width: 36, height: 36)
                            .background(Theme.fg, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New Variable")
                    .accessibilityIdentifier("proj-variable-new")
                }
                if list.isEmpty {
                    Text("No shared variables in \(environment.name) yet.").font(.ui.footnote).foregroundStyle(Theme.fgSubtle)
                }
                if !shown.isEmpty {
                    CardList {
                        ForEach(shown) { v in row(v) }
                    }
                } else if !list.isEmpty {
                    Text("No variables match “\(filter)”").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                }
            }
        }
        .task { await load() }
        .toast($toast)
        .sheet(item: $editing) { v in
            SvcVariableSheet(purpose: .edit(key: v.key, value: v.value, sealed: v.sealed == true)) { set in
                (try? await patch(ProjVariablesPatch(set: set))) != nil
            }
        }
        .sheet(isPresented: $adding) {
            let existing = Set(variables.value?.map(\.key) ?? [])
            SvcVariableSheet(purpose: .new(existing: existing)) { set in
                let updated = set.keys.filter { existing.contains($0) }.count
                guard (try? await patch(ProjVariablesPatch(set: set))) != nil else { return false }
                if set.count > 1 { toast = Toast(text: "\(set.count - updated) added\(updated > 0 ? ", \(updated) updated" : "")") }
                return true
            }
        }
        .sheet(isPresented: $asText) {
            ProjVariablesTextSheet(variables: variables.value ?? []) { patch in try await self.patch(patch) }
        }
        .confirmationDialog("Seal \(sealing?.key ?? "")?", isPresented: Binding(present: $sealing), titleVisibility: .visible, presenting: sealing) { v in
            Button("Seal Variable") { Task { try? await patch(ProjVariablesPatch(seal: [v.key])) } }
        } message: { _ in
            Text("Deployments keep getting it, but nobody can read it again: not here, in the CLI or through the API. Copies of this environment and pull request previews leave it out. Sealing cannot be undone; you can still replace the value.")
        }
        .confirmationDialog("Delete \(deleting?.key ?? "")?", isPresented: Binding(present: $deleting), titleVisibility: .visible, presenting: deleting) { v in
            Button("Delete Variable", role: .destructive) { Task { try? await patch(ProjVariablesPatch(remove: [v.key])) } }
        } message: { _ in
            Text("It is gone from the next deployment.")
        }
    }

    /// A value that is one reference and nothing else, e.g. ${{Postgres.DATABASE_URL}}.
    private static let wholeReference = #"^\s*\$\{\{\s*(?:([^{}]+?)\.)?([A-Za-z_][A-Za-z0-9_]*)\s*\}\}\s*$"#

    private func row(_ v: ProjVariable) -> some View {
        let sealed = v.sealed == true
        let whole = !sealed && v.value.range(of: Self.wholeReference, options: .regularExpression) != nil
        let open = revealed.contains(v.key)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(v.key).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg).lineLimit(1).frame(width: 130, alignment: .leading)
            Group {
                if sealed {
                    Label("Sealed", systemImage: "lock").foregroundStyle(Theme.fgMuted)
                } else if whole {
                    Label(v.value.trimmingCharacters(in: .whitespaces), systemImage: "curlybraces").font(.ui.caption.monospaced()).foregroundStyle(Theme.fg)
                } else if v.value.isEmpty {
                    Text("empty").italic().foregroundStyle(Theme.fgSubtle)
                } else {
                    Text(open ? v.value : "••••••••").font(.ui.subheadline.monospaced()).foregroundStyle(open ? Theme.fg : Theme.fgSubtle)
                        .textSelection(.enabled)
                }
            }
            .font(.ui.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { editing = v }
            HStack(spacing: 14) {
                if !sealed, !whole, !v.value.isEmpty {
                    Button {
                        if open { revealed.remove(v.key) } else { revealed.insert(v.key) }
                    } label: { Image(systemName: open ? "eye.slash" : "eye") }
                        .accessibilityLabel(open ? "Hide \(v.key)" : "Show \(v.key)")
                }
                Menu {
                    if !sealed {
                        Button("Copy", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = v.value
                            toast = Toast(text: "\(v.key) copied")
                        }
                    }
                    Button(sealed ? "Replace Value" : "Edit", systemImage: "pencil") { editing = v }
                    if !sealed, !whole, !v.value.isEmpty {
                        Button("Seal…", systemImage: "lock") { sealing = v }
                    }
                    Divider()
                    Button("Delete…", systemImage: "trash", role: .destructive) { deleting = v }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(.rect)
                }
                .accessibilityLabel("\(v.key) actions")
            }
            .font(.ui.subheadline)
            .foregroundStyle(Theme.fgMuted)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contextMenu {
            Button(sealed ? "Replace Value" : "Edit", systemImage: "pencil") { editing = v }
            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = v }
        }
    }

    func load() async {
        struct Answer: Decodable, Sendable { let variables: [ProjVariable] }
        do {
            let answer: Answer = try await context.client.get(path, query: query)
            variables = .loaded(answer.variables)
        } catch {
            if variables.value == nil { variables = .failed(error.localizedDescription) }
        }
    }

    func patch(_ patch: ProjVariablesPatch) async throws {
        saving = true
        defer { saving = false }
        do {
            try await context.client.send("PATCH", path, query: query, body: patch)
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
            throw error
        }
    }
}

/// Every variable as a .env file (RawEditor): lines removed here are deleted; sealed ones are not
/// listed and stay as they are, and a line with a sealed one's name replaces its value.
struct ProjVariablesTextSheet: View {
    let variables: [ProjVariable]
    let save: (ProjVariablesPatch) async throws -> Void
    @State private var text = ""
    @State private var busy = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    private var current: [String: String] {
        Dictionary(variables.filter { $0.sealed != true }.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    private var change: (set: [String: String], remove: [String], errors: [String]) {
        let parsed = ProjDotenv.parse(text)
        let set = parsed.values.filter { current[$0.key] != $0.value }
        let remove = current.keys.filter { parsed.values[$0] == nil }.sorted()
        return (set, remove, parsed.errors)
    }

    var body: some View {
        let c = change
        let sealed = variables.filter { $0.sealed == true }.map(\.key)
        ProjFormSheet(title: "Edit as Text", detail: "Edit all variables as a .env file. Paste one in to bulk import. Lines removed here are deleted.",
                      action: "Save changes", enabled: (c.set.count + c.remove.count) > 0 && c.errors.isEmpty, busy: busy, failure: failure,
                      run: { submit(c) }) {
            TextEditor(text: $text)
                .font(.ui.footnote.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 280)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                .accessibilityLabel("Variables in .env format")
            if !sealed.isEmpty {
                Label(sealed.count == 1 ? "\(sealed[0]) is sealed: it is not listed and stays as it is. A line with a sealed name replaces its value."
                          : "\(sealed.count) sealed variables are not listed and stay as they are. A line with a sealed name replaces its value.",
                      systemImage: "lock")
                    .font(.ui.caption).foregroundStyle(Theme.fgMuted)
            }
            ForEach(c.errors, id: \.self) { Text($0).font(.ui.caption).foregroundStyle(Theme.danger) }
            Text(c.set.count + c.remove.count == 0 ? "No changes" : "\(c.set.count) to add or update, \(c.remove.count) to delete")
                .font(.ui.caption).foregroundStyle(Theme.fgMuted)
        }
        .onAppear { text = ProjDotenv.format(current) }
    }

    private func submit(_ c: (set: [String: String], remove: [String], errors: [String])) {
        Task {
            busy = true
            defer { busy = false }
            do {
                try await save(ProjVariablesPatch(set: c.set, remove: c.remove))
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// .env text in and out, as the dashboard reads and writes it (lib/dotenv.ts).
enum ProjDotenv {
    static func parse(_ text: String) -> (values: [String: String], errors: [String]) {
        var values: [String: String] = [:]
        var errors: [String] = []
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            defer { i += 1 }
            var line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
            guard let eq = line.firstIndex(of: "="), eq != line.startIndex else {
                errors.append("Line \(i + 1): expected KEY=value")
                continue
            }
            let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            guard key.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil, key.count <= 256 else {
                errors.append("Line \(i + 1): invalid variable name \"\(key)\"")
                continue
            }
            if let q = value.first, q == "\"" || q == "'" {
                // Multi-line quoted values continue until the closing quote.
                var body = String(value.dropFirst())
                while !body.hasSuffix(String(q)), i + 1 < lines.count {
                    i += 1
                    body += "\n" + lines[i]
                }
                guard body.hasSuffix(String(q)) else {
                    errors.append("Line \(i + 1): unterminated quote for \(key)")
                    continue
                }
                value = String(body.dropLast())
                if q == "\"" {
                    value = value.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\"", with: "\"")
                        .replacingOccurrences(of: "\\\\", with: "\\")
                }
            } else if let hash = value.range(of: #"\s#"#, options: .regularExpression) {
                value = String(value[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            values[key] = value
        }
        return (values, errors)
    }

    /// KEY=value lines, quoted where needed so parse reads them back.
    static func format(_ vars: [String: String]) -> String {
        vars.keys.sorted().map { k in
            let v = vars[k] ?? ""
            guard v.range(of: #"[\s#"'\\]"#, options: .regularExpression) != nil || v.contains("\n") else { return "\(k)=\(v)" }
            let escaped = v.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
            return "\(k)=\"\(escaped)\""
        }.joined(separator: "\n")
    }
}

#if os(macOS)
/// The Mac's shared variables, as the dashboard draws them: Edit as Text, the add row whose value
/// lists every variable it can reference ({} or $), and the list with values hidden until asked,
/// references as chips of what they point at. The rows are the service's own.
extension ProjVariablesEditor {
    var macBody: some View {
        LoadableView(state: variables, skeletonRows: 3, retry: load) { list in
            let sorted = list.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Spacer(minLength: 0)
                    DSButton("Edit as Text", variant: .ghost, size: .sm, icon: .fileText) { asText = true }
                }
                .frame(minHeight: 32)
                macAddRow(existing: Set(list.map(\.key)))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sorted) { v in
                        SvcVariableRow(variable: SvcVariable(id: v.id, key: v.key, value: v.value, sealed: v.sealed),
                                       resolved: nil, fromSealed: false, change: nil, references: references, saving: saving,
                                       patch: { await apply($0) }, keyWidth: listWidth * 0.36)
                    }
                    if list.isEmpty {
                        Text("No shared variables in \(environment.name) yet.").ds(DS.Text.body).foregroundStyle(DS.fgSubtle)
                            .padding(.horizontal, 10).padding(.vertical, 12)
                    }
                }
                .padding(.horizontal, -10)
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { listWidth = $0 - 20 }
            }
        }
        .task { await load(); await loadReferences() }
        .toast($toast)
        .sheet(isPresented: $asText) {
            SvcRawVariablesSheet(variables: (variables.value ?? []).map { SvcVariable(id: $0.id, key: $0.key, value: $0.value, sealed: $0.sealed) },
                                 references: references) { await apply($0) }
        }
    }

    /// A new variable in place: its name, its value, Add; Return adds, a pasted .env adds them all.
    private func macAddRow(existing: Set<String>) -> some View {
        let submit = {
            let key = newKey.trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { return }
            if key.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) == nil {
                newError = "Letters, digits and underscores, not starting with a digit."
                return
            }
            if existing.contains(key) {
                newError = "\(key) is already set. Edit it in the list."
                return
            }
            newError = nil
            Task {
                if await add([key: newValue], existing: existing) {
                    newKey = ""
                    newValue = ""
                }
            }
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                DSTextField("NEW_VARIABLE", text: $newKey, mono: true, invalid: newError != nil, onSubmit: submit)
                    .frame(width: max(120, listWidth * 0.36 - 8))
                    .onChange(of: newKey) { newError = nil }
                SvcValueField(placeholder: "Value", text: $newValue, references: references, onSubmit: submit) { pasted in
                    Task { _ = await add(pasted, existing: existing) }
                }
                DSButton("Add", variant: .primary, icon: .plus, loading: saving, action: submit)
                    .disabled(newKey.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let newError { Text(newError).ds(DS.Text.micro).foregroundStyle(DS.danger) }
        }
        .padding(.bottom, 4)
    }

    private func add(_ set: [String: String], existing: Set<String>) async -> Bool {
        let ok = await apply(SvcVariablesPatch(set: set))
        if ok, set.count > 1 {
            let updated = set.keys.filter { existing.contains($0) }.count
            toast = Toast(text: "\(set.count - updated) added\(updated > 0 ? ", \(updated) updated" : "")")
        }
        return ok
    }

    /// The service rows' patch, sent as the shared variables' own.
    private func apply(_ p: SvcVariablesPatch) async -> Bool {
        (try? await patch(ProjVariablesPatch(set: p.set, remove: p.remove, seal: p.seal))) != nil
    }

    /// What a shared value can reference: every service's variables in this environment.
    private func loadReferences() async {
        if let refs: SvcReferences = try? await context.client.get("/projects/\(context.project.id.uuidString)/references", query: query) {
            references = SvcReferenceSet(refs: refs)
        }
    }
}
#endif
