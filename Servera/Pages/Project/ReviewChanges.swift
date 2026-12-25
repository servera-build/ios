import SwiftUI

/// What waits for a deploy in an environment, as the server lists it (GET /projects/{id}/changes).
struct WaitingList: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        struct Named: Decodable, Sendable { let id: UUID; let name: String }
        struct Setting: Decodable, Sendable { let path: String; let from, to: JSONValue?; let by: String?; let at: Date? }
        struct Variable: Decodable, Sendable {
            let key, change: String
            /// The two values, where both are references: those are no secrets.
            var from, to: String?
            let by: String?
            let at: Date?
        }
        struct Changes: Decodable, Sendable {
            let fields: [Setting]?
            let settings: [String]?
            let variables, shared: [Variable]?
            /// Without it a variable has no value to go back to: its deployment is from before they were kept.
            let variablesRestorable: Bool?

            /// Parts of a configuration that are named only as a whole.
            var parts: [String] { (settings ?? []).filter { ChangeWords.parts[$0] != nil } }
            var count: Int { (fields?.count ?? 0) + parts.count + (variables?.count ?? 0) + (shared?.count ?? 0) }
        }
        let service: Named
        let changes: Changes
    }
    let services: [Entry]?

    static func of(_ project: ProjectModel) async throws -> WaitingList {
        try await project.client.get("/projects/\(project.id.uuidString)/changes", query: project.query)
    }

    /// Whether these are the changes the map counts. An edit reaches the map first; until the list
    /// has it too, its count is an old one.
    func isInStep(with waiting: [CanvasService]) -> Bool {
        waiting.allSatisfy { w in services?.first { $0.service.id == w.id }?.changes.count == w.pending }
    }
}

/// The changes as Review shows them: by service, and what every service shares once.
struct Review: Equatable {
    struct Change: Identifiable, Equatable {
        enum Say: Equatable {
            case word(String)
            /// What runs now, and what will. Nil is left alone, which comes to `unset`.
            case values(now: String?, next: String?, unset: String = "Not set", code: Bool, lang: Syntax.Lang? = nil)
        }
        let id: String
        let name: String
        /// Its name is code, and its values are secrets, so only what happened to it is said.
        var variable = false
        let say: Say
        var by: String?
        var at: Date?
        /// What takes it back. Without it, only another edit does.
        var undo: Undo?
    }

    struct Undo: Encodable, Equatable, Sendable {
        var keys: [String] = []
        var paths: [String] = []
        var count: Int { keys.count + paths.count }
    }

    struct Part: Identifiable, Equatable { let id: UUID; let name: String; let changes: [Change] }
    struct Author: Equatable {
        let by: String
        let at: Date?
        var words: String { at.map { "\(by), \(Format.ago($0))" } ?? by }
    }

    /// Services with changes of their own.
    private(set) var services: [Part] = []
    private(set) var shared: [Change] = []
    /// Services that are only deployed for the shared variables' sake.
    private(set) var others: [Part] = []

    /// `named` are the services of the environment, whose names a reference is said with.
    init(_ entries: [WaitingList.Entry], named: [Service] = []) {
        for entry in entries {
            let c = entry.changes
            var changes = (c.fields ?? []).map { f in
                // A function's code is known here by its fingerprint only.
                let (now, next) = ChangeWords.values(f.path, f.from, f.to)
                return Change(id: "setting:\(f.path)", name: ChangeWords.label(f.path),
                       say: f.path == "source.bundle" ? .word("Edited") : .values(now: now, next: next, unset: ChangeWords.unset(f.path), code: ChangeWords.code.contains(f.path), lang: ChangeWords.lang(f.path)),
                       by: f.by, at: f.at, undo: Undo(paths: [f.path]))
            }
            changes += c.parts.map { Change(id: "part:\($0)", name: ChangeWords.parts[$0] ?? $0, say: .word("Changed")) }
            changes += (c.variables ?? []).map { Self.variable($0, "variable", named, undo: c.variablesRestorable == true ? Undo(keys: [$0.key]) : nil) }
            for v in c.shared ?? [] where !shared.contains(where: { $0.name == v.key }) { shared.append(Self.variable(v, "shared", named, undo: nil)) }
            let part = Part(id: entry.service.id, name: entry.service.name, changes: changes)
            if !changes.isEmpty { services.append(part) } else if c.count > 0 { others.append(part) }
        }
        shared.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func variable(_ v: WaitingList.Entry.Variable, _ kind: String, _ named: [Service], undo: Undo?) -> Change {
        Change(id: "\(kind):\(v.key)", name: v.key, variable: true, say: led(v, named) ?? .word(v.change.prefix(1).uppercased() + v.change.dropFirst()), by: v.by, at: v.at, undo: undo)
    }

    /// A variable that leads somewhere else now: to which service, and to which of its variables where
    /// that is another one too. The same place written in another way is an edit like any.
    private static func led(_ v: WaitingList.Entry.Variable, _ named: [Service]) -> Change.Say? {
        guard let was = v.from.flatMap(Reference.whole), let `is` = v.to.flatMap(Reference.whole) else { return nil }
        func name(_ scope: String) -> String {
            Reference.same(scope, "shared") ? "Shared" : (named.first { Reference.same($0.name, scope) } ?? named.first { Reference.same($0.slug ?? "", scope) })?.name ?? scope
        }
        func say(_ r: Reference) -> String { r.scope.isEmpty ? r.key : was.key == `is`.key ? name(r.scope) : "\(name(r.scope)) \(r.key)" }
        let now = say(was), next = say(`is`)
        return now == next ? nil : .values(now: now, next: next, code: false)
    }

    /// A shared variable is one change, whoever uses it.
    var count: Int { services.reduce(shared.count) { $0 + $1.changes.count } }

    /// Who made these, or most of them, and when they last did. The others are named beside theirs.
    static func author(_ changes: [Change]) -> Author? {
        let made = Dictionary(grouping: changes.filter { $0.by != nil }, by: { $0.by ?? "" })
        guard let most = made.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }) else { return nil }
        return Author(by: most.key, at: most.value.compactMap(\.at).max())
    }

    /// What Discard All puts back, service by service.
    var undos: [(id: UUID, name: String, undo: Undo)] {
        services.compactMap { part in
            let undo = part.changes.compactMap(\.undo).reduce(into: Undo()) { $0.keys += $1.keys; $0.paths += $1.paths }
            return undo.count > 0 ? (part.id, part.name, undo) : nil
        }
    }

    /// "api and web go back to what runs now. Shared variables stay."
    var discarding: String {
        func list(_ names: [String]) -> String { names.formatted(.list(type: .and).locale(Locale(identifier: "en"))) }
        let undos = undos, kept = services.flatMap(\.changes).filter { $0.undo == nil }.map(\.name)
        var words = ["\(undos.count > 4 ? "\(undos.count) services" : list(undos.map(\.name))) \(undos.count > 1 ? "go" : "goes") back to what runs now."]
        if !shared.isEmpty { words.append("Shared variables stay.") }
        if !kept.isEmpty { words.append("\(kept.count > 2 ? "The other \(kept.count)" : list(kept)) cannot be discarded.") }
        return words.joined(separator: " ")
    }
}

/// What waits for a deploy, change by change (ADR 0056): what runs now and what will, who made it and
/// when. One can be put back, a service left out, and the deploy given a note the history keeps.
struct ReviewChanges: View {
    let project: ProjectModel
    /// Only this service's changes.
    var only: UUID?
    let deployed: () -> Void
    @State private var review: Review?
    @State private var failure: String?
    @State private var out: Set<UUID> = []
    @State private var note: String?
    /// Changes on their way back: a row leaves when it is pressed, and returns if that fails.
    @State private var leaving: Set<String> = []
    @State private var problems: [String] = []
    /// When one was put back last: the next row slides under the end of a double click.
    @State private var pressed = Date.distantPast
    @State private var discarding = false
    @State private var working = false
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size

    private var mayDeploy: Bool { session.reads(project) }
    private var title: String { only.flatMap { id in project.item(id)?.service.name }.map { "Changes to \(size.isAccessibilitySize ? $0.breaking : $0)" } ?? "Review Changes" }

    var body: some View {
        if let review {
            let everyone = review.services + review.others
            DialogFrame(title, text: only == nil ? nil : Review.author(review.services.first?.changes ?? [])?.words) {
                if review.count == 0 {
                    Text("Nothing waits for a deploy.").type(.body).foregroundStyle(.fgMuted)
                } else {
                    DialogScroll(spare: (note == nil ? 0 : 88) + (problems.isEmpty ? 0 : 56)) { parts(review, choosing: everyone.count > 1 && mayDeploy) }
                    if !problems.isEmpty { ProblemLines(says: problems).padding(.top, 20) }
                    if note != nil {
                        Field("Note", text: Binding(get: { note ?? "" }, set: { note = String($0.prefix(500)) }), prompt: "What is this deploy for?", focusesFirst: true) {
                            Task { await deploy(everyone) }
                        }
                        .padding(.top, 20)
                        .transition(.opacity)
                    }
                    if mayDeploy { actions(review, everyone) }
                }
            }
            .animation(.surface, value: note == nil)
            .animation(.surface, value: problems)
            .confirm("Discard \(Format.plural(review.undos.reduce(0) { $0 + $1.undo.count }, "Change"))?", isPresented: $discarding, text: review.discarding, action: "Discard") { await discardAll(review) }
        } else {
            DialogFrame(title) {
                if let failure { PageError(failure) { await load() } } else { ReviewWaiting() }
            }
            .task { await load() }
        }
    }

    // MARK: What it lists

    private func parts(_ review: Review, choosing: Bool) -> some View {
        let column = mayDeploy && !review.undos.isEmpty
        return VStack(alignment: .leading, spacing: 28) {
            ForEach(review.services) { part in
                ReviewPart(title: only == nil ? part.name : nil, changes: part.changes.filter { !leaving.contains("\(part.id)|\($0.id)") },
                           author: Review.author(part.changes), choice: choosing ? choice(part.id) : nil,
                           back: mayDeploy ? { putBack($0, of: part.id) } : nil, column: column)
            }
            if !review.shared.isEmpty {
                ReviewPart(title: "Shared Variables", changes: review.shared, author: Review.author(review.shared), column: column, leads: {
                    dismiss()
                    route.go { $0.leaveService(); $0.projectPlace = .settings; $0.projectPane = .variables }
                })
            }
            // The services that only get the shared ones.
            if only == nil, !review.others.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(review.others) { ReviewPart(title: $0.name, changes: [], author: nil, choice: choosing ? choice($0.id) : nil) }
                }
            }
        }
    }

    private func choice(_ id: UUID) -> Binding<Bool> {
        Binding(get: { !out.contains(id) }, set: { if $0 { out.remove(id) } else { out.insert(id) } })
    }

    @ViewBuilder
    private func actions(_ review: Review, _ everyone: [Review.Part]) -> some View {
        let some = everyone.contains { !out.contains($0.id) }
        ReviewActions(discards: !review.undos.isEmpty, notes: note == nil, discard: { discarding = true }, addNote: { note = "" }) {
            WorkButton("Deploy", .primary) { await deploy(everyone) }
                .dialogButton()
                .disabled(!some)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("review-deploy")
        }
    }

    // MARK: What it does

    private func load() async {
        do {
            let list = try await WaitingList.of(project)
            review = Review((list.services ?? []).filter { only == nil || $0.service.id == only }, named: (project.services ?? []).map(\.service))
            failure = nil
            // Gone from the list, so done: the same setting changed again is a new change.
            let listed = Set((review?.services ?? []).flatMap { part in part.changes.map { "\(part.id)|\($0.id)" } })
            leaving.formIntersection(listed)
        } catch is CancellationError {
        } catch { if review == nil { failure = error.said } else { problems = [error.said] } }
    }

    private func undo(_ undo: Review.Undo, of service: UUID) async throws {
        struct Body: Encodable, Sendable { let keys, paths: [String]? }
        try await project.client.send("POST", "/services/\(service.uuidString)/changes/discard", query: project.query,
                                      body: Body(keys: undo.keys.isEmpty ? nil : undo.keys, paths: undo.paths.isEmpty ? nil : undo.paths))
    }

    private func putBack(_ change: Review.Change, of service: UUID) {
        guard let undo = change.undo, Date.now.timeIntervalSince(pressed) > Motion.doubleClick else { return }
        pressed = .now
        let id = "\(service)|\(change.id)"
        problems = []
        withAnimation(.surface) { _ = leaving.insert(id) }
        Task {
            do {
                try await self.undo(undo, of: service)
                await settle()
            } catch {
                withAnimation(.surface) { _ = leaving.remove(id) }
                problems = [error.said]
            }
        }
    }

    private func discardAll(_ review: Review) async {
        problems = []
        var failed: [String] = []
        for part in review.undos {
            do { try await undo(part.undo, of: part.id) } catch { failed.append("\(part.name): \(error.said)") }
        }
        await settle()
        problems = failed
    }

    /// After something went back. Nothing left to review: it closes.
    private func settle() async {
        await load()
        await project.loadServices()
        if review?.count == 0 { dismiss() }
    }

    private func deploy(_ everyone: [Review.Part]) async {
        let chosen = everyone.map(\.id).filter { !out.contains($0) }
        guard !chosen.isEmpty, !working else { return }
        working = true
        defer { working = false }
        problems = []
        let words = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let result = await project.deployChanges(of: chosen, note: words.isEmpty ? nil : words)
        problems = result.problems
        if result.started { deployed() }
        if result.problems.isEmpty, result.started { dismiss() }
    }
}

/// One service, or what its services share: its name, who changed it and when, and the changes.
private struct ReviewPart: View {
    /// Absent where the dialog's own title says it, and who made the changes.
    let title: String?
    let changes: [Review.Change]
    let author: Review.Author?
    /// Whether it is deployed with the rest, where there is more than one.
    var choice: Binding<Bool>?
    var back: ((Review.Change) -> Void)?
    /// Keeps room for Put Back in every row, so that what they say ends in one line.
    var column = false
    /// Where they are edited.
    var leads: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var type

    init(title: String?, changes: [Review.Change], author: Review.Author?, choice: Binding<Bool>? = nil, back: ((Review.Change) -> Void)? = nil, column: Bool = false,
         leads: (() -> Void)? = nil) {
        self.title = title
        self.changes = changes
        self.author = author
        self.choice = choice
        self.back = back
        self.column = column
        self.leads = leads
    }

    var body: some View {
        let on = choice?.wrappedValue ?? true
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                let row = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 16))
                row {
                    head(title)
                    if let author { Text(author.words).type(.caption).foregroundStyle(.fgMuted).lineLimit(type.isAccessibilitySize ? 2 : 1).truncationMode(.tail).help(author.at.map { Format.dateTime($0) } ?? "")
                        .padding(.leading, type.isAccessibilitySize && choice != nil ? 30 : 0) }
                }
                .frame(minHeight: 36)
            }
            VStack(spacing: 0) {
                ForEach(changes) { change in
                    VStack(spacing: 0) {
                        if change.id != changes.first?.id { Hairline() }
                        ReviewRow(change: change, signed: change.by != author?.by, back: change.undo == nil ? nil : back.map { back in { back(change) } }, column: column)
                    }
                    .transition(.opacity)
                }
            }
            .padding(.leading, choice == nil ? 0 : 30)
            .opacity(on ? 1 : 0.4)
            .animation(.press, value: on)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title ?? "Changes")
    }

    @ViewBuilder
    private func head(_ title: String) -> some View {
        let name = Text(title).type(.lead, .semibold).foregroundStyle(.fg).lineLimit(1)
        if let choice {
            Button { choice.wrappedValue.toggle() } label: {
                HStack(spacing: 12) { CheckMark(on: choice.wrappedValue); name; Spacer(minLength: 0) }
                    .frame(minHeight: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Deploy \(title)")
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(choice.wrappedValue ? "On" : "Off")
            .sensoryFeedback(.selection, trigger: choice.wrappedValue)
        } else if let leads {
            Button(action: leads) {
                HStack(spacing: 4) { name; Icon(.chevronRight, size: 16).foregroundStyle(.fgSubtle); Spacer(minLength: 0) }.contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            name.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A change: its name, then what it was and will be. What does not fit beside the name goes under it.
private struct ReviewRow: View {
    let change: Review.Change
    let signed: Bool
    let back: (() -> Void)?
    let column: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 24) { name.lineLimit(1); Spacer(minLength: 0); says.lineLimit(1) }
                    VStack(alignment: .leading, spacing: 3) { name; says.lineLimit(1) }
                    VStack(alignment: .leading, spacing: 3) { name; long }
                }
                if signed, let by = change.by {
                    Text(Review.Author(by: by, at: change.at).words).type(.caption).foregroundStyle(.fgMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 11)
            if let back {
                IconButton(.undo2, "Put Back", size: 16, action: back).frame(width: 32).padding(.trailing, -8)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            } else if column {
                Color.clear.frame(width: 24, height: 1)
            }
        }
        .frame(minHeight: 44)
        .help(change.by.map { by in change.at.map { "\(by), \(Format.dateTime($0))" } ?? by } ?? "")
        .accessibilityElement(children: .contain)
    }

    private var name: some View {
        Text(change.name).type(change.variable ? .caption : .body, mono: change.variable).foregroundStyle(.fg).multilineTextAlignment(.leading)
    }

    @ViewBuilder
    private var long: some View {
        if case .values(let now, let next, let unset, let code, let lang) = change.say {
            ChangeValues(now: now, next: next, unset: unset, code: code, lang: lang, stacks: true)
        } else { says }
    }

    @ViewBuilder
    private var says: some View {
        switch change.say {
        case .word(let word): Text(word).type(.body).foregroundStyle(.fgMuted)
        case .values(let now, let next, let unset, let code, let lang): ChangeValues(now: now, next: next, unset: unset, code: code, lang: lang)
        }
    }
}

/// "1 → 3": what is there now, then what will be, each on lines of its own where it `stacks`.
struct ChangeValues: View {
    let now, next: String?
    /// What stands for one that is not set.
    let unset: String
    let code: Bool
    let lang: Syntax.Lang?
    var stacks = false
    /// Whether it is going to be so: what is not chosen stays quiet.
    var taken = true
    @Environment(\.ground) private var ground

    var body: some View {
        // The arrow stays with what it comes from.
        let was = value(now, .fgMuted) + AttributedString("\u{a0}→ ").inked(.fgSubtle, on: ground), will = value(next, taken ? .fg : .fgMuted)
        Group {
            if stacks { VStack(alignment: .leading, spacing: 1) { Text(was); Text(will) } } else { Text(was + will) }
        }
        .type(.body).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).unhyphenated()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(now ?? unset) to \(next ?? unset)")
    }

    private func value(_ value: String?, _ ink: Ink) -> AttributedString {
        guard let value else { return AttributedString(unset).inked(.fgMuted, on: ground) }
        var text = Syntax.coloured(value, lang ?? .text, on: ground, breaks: code).inOneLine.inked(ink, on: ground)
        text.font = .step(code ? .caption : .body, mono: code)
        return text
    }
}

/// The box of a row that can be chosen; the row around it is what is pressed.
private struct CheckMark: View {
    let on: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.borderStrong, lineWidth: 1.5).opacity(on ? 0 : 1)
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.accent).opacity(on ? 1 : 0)
            if on { Icon(.check, size: 12, stroke: 3).foregroundStyle(.accentFg) }
        }
        .frame(width: 18, height: 18)
        .animation(.press, value: on)
        .accessibilityHidden(true)
    }
}

/// Discard All at the left, away from the main action; on a phone under it.
private struct ReviewActions<Main: View>: View {
    let discards: Bool
    let notes: Bool
    let discard: () -> Void
    let addNote: () -> Void
    @ViewBuilder var main: Main
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if wide {
            HStack(spacing: 8) {
                if discards { Button("Discard All…", action: discard).buttonStyle(.pill(.ghost)).padding(.leading, -16) }
                Spacer(minLength: 0)
                if notes { Button("Add Note", action: addNote).buttonStyle(.pill(.ghost)) }
                main
            }
            .padding(.top, 24)
        } else {
            VStack(spacing: 10) {
                main.environment(\.fillsActions, true)
                let row = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                row {
                    if discards { Button("Discard All…", action: discard).buttonStyle(.pill(.secondary, .tall, fill: true)) }
                    if notes { Button("Add Note", action: addNote).buttonStyle(.pill(.secondary, .tall, fill: true)) }
                }
            }
            .padding(.top, 24)
        }
    }
}

/// The shape of what comes, once it takes long enough to be noticed.
private struct ReviewWaiting: View {
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Skeleton(width: 120, height: 16)
            ForEach(0..<2, id: \.self) { i in
                HStack { Skeleton(width: i == 0 ? 160 : 120); Spacer(); Skeleton(width: 72) }
            }
        }
        .opacity(shown ? 1 : 0)
        .task {
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.press) { shown = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

/// What did not work, said where it was tried.
struct ProblemLines: View {
    let says: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(says, id: \.self) { Text($0).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Change sets in words: a setting's path as Settings names it, and its values as a person reads
/// them (web/src/lib/changes.ts).
enum ChangeWords {
    static let parts = ["database": "Extensions loaded at start", "backup": "Point-in-time recovery"]

    private static let labels = [
        "volume": "Volume", "source.type": "Source", "source.repo": "Repository", "source.branch": "Branch", "source.rootDir": "Root directory",
        "source.watchPaths": "Watch paths", "source.autoDeploy": "Deploy on push", "source.waitForCI": "Wait for checks", "source.image": "Image",
        "source.request.url": "URL", "source.request.method": "Method", "source.request.headers": "Headers", "source.request.body": "Body",
        "source.request.retries": "Retries", "source.request.timeoutSeconds": "Timeout",
        "source.runtime": "Runtime", "source.runtimeVersion": "Runtime version", "source.mode": "Runs", "source.bundle": "Code",
        "build.builder": "Builder", "build.dockerfilePath": "Dockerfile path", "build.buildCommand": "Build command",
        "build.staticDir": "Directory to serve", "build.spaFallback": "Single-page app", "build.buildServer": "Build on a build server",
        "deploy.startCommand": "Start command", "deploy.user": "User", "deploy.workingDir": "Working directory", "deploy.shmSizeMB": "Shared memory",
        "deploy.preDeployCommand": "Pre-deploy command", "deploy.healthcheckPath": "Health check path", "deploy.healthcheckTimeout": "Health check timeout",
        "deploy.healthcheckCommand": "Health check command", "deploy.liveness": "Keep checking", "deploy.restartPolicy": "Restart policy",
        "deploy.maxRestarts": "Maximum restarts", "deploy.replicas": "Replicas", "deploy.cronSchedule": "Cron schedule",
        "deploy.resources.cpus": "CPU limit", "deploy.resources.memoryMB": "Memory limit", "deploy.drainSeconds": "Draining", "deploy.overlapSeconds": "Overlap",
        "deploy.pageCheck": "Check pages before going live", "networking.port": "Port", "networking.aliases": "Private names",
        "deploy.scale.minInstances": "Scale to zero", "deploy.scale.maxInstances": "At most", "deploy.scale.concurrency": "Requests per instance",
        "deploy.scale.pauseAfterSeconds": "Pause after", "deploy.scale.stopAfterSeconds": "Stop after", "deploy.scale.timeoutSeconds": "Request timeout",
    ]

    private static let units = [
        "deploy.shmSizeMB": " MB", "deploy.resources.memoryMB": " MB", "deploy.resources.cpus": " vCPU", "deploy.healthcheckTimeout": " s",
        "deploy.drainSeconds": " s", "deploy.overlapSeconds": " s", "deploy.scale.pauseAfterSeconds": " s", "deploy.scale.stopAfterSeconds": " s",
        "deploy.scale.timeoutSeconds": " s", "source.request.timeoutSeconds": " s",
    ]

    /// Commands, paths, images and what a request sends: read character by character.
    static let code: Set = ["source.rootDir", "source.watchPaths", "source.image", "build.dockerfilePath", "build.buildCommand", "build.staticDir",
                            "deploy.startCommand", "deploy.workingDir", "deploy.preDeployCommand", "deploy.healthcheckPath", "deploy.healthcheckCommand", "deploy.cronSchedule",
                            "source.request.url", "source.request.headers", "source.request.body"]

    /// The language a setting is coloured in, if it has one.
    static func lang(_ path: String) -> Syntax.Lang? {
        switch path {
        case "build.buildCommand", "deploy.startCommand", "deploy.preDeployCommand", "deploy.healthcheckCommand": .shell
        case "source.request.url", "source.request.body": .value
        case "source.request.headers": .headerList
        default: nil
        }
    }

    /// The server sends an unset one as null, which for them means off.
    private static let switches: Set = ["source.autoDeploy", "source.waitForCI", "build.spaFallback", "build.buildServer", "deploy.liveness"]

    /// What a choice is called where it is set. Where leaving it alone is a choice too, that has a name.
    private static let choices = [
        "source.type": ["repo": "Repository", "image": "Image", "code": "Code", "http": "Request"],
        "source.mode": ["": "On requests", "http": "On requests", "worker": "Always"],
        "build.builder": ["": "Automatic", "railpack": "Railpack", "dockerfile": "Dockerfile", "static": "Static files"],
        "deploy.restartPolicy": ["on-failure": "On failure", "always": "Always", "never": "Never"],
    ]

    /// What Servera does with a setting that is left alone, in the words its empty field has.
    private static let leftAlone = [
        "source.branch": "Default branch", "source.rootDir": "/", "build.builder": "Automatic", "build.dockerfilePath": "Dockerfile",
        "build.buildCommand": "Automatic", "build.staticDir": "Automatic", "deploy.startCommand": "Automatic", "deploy.user": "Automatic",
        "deploy.workingDir": "Automatic", "deploy.shmSizeMB": "64 MB", "deploy.preDeployCommand": "None", "deploy.healthcheckPath": "None",
        "deploy.healthcheckCommand": "None", "deploy.restartPolicy": "On failure", "deploy.maxRestarts": "10", "deploy.replicas": "1",
        "deploy.cronSchedule": "None", "deploy.resources.cpus": "No limit", "deploy.resources.memoryMB": "No limit", "deploy.drainSeconds": "10 s",
        "networking.port": "Automatic", "source.request.method": "GET", "source.request.headers": "None", "source.request.body": "None",
        "source.request.retries": "0", "source.request.timeoutSeconds": "30 s",
    ]

    /// What a setting without a value comes to: "No limit", "1", or "Not set" where that is all there is to say.
    static func unset(_ path: String) -> String { leftAlone[path] ?? "Not set" }

    /// A setting's name; one Servera does not know yet reads as its path.
    static func label(_ path: String) -> String { labels[path] ?? path }

    /// The most that is said of what a request sends: a body can be as long as a file.
    private static let most = 300
    /// What is said before the first difference.
    private static let lead = 20

    /// A request's value as long as it can be read among others. Beside another one it begins shortly before they differ.
    static func brief(_ path: String, _ value: String, beside other: String = "") -> String {
        guard path.hasPrefix("source.request."), max(value.count, other.count) > most else { return value }
        let differs = value.isEmpty || other.isEmpty || value == other ? 0 : zip(value, other).prefix { $0 == $1 }.count
        let from = differs < most / 2 ? 0 : differs - lead
        return "\(from > 0 ? "…" : "")\(value.dropFirst(from).prefix(most))\(from + most < value.count ? "…" : "")"
    }

    /// A setting's value in words; nil when it is not set.
    static func value(_ path: String, _ value: JSONValue?) -> String? { inWords(path, value).map { brief(path, $0) } }

    /// What it was and what it is, where one stands beside the other.
    static func values(_ path: String, _ from: JSONValue?, _ to: JSONValue?) -> (was: String?, now: String?) {
        let (was, now) = (inWords(path, from), inWords(path, to))
        return (was.map { brief(path, $0, beside: now ?? "") }, now.map { brief(path, $0, beside: was ?? "") })
    }

    private static func inWords(_ path: String, _ value: JSONValue?) -> String? {
        // On when it is not set (ADR 0105).
        if path == "deploy.pageCheck" { return value == .bool(false) ? "off" : "on" }
        if let choice = choices[path]?[value?.string ?? ""] { return choice }
        if let size = value?.double, units[path] == " MB" { return Format.megabytes(size) }
        // Without a number of instances that always run it does not scale at all: that is the switch.
        if path == "deploy.scale.minInstances" { return value?.double.map { $0 == 0 ? "on" : "\(Int($0)) always running" } ?? "off" }
        if switches.contains(path) { return value == .bool(true) ? "on" : "off" }
        func plain(_ n: Double) -> String { n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n) }
        switch value {
        case nil, .null, .string(""): return nil
        case .bool(let on): return on ? "on" : "off"
        case .number(let n): return plain(n) + (units[path] ?? "")
        case .string(let text): return text
        case .array(let items):
            let words = items.map { item in
                switch item {
                case .string(let text): text
                case .number(let n): plain(n)
                default: item.prettyPrinted
                }
            }
            if words.isEmpty { return nil }
            // A program and its arguments (ADR 0132) are the line they would be typed as.
            return path == "deploy.startCommand" ? StartCommand.written(words) : words.joined(separator: ", ")
        case .object: return value?.prettyPrinted
        }
    }
}
