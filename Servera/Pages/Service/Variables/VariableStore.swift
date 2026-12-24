import SwiftUI

/// The variables of a service, or those the services of a project share, in the environment in view.
/// What it shows is what the server last said with the edits on top that it has not answered yet: an
/// edit shows at once, a slow answer never brings an old value back, and a refused edit is simply gone.
@MainActor
@Observable
final class VariableStore {
    let project: ProjectModel
    /// None: the shared ones.
    let service: UUID?
    let environment: UUID?
    var toasts: Toasts?

    private var answer: VariableList?
    private var references: References?
    private(set) var failure: String?
    /// Who may only look around may not read these.
    private(set) var refused = false
    /// Something runs with these, so that a change waits for a deploy.
    private var deployed = false
    /// What runs can give a value back.
    private(set) var restorable = false

    private struct Flying { let id: Int; let edit: VariableList.Edit; var taken = false }
    private var flying: [Flying] = []
    @ObservationIgnored private var last = 0
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var heard = 0
    /// What is sent for a name waits for what was sent for it before, or two edits could arrive the
    /// wrong way round.
    @ObservationIgnored private var turns: [String: Task<Void, Never>] = [:]
    /// Being given back by the server.
    private var returning: Set<String> = []
    /// The rows of names that were renamed: a variable keeps its row under a new name.
    @ObservationIgnored private var ids: [String: String] = [:]
    @ObservationIgnored private var made = 0
    /// Nobody looks at it any more: what goes wrong is said wherever they are now.
    @ObservationIgnored private var left = false

    /// Marked for a moment: rows that are new, or were just saved.
    private(set) var fresh: Set<String> = []
    private(set) var saved: Set<String> = []
    /// What a value was before it was edited here, where the server cannot give it back.
    private var before: [String: String] = [:]

    // MARK: What is open

    var shown = false
    var find = ""
    private(set) var cell: OpenCell?
    private(set) var adding: Adding?
    @ObservationIgnored private var added: String?
    var question: Question?
    var text: ListAsText?

    init(_ project: ProjectModel, service: UUID? = nil) {
        self.project = project
        self.service = service
        environment = project.environmentID
    }

    var own: String? { service?.uuidString.lowercased() }
    private var home: String { project.id.uuidString.lowercased() }

    // MARK: The list

    /// The list as it stands, with what is on its way.
    private(set) var list: VariableList?
    private(set) var refs: References?
    private(set) var rows: [VariableList.Row] = []
    private(set) var problems: [String: VariableProblem] = [:]
    /// The project's services that were deleted and can still be put back.
    var deleted: [VariableProblem.Gone] = [] {
        didSet {
            guard deleted != oldValue else { return }
            gone = deleted + gone.filter { !deleted.contains($0) }
            settle()
        }
    }
    /// The same, with one that is back until the list knows it again: meanwhile no other service is
    /// offered in its place.
    @ObservationIgnored private var gone: [VariableProblem.Gone] = []
    /// What the server says about none of them in particular.
    private(set) var further: [String] = []
    private(set) var busy: Set<String> = []

    private func settle() {
        guard let answer else { return }
        let now = flying.reduce(answer) { $0.with($1.edit, deployed: deployed) }
        list = now
        rows = now.rows(withDeleted: restorable, ids: ids)
        busy = Set(flying.filter { !$0.taken }.flatMap { $0.edit.patch.touched.subtracting($0.edit.patch.remove ?? []) }).union(returning)
        refs = references?.with(now.variables.map(\.key), of: own)
        if let refs {
            problems = VariableProblem.of(now, refs, in: own, deleted: gone).rows
            // Said by the server alone, so as of its last answer.
            further = VariableProblem.of(answer, refs, in: own, deleted: gone).rest
        }
        cell?.typed.references = refs
        adding?.value.references = refs
        text?.typed.references = refs
        Self.counts[count] = rows.count
    }

    /// How many rows a list had when it was last shown, so that waiting for it has the same height.
    private static var counts: [String: Int] = [:]
    private var count: String { "\(service ?? project.id).\(environment?.uuidString ?? "")" }
    var lastCount: Int { Self.counts[count] ?? 3 }

    // MARK: Reading

    func run(_ live: LiveChanges?) async {
        while !Task.isCancelled {
            await load()
            await LiveChanges.wait(live, seconds: 10, project: project.id)
        }
    }

    func load() async {
        asked += 1
        let turn = asked, deleted = deleted
        do {
            async let led = everything()
            let read = try await service == nil ? shared() : owned()
            let leads = await led
            guard turn > heard else { return }
            heard = turn
            if let leads { references = leads }
            answer = read.list
            gone = deleted
            deployed = read.deployed
            restorable = read.restorable
            failure = nil
            refused = false
            let first = list == nil
            if first { settle() } else { withAnimation(.panel) { settle() } }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            guard answer == nil else { return }
            refused = (error as? APIError)?.status == 403
            failure = error.localizedDescription
        }
    }

    private struct Read { let list: VariableList; var deployed = false; var restorable = false }

    private var client: APIClient { project.client }
    private var query: [String: String] { environment.map { ["environment": $0.uuidString.lowercased()] } ?? [:] }

    private func everything() async -> References? {
        try? await client.get("/projects/\(home)/references", query: query)
    }

    private func owned() async throws -> Read {
        struct Held: Decodable, Sendable {
            let variables: [ListedVariable]
            let resolved: [String: String]?
            let sealed, warnings, provided, `public`: [String]?
        }
        struct Changes: Decodable, Sendable {
            let deploymentId: UUID?
            let variables: [VariableChange]?
            let variablesRestorable: Bool?
        }
        let path = "/services/\(own!)"
        async let waiting: Changes? = try? client.get("\(path)/changes", query: query)
        let held: Held = try await client.get("\(path)/variables", query: query)
        let changes = await waiting
        let resolved = held.resolved ?? [:], unreadable = Set(held.sealed ?? []), provided = held.provided ?? []
        return Read(
            list: VariableList(
                variables: held.variables, resolved: resolved, unreadable: unreadable, provided: provided,
                shared: VariableList.shared(variables: held.variables, resolved: resolved, unreadable: unreadable, provided: provided), warnings: held.warnings ?? [],
                isPublic: Set(held.public ?? []), changes: Dictionary((changes?.variables ?? []).map { ($0.key, $0) }, uniquingKeysWith: { $1 })),
            deployed: changes?.deploymentId != nil, restorable: changes?.variablesRestorable == true)
    }

    private func shared() async throws -> Read {
        struct Held: Decodable, Sendable { let variables: [ListedVariable] }
        struct Changes: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                struct Of: Decodable, Sendable { let shared: [VariableChange]? }
                let changes: Of
            }
            let services: [Entry]?
        }
        let path = "/projects/\(home)"
        // What waits is known per service: each has its own deployment to compare with.
        async let waiting: Changes? = try? client.get("\(path)/changes", query: query)
        let held: Held = try await client.get("\(path)/shared-variables", query: query)
        let changes = (await waiting)?.services?.flatMap { $0.changes.shared ?? [] } ?? []
        return Read(list: VariableList(variables: held.variables, changes: Dictionary(changes.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })))
    }

    // MARK: Changing

    private func edit(_ patch: VariablePatch) async throws {
        guard let list else { return }
        last += 1
        let id = last
        flying.append(Flying(id: id, edit: list.edit(patch, deployed: deployed)))
        withAnimation(.panel) { settle() }
        do {
            let path = own.map { "/services/\($0)/variables" } ?? "/projects/\(home)/shared-variables"
            try await inTurn(patch.touched) { [client, query] in try await client.send("PATCH", path, query: query, body: patch) }
        } catch {
            flying.removeAll { $0.id == id }
            withAnimation(.panel) { settle() }
            throw error
        }
        if let i = flying.firstIndex(where: { $0.id == id }) { flying[i].taken = true }
        settle()
        Task {
            await load()
            flying.removeAll { $0.id == id }
            withAnimation(.panel) { settle() }
            SvcEvents.post()
            await project.loadServices()
        }
    }

    /// Goes on when the page is left meanwhile.
    private func inTurn(_ names: Set<String>, _ send: @escaping @MainActor () async throws -> Void) async throws {
        let before = names.compactMap { turns[$0] }
        let mine = Task {
            try await Saving.hold {
                for one in before { await one.value }
                try await send()
            }
        }
        let over = Task { _ = await mine.result }
        for name in names { turns[name] = over }
        try await mine.value
    }

    private func mark(_ path: ReferenceWritableKeyPath<VariableStore, Set<String>>, _ names: [String], for seconds: Double) {
        withAnimation(.surface) { self[keyPath: path].formUnion(names) }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            withAnimation(.panel) { self[keyPath: path].subtract(names) }
        }
    }

    private func fail(_ error: Error) { toasts?.fail(error) }

    /// A refusal is said where it was typed, with what was typed; or in a toast, once someone types
    /// elsewhere or has left.
    private func notSaved(_ what: String, _ why: String, there: () -> Void, again: @escaping () -> Void) {
        let typing = cell != nil || adding.map { !$0.name.text.isEmpty || !$0.value.text.isEmpty } == true
        if !left, !typing { return there() }
        toasts?.show("\(what): \(why)", tone: .danger, action: "Try Again", perform: again)
    }

    /// What runs still has it, so the server can give it back; deleted, it stays in the list until the
    /// next deploy.
    private func stays(_ key: String) -> Bool { deployed && restorable && list?.changes[key]?.change != .added }

    /// Nobody can read its value and no deployment has it: once it is gone, it is gone.
    func irreplaceable(_ v: ListedVariable) -> Bool { v.isSealed && !stays(v.key) }

    /// Saves a patch and says what it did, with the way back.
    private func commit(_ patch: VariablePatch, unread: [Dotenv.Refusal] = []) async throws {
        guard let list else { return }
        let back = list.inverse(patch)
        let words = [list.counts(patch).said, VariableList.leftOut(unread)].compactMap(\.self).joined(separator: ". ")
        mark(\.fresh, Array((patch.set ?? [:]).keys), for: 1.8)
        try await edit(patch)
        say(words, back)
    }

    private func say(_ words: String, _ back: VariablePatch?) {
        guard let back else { toasts?.show(words); return }
        toasts?.show(words, action: "Put Back") { [weak self] in
            Task { do { try await self?.edit(back) } catch { self?.fail(error) } }
        }
    }

    /// Text that was pasted anywhere on the page; false when it is not a .env file.
    @discardableResult
    func paste(_ text: String) -> Bool {
        guard list != nil, let env = Dotenv.pasted(text) else { return false }
        paste(env)
        return true
    }

    func paste(_ env: Dotenv.Parsed) {
        guard let list else { return }
        let set = list.news(env.values)
        guard !set.isEmpty else {
            toasts?.show(env.values.count == 1 ? "\(env.values.keys.first!) has that value already" : "They are all here already", tone: .neutral)
            return
        }
        find = ""
        let lost = list.variables.filter { set[$0.key] != nil && irreplaceable($0) }.map(\.key)
        guard !lost.isEmpty else {
            Task { do { try await commit(VariablePatch(set: set), unread: env.errors) } catch { fail(error) } }
            return
        }
        question = Question(
            title: "Replace \(lost.count == 1 ? lost[0] : "\(lost.count) Sealed Values")?",
            text: lost.count == 1 ? "It is sealed, so nobody has its value to put back." : "Nobody has their values to put back.",
            action: "Replace", danger: true) { [weak self] in try await self?.commit(VariablePatch(set: set), unread: env.errors) }
    }

    /// Throws what the server refused, for the sheet it was typed in.
    func set(_ key: String, _ value: String) async throws {
        let old = list?[key]
        try await edit(VariablePatch(set: [key: value]))
        mark(\.saved, [key], for: 1.6)
        remember(key, old)
    }

    private func remember(_ key: String, _ old: ListedVariable?) {
        if !restorable, let old, !old.isSealed, before[key] == nil { before[key] = old.value }
    }

    func rename(_ from: String, to: String, value: String? = nil) async throws {
        guard let list else { return }
        var patch = list.renamed(from, to: to, refs, of: own)
        if let value { patch.set?[to] = value }
        // What a deployment has stays in the list as deleted, beside a new row.
        let moves = !stays(from)
        func move(_ a: String, _ b: String) {
            made += 1
            (ids[b], ids[a]) = (ids[a] ?? a, "\(a) \(made)")
        }
        if moves { move(from, to) }
        mark(\.fresh, [to], for: 1.8)
        do { try await edit(patch) } catch {
            if moves { move(to, from); settle() }
            throw error
        }
    }

    /// Deletes one, with a question first where nobody could put it back.
    func delete(_ v: ListedVariable) {
        guard irreplaceable(v) else {
            Task { do { try await drop(v.key) } catch { fail(error) } }
            return
        }
        question = deleting(v)
    }

    func deleting(_ v: ListedVariable) -> Question {
        Question(title: "Delete \(v.key)?", text: "It is sealed, so nobody has its value to put back.", action: "Delete", danger: true) { [weak self] in
            try await self?.drop(v.key)
        }
    }

    private func drop(_ key: String) async throws {
        guard let list else { return }
        let patch = VariablePatch(remove: [key])
        let back = list.inverse(patch), left = !stays(key)
        try await edit(patch)
        if left { say("\(key) deleted", back) }
    }

    func sealing(_ v: ListedVariable) -> Question {
        Question(title: "Seal \(v.key)?",
                 text: "Nobody can read it again. Deployments still get it.",
                 action: "Seal") { [weak self] in try await self?.edit(VariablePatch(seal: [v.key])) }
    }

    func canPutBack(_ key: String) -> Bool { restorable ? list?.changes[key]?.change == .edited : before[key] != nil }

    /// Gives it the value that runs, or the one it had before it was edited here.
    func putBack(_ key: String) async throws {
        if !restorable {
            guard let value = before.removeValue(forKey: key) else { return }
            try await edit(VariablePatch(set: [key: value]))
        } else if let own {
            returning.insert(key)
            settle()
            defer { returning.remove(key); settle() }
            try await inTurn([key]) { [client, query] in try await client.send("POST", "/services/\(own)/changes/discard", query: query, body: ["keys": [key]]) }
            await load()
            SvcEvents.post()
            await project.loadServices()
        }
        mark(\.saved, [key], for: 1.6)
    }

    /// Takes back that everybody may read it.
    func noLongerPublic(_ key: String) {
        guard let service else { return }
        Task { [project, toasts] in
            do {
                try await project.set([key], public: false, of: service)
                await load()
                toasts?.show("\(key) is not meant to be public any more", tone: .neutral, action: "Put Back") {
                    Task { do { try await project.set([key], public: true, of: service); await self.load() } catch { toasts?.fail(error) } }
                }
            } catch { toasts?.fail(error) }
        }
    }

    // MARK: Copying

    func copy(_ v: ListedVariable) {
        guard let value = list?.copy(v) else { return }
        Clipboard.copy(value)
        toasts?.show("\(v.key) copied")
    }

    func copyAll() {
        guard let (text, count, left) = list?.toCopy else { return }
        guard count > 0 else {
            toasts?.show(left == 1 ? "It is sealed, so nobody can copy it" : "They are all sealed, so nobody can copy them", tone: .neutral)
            return
        }
        Clipboard.copy(text)
        toasts?.show("\(Format.plural(count, "variable")) copied" + (left > 0 ? ", \(left) sealed \(left == 1 ? "one is" : "ones are") left out" : ""))
    }

    // MARK: In a row

    /// Opens a row's value or its name, and first ends what was open: it is saved, as whatever is left.
    func open(_ key: String, _ part: OpenCell.Part = .value, draft: String? = nil, error: String? = nil, replacing: NSRange? = nil) {
        leave()
        sayUnsaved()
        guard let v = list?[key] else { return }
        let start: TypedText.Start = replacing.map { .range($0) } ?? (draft == nil ? .all : .end)
        let next = OpenCell(key: key, part: part, typed: TypedText(
            draft ?? (part == .name ? key : v.value), isName: part == .name, start: start, references: part == .name ? nil : refs, service: own, name: key))
        next.error = error
        next.typed.onEnter = { [weak self, weak next] in next.map { self?.finish($0) } }
        next.typed.onTab = { [weak self, weak next] _ in next.map { self?.finish($0) }; return true }
        next.typed.onReplaced = { [weak self, weak next] in next.map { self?.finish($0) } }
        next.typed.onBlur = { [weak self, weak next] in next.map { self?.finish($0, leaving: true) } }
        next.typed.onEscape = { [weak self] in withAnimation(.surface) { self?.cell = nil } }
        next.typed.onChange = { [weak next] in next?.error = nil }
        withAnimation(.surface) { cell = next }
    }

    /// Whatever is typed somewhere is done.
    func leave() {
        if let cell { finish(cell, leaving: true) }
        if let adding { left(adding) }
    }

    private func finish(_ open: OpenCell, leaving: Bool = false) {
        guard cell === open, let v = list?[open.key] else { return }
        let text = open.typed.text
        let close = { withAnimation(.surface) { self.cell = nil } }
        switch open.part {
        case .value:
            if let why = VariableList.refusal(open.key, text) { return open.error = why }
            close()
            // A sealed value left empty was not replaced.
            guard v.isSealed ? !text.isEmpty : !VariableList.same(text, v.value) else { return }
            save(open.key, text)
        case .name:
            if text == open.key || (leaving && text.isEmpty) { return close() }
            if let why = VariableList.refusal(text, "") ?? (list?[text] != nil ? "\(text) exists already" : nil) { return open.error = why }
            close()
            renameTyped(open.key, text)
        }
    }

    private func save(_ key: String, _ value: String) {
        Task {
            do { try await set(key, value) } catch {
                let why = error.localizedDescription
                notSaved("\(key) was not saved", why, there: { open(key, draft: value, error: why) }, again: { self.save(key, value) })
            }
        }
    }

    private func renameTyped(_ key: String, _ name: String) {
        Task {
            do { try await rename(key, to: name) } catch {
                let why = error.localizedDescription
                notSaved("\(key) was not renamed", why, there: { open(key, .name, draft: name, error: why) }, again: { self.renameTyped(key, name) })
            }
        }
    }

    /// What was typed and cannot be saved is not lost without a word when something else is opened, or
    /// the page is left.
    private func sayUnsaved() {
        guard let old = cell, let why = old.error else { return }
        cell = nil
        let what = "\(old.key) was not \(old.part == .name ? "renamed" : "saved"): \(why)"
        if left { toasts?.show(what, tone: .danger) } else {
            toasts?.show(what, tone: .danger, action: "Try Again") { [weak self] in self?.open(old.key, old.part, draft: old.typed.text, error: why) }
        }
    }

    // MARK: Coming and going

    func came() { left = false }

    /// The page is left with what is typed: that is done, as any field that is left.
    func went() {
        left = true
        leave()
        sayUnsaved()
        if let adding, !adding.value.text.isEmpty {
            let name = adding.name.text
            toasts?.show("\(name.isEmpty ? "The new variable" : name) was not added: \(refusal(adding) ?? "It has no name")", tone: .danger)
        }
        adding = nil
    }

    /// Takes what a problem offers to mend it.
    func mend(_ key: String, _ value: String) {
        leave()
        save(key, value)
    }

    // MARK: A new one

    func add(_ name: String = "", _ value: String = "", error: String? = nil) {
        leave()
        sayUnsaved()
        let next = Adding(name: TypedText(name, isName: true, start: name.isEmpty ? .end : nil),
                          value: TypedText(value, start: name.isEmpty ? nil : .end, references: refs, service: own, name: name))
        next.error = error
        next.asked = error != nil
        next.name.onChange = { [weak next] in
            guard let next else { return }
            next.error = nil
            next.asked = false
            // KEY=value, typed or pasted in one go, is both.
            let typed = next.name.text
            if let equals = typed.firstIndex(of: "="), equals > typed.startIndex {
                let rest = String(typed[typed.index(after: equals)...])
                next.name.set(VariableList.asName(typed[..<equals].trimmingCharacters(in: .whitespaces)))
                if !rest.isEmpty { next.value.set(rest) }
                next.value.focus()
            }
            next.value.name = next.name.text
        }
        next.value.onChange = { [weak next] in next?.error = nil }
        next.name.onPaste = { [weak self, weak next] text in
            guard let self, let next, let env = Dotenv.pasted(text) else { return false }
            if env.values.count == 1, next.name.text.isEmpty, let (key, value) = env.values.first {
                next.name.set(key)
                next.value.name = key
                next.value.set(value)
                next.value.focus()
            } else {
                next.taken?()
                paste(env)
            }
            return true
        }
        // A whole file in the value, with nothing else typed, is no value either.
        next.value.onPaste = { [weak self, weak next] text in
            guard let self, let next, next.name.text.isEmpty, next.value.text.isEmpty, let env = Dotenv.pasted(text), env.values.count > 1 else { return false }
            next.taken?()
            paste(env)
            return true
        }
        next.name.onEnter = { [weak self, weak next] in
            guard let self, let next else { return }
            next.asked = true
            if Dotenv.isName(next.name.text), list?[next.name.text] == nil { next.value.focus() }
        }
        next.name.onTab = { [weak next] _ in next?.value.focus(); return true }
        next.value.onTab = { [weak next] _ in next?.name.focus(); return true }
        next.value.onEnter = { [weak self] in self?.addTyped() }
        for typed in [next.name, next.value] {
            typed.onEscape = { [weak self] in withAnimation(.surface) { self?.adding = nil } }
            typed.onBlur = { [weak self, weak next] in
                guard let self, let next, !next.name.focused, !next.value.focused else { return }
                left(next)
            }
        }
        withAnimation(.surface) { adding = next }
    }

    /// Why what is typed cannot be added yet.
    func refusal(_ adding: Adding) -> String? {
        let name = adding.name.text
        if name.isEmpty { return nil }
        return list?[name] != nil ? "\(name) exists already" : VariableList.refusal(name, adding.value.text)
    }

    /// Adds what is typed, and goes on to the next one.
    func addTyped() {
        guard let adding else { return }
        adding.asked = true
        let name = adding.name.text, value = adding.value.text
        guard !name.isEmpty else { return adding.name.focus() }
        guard refusal(adding) == nil else { return }
        adding.name.set("")
        adding.value.set("")
        adding.value.name = ""
        adding.asked = false
        adding.name.focus()
        send(name, value)
    }

    /// Throws what the server refused, for the sheet it was typed in.
    func addNow(_ name: String, _ value: String) async throws {
        if !VariableList.named(name, find) { find = "" }
        mark(\.fresh, [name], for: 1.8)
        added = name
        try await edit(VariablePatch(set: [name: value]))
    }

    /// The new row is not where anyone looks.
    func unseen(_ key: String) {
        guard added == key else { return }
        added = nil
        toasts?.show("\(key) added")
    }

    private func send(_ name: String, _ value: String) {
        Task {
            do { try await addNow(name, value) } catch {
                let why = error.localizedDescription
                notSaved("\(name) was not saved", why, there: { add(name, value, error: why) }, again: { self.send(name, value) })
            }
        }
    }

    private func left(_ old: Adding) {
        guard adding === old else { return }
        let name = old.name.text, value = old.value.text
        if name.isEmpty && value.isEmpty { withAnimation(.surface) { adding = nil } } else if !name.isEmpty, !value.isEmpty, refusal(old) == nil {
            // Left with a name and a value it is done, as any field that is left.
            withAnimation(.surface) { adding = nil }
            send(name, value)
        } else {
            old.asked = true
        }
    }

    func stopAdding() { adding = nil }

    // MARK: As text

    func editAsText() {
        leave()
        guard let list else { return }
        text = ListAsText(list, refs: refs, service: own)
    }

    func save(_ text: ListAsText) async throws { try await commit(text.edit.patch) }

    /// Closed with something typed: it can be put back.
    func closed(_ old: ListAsText) {
        text = nil
        guard old.differs else { return }
        toasts?.show("The text was not saved", tone: .neutral, action: "Put Back") { [weak self] in self?.text = old.again() }
    }

    /// Nothing stays in the open while nobody looks.
    func hide() {
        shown = false
        if let text, !text.differs { self.text = nil }
        if let cell, cell.part == .value, let v = list?[cell.key], cell.typed.text == v.value { self.cell = nil }
    }
}

/// A row's value or name while it is typed.
@MainActor
@Observable
final class OpenCell {
    enum Part { case value, name }
    let key: String
    let part: Part
    let typed: TypedText
    var error: String?
    init(key: String, part: Part, typed: TypedText) { self.key = key; self.part = part; self.typed = typed }
}

/// A new variable while it is typed.
@MainActor
@Observable
final class Adding {
    let name: TypedText
    let value: TypedText
    /// What is wrong is said when someone goes on, not while they type.
    var asked = false
    /// Why the server did not take it.
    var error: String?
    /// A whole file was pasted: what was typed in is done.
    @ObservationIgnored var taken: (() -> Void)?
    init(name: TypedText, value: TypedText) { self.name = name; self.value = value }
}

/// The whole list as the text of a .env file.
@MainActor
@Observable
final class ListAsText: Identifiable {
    /// The list as it was when the text was made: what someone else adds meanwhile is not a line that is
    /// gone.
    private let from: VariableList
    let typed: TypedText
    private let service: String?
    var error: String?

    init(_ from: VariableList, refs: References?, service: String?, text: String? = nil) {
        self.from = from
        self.service = service
        typed = TypedText(text ?? from.asText, lang: .env, start: .end, references: refs, service: service)
        typed.onChange = { [weak self] in self?.error = nil }
    }

    var edit: (patch: VariablePatch, errors: [Dotenv.Refusal]) { from.fromText(typed.text) }
    var differs: Bool { let edit = edit; return !edit.errors.isEmpty || !from.counts(edit.patch).ahead.isEmpty }
    func ahead(_ patch: VariablePatch) -> String { from.counts(patch).ahead }
    func again() -> ListAsText { ListAsText(from, refs: typed.references, service: service, text: typed.text) }
}

/// Asked before what nobody can take back.
struct Question: Identifiable {
    let id = UUID()
    let title: String
    let text: String
    let action: String
    var danger = false
    let yes: @MainActor () async throws -> Void
}
