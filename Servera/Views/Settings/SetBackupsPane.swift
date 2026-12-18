import SwiftUI

/// Settings → Backups (backups/BackupsPane.tsx): whether everything is copied off this server, where
/// to, the recovery kit, and Servera's own database. The destination and the kit ask for the
/// password first (IdentityGate, ADR 0079).
struct SetBackupsPane: View {
    @Environment(Session.self) private var session
    @State private var overview: Loadable<SetBackupOverview> = .loading
    @State private var target: Loadable<SetBackupTargetState> = .loading
    @State private var backups: Loadable<[SetControlPlaneBackup]> = .loading
    @State private var all = false
    @State private var backingUp = false
    @State private var backedUp = false
    @State private var fresh: String?
    @State private var editing = false
    @State private var removing = false
    @State private var testing = false
    @State private var tested = false
    @State private var toast: Toast?
    @Environment(IdentityGate.self) private var gate

    var body: some View {
        SetPaneBody(pane: .backups) {
            LoadableView(state: overview, skeletonRows: 2, retry: load) { status($0) }
            SetSection("Off-site copy",
                       info: "Every backup, the Postgres WAL and bucket contents are encrypted on this server with the recovery key, then copied to the destination. The recovery kit holds that key, where Servera's secret key is and how to restore: keep it off this server, since if the server is lost it is the way back.") {
                LoadableView(state: target, skeletonRows: 2, retry: load) { state in
                    CardList {
                        destination(state.target)
                        SetRecoveryKitRow(savedAt: overview.value?.kitSavedAt) { Task { await load() } }
                    }
                    .sheet(isPresented: $editing) {
                        SetDestinationSheet(current: state.target) {
                            editing = false
                            toast = Toast(text: "Destination saved: a test file was written, read back and deleted")
                            Task { await load() }
                        }
                        .identityGate()
                    }
                }
            }
            database
        }
        .refreshable { await load() }
        .task { await load() }
        .toast($toast)
    }

    // MARK: Status

    private func status(_ o: SetBackupOverview) -> some View {
        let tone = !o.configured || o.failed > 0 ? Theme.warning : o.lastOffsite != nil ? Theme.success : Theme.fgSubtle
        let line = !o.configured ? "Backups stay on this server only"
            : o.failed > 0 ? "\(o.failed) \(o.failed == 1 ? "copy" : "copies") failed this week"
            : o.lastOffsite != nil ? "Copied off this server" : "Off-site copies start with the next backup"
        var facts: [String] = []
        if o.configured, let last = o.lastOffsite { facts.append("latest \(setRelative(last))") }
        if o.configured, o.waiting > 0 { facts.append("\(o.waiting) waiting") }
        let covered = [(o.databases, "database", "databases"), (o.volumes, "volume", "volumes"), (o.buckets, "bucket", "buckets")]
            .filter { $0.0 > 0 }.map { setCount($0.0, $0.1, $0.2) }
        let detail = (facts.isEmpty ? "" : facts.joined(separator: " · ") + "\n")
            + (o.configured ? "" : "If this server is lost, its backups go with it. ")
            + (covered.isEmpty ? "Nothing to back up yet." : "Covers \(covered.joined(separator: ", ")).")
        return SetStatus(tone: tone, title: line, detail: detail)
    }

    // MARK: Destination and kit

    @ViewBuilder
    private func destination(_ current: SetBackupTarget?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                SetMark(name: current?.type == "sftp" ? "externaldrive" : "cloud", tone: Theme.fgMuted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(current.map(SetBackupProvider.name) ?? "Destination").font(.subheadline).foregroundStyle(Theme.fg)
                    if let current {
                        Text(SetBackupProvider.describe(current)).font(.caption.monospaced()).foregroundStyle(Theme.fgMuted)
                    } else {
                        Text("None yet: backups stay on this server only. S3-compatible storage or an SFTP server takes encrypted copies.")
                            .font(.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(spacing: 8) {
                if let current {
                    SmallButton(title: tested ? "Works" : "Test", systemImage: tested ? "checkmark" : nil, busy: testing) {
                        Task { await test(current) }
                    }
                    .sensoryFeedback(.success, trigger: tested) { _, new in new }
                    SmallButton(title: "Change") { editing = true }
                    Button("Remove") { removing = true }
                        .buttonStyle(.plain)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.fgMuted)
                        .padding(.horizontal, 6)
                        .confirmationDialog("Remove the off-site destination?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Remove Destination", role: .destructive) { Task { await remove() } }
                        } message: {
                            Text("New backups stay on this server only. Copies already uploaded are kept at the destination.")
                        }
                } else {
                    SmallButton(title: "Add Destination", primary: true) { editing = true }
                        .accessibilityIdentifier("add-destination")
                }
            }
            .padding(.leading, 32)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    // MARK: Servera's database

    private var database: some View {
        SetSection(title: "Servera’s database",
                   info: "Projects, settings and encrypted variables, backed up every day; the last 14 are kept. Restoring them on a new server also needs SERVERA_SECRET_KEY, which the recovery kit tells you where to find.") {
            SmallButton(title: backedUp ? "Backed Up" : "Back Up Now", systemImage: backedUp ? "checkmark" : nil, busy: backingUp) {
                Task { await backUp() }
            }
            .sensoryFeedback(.success, trigger: backedUp) { _, new in new }
        } content: {
            LoadableView(state: backups, skeletonRows: 2, retry: load) { list in
                if list.isEmpty {
                    CardList { EmptyRow(text: "The first backup runs within a day.") }
                } else {
                    CardList {
                        ForEach(all ? list : Array(list.prefix(5))) { b in backupRow(b) }
                        if list.count > 5 {
                            Button(all ? "Show fewer" : "Show all \(list.count)") { withAnimation { all.toggle() } }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Theme.fgMuted)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                        }
                    }
                }
            }
        }
    }

    private func backupRow(_ b: SetControlPlaneBackup) -> some View {
        let (label, symbol, tone): (String, String, Color) = switch b.offsite {
        case "uploaded": ("Copied off-site", "icloud", Theme.success)
        case "failed": (b.error ?? "The off-site copy failed", "icloud", Theme.danger)
        default: ("On this server only", "icloud.slash", Theme.fgSubtle)
        }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(setRelative(b.createdAt)).font(.subheadline).foregroundStyle(Theme.fg)
                if let error = b.error, !error.isEmpty {
                    Text(error).font(.caption).foregroundStyle(Theme.danger).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            Text(setBytes(b.sizeBytes)).font(.caption).foregroundStyle(Theme.fgMuted).monospacedDigit()
            Image(systemName: symbol).font(.footnote).foregroundStyle(tone).frame(width: 22).accessibilityLabel(label)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(fresh == b.location ? Theme.success.opacity(0.08) : .clear)
        .contextMenu { Text(label) }
    }

    // MARK: Loading and actions

    private func load() async {
        let client = session.client
        async let o: Result<SetBackupOverview, Error> = setFetch(client, "/settings/backups/overview")
        async let t: Result<SetBackupTargetState, Error> = setFetch(client, "/settings/backup-target")
        async let b: Result<[SetControlPlaneBackup], Error> = setFetch(client, "/settings/control-plane-backups")
        overview = Self.apply(await o, to: overview)
        target = Self.apply(await t, to: target)
        backups = Self.apply(await b, to: backups)
    }

    /// A load's outcome: the new value, or the reason it failed unless there was one already.
    static func apply<T>(_ result: Result<T, Error>, to old: Loadable<T>) -> Loadable<T> {
        switch result {
        case .success(let value): return .loaded(value)
        case .failure(let error):
            if old.value != nil { return old }
            return .failed((error as? APIError)?.status == 403 ? "Only the installation’s admin manages backups." : error.localizedDescription)
        }
    }

    /// Saving the stored target again runs the same write, read-back and delete test.
    private func test(_ current: SetBackupTarget) async {
        testing = true
        defer { testing = false }
        do {
            try await gate.run { try await session.client.send("PUT", "/settings/backup-target", body: current) }
            tested = true
            try? await Task.sleep(for: .seconds(2.4))
            tested = false
        } catch where !error.cancelled {
            toast = Toast(text: error.localizedDescription, failed: true)
        } catch {}
    }

    private func remove() async {
        do {
            try await gate.run { try await session.client.delete("/settings/backup-target") }
            await load()
        } catch where !error.cancelled {
            toast = Toast(text: error.localizedDescription, failed: true)
        } catch {}
    }

    private func backUp() async {
        backingUp = true
        defer { backingUp = false }
        do {
            let made: SetControlPlaneBackup = try await session.client.call("POST", "/settings/control-plane-backups", body: Empty())
            if let error = made.error, !error.isEmpty {
                toast = Toast(text: error, failed: true)
            } else {
                fresh = made.location
                backedUp = true
            }
            backups = Self.apply(await setFetch(session.client, "/settings/control-plane-backups"), to: backups)
            try? await Task.sleep(for: .seconds(2.4))
            backedUp = false
            fresh = nil
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}
