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

    @State private var environmentName = "this environment"

    var body: some View {
        ScrollView {
            Group {
                if let info {
                    content(info)
                } else if missing {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("This bucket is not created in \(environmentName) yet.")
                            .ds(DS.Text.body)
                            .foregroundStyle(DS.fgMuted)
                        DSButton("Create Bucket", variant: .primary, size: .sm, loading: busy == "create") { Task { await create() } }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if let failure {
                    ScreenMessage(title: "Not loaded", detail: failure, action: ("Try Again", { Task { await load() } }))
                } else {
                    OldSkeletonRows(rows: 5)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 96)
        }
        .toast($toast)
        .task(id: context.environmentID) {
            struct Project: Decodable, Sendable {
                struct Env: Decodable, Sendable { let id: UUID; let name: String }
                let environments: [Env]
            }
            let project: Project? = try? await context.client.get("/projects/\(context.projectID.uuidString)")
            if let name = project?.environments.first(where: { $0.id == context.environmentID })?.name { environmentName = name }
        }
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
        VStack(alignment: .leading, spacing: 32) {
            HStack(spacing: 12) {
                stat("Objects", b.objects.map { $0.formatted() } ?? "–")
                stat("Size", b.sizeBytes.map { DBFormat.bytes($0) } ?? "–")
            }

            section("Connection") {
                VStack(spacing: 0) {
                    fact("Bucket", b.bucket, copy: true)
                    fact("Endpoint", b.endpoint, copy: true)
                    fact("Region", b.region, copy: true)
                    fact("URL style", "path (endpoint/bucket/key)", copy: false)
                    if let key = b.accessKeyId { fact("Access key ID", key, copy: true) }
                    if let secret = b.secretAccessKey { secretRow(secret) }
                }
                .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
                if let created = b.createdAt {
                    Text("Created \(relativeTime(created)) in \(environmentName).").ds(DS.Text.xs).foregroundStyle(DS.fgSubtle)
                }
            }

            section("Use it from a service",
                    detail: "Reference the bucket in another service's variables. Each environment resolves them to its own bucket and key.") {
                codeBlock(b)
            }

            if let backup = b.backup {
                section("Off-site copy",
                        detail: "Every hour, new and changed objects are copied to the backup target, encrypted with the recovery key. Deleted objects stay in the copy for 30 days.") {
                    VStack(alignment: .leading, spacing: 4) {
                        if let at = backup.mirroredAt {
                            Text("Last copied \(relativeTime(at)) · \((backup.mirroredObjects ?? 0).formatted()) objects").foregroundStyle(DS.fg)
                        } else {
                            Text("Not copied yet (configure a backup target in Settings → Backups).").foregroundStyle(DS.fgMuted)
                        }
                        if let error = backup.mirrorError, !error.isEmpty {
                            Text(error).ds(DS.Text.xs).foregroundStyle(DS.danger)
                        }
                        if let state = backup.restoreState, !state.isEmpty {
                            Text("Restore \(state)\(backup.restoreDetail.map { $0.isEmpty ? "" : ": \($0)" } ?? "")")
                                .ds(DS.Text.xs)
                                .foregroundStyle(state == "failed" ? DS.danger : DS.fgMuted)
                        }
                    }
                    .ds(DS.Text.body)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
                    HStack(spacing: 8) {
                        DSButton("Copy Now", variant: .outline, size: .sm, loading: busy == "mirror") { Task { await mirror() } }
                        DSButton("Restore from Copy", variant: .outline, size: .sm) { confirmRestore = true }
                            .disabled(backup.mirroredAt == nil || backup.restoreState == "running")
                    }
                }
            }

            if b.accessKeyId != nil {
                section("Credentials",
                        detail: "Issue a new key and revoke the current one, for example after it leaked. Services that reference the bucket are redeployed with the new key.") {
                    DSButton("Reset Credentials", variant: .outline, size: .sm, loading: busy == "reset") { confirmReset = true }
                        .fixedSize()
                }
            }
        }
    }

    /// A section (BucketTab.tsx): its title in lead semibold, a line under it, its content 8 below.
    private func section<Content: View>(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).ds(DS.Text.lead, .semibold, tracking: -0.01).foregroundStyle(DS.fg).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).ds(DS.Text.body).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true) }
            content()
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).ds(DS.Text.xs).foregroundStyle(DS.fgMuted)
            Text(value).ds(DS.Text.title, .semibold, tracking: -0.01).foregroundStyle(DS.fg).monospacedDigit()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
    }

    /// One fact of the connection: its name in a 128-point column, its value in mono, Copy.
    private func fact(_ label: String, _ value: String, copy: Bool) -> some View {
        HStack(spacing: 12) {
            Text(label).ds(DS.Text.body).foregroundStyle(DS.fgMuted).frame(width: 128, alignment: .leading)
            Text(value).ds(DS.Text.xs, design: .mono).foregroundStyle(DS.fg).lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if copy { DSCopyInline(value: value, label: "Copy \(label.lowercased())") }
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 4)
        .frame(minHeight: 44)
        .overlay(alignment: .top) { if label != "Bucket" { DS.border.frame(height: 1) } }
    }

    private func secretRow(_ secret: String) -> some View {
        HStack(spacing: 4) {
            Text("Secret access key").ds(DS.Text.body).foregroundStyle(DS.fgMuted).frame(width: 128, alignment: .leading)
                .padding(.trailing, 8)
            Text(reveal ? secret : String(repeating: "•", count: 24))
                .ds(DS.Text.xs, design: .mono).foregroundStyle(DS.fg)
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            DSIconButton(reveal ? .eyeOff : .eye, label: reveal ? "Hide" : "Show", size: .sm, iconSize: 14) { reveal.toggle() }
            DSCopyInline(value: secret, label: "Copy secret access key")
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 4)
        .frame(minHeight: 44)
        .overlay(alignment: .top) { DS.border.frame(height: 1) }
    }

    /// CodeBlock with CodeTabs: References or .env values in its title bar, Copy at the right.
    private func codeBlock(_ b: MacBucketInfo) -> some View {
        let env = snippet == "env" && b.accessKeyId != nil
        let tabs: [(String, String)] = b.accessKeyId != nil ? [("refs", "References"), ("env", ".env values")] : [("refs", "References")]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ForEach(tabs, id: \.0) { id, label in
                    Button { snippet = id } label: {
                        Text(label).ds(DS.Text.caption, .medium, leading: .none)
                            .foregroundStyle(snippet == id ? DS.fg : DS.fgMuted)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(snippet == id ? DS.surface3 : .clear, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(snippet == id ? .isSelected : [])
                }
                Spacer(minLength: 8)
                DSCopyInline(value: env ? envBlock(b, masked: false) : refsBlock, label: env ? "Copy .env values" : "Copy references")
            }
            .padding(.leading, 8).padding(.trailing, 6)
            .frame(height: 40)
            .overlay(alignment: .bottom) { DS.border.frame(height: 1) }
            ScrollView(.horizontal) {
                Text(env ? envBlock(b, masked: true) : refsBlock)
                    .ds(DS.Text.caption, design: .mono, leading: .relaxed)
                    .foregroundStyle(DS.fg)
                    .textSelection(.enabled)
                    .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .scrollIndicators(.never)
        }
        .background(DS.logBg, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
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
