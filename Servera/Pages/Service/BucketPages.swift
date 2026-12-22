import SwiftUI

/// GET /services/{id}/bucket: a bucket's address, its keys, how much is in it, and its copy elsewhere.
struct BucketInfo: Decodable, Sendable {
    struct Backup: Decodable, Sendable {
        let mirroredAt: Date?
        let mirrorError: String?
        let mirroredObjects: Int64?
        let restoreState: String?
        let restoreDetail: String?
    }
    let bucket: String
    let endpoint: String
    let region: String
    let accessKeyId: String?
    let secretAccessKey: String?
    let objects: Int64?
    let sizeBytes: Int64?
    /// Pages on any site may use presigned addresses to it.
    var cors: Bool?
    let backup: Backup?
}

/// A bucket as the server knows it, for its pages.
@MainActor
@Observable
private final class BucketModel {
    var info: BucketInfo?
    private(set) var missing = false
    private(set) var failure: String?
    @ObservationIgnored let project: ProjectModel
    @ObservationIgnored let item: CanvasService

    init(_ project: ProjectModel, _ item: CanvasService) {
        self.project = project
        self.item = item
    }

    var path: String { "/services/\(item.id.uuidString)/bucket" }

    func load() async {
        do {
            info = try await project.client.get(path, query: project.query)
            missing = false
            failure = nil
        } catch let error as APIError where error.status == 404 {
            missing = true
        } catch is CancellationError {} catch let error as URLError where error.code == .cancelled {} catch {
            if info == nil { failure = error.localizedDescription }
        }
    }
}

/// What a bucket shows first: how much is in it, how a program reaches it, and its copy elsewhere.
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
                EmptyState("Not in this environment yet") {
                    WorkButton("Create Bucket", .primary) {
                        let _: Deployment = try await project.client.call("POST", "/services/\(item.id.uuidString)/deployments", query: project.query)
                        await project.loadServices()
                        await bucket.load()
                    }
                }
            } else {
                Groups {
                    ServiceHead(project: project, item: item, holds: bucket.info.map(holds))
                    Loaded(bucket.info, failure: bucket.failure, rows: 5, retry: bucket.load) { info in
                        Groups {
                            Pane {
                                BucketField(title: "Bucket", value: info.bucket)
                                BucketField(title: "Endpoint", value: info.endpoint)
                                BucketField(title: "Region", value: info.region)
                                if let key = info.accessKeyId, !key.isEmpty { BucketField(title: "Access key", value: key) }
                                if let secret = info.secretAccessKey, !secret.isEmpty { BucketField(title: "Secret key", value: secret, secret: true) }
                            }
                            BucketUse(name: item.service.name, info: info)
                            if let copy = info.backup { BucketCopy(bucket: bucket, copy: copy) }
                        }
                    }
                }
            }
        }
        // Close while something is written back into it.
        .task(id: [item.id.uuidString, item.deployment?.status.rawValue ?? "", bucket.info?.backup?.restoreState ?? ""]) {
            await bucket.load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(bucket.info?.backup?.restoreState == "running" || item.deployment?.inProgress == true ? 2 : 60))
                if !Task.isCancelled { await bucket.load() }
            }
        }
    }

    private func holds(_ info: BucketInfo) -> String {
        guard let objects = info.objects else { return "" }
        return objects == 0 ? "Empty" : [Format.plural(Int(objects), "object"), info.sizeBytes.map { Format.bytes(Double($0)) }].compactMap { $0 }.joined(separator: ", ")
    }
}

/// A value by its name, to copy; a secret one to look at first.
private struct BucketField: View {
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
                words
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
        .frame(minHeight: wide ? Size.row : 64)
    }

    private var words: some View {
        Text(secret && !shown ? String(repeating: "•", count: 20) : value).type(wide ? .caption : .body, mono: true).foregroundStyle(.fg).lineLimit(1).truncationMode(.middle)
            .textSelection(.enabled)
            .padding(.trailing, wide ? 4 : 0)
    }
}

/// How another service names it in its variables, or what a program elsewhere needs.
private struct BucketUse: View {
    let name: String
    let info: BucketInfo
    @State private var outside = false

    var body: some View {
        let mine = ["BUCKET", "ACCESS_KEY_ID", "SECRET_ACCESS_KEY", "ENDPOINT", "REGION"].map { "S3_\($0)=${{\(name).\($0)}}" }.joined(separator: "\n")
        let hidden = String(repeating: "•", count: 20)
        Pane("Use It") {
            HStack(alignment: .top, spacing: 8) {
                Text(outside ? block(secret: hidden) : mine).type(.caption, mono: true).lineSpacing(5).foregroundStyle(.fg).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 16)
                CopyButton(outside ? block(secret: info.secretAccessKey ?? "") : mine, worded: true).padding(.top, 6).padding(.trailing, -10)
            }
            .padding(.horizontal, 20)
            Row("Addresses are by path", value: "endpoint/bucket/key")
        } action: {
            if info.accessKeyId?.isEmpty == false {
                Segmented("Where", selection: $outside, options: [(false, "In a Service"), (true, "Elsewhere")]).fixedSize()
            }
        }
    }

    private func block(secret: String) -> String {
        "BUCKET=\(info.bucket)\nACCESS_KEY_ID=\(info.accessKeyId ?? "")\nSECRET_ACCESS_KEY=\(secret)\nENDPOINT=\(info.endpoint)\nREGION=\(info.region)"
    }
}

/// Its copy where the backups go: when, or what is wrong with it, and the way back.
private struct BucketCopy: View {
    let bucket: BucketModel
    let copy: BucketInfo.Backup
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(Route.self) private var route
    @State private var asks = false

    var body: some View {
        let name = bucket.item.service.name, restoring = copy.restoreState == "running"
        Pane("Copy Elsewhere") {
            if let at = copy.mirroredAt {
                TimelineView(.periodic(from: .now, by: 30)) { time in
                    Row("Copied \(Format.ago(at, now: time.date))", lead: Dot(copy.mirrorError?.isEmpty == false ? .danger : .success), note: note, tone: failed ? .danger : nil) {
                        if session.isWorkspaceAdmin {
                            RowMenu {
                                Button("Restore from Copy…") { asks = true }.disabled(restoring)
                            }
                        }
                    }
                }
            } else {
                Row("Not copied yet", note: copy.mirrorError.flatMap { $0.isEmpty ? nil : $0 }, tone: .danger, value: session.isWorkspaceAdmin ? "Backups" : nil,
                    action: session.isWorkspaceAdmin ? { route.open(settings: .backups) } : nil)
            }
            if restoring { Row("Restoring", lead: Dot(.warning, busy: true), note: copy.restoreDetail) }
        } action: {
            if session.isWorkspaceAdmin, copy.mirroredAt != nil || copy.mirrorError?.isEmpty == false {
                WorkButton("Copy Now", .secondary, .small) {
                    struct Stats: Decodable, Sendable { let uploaded: Int }
                    let stats: Stats = try await bucket.project.client.call("POST", bucket.path + "/mirror", query: bucket.project.query)
                    await bucket.load()
                    toasts.show(stats.uploaded == 0 ? "Nothing new to copy" : "\(Format.plural(stats.uploaded, "object")) copied")
                }
            }
        }
        .confirm("Restore \(name) from its copy?", isPresented: $asks,
                 text: "Every object in the copy is written back into the bucket, replacing objects with the same name. Objects that exist only in the bucket are kept.",
                 action: "Restore") {
            try await bucket.project.client.post(bucket.path + "/restore", query: bucket.project.query)
            await bucket.load()
        }
    }

    private var failed: Bool { copy.mirrorError?.isEmpty == false || copy.restoreState == "failed" }
    private var note: String? {
        if let error = copy.mirrorError, !error.isEmpty { return error }
        if copy.restoreState == "failed" { return "The restore failed" + (copy.restoreDetail.map { ": \($0)" } ?? "") }
        return copy.mirroredObjects.map { Format.plural(Int($0), "object") }
    }
}

/// What can be changed about a bucket: its name, who may use it, and its end.
struct BucketSettingsPage: View {
    let project: ProjectModel
    let item: CanvasService
    @State private var bucket: BucketModel
    @State private var name: String
    @State private var asks = false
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
        let typed = name.trimmingCharacters(in: .whitespaces), changed = !typed.isEmpty && typed != item.service.name
        Page {
            Groups {
                Pane {
                    Row("Name", value: session.canDeploy ? nil : item.service.name, stacks: true) {
                        if session.canDeploy {
                            HStack(spacing: 8) {
                                Field("Name", text: $name, submit: { if changed { Task { await rename(typed) } } }).frame(maxWidth: 320)
                                if changed { WorkButton("Save", .primary) { await rename(typed) } }
                            }
                        }
                    }
                    if session.canDeploy, bucket.info?.cors != nil {
                        SwitchRow("Uploads from browsers", note: "Pages on any site can use signed addresses to it", isOn: Binding(get: { bucket.info?.cors == true }, set: allow))
                    }
                    if session.isWorkspaceAdmin, bucket.info?.accessKeyId?.isEmpty == false { ActionRow("New Keys…") { asks = true } }
                }
                if session.isWorkspaceAdmin {
                    Pane {
                        ActionRow("Delete Bucket…", danger: true) { route.asking = ServiceQuestion(kind: .delete, project: project.id, service: item.id) }
                    }
                }
            }
        }
        .task(id: item.id) { await bucket.load() }
        .confirm("New keys for \(item.service.name)?", isPresented: $asks,
                 text: "The current key stops working immediately. Services in Servera get the new one through a redeploy; programs elsewhere need it from you.",
                 action: "Make New Keys") {
            struct Answer: Decodable, Sendable { let redeployed: [String]? }
            let answer: Answer = try await project.client.call("POST", bucket.path + "/credentials", query: project.query)
            await bucket.load()
            let services = answer.redeployed ?? []
            toasts.show(services.isEmpty ? "New keys are in place" : "New keys. Redeploying \(services.formatted(.list(type: .and)))")
        }
    }

    private func rename(_ name: String) async {
        do {
            try await project.client.patch("/services/\(item.id.uuidString)", body: ["name": name])
            await project.loadServices()
        } catch { toasts.fail(error) }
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
