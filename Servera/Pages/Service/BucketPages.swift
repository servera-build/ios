import SwiftUI

/// GET /services/{id}/bucket: a bucket's address, its keys, how much is in it, and its backup.
struct BucketInfo: Decodable, Sendable, Equatable {
    /// Its copy in another storage, made every hour.
    struct Backup: Decodable, Sendable, Equatable {
        /// Whether backups have a place at all; a server that does not say so leaves it out.
        let offsite: Bool?
        let mirroredAt: Date?
        let mirrorError: String?
        let mirroredObjects: Int?
        let restoreState: String?
        let restoreDetail: String?
        /// Why the last one failed, in words, where the server knows them.
        let reason: String?

        var elsewhere: Bool { offsite ?? (mirroredAt != nil || mirrorError?.isEmpty == false) }
        var kept: Int { mirroredObjects ?? 0 }
    }

    let bucket: String
    let endpoint: String
    /// Where the services here reach it inside their private network; a server that does not know it leaves it out.
    var privateEndpoint: String?
    let region: String
    let accessKeyId: String?
    let secretAccessKey: String?
    /// Left out when the storage does not answer.
    let objects: Int?
    let sizeBytes: Double?
    /// The storage no longer has it, as after its disk was lost.
    let gone: Bool?
    /// Whether pages in a browser may use it; left out when it has a rule that was not set here.
    var cors: Bool?
    let backup: Backup?

    typealias Fact = (name: String, key: String, text: String)

    /// What an S3 client asks for: as it is, or as the variables of a service here say it.
    func facts(of name: String, references: Bool) -> [Fact] {
        // The private one leads nowhere outside a service's private network, so it is no value for a client elsewhere.
        [("Endpoint", "ENDPOINT", endpoint), ("Private endpoint", "PRIVATE_ENDPOINT", references ? privateEndpoint ?? "" : ""),
         ("Bucket", "BUCKET", bucket), ("Region", "REGION", region),
         ("Access key ID", "ACCESS_KEY_ID", accessKeyId ?? ""), ("Secret access key", "SECRET_ACCESS_KEY", secretAccessKey ?? "")]
            .filter { !$0.2.isEmpty }
            .map { ($0.0, $0.1, references ? "${{\(name).\($0.1)}}" : $0.2) }
    }

    /// To paste into the variables of a service here, or into a .env file anywhere else.
    static func lines(_ facts: [Fact]) -> String {
        (facts.filter { $0.key != "PRIVATE_ENDPOINT" }.map { "S3_\($0.key)=\($0.text)" } + ["S3_FORCE_PATH_STYLE=true"]).joined(separator: "\n")
    }

    /// Nothing is in it while its backup has something: lost, or emptied on purpose.
    var emptied: Bool { objects == 0 && (backup?.kept ?? 0) > 0 }
    /// The backup would lose something if the bucket were backed up as it is: its restore broke off.
    var unfinished: Bool { !emptied && backup?.restoreState == "failed" && (backup?.kept ?? 0) > 0 }

    /// How soon to ask again. `failed`: the last answer was none, or that it is not created.
    static func pause(_ info: BucketInfo?, failed: Bool) -> Duration {
        if info?.backup?.restoreState == "running" { return .seconds(2) }
        // Not there, or nobody can say: that ends at any moment.
        return failed || info.map { $0.objects == nil } == true ? .seconds(3) : .seconds(60)
    }

    /// Whether it is on its way: until the storage has it, or until that failed.
    static func creating(asking: Bool, asked: Bool, _ state: ServiceState) -> Bool { asking || state.doing != nil || (asked && state.is != "down") }
}

/// A bucket as the server knows it, for its pages.
@MainActor
@Observable
private final class BucketModel {
    var info: BucketInfo?
    private(set) var missing = false
    private(set) var failure: String?
    /// It is being asked for, and has been.
    private(set) var asking = false
    private(set) var asked = false
    @ObservationIgnored private var failed = false
    @ObservationIgnored let project: ProjectModel
    @ObservationIgnored let id: UUID

    init(_ project: ProjectModel, _ item: CanvasService) {
        self.project = project
        id = item.id
    }

    var path: String { "/services/\(id.uuidString)/bucket" }

    func load() async {
        do {
            info = try await project.client.get(path, query: project.query)
            missing = false
            failed = false
            failure = nil
        } catch let error as APIError where error.status == 404 {
            missing = true
            failed = true
            failure = nil
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
            if info == nil { failure = error.localizedDescription }
        }
    }

    /// Asked often while something is under way.
    func follow() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(for: BucketInfo.pause(info, failed: failed))
        }
    }

    func creating(_ item: CanvasService) -> Bool { BucketInfo.creating(asking: asking, asked: asked, item.condition) }

    /// The bucket is there a moment after its deployment is asked for.
    func create(_ toasts: Toasts) {
        guard !asking else { return }
        asking = true
        Task {
            do {
                let _: Deployment = try await project.client.call("POST", "/services/\(id.uuidString)/deployments", query: project.query)
                // Its state is the one before this until it is read again.
                await project.loadServices()
                asked = true
            } catch { toasts.fail(error) }
            asking = false
        }
    }

    func restore() async throws {
        try await project.client.post(path + "/restore", query: project.query)
        await load()
    }
}

/// What a bucket shows first: how much is in it, with the way to use it, and its backup.
struct BucketOverviewPage: View {
    let project: ProjectModel
    let item: CanvasService
    @State private var bucket: BucketModel

    init(project: ProjectModel, item: CanvasService) {
        self.project = project
        self.item = item
        _bucket = State(initialValue: BucketModel(project, item))
    }

    var body: some View {
        Page {
            if bucket.missing {
                BucketMissing(bucket: bucket, item: item)
            } else if let info = bucket.info {
                Groups {
                    if info.gone == true {
                        BucketLost(bucket: bucket, item: item, info: info)
                    } else {
                        BucketHead(project: project, item: item, info: info)
                        if let backup = info.backup { BucketBackup(bucket: bucket, name: item.service.name, info: info, backup: backup) }
                    }
                }
            } else if let failure = bucket.failure {
                PageError(failure, retry: bucket.load)
            } else {
                Groups {
                    BucketState(project: project, item: item, tone: .neutral) {}
                    Pane { Row("Backup", trail: { Skeleton(width: 80) }) }
                }
                .accessibilityLabel("Loading")
            }
        }
        .task(id: item.deployment?.status) { await bucket.follow() }
    }
}

/// How it is in one word, large, with what can be done about it. Without a word it is on its way.
private struct BucketState<Action: View>: View {
    let project: ProjectModel
    let item: CanvasService
    let tone: Tone
    var busy = false
    var word: String?
    var aside: String?
    @ViewBuilder var action: Action

    var body: some View {
        StateHead(tone: tone, busy: busy) {
            if let word { Text(word).type(.heading, .semibold).foregroundStyle(.fg) } else { Skeleton(width: 112, height: 24) }
        } aside: {
            if let aside { Text(aside).type(.lead).monospacedDigit().foregroundStyle(.fgMuted) }
        } actions: {
            HStack(spacing: 8) {
                action
                ServiceMore(project: project, item: item)
            }
        }
    }
}

private struct BucketHead: View {
    let project: ProjectModel
    let item: CanvasService
    let info: BucketInfo
    @State private var connects = false

    var body: some View {
        let objects = info.objects, unknown = Words.service("unknown")
        BucketState(project: project, item: item, tone: objects == nil ? unknown.tone : .success, word: objects.map { $0 > 0 ? Format.bytes(info.sizeBytes) : "Empty" } ?? unknown.label,
                    aside: objects.map { $0 > 0 ? Format.plural($0, "object") : nil } ?? "The storage does not answer") {
            // With nothing in it, this is the first thing to do; unless what was in it should come back.
            Button("Connect") { connects = true }.buttonStyle(.pill(objects == 0 && !info.emptied ? .primary : .secondary))
        }
        .dialog(isPresented: $connects, size: .large) { BucketConnection(name: item.service.name, info: info) }
    }
}

/// Not in this environment yet.
private struct BucketMissing: View {
    let bucket: BucketModel
    let item: CanvasService
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let creating = bucket.creating(item), failed = !creating && item.condition.is == "down"
        BucketState(project: bucket.project, item: item, tone: creating ? .warning : failed ? .danger : .neutral, busy: creating, word: creating ? "Creating" : "Not created",
                    aside: failed ? item.deployment?.statusDetail.flatMap { $0.isEmpty ? nil : $0 } : nil) {
            if session.canDeploy, !creating {
                Button("Create Bucket") { bucket.create(toasts) }.buttonStyle(.pill(.primary))
            }
        }
        .animation(.surface, value: creating)
    }
}

/// Its storage was lost, and it with it: its backup, if there is one, brings it back.
private struct BucketLost: View {
    let bucket: BucketModel
    let item: CanvasService
    let info: BucketInfo
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let kept = info.backup?.kept ?? 0, creating = bucket.creating(item)
        Groups {
            BucketState(project: bucket.project, item: item, tone: .danger, word: Words.service("down").label) {}
            VStack(alignment: .leading, spacing: 16) {
                Text(kept > 0 ? "The storage no longer has this bucket. Its backup, made \(Format.ago(info.backup?.mirroredAt)), has \(Format.plural(kept, "object"))."
                    : "The storage no longer has this bucket, and there is no backup of it.")
                    .type(.lead).lineSpacing(3).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true)
                if kept > 0 {
                    if session.isWorkspaceAdmin { WorkButton("Restore", .primary) { try await bucket.restore() } }
                } else if session.canDeploy {
                    Button { bucket.create(toasts) } label: {
                        HStack(spacing: 8) {
                            if creating { Spinner(size: 16) }
                            Text("Create Again")
                        }
                    }
                    .buttonStyle(.pill(.primary)).environment(\.isWorking, creating).disabled(creating)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onPane()
        }
    }
}

/// What any S3 client asks for, ready to copy: as it is, or as the variables of a service here say it.
private struct BucketConnection: View {
    let name: String
    let info: BucketInfo
    @State private var references = false
    @State private var shown = false

    var body: some View {
        // The keys are for those who may deploy, and so are references: only they write variables.
        let mine = info.secretAccessKey?.isEmpty == false
        DialogFrame("Connect to \(name)") {
            VStack(alignment: .leading, spacing: 12) {
                if mine {
                    HStack(spacing: 12) {
                        Segmented("As", selection: $references, options: [(false, "Values"), (true, "References")]).fixedSize()
                        Spacer(minLength: 0)
                        WorkButton("Copy All", .secondary, .small, done: "Copied") { Clipboard.copy(lines) }
                    }
                }
                VStack(spacing: 0) {
                    ForEach(facts, id: \.key) { fact in
                        let secret = fact.key == "SECRET_ACCESS_KEY" && !references
                        FactLine(fact.name, copies: fact.text, shown: secret && !shown ? DatabaseWay.dots : fact.text, column: 128) {
                            if secret { IconButton(shown ? .eyeOff : .eye, shown ? "Hide" : "Show", size: 16) { shown.toggle() } }
                        }
                        Hairline()
                    }
                    FactLine("URL style", says: "Path", column: 128)
                }
            }
        }
    }

    private var facts: [BucketInfo.Fact] { info.facts(of: name, references: references) }
    private var lines: String { BucketInfo.lines(facts) }
}

/// Its copy in another storage: when it was made, and what can be done with it.
private struct BucketBackup: View {
    let bucket: BucketModel
    let name: String
    let info: BucketInfo
    let backup: BucketInfo.Backup
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(Route.self) private var route
    @State private var restores = false
    @State private var loses = false
    @State private var running = false
    @State private var failure: String?

    private enum Mend { case backup, restore }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { time in
            let words = words(time.date)
            Pane {
                if !backup.elsewhere, session.isAdmin, words.problem == nil {
                    Row("Backup", value: words.value) { route.open(settings: .backups) }
                } else {
                    Row("Backup", note: words.problem, tone: .danger, value: words.busy ? nil : words.value) { trail(doing: words.busy ? words.value : nil, mend: words.mend) }
                    .help(words.answer ?? backup.mirroredAt.map { "\(Format.dateTime($0)), \(Format.plural(backup.kept, "object"))" } ?? "")
                }
            }
        }
        // One that ends while someone looks says so; one that failed stays in the row.
        .onChange(of: backup.restoreState) { before, now in
            if before == "running", now == "succeeded" { toasts.show(backup.restoreDetail.flatMap { $0.isEmpty ? nil : $0 } ?? "Restored") }
        }
        .confirm("Restore \(name) from Its Backup?", isPresented: $restores,
                 text: "It was made \(Format.ago(backup.mirroredAt)) and has \(Format.plural(backup.kept, "object"))." + (info.emptied ? "" : " What has the same name in the bucket is replaced; everything else stays."),
                 action: "Restore", danger: !info.emptied) { try await bucket.restore() }
        .confirm(info.unfinished ? "Back Up \(name) as It Is?" : "Empty the Backup of \(name) Too?", isPresented: $loses,
                 text: info.unfinished ? "Its restore did not finish. What is missing from the bucket leaves the backup too, and cannot be restored after this."
                    : "The bucket is empty. Its backup still has \(Format.plural(backup.kept, "object")), which cannot be restored after this.",
                 action: info.unfinished ? "Back Up" : "Empty Backup") { await run(asIs: true) }
    }

    @ViewBuilder
    private func trail(doing: String?, mend: Mend?) -> some View {
        if let doing {
            HStack(spacing: 8) {
                Spinner(size: 16)
                Text(doing).type(.body).foregroundStyle(.fgMuted)
            }
        } else if session.isWorkspaceAdmin, backup.elsewhere {
            HStack(spacing: 8) {
                if let mend {
                    Button(mend == .restore ? "Restore…" : "Try Again") { if mend == .restore { restores = true } else { Task { await run() } } }
                        .buttonStyle(.pill(.secondary, .small))
                }
                let would = info.emptied || info.unfinished, back = mend != .restore && backup.kept > 0
                if would || mend != .backup || back {
                    RowMenu("Backup") {
                        if would {
                            Button(info.emptied ? "Empty Backup…" : "Back Up as It Is…", role: .destructive) { loses = true }
                        } else if mend != .backup {
                            Button("Back Up Now") { Task { await run() } }
                        }
                        if back { Button("Restore…") { restores = true } }
                    }
                }
            }
        }
    }

    /// What its row says. `answer` is what was answered, word for word, where the problem says it in fewer.
    private func words(_ now: Date) -> (value: String?, busy: Bool, problem: String?, answer: String?, mend: Mend?) {
        func text(_ s: String?) -> String? { s.flatMap { $0.isEmpty ? nil : $0 } }
        if backup.restoreState == "running" { return ("Restoring…", true, nil, nil, nil) }
        if running { return ("Backing up…", true, nil, nil, nil) }
        if backup.restoreState == "failed" {
            // "The restore stopped after 12 objects: <what was answered>"
            let detail = text(backup.restoreDetail) ?? "The restore failed"
            let halves = detail.split(separator: ": ", maxSplits: 1).map(String.init)
            return (nil, false, halves.count > 1 ? "\(halves[0]): \(text(backup.reason) ?? setPlainError(halves[1]))" : detail, detail, .restore)
        }
        if !backup.elsewhere, failure == nil { return ("None", false, nil, nil, nil) }
        if let error = text(backup.mirrorError) {
            if info.emptied { return (nil, false, "The bucket is empty, but its backup has \(Format.plural(backup.kept, "object"))", nil, .restore) }
            return (nil, false, "Not backed up\(behind(now)): \(text(backup.reason) ?? setPlainError(error))", error, .backup)
        }
        if let failure { return (nil, false, "Not backed up: \(setPlainError(failure))", failure, .backup) }
        return (backup.mirroredAt.map { Format.ago($0, now: now) } ?? "Within the hour", false, nil, nil, nil)
    }

    /// " for 3 hr", " since yesterday", " yet": how long it has not been backed up, when that is longer than a moment.
    private func behind(_ now: Date) -> String {
        guard let at = backup.mirroredAt else { return " yet" }
        let ago = Format.ago(at, now: now)
        return ago == "just now" ? "" : ago.hasSuffix(" ago") ? " for \(ago.dropLast(4))" : " since \(ago)"
    }

    /// `asIs`: also when the backup loses what the bucket no longer has.
    private func run(asIs: Bool = false) async {
        guard !running else { return }
        withAnimation(.surface) { running = true }
        do {
            try await bucket.project.client.post(bucket.path + "/mirror", query: bucket.project.query.merging(asIs ? ["asIs": "true"] : [:]) { $1 })
            failure = nil
        } catch { failure = error.localizedDescription }
        await bucket.load()
        withAnimation(.surface) { running = false }
    }
}

/// What a bucket is called, who may use it, and its end.
struct BucketSettingsPage: View {
    let project: ProjectModel
    let item: CanvasService
    @State private var bucket: BucketModel
    @State private var name: String
    @State private var saved = false
    @State private var asks = false
    /// Why its keys were not reset.
    @State private var refused: String?
    @FocusState private var naming: Bool
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(Route.self) private var route

    init(project: ProjectModel, item: CanvasService) {
        self.project = project
        self.item = item
        _bucket = State(initialValue: BucketModel(project, item))
        _name = State(initialValue: item.service.name)
    }

    var body: some View {
        Page {
            Groups {
                Pane {
                    if session.canDeploy {
                        Row("Name", stacks: true) {
                            Field("Name", text: $name, submit: rename).focused($naming).frame(maxWidth: 320)
                                .onChange(of: name) { if name.count > 64 { name = String(name.prefix(64)) } }
                                .onKeyPress(.escape) {
                                    guard name != item.service.name else { return .ignored }
                                    name = item.service.name
                                    return .handled
                                }
                                #if os(macOS)
                                .onExitCommand { name = item.service.name }
                                #endif
                                .overlay(alignment: .trailing) { if saved { DrawnCheck(size: 16).foregroundStyle(.success).padding(.trailing, 14).allowsHitTesting(false) } }
                        }
                    } else {
                        Row("Name", value: item.service.name)
                    }
                    if !bucket.missing, bucket.info?.gone != true { access }
                    if session.isWorkspaceAdmin, !bucket.missing, bucket.info?.gone != true {
                        Row("Keys", note: refused, tone: .danger) { Button("Reset…") { asks = true }.buttonStyle(.pill(.secondary, .small)) }
                    }
                }
                if session.isWorkspaceAdmin {
                    Pane {
                        ActionRow("Delete Bucket…", danger: true) { route.asking = ServiceQuestion(kind: .delete, project: project.id, service: item.id) }
                    }
                }
            }
        }
        .task(id: item.id) { await bucket.follow() }
        .onChange(of: naming) { if !naming { rename() } }
        .onChange(of: item.service.name) { if !naming { name = item.service.name } }
        .confirm("Reset the Keys of \(item.service.name)?", isPresented: $asks,
                 text: "The keys it has now stop working at once. The services here that use it are deployed again with the new ones; anything elsewhere needs them from you.",
                 action: "Reset") {
            struct Answer: Decodable, Sendable { let redeployed: [String]? }
            let answer: Answer
            do { answer = try await project.client.call("POST", bucket.path + "/credentials", query: project.query) } catch {
                refused = error.localizedDescription
                return
            }
            refused = nil
            await bucket.load()
            let names = answer.redeployed ?? []
            toasts.show(names.isEmpty ? "The bucket has new keys" : "The bucket has new keys. Deploying \(RestoredUsers.who(names)) with them")
        }
    }

    /// A rule that someone set with an S3 client stays theirs. A server that does not say whose it is
    /// leaves it out for one that was never set.
    @ViewBuilder
    private var access: some View {
        let title = "Browser access (CORS)", info = bucket.info, on = info?.cors ?? item.config?.bucket?.cors
        let theirs = on == nil && info?.objects != nil && info?.backup?.offsite != nil
        if on == nil, info == nil, bucket.failure == nil {
            Row(title) { Skeleton(width: 44) }
        } else if theirs {
            Row(title, value: "Your own rule")
        } else if on == nil, info?.objects == nil {
            Row(title, value: "Cannot check")
        } else if session.canDeploy {
            SwitchRow(title, isOn: Binding(get: { on == true }, set: allow))
                .help("Pages on any site may use signed links to it. Every request still needs its signature.")
        } else {
            Row(title, value: on == true ? "On" : "Off")
        }
    }

    private func rename() {
        let typed = name.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty, typed != item.service.name else { name = item.service.name; return }
        Task {
            do {
                try await project.client.patch("/services/\(item.id.uuidString)", body: ["name": typed])
                await project.loadServices()
                withAnimation(.surface) { saved = true }
                try? await Task.sleep(for: .seconds(1.8))
                withAnimation(.surface) { saved = false }
            } catch { toasts.fail(error) }
        }
    }

    private func allow(_ on: Bool) {
        let before = bucket.info?.cors
        bucket.info?.cors = on
        Task {
            do { try await project.client.send("PUT", bucket.path + "/cors", query: project.query, body: ["cors": on]) } catch {
                bucket.info?.cors = before
                toasts.fail(error)
            }
        }
    }
}
