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

        var elsewhere: Bool { offsite ?? (mirroredAt != nil || mirrorError?.isEmpty == false) }
        var kept: Int { mirroredObjects ?? 0 }
    }

    let bucket: String
    let endpoint: String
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

    /// Nothing is in it while its backup has something: lost, or emptied on purpose.
    var emptied: Bool { objects == 0 && (backup?.kept ?? 0) > 0 }
}

/// A bucket as the server knows it, for its pages.
@MainActor
@Observable
private final class BucketModel {
    var info: BucketInfo?
    private(set) var missing = false
    private(set) var failure: String?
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
            failure = nil
        } catch let error as APIError where error.status == 404 {
            missing = true
            failure = nil
        } catch { if !Task.isCancelled, info == nil { failure = error.localizedDescription } }
    }

    /// Asked often while something is under way.
    func follow() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(for: .seconds(info?.backup?.restoreState == "running" ? 2 : missing || failure != nil ? 3 : 60))
        }
    }

    /// The bucket is there a moment after its deployment is asked for.
    func create() async throws {
        let _: Deployment = try await project.client.call("POST", "/services/\(id.uuidString)/deployments", query: project.query)
        for _ in 0..<20 where missing || info?.gone == true {
            await load()
            try await Task.sleep(for: .seconds(1))
        }
        await project.loadServices()
    }

    func restore() async throws {
        try await project.client.post(path + "/restore", query: project.query)
        await load()
    }
}

/// What a bucket shows first: how much is in it, how to reach it, and its backup.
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
                BucketMissing(bucket: bucket)
            } else {
                Loaded(bucket.info, failure: bucket.failure, rows: 5, retry: bucket.load) { info in
                    Groups {
                        if info.gone == true {
                            BucketLost(bucket: bucket, info: info)
                        } else {
                            BucketHead(name: item.service.name, info: info)
                            Pane {
                                BucketFact(title: "Endpoint", value: info.endpoint)
                                BucketFact(title: "Bucket", value: info.bucket)
                                BucketFact(title: "Region", value: info.region)
                                if let key = info.accessKeyId, !key.isEmpty { BucketFact(title: "Access key ID", value: key) }
                                if let secret = info.secretAccessKey, !secret.isEmpty { BucketFact(title: "Secret access key", value: secret, secret: true) }
                            }
                            if let backup = info.backup { BucketBackup(bucket: bucket, name: item.service.name, info: info, backup: backup) }
                        }
                    }
                }
            }
        }
        .task(id: item.deployment?.status) { await bucket.follow() }
    }
}

/// How it is in one word, large, with what can be done about it.
private struct BucketState<Action: View>: View {
    let tone: Tone
    var busy = false
    let word: String
    var aside: String?
    @ViewBuilder var action: Action

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                title.lineLimit(1)
                Spacer(minLength: 16)
                action
            }
            VStack(alignment: .leading, spacing: 16) {
                title
                action
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: Size.button)
    }

    private var title: some View {
        HStack(spacing: 14) {
            Dot(tone, busy: busy, size: 12)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(word).type(.heading, .semibold).foregroundStyle(.fg)
                if let aside { Text(aside).type(.lead).monospacedDigit().foregroundStyle(.fgMuted) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("service-state")
    }
}

private struct BucketHead: View {
    let name: String
    let info: BucketInfo
    @State private var connects = false

    var body: some View {
        let objects = info.objects
        BucketState(tone: objects == nil ? .neutral : .success, word: objects.map { $0 > 0 ? Format.bytes(info.sizeBytes) : "Empty" } ?? "Unknown",
                    aside: objects.map { $0 > 0 ? Format.plural($0, "object") : nil } ?? "The storage does not answer") {
            if info.secretAccessKey?.isEmpty == false {
                // With nothing in it, this is the first thing to do.
                Button("Connect") { connects = true }.buttonStyle(.pill(objects == 0 ? .primary : .secondary))
            }
        }
        .dialog(isPresented: $connects, size: .large) { BucketLines(name: name, info: info) }
    }
}

/// Not in this environment yet.
private struct BucketMissing: View {
    let bucket: BucketModel
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @State private var creating = false

    var body: some View {
        BucketState(tone: creating ? .warning : .neutral, busy: creating, word: creating ? "Creating" : "Not created yet") {
            if session.canDeploy, !creating {
                Button("Create Bucket") {
                    creating = true
                    Task {
                        do { try await bucket.create() } catch { toasts.fail(error) }
                        creating = false
                    }
                }
                .buttonStyle(.pill(.primary))
            }
        }
        .animation(.surface, value: creating)
    }
}

/// Its storage was lost, and it with it: its backup, if there is one, brings it back.
private struct BucketLost: View {
    let bucket: BucketModel
    let info: BucketInfo
    @Environment(Session.self) private var session

    var body: some View {
        let kept = info.backup?.kept ?? 0
        Groups {
            BucketState(tone: .danger, word: "Down") {}
            VStack(alignment: .leading, spacing: 16) {
                Text(kept > 0 ? "The storage no longer has this bucket. Its backup from \(Format.ago(info.backup?.mirroredAt)) has \(Format.plural(kept, "object"))."
                    : "The storage no longer has this bucket, and there is no backup of it.")
                    .type(.lead).lineSpacing(3).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true)
                if kept > 0 {
                    if session.isWorkspaceAdmin { WorkButton("Restore", .primary) { try await bucket.restore() } }
                } else if session.canDeploy {
                    WorkButton("Create It Again", .primary) { try await bucket.create() }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onPane()
        }
    }
}

/// A value by its name, to copy; a secret one to look at first.
private struct BucketFact: View {
    let title: String
    let value: String
    var secret = false
    @State private var shown = false
    @Environment(\.isWide) private var wide

    var body: some View {
        HStack(spacing: 0) {
            if wide {
                Text(title).type(.body, .medium).foregroundStyle(.fg)
                Spacer(minLength: 16)
                words.multilineTextAlignment(.trailing)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).type(.caption).foregroundStyle(.fgMuted)
                    words
                }
                Spacer(minLength: 12)
            }
            if secret { IconButton(shown ? .eyeOff : .eye, shown ? "Hide" : "Show", size: 16) { shown.toggle() } }
            CopyButton(value, label: "Copy \(title)")
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .frame(minHeight: wide ? Size.row : 60)
    }

    private var words: some View {
        Text(secret && !shown ? "••••••••" : value).type(wide ? .caption : .body, mono: true).foregroundStyle(wide ? .fgMuted : .fg)
            // A secret of 64 characters is two even lines.
            .frame(maxWidth: !wide ? .infinity : secret ? 260 : 440, alignment: wide ? .trailing : .leading)
            .textSelection(.enabled)
            .padding(.trailing, wide ? 4 : 0)
    }
}

/// The same as lines to paste: into the variables of a service here, or into a file anywhere else.
private struct BucketLines: View {
    let name: String
    let info: BucketInfo
    @State private var file = false

    var body: some View {
        DialogFrame("Connect to \(name)") {
            VStack(alignment: .leading, spacing: 16) {
                Segmented("Where", selection: $file, options: [(false, "Service Variables"), (true, ".env File")]).fixedSize()
                CodeBlock(lines(secret: "••••••••"), copies: lines(secret: info.secretAccessKey ?? ""))
            }
        }
    }

    private func lines(secret: String) -> String {
        let values = [("ENDPOINT", info.endpoint), ("REGION", info.region), ("BUCKET", info.bucket), ("ACCESS_KEY_ID", info.accessKeyId ?? ""), ("SECRET_ACCESS_KEY", secret)]
        return (values.map { "S3_\($0.0)=" + (file ? $0.1 : "${{\(name).\($0.0)}}") } + ["S3_FORCE_PATH_STYLE=true"]).joined(separator: "\n")
    }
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
    @State private var empties = false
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
                    Row("Backup", note: words.problem, tone: .danger, value: words.value) { trail(busy: words.busy, mend: words.mend) }
                    .help(backup.mirroredAt.map { "\(Format.dateTime($0)), \(Format.plural(backup.kept, "object"))" } ?? "")
                }
            }
        }
        // One that ends while someone looks says so; one that failed stays in the row.
        .onChange(of: backup.restoreState) { before, now in
            if before == "running", now == "succeeded" { toasts.show(backup.restoreDetail.flatMap { $0.isEmpty ? nil : $0 } ?? "Restored") }
        }
        .confirm("Restore \(name) from its backup?", isPresented: $restores,
                 text: "It has \(Format.plural(backup.kept, "object")) from \(Format.ago(backup.mirroredAt))." + (info.emptied ? "" : " They replace what has the same name; everything else in the bucket stays."),
                 action: "Restore", danger: !info.emptied) { try await bucket.restore() }
        .confirm("Empty the backup of \(name) too?", isPresented: $empties,
                 text: "The bucket is empty. Its backup still has \(Format.plural(backup.kept, "object")), which cannot be restored after this.",
                 action: "Empty Backup") { await run(emptied: true) }
    }

    @ViewBuilder
    private func trail(busy: Bool, mend: Mend?) -> some View {
        if busy {
            Spinner(size: 16)
        } else if session.isWorkspaceAdmin, backup.elsewhere {
            HStack(spacing: 8) {
                if let mend {
                    Button(mend == .restore ? "Restore…" : "Try Again") { if mend == .restore { restores = true } else { backUp() } }
                        .buttonStyle(.pill(.secondary, .small))
                }
                if mend != .backup || backup.mirroredAt != nil {
                    RowMenu("Backup") {
                        if mend != .backup { Button("Back Up Now") { backUp() } }
                        if mend != .restore, backup.mirroredAt != nil { Button("Restore…") { restores = true } }
                    }
                }
            }
        }
    }

    private func words(_ now: Date) -> (value: String?, busy: Bool, problem: String?, mend: Mend?) {
        func text(_ s: String?) -> String? { s.flatMap { $0.isEmpty ? nil : $0 } }
        if backup.restoreState == "running" { return ("Restoring…", true, nil, nil) }
        if running { return ("Backing up…", true, nil, nil) }
        if backup.restoreState == "failed" { return (nil, false, plain(backup.restoreDetail ?? "The restore failed").capitalizedFirst, .restore) }
        if let failure { return (nil, false, "Not backed up: \(plain(failure))", .backup) }
        if !backup.elsewhere { return ("None", false, nil, nil) }
        if let error = text(backup.mirrorError) {
            if info.emptied { return (nil, false, "The bucket is empty, but its backup has \(Format.plural(backup.kept, "object"))", .restore) }
            return (nil, false, "Not backed up \(behind(now)): \(plain(error))", .backup)
        }
        return (backup.mirroredAt.map { Format.ago($0, now: now) } ?? "Within the hour", false, nil, nil)
    }

    /// "for 3 hr", "since yesterday", "yet": how long it has not been backed up.
    private func behind(_ now: Date) -> String {
        guard let at = backup.mirroredAt else { return "yet" }
        let ago = Format.ago(at, now: now)
        return ago == "just now" ? "for a moment" : ago.hasSuffix(" ago") ? "for \(ago.dropLast(4))" : "since \(ago)"
    }

    private func plain(_ text: String) -> String { text.count > 160 ? text.prefix(159) + "…" : text }

    private func backUp() {
        if info.emptied { empties = true } else { Task { await run(emptied: false) } }
    }

    private func run(emptied: Bool) async {
        withAnimation(.surface) { running = true }
        do {
            try await bucket.project.client.post(bucket.path + "/mirror", query: bucket.project.query.merging(emptied ? ["emptied": "true"] : [:]) { $1 })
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
                                .overlay(alignment: .trailing) { if saved { DrawnCheck(size: 16).foregroundStyle(.success).padding(.trailing, 14).allowsHitTesting(false) } }
                        }
                    } else {
                        Row("Name", value: item.service.name)
                    }
                    if let info = bucket.info, info.gone != true { access(info) }
                    if session.isWorkspaceAdmin, let info = bucket.info, info.gone != true {
                        Row("Keys") { Button("Reset…") { asks = true }.buttonStyle(.pill(.secondary, .small)) }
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
        .confirm("Reset the keys of \(item.service.name)?", isPresented: $asks,
                 text: "The keys it has now stop working at once. The services here that use it are deployed again with the new ones; anything elsewhere needs them from you.",
                 action: "Reset Keys") {
            struct Answer: Decodable, Sendable { let redeployed: [String]? }
            let answer: Answer = try await project.client.call("POST", bucket.path + "/credentials", query: project.query)
            await bucket.load()
            let names = answer.redeployed ?? []
            let who = names.count > 3 ? Format.plural(names.count, "service") : [names.dropLast().joined(separator: ", "), names.last ?? ""].filter { !$0.isEmpty }.joined(separator: " and ")
            toasts.show(names.isEmpty ? "The bucket has new keys" : "New keys: deploying \(who) with them")
        }
    }

    /// A rule that someone set with an S3 client stays theirs. A server that does not say whose it is
    /// leaves it out for one that was never set.
    @ViewBuilder
    private func access(_ info: BucketInfo) -> some View {
        let title = "Browser access (CORS)", theirs = info.cors == nil && info.backup?.offsite != nil
        if theirs {
            if info.objects != nil { Row(title, value: "Your own rule") }
        } else if session.canDeploy {
            SwitchRow(title, isOn: Binding(get: { bucket.info?.cors == true }, set: allow))
                .help("Pages on any site may use signed links to it. Every request still needs its signature.")
        } else {
            Row(title, value: info.cors == true ? "On" : "Off")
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
