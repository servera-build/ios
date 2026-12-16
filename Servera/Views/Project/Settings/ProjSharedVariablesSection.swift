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
    @State private var variables: Loadable<[ProjVariable]> = .loading
    @State private var filter = ""
    @State private var searching = false
    @State private var newKey = ""
    @State private var newValue = ""
    @State private var touched = false
    @State private var saving = false
    @State private var revealed: Set<String> = []
    @State private var editing: ProjVariable?
    @State private var sealing: ProjVariable?
    @State private var deleting: ProjVariable?
    @State private var asText = false
    @State private var toast: Toast?

    private var path: String { "/projects/\(context.project.id.uuidString)/shared-variables" }
    private var query: [String: String] { ["environment": environment.id.uuidString] }

    var body: some View {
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
                        .font(.subheadline)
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
                }
                if filter.isEmpty { addRow(existing: list.map(\.key), empty: list.isEmpty) }
                if !shown.isEmpty {
                    CardList {
                        ForEach(shown) { v in row(v) }
                    }
                } else if !list.isEmpty {
                    Text("No variables match “\(filter)”").font(.subheadline).foregroundStyle(Theme.fgMuted)
                }
            }
        }
        .task { await load() }
        .toast($toast)
        .sheet(item: $editing) { v in
            ProjVariableEditSheet(variable: v) { value in try await patch(ProjVariablesPatch(set: [v.key: value])) }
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

    private static let validKey = #"^[A-Za-z_][A-Za-z0-9_]*$"#
    /// A value that is one reference and nothing else, e.g. ${{Postgres.DATABASE_URL}}.
    private static let wholeReference = #"^\s*\$\{\{\s*(?:([^{}]+?)\.)?([A-Za-z_][A-Za-z0-9_]*)\s*\}\}\s*$"#

    private func keyError(_ existing: [String]) -> String? {
        let k = newKey.trimmingCharacters(in: .whitespaces)
        if k.isEmpty { return "Name is required" }
        if k.range(of: Self.validKey, options: .regularExpression) == nil || k.count > 256 {
            return "Letters, digits and underscores, not starting with a digit"
        }
        if existing.contains(k) { return "Exists already: edit it above" }
        return nil
    }

    /// The first row: a name and a value to add one variable. A .env file pasted into the value adds
    /// every variable in it.
    private func addRow(existing: [String], empty: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    ProjInput(text: Binding(get: { newKey }, set: { newKey = $0.replacingOccurrences(of: " ", with: "_") }),
                              placeholder: "NEW_VARIABLE", mono: true)
                        .accessibilityLabel("New variable's name")
                    if touched, !newKey.isEmpty, let error = keyError(existing) {
                        Text(error).font(.caption2).foregroundStyle(Theme.danger)
                    }
                }
                .frame(maxWidth: 170)
                ProjInput(text: $newValue, placeholder: "Value", mono: true, axis: .vertical)
                    .lineLimit(1...4)
                    .accessibilityLabel("Value")
                    .onChange(of: newValue) { _, value in pasted(value, existing: existing) }
            }
            HStack {
                if empty {
                    Text("No shared variables in \(environment.name) yet. Paste a .env file to add many at once.")
                        .font(.caption).foregroundStyle(Theme.fgSubtle)
                }
                Spacer(minLength: 8)
                SmallButton(title: "Add", systemImage: "plus", primary: true, busy: saving) { add(existing: existing) }
                    .accessibilityIdentifier("proj-variable-add")
                    .disabled(newKey.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func add(existing: [String]) {
        touched = true
        guard keyError(existing) == nil else { return }
        let key = newKey.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                try await patch(ProjVariablesPatch(set: [key: newValue]))
                newKey = ""
                newValue = ""
                touched = false
            } catch {}
        }
    }

    /// A pasted .env file, with at least two variables in it: every one of them is added.
    private func pasted(_ value: String, existing: [String]) {
        guard value.contains("\n"), value.contains("=") else { return }
        let parsed = ProjDotenv.parse(value)
        guard parsed.values.count >= 2 else { return }
        newValue = ""
        let updated = parsed.values.keys.filter { existing.contains($0) }.count
        Task {
            do {
                try await patch(ProjVariablesPatch(set: parsed.values))
                toast = Toast(text: "\(parsed.values.count - updated) added\(updated > 0 ? ", \(updated) updated" : "")")
            } catch {}
        }
    }

    private func row(_ v: ProjVariable) -> some View {
        let sealed = v.sealed == true
        let whole = !sealed && v.value.range(of: Self.wholeReference, options: .regularExpression) != nil
        let open = revealed.contains(v.key)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(v.key).font(.subheadline.monospaced()).foregroundStyle(Theme.fg).lineLimit(1).frame(width: 130, alignment: .leading)
            Group {
                if sealed {
                    Label("Sealed", systemImage: "lock").foregroundStyle(Theme.fgMuted)
                } else if whole {
                    Label(v.value.trimmingCharacters(in: .whitespaces), systemImage: "curlybraces").font(.caption.monospaced()).foregroundStyle(Theme.fg)
                } else if v.value.isEmpty {
                    Text("empty").italic().foregroundStyle(Theme.fgSubtle)
                } else {
                    Text(open ? v.value : "••••••••").font(.subheadline.monospaced()).foregroundStyle(open ? Theme.fg : Theme.fgSubtle)
                        .textSelection(.enabled)
                }
            }
            .font(.subheadline)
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
            .font(.subheadline)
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

    private func load() async {
        struct Answer: Decodable, Sendable { let variables: [ProjVariable] }
        do {
            let answer: Answer = try await context.client.get(path, query: query)
            variables = .loaded(answer.variables)
        } catch {
            if variables.value == nil { variables = .failed(error.localizedDescription) }
        }
    }

    private func patch(_ patch: ProjVariablesPatch) async throws {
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

/// One variable's value, edited; a sealed one is replaced, since it cannot be shown.
struct ProjVariableEditSheet: View {
    let variable: ProjVariable
    let save: (String) async throws -> Void
    @State private var value = ""
    @State private var busy = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ProjFormSheet(title: variable.key, action: "Save", busy: busy, failure: failure, detents: [.medium, .large], run: submit) {
            ProjField(label: "Value", text: $value, placeholder: variable.sealed == true ? "New value (stays sealed)" : "Value",
                      mono: true, axis: .vertical)
        }
        .onAppear { value = variable.sealed == true ? "" : variable.value }
    }

    private func submit() {
        Task {
            busy = true
            defer { busy = false }
            do {
                try await save(value)
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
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
                .font(.footnote.monospaced())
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
                    .font(.caption).foregroundStyle(Theme.fgMuted)
            }
            ForEach(c.errors, id: \.self) { Text($0).font(.caption).foregroundStyle(Theme.danger) }
            Text(c.set.count + c.remove.count == 0 ? "No changes" : "\(c.set.count) to add or update, \(c.remove.count) to delete")
                .font(.caption).foregroundStyle(Theme.fgMuted)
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
