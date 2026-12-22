import SwiftUI

/// The code of a function (ADR 0067): an editor that fills the page. What is written waits in the pill
/// at the foot until it is deployed; Test sends the function a request, beside its code.
struct CodePage: View {
    let project: ProjectModel
    let item: CanvasService
    @State private var code: FnCode?
    @State private var failure: String?

    var body: some View {
        Group {
            if let code {
                CodeDesk(project: project, item: item, desk: .of(item.id, project.environmentID), code: code) { self.code = $0 }
            } else if let failure {
                PageError(failure, title: "The code could not be read") { await load() }.frame(maxHeight: .infinity)
            } else {
                CodeWaiting()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bg)
        .task(id: [item.id, item.deployment?.id]) { await load() }
    }

    private func load() async {
        do {
            code = try await project.client.get("/services/\(item.id.uuidString)/code", query: project.query)
            failure = nil
        } catch is CancellationError {} catch let error as URLError where error.code == .cancelled {} catch {
            if code == nil { failure = error.localizedDescription }
        }
    }
}

/// The shape of code, where the code will stand.
private struct CodeWaiting: View {
    @Environment(\.isWide) private var wide

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(Array([(0, 224), (0, 96), (16, 288), (32, 192), (32, 320), (48, 256), (32, 40), (32, 224), (16, 40)].enumerated()), id: \.offset) { _, line in
                Skeleton(width: CGFloat(line.1) * (wide ? 1 : 0.8), height: 9).padding(.leading, CGFloat(line.0))
            }
        }
        .padding(.leading, wide ? 60 : 38)
        .padding(.top, 68)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

private struct CodeDesk: View {
    let project: ProjectModel
    let item: CanvasService
    @Bindable var desk: FnDesk
    let code: FnCode
    let saved: (FnCode) -> Void
    @Environment(Route.self) private var route
    @Environment(Session.self) private var account
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @Environment(\.openURL) private var openURL
    @State private var bridge = FnEditorBridge()
    @State private var names: [String] = []
    @State private var naming: Naming?
    @State private var comparing = false
    @State private var saving = false
    @State private var width: CGFloat = 0
    /// The deployment on its way, or the last one that was, and whether its end was news long enough.
    @State private var flight = DeploymentStream()
    @State private var followed: UUID?
    @State private var over: UUID?

    private enum Naming: Identifiable {
        case new, rename(FnFile)
        var id: String { if case .rename(let file) = self { file.path } else { "" } }
    }

    // A folder of a repository is read here and changed there.
    private var fromRepo: Bool { !(code.repo ?? "").isEmpty }
    private var mayWrite: Bool { account.canDeploy && !fromRepo }
    // Only a function that answers requests can be sent one; a cron or a worker runs on its own.
    private var answers: Bool { account.canDeploy && (item.config?.deploy?.cronSchedule ?? "").isEmpty && item.config?.source?.mode != "worker" }

    var body: some View {
        let files = desk.files(code.files), changed = desk.changed(code.files), shown = files.first { $0.path == desk.open } ?? files.first
        let clashes = desk.clashes(code)
        let flying = item.next ?? (item.deployment?.inProgress == true ? item.deployment : nil)
        let d = followed == over ? nil : flight.deployment?.id == followed ? flight.deployment : flying
        let beside = width >= 1024
        HStack(alignment: .top, spacing: 0) {
            editor(files, changed, shown, d)
            if desk.testing, answers, beside {
                CodeTest(project: project, item: item, desk: desk, flight: d, edited: !changed.isEmpty, files: files.map(\.path), onPlace: go) { close() }
                    .frame(width: min(max(width * 0.34, 380), 560))
                    .padding(.top, 12)
                    .padding(.trailing, 16)
                    .padding(.bottom, 16)
                    .transition(.opacity)
            }
        }
        .overlay {
            // A narrow window has no room for both.
            if desk.testing, answers, wide, !beside {
                CodeTest(project: project, item: item, desk: desk, flight: d, edited: !changed.isEmpty, files: files.map(\.path), covers: true, onPlace: go) { close() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.bg)
                    .transition(.opacity)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay(alignment: .bottom) {
            CodePill(waits: waits(changed, files, d), changed: changed.count, clashes: !clashes.isEmpty, flight: d, saving: saving, compare: { comparing = true },
                     deploy: { run(changed) }, discard: discard) {
                if let d { route.open(deployment: d.id) }
            }
            .padding(.bottom, wide ? 24 : 12)
        }
        .preference(key: OwnFoot.self, value: d != nil || saving || waits(changed, files, d) != nil)
        .sheet(isPresented: Binding(get: { desk.testing && answers && !wide }, set: { desk.testing = $0 })) {
            CodeTest(project: project, item: item, desk: desk, flight: d, edited: !changed.isEmpty, files: files.map(\.path), covers: true, onPlace: go) { close() }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Ink.bg)
        }
        .dialog(isPresented: Binding(get: { comparing && !clashes.isEmpty }, set: { comparing = $0 }), size: .extra) {
            TheirsDialog(paths: clashes, theirs: code.files, mine: files) { theirs in
                if theirs { for path in clashes { desk.edits[path] = nil } }
                desk.base = code
                desk.follow(code)
                comparing = false
            }
        }
        .onChange(of: code, initial: true) { desk.follow(code) }
        .dialog(item: $naming, size: .small) { naming in
            switch naming {
            case .new:
                CodeName(title: "Add File", from: nil, taken: files.map(\.path)) { path in
                    put(path, .text(""))
                    show(path)
                }
            case .rename(let file):
                CodeName(title: "Rename \(file.name)", from: file.path, taken: files.map(\.path)) { path in
                    put(file.path, .removed)
                    put(path, .text(file.content))
                    show(path)
                }
            }
        }
        .task(id: item.id) {
            let path = "/services/\(item.id.uuidString)"
            if let variables: FnVariables = try? await project.client.get(path + "/variables", query: project.query) { names = variables.names }
        }
        .onChange(of: flying?.id, initial: true) { if let id = flying?.id { followed = id } }
        .task(id: followed) { if let followed { await flight.open(followed, on: project.client) } }
        .task(id: d?.status) {
            guard let d, d.status == .active else { return }
            try? await Task.sleep(for: .seconds(2.6))
            if !Task.isCancelled { withAnimation(.leave) { over = d.id } }
        }
        // The pill speaks of what was written since.
        .onChange(of: d?.status) { if let reason = d?.reason, !changed.isEmpty { toasts.fail(reason) } }
        .animation(.surface, value: desk.testing)
    }

    private func waits(_ changed: Set<String>, _ files: [FnFile], _ d: Deployment?) -> String? {
        if !changed.isEmpty { return "\(Format.plural(changed.count, "file")) changed" }
        return mayWrite && item.deployment == nil && d == nil && !files.isEmpty ? "Not deployed yet" : nil
    }

    // MARK: The files and the open one

    private func editor(_ files: [FnFile], _ changed: Set<String>, _ shown: FnFile?, _ d: Deployment?) -> some View {
        // More names than a line holds stand in a column beside the code.
        let column = wide && files.count > 5
        return HStack(alignment: .top, spacing: 0) {
            if column { CodeColumn(files: files, open: shown?.path, changed: changed) { desk.open = $0 }.frame(width: 232) }
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if column { Spacer(minLength: 0) } else { CodeNames(files: files, open: shown?.path, changed: changed) { desk.open = $0 } }
                    if fromRepo, wide { folder }
                    if !files.isEmpty { tools(shown, entry: FnRules.entry(files), tests: item.deployment != nil || d != nil) }
                }
                .padding(.trailing, wide ? 20 : 16)
                .frame(height: 60)
                if let shown {
                    FnEditor(path: shown.path, text: Binding(get: { shown.content }, set: { put(shown.path, .text($0)) }),
                             readOnly: !mayWrite, variables: names, indent: FnRules.indent(shown.path), bridge: bridge)
                        #if os(macOS)
                        .overlay(alignment: .topLeading) { CodeSuggestions(bridge: bridge) }
                        .overlay(alignment: .topTrailing) { if bridge.finding { CodeFind(bridge: bridge).padding(.trailing, 20).transition(.opacity) } }
                        .animation(.surface, value: bridge.finding)
                        #endif
                        .padding(.leading, wide && !column ? 22 : 0)
                } else {
                    empty(d).frame(maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func empty(_ d: Deployment?) -> some View {
        if fromRepo {
            EmptyState("Its files show here once it is deployed") {
                if account.canDeploy, d == nil { WorkButton("Deploy", .primary) { _ = try await project.act(.latest, on: nil, of: item, route: route) } }
            }
        } else {
            EmptyState("No files yet") { if mayWrite { Button("Add File") { naming = .new }.buttonStyle(.pill(.primary)) } }
        }
    }

    @ViewBuilder
    private var folder: some View {
        let place = CodeFolder(code)
        if let url = place.url {
            Button(place.label) { openURL(url) }.buttonStyle(QuietWords()).lineLimit(1).truncationMode(.middle).padding(.trailing, 8)
                .help("A push to the repository changes these files")
        } else {
            Text(place.label).type(.body).foregroundStyle(.fgMuted).lineLimit(1).truncationMode(.middle).padding(.trailing, 8)
        }
    }

    @ViewBuilder
    private func tools(_ shown: FnFile?, entry: String?, tests: Bool) -> some View {
        if answers, tests, !desk.testing || !wide { Button("Test") { bridge.endEditing(); desk.testing = true }.buttonStyle(.pill()).accessibilityIdentifier("code-test") }
        Menu {
            if mayWrite { Button("Add File…") { bridge.endEditing(); naming = .new } }
            Button("Search") { bridge.find() }
            if fromRepo, let url = CodeFolder(code).url { Button("Open Repository") { openURL(url) } }
            if mayWrite, let shown, shown.path != entry {
                Button("Rename \(shown.name)…") { bridge.endEditing(); naming = .rename(shown) }
                Divider()
                Button("Remove \(shown.name)", role: .destructive) { remove(shown) }
            }
        } label: {
            Icon(.ellipsis).foregroundStyle(.fg).frame(width: Size.button, height: Size.button)
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(QuietRound(filled: true))
        .fixedSize()
        .accessibilityLabel("More")
        .accessibilityIdentifier("code-menu")
        .background { Button("Search") { bridge.find() }.keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true) }
    }

    // MARK: What is done to them

    private func put(_ path: String, _ edit: FnEdit) {
        desk.edits[path] = edit
        desk.settle(code.files)
    }

    private func show(_ path: String) {
        bridge.focusWhenShown = true
        desk.open = path
    }

    private func go(_ place: CodePlace) {
        desk.open = place.path
        if !wide { desk.testing = false }
        // The other file has to be there first.
        Task {
            try? await Task.sleep(for: .milliseconds(wide ? 60 : 450))
            bridge.go(line: place.line, column: place.column)
        }
    }

    private func close() { desk.testing = false }

    private func remove(_ file: FnFile) {
        let before = desk.edits[file.path]
        put(file.path, .removed)
        toasts.show("\(file.path) removed", tone: .neutral, action: "Put Back") {
            desk.edits[file.path] = before ?? .text(file.content)
            desk.settle(code.files)
        }
    }

    private func discard() {
        let dropped = desk.edits
        desk.edits = [:]
        toasts.show("Changes discarded", tone: .neutral, action: "Put Back") { desk.edits = dropped }
    }

    private func run(_ changed: Set<String>) {
        if !desk.clashes(code).isEmpty { return comparing = true }
        guard mayWrite, !saving, !changed.isEmpty || item.deployment == nil else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                #if os(iOS)
                guard await OwnerCheck.confirm("Deploy \(item.service.name)") else { return }
                #endif
                guard try await save() else { return }
                if let began = try await project.begin(item, route: route) { followed = began.id }
            } catch {
                toasts.fail(error)
            }
        }
    }

    /// Saves what was written into the code as it is by then. Not when somebody else saved one of its
    /// files meanwhile: then the pill says so.
    private func save() async throws -> Bool {
        let path = "/services/\(item.id.uuidString)/code"
        var now = code
        while !desk.changed(now.files).isEmpty {
            do {
                let body = FnPutCode(files: desk.files(now.files), base: now.bundle.flatMap { $0.isEmpty ? nil : $0 })
                now = try await project.client.call("PUT", path, query: project.query, body: body)
                desk.base = now
                saved(now)
                // What was typed in the meantime is not in it, and waits for the next.
                desk.settle(now.files)
                break
            } catch let error as APIError where error.status == 412 {
                now = try await project.client.get(path, query: project.query)
                saved(now)
                if !desk.clashes(now).isEmpty { return false }
            }
        }
        return true
    }
}

extension FnFile {
    var name: String { path.split(separator: "/").last.map(String.init) ?? path }
    var folder: String { path.split(separator: "/").dropLast().joined(separator: "/") }
}

/// Words that lead somewhere and are not a button.
private struct QuietWords: ButtonStyle {
    @State private var over = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.type(.body).foregroundStyle(over || configuration.isPressed ? .fg : .fgMuted).contentShape(.rect).onHover { over = $0 }
    }
}

/// The folder a function's files come from, and where it stands on the web.
struct CodeFolder {
    let label: String
    let url: URL?

    init(_ code: FnCode) {
        let repo = (code.repo ?? "").replacing(#/\.git$/#, with: ""), dir = (code.rootDir ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let github = repo.contains("github.com") || repo.wholeMatch(of: #/[\w.-]+\/[\w.-]+/#) != nil
        let name = repo.replacing(#/^https?:\/\/(github\.com\/)?/#, with: "")
        label = [name, dir].filter { !$0.isEmpty }.joined(separator: "/")
        let words = Set((URL(string: repo)?.host() ?? "").split { $0 == "." || $0 == "-" }.map(String.init)), rest = dir.isEmpty ? "" : "/\(dir)"
        let base = github ? "https://github.com/\(name)" : repo
        guard let commit = code.commit, !commit.isEmpty else { url = github ? URL(string: base) : nil; return }
        url = github ? URL(string: "\(base)/tree/\(commit)\(rest)")
            : words.contains("gitlab") ? URL(string: "\(base)/-/tree/\(commit)\(rest)")
            : !words.isDisjoint(with: ["gitea", "forgejo", "codeberg"]) ? URL(string: "\(base)/src/commit/\(commit)\(rest)") : nil
    }
}

// MARK: - The names

/// One file is a name; a few stand in a line.
private struct CodeNames: View {
    let files: [FnFile]
    let open: String?
    let changed: Set<String>
    let choose: (String) -> Void
    @Environment(\.isWide) private var wide

    var body: some View {
        if files.count < 2 {
            Text(files.first?.path ?? "").type(.body, .medium).foregroundStyle(.fg).lineLimit(1)
                .padding(.leading, wide ? 60 : 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        } else {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        ForEach(files.sorted { $0.folder < $1.folder }, id: \.path) { file in
                            CodeName.Pill(file: file, folder: true, on: file.path == open, changed: changed.contains(file.path)) { choose(file.path) }.id(file.path)
                        }
                    }
                    .padding(.leading, wide ? 46 : 6)
                    .padding(.trailing, 12)
                }
                .scrollIndicators(.hidden)
                .onChange(of: open, initial: true) { if let open { withAnimation(.surface) { reader.scrollTo(open) } } }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Many files, by their folders.
private struct CodeColumn: View {
    let files: [FnFile]
    let open: String?
    let changed: Set<String>
    let choose: (String) -> Void

    var body: some View {
        let folders = Dictionary(grouping: files, by: \.folder)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(folders.keys.sorted(), id: \.self) { folder in
                    VStack(alignment: .leading, spacing: 2) {
                        if !folder.isEmpty { Text(folder).type(.caption).foregroundStyle(.fgSubtle).lineLimit(1).padding(.horizontal, 14).padding(.bottom, 4) }
                        ForEach(folders[folder] ?? [], id: \.path) { file in
                            CodeName.Pill(file: file, folder: false, on: file.path == open, changed: changed.contains(file.path)) { choose(file.path) }
                        }
                    }
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.never)
    }
}

/// Names a file: a new one, or one that is there.
private struct CodeName: View {
    let title: String
    let from: String?
    let taken: [String]
    let name: (String) -> Void
    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(title: String, from: String?, taken: [String], name: @escaping (String) -> Void) {
        self.title = title
        self.from = from
        self.taken = taken
        self.name = name
        _text = State(initialValue: from ?? "")
    }

    var body: some View {
        let path = FnRules.clean(text), problem = path.isEmpty || path == from ? nil : FnRules.problem(with: path, taken: taken.filter { $0 != from })
        // While a name is typed it may end with the / of its folder.
        let typing = path.hasSuffix("/") && FnRules.problem(with: String(path.dropLast()), taken: []) == nil
        let ready = !path.isEmpty && path != from && problem == nil
        let go = {
            guard ready else { return }
            name(path)
            dismiss()
        }
        DialogFrame(title) {
            FormField("Name", error: typing ? nil : problem) {
                Field("Name", text: $text, prompt: "lib/db.ts", mono: true, wrong: problem != nil && !typing, focusesFirst: true, submit: go)
                    .accessibilityIdentifier("file-name")
            }
        } footer: {
            Button("Cancel") { dismiss() }.buttonStyle(.pill(.ghost)).dialogButton()
            Button(from == nil ? "Add File" : "Rename", action: go).buttonStyle(.pill(.primary)).dialogButton().disabled(!ready)
        }
    }

    struct Pill: View {
        let file: FnFile
        let folder: Bool
        let on: Bool
        let changed: Bool
        let action: () -> Void
        @State private var over = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 8) {
                    HStack(spacing: 0) {
                        if folder, !file.folder.isEmpty { Text(file.folder + "/").type(.body).foregroundStyle(.fgSubtle) }
                        Text(file.name).type(.body, .medium)
                    }
                    .lineLimit(1)
                    if !folder { Spacer(minLength: 0) }
                    if changed { Dot(.change).accessibilityLabel("Changed") }
                }
                .foregroundStyle(on || over ? .fg : .fgMuted)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background { if on { Capsule().fill(.surface2) } }
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .onHover { over = $0 }
            .help(file.path)
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier("code-file-\(file.path)")
        }
    }
}

#if os(macOS)
/// The search in a file, over its corner: what to look for, which of how many, and on to the next.
private struct CodeFind: View {
    @Bindable var bridge: FnEditorBridge
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            Icon(.search, size: 16).foregroundStyle(.fgMuted).padding(.trailing, 8)
            TextField("Search", text: $bridge.word)
                .textFieldStyle(.plain)
                .type(.body)
                .foregroundStyle(.fg)
                .focused($focused)
                .onSubmit { bridge.next(NSEvent.modifierFlags.contains(.shift) ? -1 : 1); focused = true }
                .onExitCommand { bridge.stopFinding() }
                .frame(width: 180)
                .accessibilityIdentifier("code-find")
            if !bridge.word.isEmpty {
                Text(bridge.found.isEmpty ? "None" : "\(bridge.current + 1) of \(bridge.found.count)").type(.caption).monospacedDigit().foregroundStyle(.fgMuted).padding(.horizontal, 6)
            }
            IconButton(.chevronUp, "Previous", size: 16) { bridge.next(-1) }.disabled(bridge.found.count < 2)
            IconButton(.chevronDown, "Next", size: 16) { bridge.next(1) }.disabled(bridge.found.count < 2)
            IconButton(.x, "Close", size: 16) { bridge.stopFinding() }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(height: 44)
        .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.surface).depth(.float, radius: 14) }
        .onAppear { focused = true }
    }
}

/// The variables that complete what is typed, under the caret.
private struct CodeSuggestions: View {
    let bridge: FnEditorBridge

    var body: some View {
        let from = max(0, min(bridge.chosen - 4, bridge.suggestions.count - 8))
        let shown: [Int] = Array(bridge.suggestions.indices.dropFirst(from).prefix(8))
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown, id: \.self) { i in
                    let name = bridge.suggestions[i]
                    Button { bridge.accept(name) } label: {
                        Text(name).type(.caption, mono: true).foregroundStyle(.fg).padding(.horizontal, 12).frame(minWidth: 180, maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .background { if i == bridge.chosen { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.surface3) } }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .fixedSize()
            .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.surface).depth(.float, radius: 12) }
            .offset(x: bridge.caret.x - 16, y: bridge.caret.y + 6)
        }
    }
}
#endif

// MARK: - Two people

/// A file somebody else saved while it was changed here: theirs and yours, line by line, and which one stays.
private struct TheirsDialog: View {
    let paths: [String]
    let theirs: [FnFile]
    let mine: [FnFile]
    let choose: (_ theirs: Bool) -> Void

    var body: some View {
        DialogFrame("Changed Meanwhile", text: "Somebody saved this code while you wrote. Red is theirs, green is yours.") {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(paths, id: \.self) { path in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(path).type(.body, .medium).foregroundStyle(.fg)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(DiffLine.between(text(theirs, path), text(mine, path)).enumerated()), id: \.offset) { _, line in row(line) }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(path)
                }
            }
        } footer: {
            Button("Use Theirs") { choose(true) }.dialogButton()
            Button("Keep Mine") { choose(false) }.buttonStyle(.pill(.primary)).dialogButton()
        }
    }

    private func text(_ files: [FnFile], _ path: String) -> String { files.first { $0.path == path }?.content ?? "" }

    private func row(_ line: DiffLine) -> some View {
        let (mark, said, ink, ground): (String, String, Ink, Ink?) = switch line.kind {
        case .theirs: ("−", "Theirs", .danger, .dangerSoft)
        case .mine: ("+", "Yours", .success, .successSoft)
        case .gap: (" ", "", .fgSubtle, nil)
        case .same: (" ", "", .fg, nil)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(mark)
            Text(line.text.isEmpty ? " " : line.text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .type(.caption, mono: true)
        .foregroundStyle(ink)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background { if let ground { Rectangle().fill(ground) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([said, line.text].filter { !$0.isEmpty }.joined(separator: ": "))
    }
}

/// What differs between two texts, with a line or two around it; what is alike in between is left out.
struct DiffLine: Equatable {
    enum Kind { case same, theirs, mine, gap }
    let kind: Kind
    let text: String

    static func between(_ theirs: String, _ mine: String, around: Int = 2) -> [DiffLine] {
        let a = theirs.components(separatedBy: "\n"), b = mine.components(separatedBy: "\n")
        let change = b.difference(from: a)
        var gone = Set<Int>(), new = Set<Int>()
        for step in change { switch step { case .remove(let at, _, _): gone.insert(at); case .insert(let at, _, _): new.insert(at) } }
        var all: [DiffLine] = [], i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, gone.contains(i) { all.append(DiffLine(kind: .theirs, text: a[i])); i += 1 }
            else if j < b.count, new.contains(j) { all.append(DiffLine(kind: .mine, text: b[j])); j += 1 }
            else { all.append(DiffLine(kind: .same, text: a[i])); i += 1; j += 1 }
        }
        let off = all.indices.filter { all[$0].kind != .same }
        guard let last = off.last else { return [] }
        var near = Set<Int>()
        for at in off { near.formUnion(max(0, at - around)...min(all.count - 1, at + around)) }
        return all.indices.compactMap { at in
            near.contains(at) ? all[at] : at > 0 && near.contains(at - 1) && at < last ? DiffLine(kind: .gap, text: "…") : nil
        }
    }
}

// MARK: - The pill

/// What waits for a deploy, in the words and at the place it has everywhere. The pill that was pressed
/// then says how the deployment goes, and leaves when it is live.
private struct CodePill: View {
    let waits: String?
    let changed: Int
    /// Somebody else saved a file while it was changed here.
    let clashes: Bool
    let flight: Deployment?
    let saving: Bool
    let compare: () -> Void
    let deploy: () -> Void
    let discard: () -> Void
    let log: () -> Void
    /// It keeps its words until what it started is on its way.
    @State private var said = ""

    private enum Kind { case clash, waits, up, live, failed }
    private var kind: Kind? {
        if clashes { return .clash }
        if waits != nil || saving { return .waits }
        guard let flight else { return nil }
        return flight.inProgress ? .up : flight.status == .active ? .live : flight.problem != nil ? .failed : nil
    }

    var body: some View {
        ZStack {
            if let kind {
                HStack(spacing: 4) { inside(kind) }
                    .padding(.leading, 20)
                    .padding(.trailing, kind == .live ? 12 : 6)
                    .padding(.vertical, 6)
                    .frame(minHeight: 44)
                    .glass()
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.panel, value: kind)
        .onChange(of: waits, initial: true) { if let waits { said = waits } }
        .sensoryFeedback(trigger: kind) { _, now in now == .live ? .success : now == .failed ? .error : nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code-pill")
    }

    @ViewBuilder
    private func inside(_ kind: Kind) -> some View {
        switch kind {
        case .clash:
            Dot(.warning)
            words("Changed meanwhile")
            Button("Compare", action: compare).buttonStyle(.pill(.primary, .small)).keyboardShortcut("s", modifiers: .command)
        case .waits:
            Dot(.change)
            words(waits ?? said)
            if changed > 0 || saving && said.hasSuffix("changed") { Button("Discard", action: discard).buttonStyle(.pill(.ghost, .small)).disabled(saving) }
            Button(action: deploy) {
                HStack(spacing: 8) {
                    if saving { Spinner(size: 14) }
                    Text("Deploy")
                }
            }
            .buttonStyle(.pill(.primary, .small))
            .disabled(saving)
            .keyboardShortcut("s", modifiers: .command)
            .help("Deploy ⌘S")
            .accessibilityIdentifier("code-deploy")
        case .up:
            Dot(.warning, busy: true)
            TimelineView(.periodic(from: .now, by: 1)) { time in clock(time.date) }
            Button("View Log", action: log).buttonStyle(.pill(.ghost, .small))
        case .live:
            DrawnCheck(size: 16).foregroundStyle(.success)
            words("Live")
        case .failed:
            Dot(.danger)
            words(flight?.reason ?? "").help(flight?.reason ?? "")
            Button("View Log", action: log).buttonStyle(.pill(.ghost, .small))
        }
    }

    private func clock(_ now: Date) -> some View {
        let plain = flight.map { [.queued, .building, .deploying].contains($0.status) } ?? true
        return HStack(spacing: 0) {
            words(plain ? "Deploying" : flight.map { Words.deployment($0.status.rawValue).label } ?? "")
            Text(Format.stopwatch(now.timeIntervalSince(flight?.runningSince ?? now))).type(.body).monospacedDigit().foregroundStyle(.fgMuted).padding(.trailing, 8)
        }
    }

    private func words(_ text: String) -> some View {
        Text(text).type(.body, .medium).monospacedDigit().foregroundStyle(.fg).lineLimit(1).padding(.horizontal, 8).contentTransition(.numericText())
    }
}
