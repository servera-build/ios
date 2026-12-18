import SwiftUI

/// What GET /services/:id/bucket answers: the bucket's address, keys and usage, and its off-site copy.
struct MacBucketInfo: Decodable, Sendable {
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
    let urlStyle: String?
    let createdAt: Date?
    let accessKeyId: String?
    let secretAccessKey: String?
    let objects: Int64?
    let sizeBytes: Int64?
    let backup: Backup?
}

/// A bucket's Overview (BucketTab.tsx): its usage, how to connect to it, how a service uses it,
/// its off-site copy, and new credentials. In place of an app's Overview, which has nothing to say
/// about a bucket.
struct MacBucketOverview: View {
    let context: ServiceContext
    @State private var info: MacBucketInfo?
    @State private var missing = false
    @State private var failure: String?
    @State private var reveal = false
    @State private var snippet = "refs"
    @State private var busy: String?
    @State private var confirmReset = false
    @State private var confirmRestore = false
    @State private var toast: Toast?

    private var environmentName: String { "this environment" }

    var body: some View {
        ScrollView {
            Group {
                if let info {
                    content(info)
                } else if missing {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("This bucket is not created in this environment yet.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.fgMuted)
                        SmallButton(title: "Create Bucket", primary: true, busy: busy == "create") { Task { await create() } }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if let failure {
                    ScreenMessage(title: "Not loaded", detail: failure, action: ("Try Again", { Task { await load() } }))
                } else {
                    SkeletonRows(rows: 5)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .toast($toast)
        .task(id: context.service.id) {
            while !Task.isCancelled {
                await load()
                // A restore under way is followed every two seconds, as on the dashboard.
                try? await Task.sleep(for: .seconds(info?.backup?.restoreState == "running" ? 2 : 30))
            }
        }
        .confirmationDialog("Reset the credentials of \(context.service.name)?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset Credentials", role: .destructive) { Task { await reset() } }
        } message: {
            Text("The current key stops working immediately. Services in Servera get the new key through their redeploy; tools outside Servera need the new values.")
        }
        .confirmationDialog("Restore \(context.service.name) from its off-site copy?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Restore") { Task { await restore() } }
        } message: {
            Text("Every object in the copy is written back into the bucket, replacing objects with the same name. Objects that exist only in the bucket are kept.")
        }
    }

    @ViewBuilder
    private func content(_ b: MacBucketInfo) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(spacing: 12) {
                stat("Objects", b.objects.map { $0.formatted() } ?? "–")
                stat("Size", b.sizeBytes.map { DBFormat.bytes($0) } ?? "–")
            }

            HomeSection("Connection", info: b.createdAt.map { "Created \(relativeTime($0)), in this environment." }) {
                CardList {
                    ValueRow(label: "Bucket", value: b.bucket, mono: true, copyable: true)
                    ValueRow(label: "Endpoint", value: b.endpoint, mono: true, copyable: true)
                    ValueRow(label: "Region", value: b.region, mono: true, copyable: true)
                    ValueRow(label: "URL style", value: "path (endpoint/bucket/key)")
                    if let key = b.accessKeyId { ValueRow(label: "Access key ID", value: key, mono: true, copyable: true) }
                    if let secret = b.secretAccessKey { secretRow(secret) }
                }
            }

            HomeSection("Use it from a service",
                        info: "Reference the bucket in another service's variables. Each environment resolves them to its own bucket and key.") {
                VStack(alignment: .leading, spacing: 8) {
                    if b.accessKeyId != nil {
                        Picker("Snippet", selection: $snippet) {
                            Text("References").tag("refs")
                            Text(".env values").tag("env")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    HomeSnippet(code: snippet == "env" ? envBlock(b, masked: !reveal) : refsBlock,
                                title: snippet == "env" ? ".env values" : "references")
                        .contextMenu {
                            Button("Copy") { UIPasteboard.general.string = snippet == "env" ? envBlock(b, masked: false) : refsBlock }
                        }
                }
            }

            if let backup = b.backup {
                HomeSection("Off-site copy",
                            info: "Every hour, new and changed objects are copied to the backup target, encrypted with the recovery key. Deleted objects stay in the copy for 30 days.") {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            if let at = backup.mirroredAt {
                                Text("Last copied \(relativeTime(at)) · \((backup.mirroredObjects ?? 0).formatted()) objects")
                                    .foregroundStyle(Theme.fg)
                            } else {
                                Text("Not copied yet: set a backup destination in Settings → Backups.")
                                    .foregroundStyle(Theme.fgMuted)
                            }
                            if let error = backup.mirrorError, !error.isEmpty {
                                Text(error).font(.caption).foregroundStyle(Theme.danger)
                            }
                            if let state = backup.restoreState, !state.isEmpty {
                                Text("Restore \(state)\(backup.restoreDetail.map { $0.isEmpty ? "" : ": \($0)" } ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(state == "failed" ? Theme.danger : Theme.fgMuted)
                            }
                        }
                        .font(.subheadline)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.card))
                        HStack(spacing: 10) {
                            SmallButton(title: "Copy Now", busy: busy == "mirror") { Task { await mirror() } }
                            SmallButton(title: "Restore from Copy") { confirmRestore = true }
                                .disabled(backup.mirroredAt == nil || backup.restoreState == "running")
                                .opacity(backup.mirroredAt == nil || backup.restoreState == "running" ? 0.4 : 1)
                        }
                    }
                }
            }

            if b.accessKeyId != nil {
                HomeSection("Credentials",
                            info: "Issue a new key and revoke the current one, for example after it leaked. Services that reference the bucket are redeployed with the new key.") {
                    SmallButton(title: "Reset Credentials", busy: busy == "reset") { confirmReset = true }
                }
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(Theme.fgMuted)
            Text(value).font(.title2.weight(.semibold)).foregroundStyle(Theme.fg).monospacedDigit()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.card))
    }

    private func secretRow(_ secret: String) -> some View {
        HStack(spacing: 12) {
            Text("Secret access key").font(.subheadline).foregroundStyle(Theme.fgMuted).frame(minWidth: 90, alignment: .leading)
            Text(reveal ? secret : String(repeating: "•", count: 24))
                .font(.footnote.monospaced())
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye").font(.footnote) }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.fgSubtle)
                .help(reveal ? "Hide" : "Show")
            Button { UIPasteboard.general.string = secret; toast = Toast(text: "Secret access key copied") } label: {
                Image(systemName: "doc.on.doc").font(.footnote)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.fgSubtle)
            .help("Copy secret access key")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var refsBlock: String {
        ["BUCKET", "ACCESS_KEY_ID", "SECRET_ACCESS_KEY", "ENDPOINT", "REGION"]
            .map { "S3_\($0)=${{\(context.service.name).\($0)}}" }.joined(separator: "\n")
    }

    private func envBlock(_ b: MacBucketInfo, masked: Bool) -> String {
        var lines = ["BUCKET=\(b.bucket)", "ENDPOINT=\(b.endpoint)", "REGION=\(b.region)"]
        if let key = b.accessKeyId { lines.append("ACCESS_KEY_ID=\(key)") }
        if let secret = b.secretAccessKey { lines.append("SECRET_ACCESS_KEY=\(masked ? String(repeating: "•", count: 24) : secret)") }
        return lines.joined(separator: "\n")
    }

    private var path: String { "/services/\(context.service.id.uuidString)/bucket" }

    private func load() async {
        do {
            info = try await context.client.get(path, query: context.query)
            missing = false
            failure = nil
        } catch let error as APIError where error.status == 404 {
            info = nil
            missing = true
        } catch is CancellationError {
        } catch {
            if info == nil { failure = error.localizedDescription }
        }
    }

    private func run(_ key: String, _ work: () async throws -> String?) async {
        busy = key
        defer { busy = nil }
        do {
            if let done = try await work() { toast = Toast(text: done) }
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func create() async {
        await run("create") {
            let _: Deployment = try await context.client.call("POST", "/services/\(context.service.id.uuidString)/deployments", query: context.query)
            await context.reload()
            return "Creating the bucket"
        }
    }

    private struct Mirror: Decodable, Sendable { let uploaded: Int? }
    private struct Reset: Decodable, Sendable { let redeployed: [String]? }

    private func mirror() async {
        await run("mirror") {
            let r: Mirror = try await context.client.call("POST", path + "/mirror", query: context.query)
            return "Off-site copy up to date (\(r.uploaded ?? 0) new or changed)"
        }
    }

    private func restore() async {
        await run("restore") {
            try await context.client.post(path + "/restore", query: context.query)
            return "Restoring from the off-site copy"
        }
    }

    private func reset() async {
        await run("reset") {
            let r: Reset = try await context.client.call("POST", path + "/credentials", query: context.query)
            if let names = r.redeployed, !names.isEmpty { return "New credentials. Redeploying \(names.joined(separator: ", "))" }
            return "New credentials issued"
        }
    }
}
