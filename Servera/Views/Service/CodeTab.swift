import SwiftUI

/// A function's code (CodeTab.tsx, ADR 0067): its files, edited here and deployed with Deploy (⌘S
/// on a keyboard). Deploying writes them as the environment's config and deploys the function at
/// once; what has not been deployed yet is marked on its file. A function whose files are a folder
/// of a repository is read here and changed there.
struct CodeTab: View {
    let context: ServiceContext
    @State private var code: Loadable<FnCode> = .loading
    /// Edits not deployed yet, by path.
    @State private var edits: [String: String] = [:]
    /// Deployed files taken out.
    @State private var removed: Set<String> = []
    @State private var added: [String] = []
    @State private var open: String?
    @State private var adding = false
    @State private var testing = false
    @State private var deploying = false
    @State private var names: [String] = []
    @State private var config: JSONValue?
    @State private var toast: Toast?
    @State private var bridge = FnEditorBridge()

    private var saved: [FnFile] { code.value?.files ?? [] }
    private var fromRepo: Bool { !(code.value?.repo ?? "").isEmpty }
    private var running: Bool { context.item.deployment?.status == .active }
    /// Only a function that answers HTTP can be sent a request; a cron or worker runs on its own.
    private var answers: Bool {
        let schedule = config?["deploy.cronSchedule"].string ?? context.item.config?.deploy?.cronSchedule ?? ""
        return schedule.isEmpty && config?["source.mode"].string != "worker"
    }

    private var files: [FnFile] {
        var out = saved.filter { !removed.contains($0.path) }.map { FnFile(path: $0.path, content: edits[$0.path] ?? $0.content) }
        for path in added where !out.contains(where: { $0.path == path }) {
            out.append(FnFile(path: path, content: edits[path] ?? ""))
        }
        return out
    }

    private func changed(_ path: String) -> Bool {
        guard let edit = edits[path] else { return false }
        return edit != saved.first { $0.path == path }?.content
    }

    private var dirty: Bool { files.contains { changed($0.path) } || saved.contains { removed.contains($0.path) } }
    private var entry: String? { files.first { FnRules.entries.contains($0.path) }?.path }
    private var shown: String? { files.first { $0.path == open }?.path ?? entry ?? files.first?.path }

    var body: some View {
        Group {
            switch code {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let reason):
                ScreenMessage(title: "Not loaded", detail: reason, action: ("Try Again", { Task { await load() } }))
            case .loaded(let value):
                editor(value)
            }
        }
        .task(id: context.service.id) {
            restoreDraft()
            await load()
        }
        .onChange(of: draft) { FnDrafts.all[FnDrafts.key(context)] = draft }
        .sheet(isPresented: $adding) {
            FnAddFileSheet(taken: files.map(\.path)) { path in
                removed.remove(path)
                edits[path] = ""
                added.append(path)
                open = path
                bridge.focusWhenShown = true
            }
        }
        .sheet(isPresented: $testing) {
            FnTestPanel(context: context, running: running)
        }
        .toast($toast)
    }

    private func editor(_ value: FnCode) -> some View {
        VStack(spacing: 0) {
            header(value)
            fileTabs
            Rectangle().fill(Theme.border).frame(height: 1)
            Group {
                if let shown {
                    FnEditor(path: shown,
                             text: Binding(get: { files.first { $0.path == shown }?.content ?? "" },
                                           set: { edits[shown] = $0 }),
                             readOnly: fromRepo,
                             variables: names,
                             indent: indentUnit,
                             bridge: bridge)
                } else {
                    Text(fromRepo ? "Its files show here once it deploys." : "No files yet.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                        .padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bgSubtle)
        }
    }

    /// The runtime, then what to do: send a test request, and deploy (or, from a repository, where
    /// the files live).
    private func header(_ value: FnCode) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(FnRules.runtimeLabel(value))
                    .font(.caption)
                    .foregroundStyle(Theme.fgSubtle)
                if fromRepo {
                    Text(repoLabel(value))
                        .font(.caption)
                        .foregroundStyle(Theme.fgMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityHint("Change the files in the repository: a push deploys them.")
                }
            }
            Spacer(minLength: 8)
            if answers {
                SmallButton(title: "Test", systemImage: "flask") { testing = true }
                    .accessibilityIdentifier("code-test")
            }
            if !fromRepo {
                SmallButton(title: "Deploy", primary: true, busy: deploying) { Task { await deploy() } }
                    .disabled(!dirty && context.item.deployment != nil)
                    .opacity(!dirty && context.item.deployment != nil ? 0.4 : 1)
                    .keyboardShortcut("s", modifiers: .command)
                    .accessibilityIdentifier("code-deploy")
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func repoLabel(_ value: FnCode) -> String {
        var label = value.repo ?? ""
        if let root = value.rootDir, !root.isEmpty { label += "/\(root)" }
        if let commit = value.commit, !commit.isEmpty { label += " · \(commit.prefix(7))" }
        return label
    }

    /// The files, as pills: the open one filled, what is not deployed marked with a dot. A long
    /// press on a file other than the entry removes it.
    private var fileTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(files, id: \.path) { file in
                    let selected = file.path == shown
                    Button { open = file.path } label: {
                        HStack(spacing: 6) {
                            Text(file.path).font(.caption.monospaced())
                            if changed(file.path) {
                                Circle().fill(Theme.change).frame(width: 6, height: 6).accessibilityLabel("Not deployed")
                            }
                        }
                        .foregroundStyle(selected ? Theme.accentFg : Theme.fgMuted)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(selected ? Theme.accent : Theme.fg.opacity(0.06), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("code-file-\(file.path)")
                    .contextMenu {
                        if file.path != entry, !fromRepo {
                            Button("Remove \(file.path)", systemImage: "trash", role: .destructive) { remove(file.path) }
                        }
                    }
                }
                if !fromRepo {
                    Button { adding = true } label: {
                        Image(systemName: "doc.badge.plus")
                            .font(.subheadline)
                            .foregroundStyle(Theme.fgMuted)
                            .frame(width: 34, height: 30)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a file")
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 10)
        .sensoryFeedback(.selection, trigger: shown)
    }

    /// The indent the open file's language uses: Python and PHP four spaces, Go a tab.
    private var indentUnit: String {
        let path = shown ?? ""
        if path.hasSuffix(".py") || path.hasSuffix(".php") { return "    " }
        if path.hasSuffix(".go") { return "\t" }
        return "  "
    }

    private var draft: FnDraft { FnDraft(edits: edits, removed: removed, added: added, open: open) }

    private func restoreDraft() {
        let kept = FnDrafts.all[FnDrafts.key(context)] ?? FnDraft()
        edits = kept.edits
        removed = kept.removed
        added = kept.added
        open = kept.open
    }

    private func remove(_ path: String) {
        if saved.contains(where: { $0.path == path }) { removed.insert(path) }
        edits[path] = nil
        added.removeAll { $0 == path }
        if open == path { open = nil }
    }

    private func load() async {
        let id = context.service.id.uuidString
        do {
            let value: FnCode = try await context.client.get("/services/\(id)/code", query: context.query)
            code = .loaded(value)
        } catch {
            if code.value == nil { code = .failed(error.localizedDescription) }
        }
        config = try? await context.client.get("/services/\(id)/config", query: context.query)
        if let variables: FnVariables = try? await context.client.get("/services/\(id)/variables", query: context.query) {
            names = variables.names
        }
    }

    private func deploy() async {
        guard !fromRepo, !deploying, dirty || context.item.deployment == nil else { return }
        guard await OwnerCheck.confirm("Deploy \(context.service.name)") else { return }
        deploying = true
        defer { deploying = false }
        let id = context.service.id.uuidString
        do {
            let value: FnCode = try await context.client.call("PUT", "/services/\(id)/code", query: context.query,
                                                              body: FnPutCode(files: files))
            // The saved files are what the editor shows next, before the edits that made them go.
            code = .loaded(value)
            edits = [:]
            removed = []
            added = []
            try await context.client.post("/services/\(id)/deployments", query: context.query)
            toast = Toast(text: "Deploying \(context.service.name)")
            await context.reload()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// "Add a file": a path, checked as it is typed (AddFileForm in CodeTab.tsx).
struct FnAddFileSheet: View {
    let taken: [String]
    let add: (String) -> Void
    @State private var path = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private var cleaned: String { FnRules.clean(path) }
    private var problem: String? { FnRules.problem(with: cleaned, taken: taken) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 6) {
                Text("Path").font(.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                TextField("lib/db.ts", text: $path)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(submit)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: Theme.control)
                        .strokeBorder(problem == nil ? Theme.border : Theme.danger, lineWidth: 1))
                    .accessibilityIdentifier("add-file-path")
                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(Theme.danger)
                }
                Spacer()
            }
            .padding(20)
            .navigationTitle("Add a file")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add File", action: submit).disabled(cleaned.isEmpty || problem != nil)
                }
            }
        }
        .presentationDetents([.height(220)])
        .onAppear { focused = true }
    }

    private func submit() {
        guard !cleaned.isEmpty, problem == nil else { return }
        add(cleaned)
        dismiss()
    }
}

/// Above the keyboard while a file is edited (the text view's input accessory): the variable names
/// that complete what is typed, or else the keys code needs that a phone's keyboard hides (a tab,
/// brackets, quotes).
struct FnKeyBar: View {
    let bridge: FnEditorBridge
    let indent: String

    private static let keys = ["{", "}", "(", ")", "[", "]", "=", ";", ":", "\"", "'", "`", "/", "<", ">", "$"]

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if bridge.suggestions.isEmpty {
                        key("tab", systemImage: "arrow.right.to.line") { bridge.insert(indent) }
                        ForEach(Self.keys, id: \.self) { k in key(k) { bridge.insert(k) } }
                    } else {
                        ForEach(bridge.suggestions, id: \.self) { name in
                            Button { bridge.accept(name) } label: {
                                Text(name)
                                    .font(.footnote.monospaced())
                                    .foregroundStyle(Theme.fg)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(Theme.surface2, in: .capsule)
                                    .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("suggestion-\(name)")
                        }
                    }
                }
                .padding(.horizontal, 10)
            }
            Button { bridge.endEditing() } label: {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.body)
                    .foregroundStyle(Theme.fgMuted)
                    .frame(width: 44, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide Keyboard")
        }
        .padding(.vertical, 4)
    }

    private func key(_ title: String, systemImage: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let systemImage { Image(systemName: systemImage) } else { Text(title) }
            }
            .font(.body.monospaced())
            .foregroundStyle(Theme.fg)
            .frame(minWidth: 34, minHeight: 34)
            .background(Theme.surface2, in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
