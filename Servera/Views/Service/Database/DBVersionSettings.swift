import SwiftUI

/// A fact of a version list: its label on the left, its value beside it.
/// The version's facts: one card on the iPhone; on the Mac the dashboard's plain two-column list
/// (a grid, 24 between the columns, 6 between the rows).
private struct DBFactList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 6) { content }
        #else
        CardList { content }
        #endif
    }
}

private struct DBFactRow<Value: View>: View {
    let label: String
    @ViewBuilder var value: Value

    var body: some View {
        #if os(macOS)
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            Text(label).ds(DS.Text.body).foregroundStyle(DS.fgMuted).frame(width: 60, alignment: .leading)
            value.ds(DS.Text.body).foregroundStyle(DS.fg).frame(maxWidth: .infinity, alignment: .leading)
        }
        #else
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).frame(width: 84, alignment: .leading)
            value.font(.ui.subheadline).foregroundStyle(Theme.fg).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        #endif
    }
}

/// How long the release is supported (SupportRow.tsx): amber within six months of the end and after it.
private struct DBSupportRow: View {
    let name: String
    let support: DBSupportWindow

    var body: some View {
        let release = "\(name) \(support.cycle)"
        let eol = DBFormat.day(support.eol ?? "")
        DBFactRow(label: "Support") {
            if support.state == "supported" {
                Text("Until \(eol)\(Text(" · security fixes for \(release)").foregroundStyle(Theme.fgMuted))")
            } else {
                Label(support.state == "ended" ? "Ended on \(eol): \(release) gets no more security fixes. Upgrade it."
                          : "Ends on \(eol): plan the upgrade before then.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    static func shows(_ support: DBSupportWindow?) -> Bool {
        guard let support else { return false }
        return support.state != "unknown" && !(support.eol ?? "").isEmpty
    }
}

/// A newer image: what it is, and the button that takes it (UpdateStrip).
private struct DBUpdateStrip: View {
    let title: String
    var detail: String?
    var canUpdate: Bool
    var busy: Bool
    let update: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.up.circle").font(.ui.body).foregroundStyle(Theme.change)
            Text("\(Text(title).foregroundStyle(Theme.change).fontWeight(.medium))\(detail.map { Text(" · \($0)").foregroundStyle(Theme.fgMuted) } ?? Text(""))")
                .font(.ui.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            if canUpdate { SmallButton(title: "Update", busy: busy, action: update) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        // The card's last row (UpdateStrip): square, only the card's own corners round it.
        .background(Rectangle().fill(Theme.change.opacity(0.08)))
    }
}

/// What PostgreSQL a database runs (VersionSetting.tsx, ADR 0027): its version, image and sorting, and
/// the rebuild that moves it to another image, major or collation, verified, with Roll Back until it
/// is finished.
struct DBPGVersionSetting: View {
    let context: ServiceContext
    @Environment(Session.self) private var session
    @State private var info: DBPGVersion?
    @State private var failure: String?
    @State private var readAt = Date()
    @State private var rebuilding = false
    @State private var confirmRollback = false
    @State private var confirmFinish = false
    @State private var updating = false
    @State private var nonce = 0
    @State private var toast: Toast?

    private var rb: DBRebuild? { info?.rebuild }
    private var busy: Bool { rb.map { $0.status == "running" || ($0.status == "switched" && !$0.step.isEmpty) } ?? false }
    private var switched: Bool { rb.map { $0.status == "switched" && $0.step.isEmpty } ?? false }

    var body: some View {
        PaneSection(title: "Version",
                    detail: "The PostgreSQL this database runs, and how it sorts text. A rebuild moves it to another version, image or sorting, verified, with Roll Back.") {
            if session.isAdmin, info != nil, !busy, !switched {
                SmallButton(title: "Rebuild…", systemImage: "arrow.clockwise") { rebuilding = true }
            }
        } content: {
            if !context.dbRunning {
                Text("Start the database to see its version.").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
            } else if let failure, info == nil {
                DBErrorBox(message: failure) { nonce += 1 }
            } else if let d = info {
                VStack(alignment: .leading, spacing: 12) {
                    DBFactList {
                        DBFactRow(label: "Version") { Text("PostgreSQL \(d.version)").fontWeight(.medium) }
                        if DBSupportRow.shows(d.support), let support = d.support { DBSupportRow(name: "PostgreSQL", support: support) }
                        DBFactRow(label: "Sorting") {
                            Text("\(d.collation)\(Text(d.codePoint ? " · by code point" : " · by language rules").foregroundStyle(Theme.fgMuted))")
                        }
                        DBFactRow(label: "Size") {
                            Text("\(DBFormat.bytes(d.sizeBytes))\(Text(d.freeBytes > 0 ? " · \(DBFormat.bytes(d.freeBytes)) free on the volume" : "").foregroundStyle(Theme.fgMuted))")
                        }
                    }
                    CardList {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "shippingbox").font(.ui.body).foregroundStyle(Theme.fgMuted).padding(.top, 2)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(d.image.split(separator: "@").first.map(String.init) ?? d.image)
                                    .font(.ui.subheadline.monospaced())
                                    .foregroundStyle(Theme.fg)
                                    .lineLimit(1)
                                Text(d.serveraImage
                                     ? "Servera's image: PostgreSQL with 95 extensions, a new build with each Servera release."
                                     : "PostgreSQL's own extensions only. Rebuild onto Servera's image for pgvector, PostGIS, TimescaleDB, pg_cron and 90 more, and a sorting no system update can change.")
                                    .font(.ui.caption)
                                    .foregroundStyle(Theme.fgMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        if !d.updateImage.isEmpty, !busy, !switched {
                            DBUpdateStrip(title: "A newer build of PostgreSQL \(d.major)", detail: "restarts for a few seconds",
                                          canUpdate: session.isAdmin, busy: updating) { Task { await updateImage() } }
                        }
                    }
                    if let rb, busy { DBRebuildProgress(rb: rb) }
                    if let rb, switched { switchedCard(rb) }
                    if let rb, rb.status == "failed", recent(rb.finishedAt) {
                        Text("The rebuild \(relativeTime(rb.finishedAt!)) did not complete: \(rb.detail) The database runs as before.")
                            .font(.ui.caption).foregroundStyle(Theme.danger)
                    }
                    if let rb, rb.status == "switched", !rb.detail.isEmpty {
                        Text(rb.detail).font(.ui.caption).foregroundStyle(Theme.danger)
                    }
                    if let rb, rb.status == "rolled-back", recent(rb.finishedAt) {
                        Text("Rolled back \(relativeTime(rb.finishedAt!)): the database runs on its previous data.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                    }
                }
            } else {
                OldSkeletonRows(rows: 2)
            }
        }
        .sheet(isPresented: $rebuilding) {
            if let info {
                DBRebuildSheet(context: context, info: info) { message in
                    toast = Toast(text: message)
                    nonce += 1
                }
            }
        }
        .confirmationDialog("Roll back to the previous data?", isPresented: $confirmRollback, titleVisibility: .visible) {
            Button("Roll Back", role: .destructive) { Task { await finishOrRollBack(rollback: true) } }
        } message: {
            Text("The database restarts on PostgreSQL \(rb?.doc.fromMajor ?? "") and the data as it was at the switch. What was written since then is lost.")
        }
        .confirmationDialog("Finish the rebuild?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Finish", role: .destructive) { Task { await finishOrRollBack(rollback: false) } }
        } message: {
            Text("The previous data (\(DBFormat.bytes(rb?.doc.sizeBytes ?? 0))) is removed and its space freed. Roll Back is no longer possible.")
        }
        .task(id: "\(context.service.id)-\(nonce)-\(context.dbRunning)") {
            guard context.dbRunning else { return }
            while !Task.isCancelled {
                await load()
                guard rb.map({ $0.status == "running" || !$0.step.isEmpty }) == true else { return }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .toast($toast)
    }

    /// Recent: within three days of when the state was read.
    private func recent(_ date: Date?) -> Bool {
        guard let date else { return false }
        return readAt.timeIntervalSince(date) < 3 * 86_400
    }

    private func switchedCard(_ rb: DBRebuild) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Rebuilt onto PostgreSQL \(rb.doc.toMajor): \(DBFormat.plural(Int64(rb.doc.tables), "table", "tables")), \(DBFormat.count(rb.doc.rows)) rows verified on both sides.")
                    .font(.ui.subheadline.weight(.medium))
                    .foregroundStyle(Theme.fg)
                Text("The previous data (\(DBFormat.bytes(rb.doc.sizeBytes))) is kept until you finish. Roll Back restarts the database on it; what was written since the switch \(rb.switchedAt.map { relativeTime($0) } ?? "") would be lost.")
                    .font(.ui.footnote)
                    .foregroundStyle(Theme.fgMuted)
            }
            .fixedSize(horizontal: false, vertical: true)
            if session.isAdmin {
                HStack(spacing: 8) {
                    SmallButton(title: "Roll Back") { confirmRollback = true }
                    SmallButton(title: "Finish", systemImage: "checkmark") { confirmFinish = true }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.change.opacity(0.1), in: .rect(cornerRadius: Theme.card))
    }

    private func load() async {
        do {
            info = try await context.client.get("\(context.dbPath)/database/version", query: context.query)
            readAt = Date()
            failure = nil
        } catch {
            if dbCancelled(error) { return }
            failure = error.localizedDescription
        }
    }

    private func updateImage() async {
        updating = true
        defer { updating = false }
        do {
            try await context.client.post("\(context.dbPath)/database/update-image", query: context.query)
            toast = Toast(text: "Deploy the database to run the newer build")
            await context.reload()
            nonce += 1
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func finishOrRollBack(rollback: Bool) async {
        guard await OwnerCheck.confirm(rollback ? "Roll back \(context.service.name)" : "Finish the rebuild of \(context.service.name)") else { return }
        do {
            try await context.client.post("\(context.dbPath)/database/rebuild/\(rollback ? "rollback" : "finish")", query: context.query)
            toast = Toast(text: rollback ? "Rolling back to the previous data" : "Rebuild finished: the previous data is removed")
            nonce += 1
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// A rebuild on its way: its steps, the one running now, those done.
private struct DBRebuildProgress: View {
    let rb: DBRebuild
    private static let steps: [(step: String, title: String)] = [
        ("read-only", "Pause writes"), ("copying", "Copy every database"), ("verifying", "Count the rows on both sides"), ("switching", "Restart on the new data"),
    ]

    var body: some View {
        Group {
            if rb.step == "rolling-back" {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Rolling back to the previous data…").font(.ui.subheadline).foregroundStyle(Theme.fg)
                    Spacer()
                }
            } else {
                let at = max(0, Self.steps.firstIndex { $0.step == rb.step } ?? 0)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Rebuilding onto PostgreSQL \(rb.doc.toMajor). Reads keep working; writes are refused until the copy is done.")
                        .font(.ui.caption)
                        .foregroundStyle(Theme.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, s in
                        HStack(spacing: 10) {
                            Group {
                                if i < at {
                                    Image(systemName: "checkmark").font(.ui.caption.weight(.bold)).foregroundStyle(Theme.success)
                                } else if i == at {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Circle().fill(Theme.fgSubtle).frame(width: 5, height: 5)
                                }
                            }
                            .frame(width: 16)
                            Text(s.title).font(.ui.subheadline).foregroundStyle(i > at ? Theme.fgSubtle : Theme.fg)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.card))
    }
}

/// The rebuild's choices (RebuildDialog): the version or a custom image, how text sorts, and what
/// happens, step by step, before anything starts.
private struct DBRebuildSheet: View {
    let context: ServiceContext
    let info: DBPGVersion
    let started: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var version: String?
    @State private var keep = false
    @State private var image = ""
    @State private var starting = false
    @State private var failure: String?

    private var target: String { version ?? info.targets.first ?? "custom" }
    private var custom: Bool { target == "custom" }
    private var short: Bool { info.freeBytes > 0 && info.freeBytes < info.needBytes }
    private let grid = [GridItem(.adaptive(minimum: 160), spacing: 8)]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        Text("It runs PostgreSQL \(info.version). The rebuild copies it onto a new image, verified, and keeps the previous data for Roll Back.")
                            .font(.ui.subheadline)
                            .foregroundStyle(Theme.fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        section("Version") {
                            LazyVGrid(columns: grid, spacing: 8) {
                                ForEach(info.targets, id: \.self) { v in
                                    DBChoice(on: target == v, title: "PostgreSQL \(v)",
                                             badge: v == info.targets.first ? "Newest" : v == info.major ? "Current" : nil,
                                             text: v == info.major
                                                ? (info.serveraImage ? "The same version, to change how it sorts." : "The same version, on Servera's image.")
                                                : "An upgrade from \(info.major). Check PostgreSQL's release notes for changes your application may notice.") {
                                        version = v
                                    }
                                }
                                DBChoice(on: custom, title: "Custom image", text: "Citus, ParadeDB, PGroonga or your own build, on its own version.") {
                                    version = "custom"
                                }
                            }
                            if custom {
                                VStack(alignment: .leading, spacing: 8) {
                                    TextField("ghcr.io/acme/postgres:18", text: $image)
                                        .keyboardType(.URL)
                                        .dbField(mono: true)
                                        .accessibilityLabel("Image")
                                    Text("An image built on the official PostgreSQL image, with its entrypoint, variables and data directory. Servera reads its version and checks it has every extension the database uses before anything is copied.")
                                        .font(.ui.caption)
                                        .foregroundStyle(Theme.fgMuted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.top, 4)
                            }
                        }
                        section("Sorting") {
                            if !info.keepLocale.isEmpty {
                                LazyVGrid(columns: grid, spacing: 8) {
                                    DBChoice(on: !keep, title: "By code point", badge: "Recommended",
                                             text: "The same on every server and after every update: text indexes never need rebuilding. Sort by language per query or column.") { keep = false }
                                    DBChoice(on: keep, title: "Keep \(info.keepLocale)",
                                             text: "Sorts by language rules, as now. A system update can change the order and require reindexing.") { keep = true }
                                }
                            } else {
                                DBNote(text: "Text keeps sorting by code point, as it does now, with PostgreSQL's builtin collation where the version has it: no system update can change the order.")
                            }
                        }
                        section("What happens") {
                            CardList {
                                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                                        Text("\(i + 1)").font(.ui.subheadline.weight(.medium).monospacedDigit()).foregroundStyle(Theme.fgSubtle)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(s.0).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                                            Text(s.1).font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                }
                            }
                        }
                        if short {
                            DBErrorBox(message: "The volume has \(DBFormat.bytes(info.freeBytes)) free; the rebuild needs about \(DBFormat.bytes(info.needBytes)). Grow the volume in Settings → Storage first.")
                        } else if info.freeBytes > 0 {
                            Text("Needs about \(DBFormat.bytes(info.needBytes)) on the volume; \(DBFormat.bytes(info.freeBytes)) is free.")
                                .font(.ui.caption).foregroundStyle(Theme.fgMuted)
                        }
                        if let failure { DBErrorBox(message: failure).id("failure") }
                    }
                    .padding(20)
                }
                .onChange(of: failure) { if failure != nil { withAnimation { proxy.scrollTo("failure", anchor: .bottom) } } }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .navigationTitle("Rebuild the database")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(starting ? "Starting…" : "Rebuild") { Task { await start() } }
                        .fontWeight(.semibold)
                        .disabled(starting || short || (custom && image.trimmingCharacters(in: .whitespaces).isEmpty))
                }
            }
        }
        .presentationDetents([.large])
    }

    private var steps: [(String, String)] {
        [
            ("Writes pause", "Reads keep working. Sessions in the middle of a write are ended, so nothing is lost after the copy starts."),
            ("Every database is copied", "Into a new directory on the same volume, with its roles, owners, grants and extensions (\(DBFormat.bytes(info.sizeBytes)))."),
            ("Every table is counted on both sides", "If anything differs, the database goes back to writable and nothing changes."),
            ("The database restarts on the new data", "A few seconds. A base backup of it is taken right after."),
            ("The previous data stays until you finish", "Roll Back is a restart onto it."),
        ]
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fg).padding(.horizontal, 4)
            content()
        }
    }

    private func start() async {
        struct Body: Encodable, Sendable { let version: String?; let image: String?; let collation: String }
        guard await OwnerCheck.confirm("Rebuild \(context.service.name)") else { return }
        starting = true
        defer { starting = false }
        let trimmed = image.trimmingCharacters(in: .whitespaces)
        do {
            try await context.client.send("POST", "\(context.dbPath)/database/rebuild", query: context.query,
                                          body: Body(version: custom ? nil : target, image: custom ? trimmed : nil, collation: keep ? "keep" : "codepoint"))
            started(custom ? "Rebuilding onto \(trimmed)" : "Rebuilding onto PostgreSQL \(target)")
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// What a Redis database runs (RedisVersionSetting.tsx): Valkey's version, the modules it loads, and the
/// move to Valkey's bundle (JSON, Search, Bloom filters), checked against the data at deploy.
struct DBRedisVersionSetting: View {
    let context: ServiceContext
    @Environment(Session.self) private var session
    @State private var info: DBRedisVersion?
    @State private var failure: String?
    @State private var updating = false
    @State private var nonce = 0
    @State private var toast: Toast?

    private static let modules = ["json": "JSON", "search": "Search", "bf": "Bloom filters", "ldap": "LDAP"]

    var body: some View {
        PaneSection("Version", detail: "The server this database runs and the modules it loads.") {
            if !context.dbRunning {
                Text("Start the database to see its version.").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
            } else if let failure, info == nil {
                DBErrorBox(message: failure) { nonce += 1 }
            } else if let d = info {
                let name = d.server == "valkey" ? "Valkey" : "Redis"
                let bundled = d.modules.contains { $0 != "ldap" }
                DBFactList {
                    DBFactRow(label: "Version") { Text("\(name) \(d.version)").fontWeight(.medium) }
                    if DBSupportRow.shows(d.support), let support = d.support { DBSupportRow(name: name, support: support) }
                    DBFactRow(label: "Modules") {
                        if d.modules.isEmpty {
                            Text("None").foregroundStyle(Theme.fgMuted)
                        } else {
                            DBWrap(spacing: 6, lineSpacing: 6) {
                                ForEach(d.modules, id: \.self) { DBBadge(text: Self.modules[$0] ?? $0) }
                            }
                        }
                    }
                    if !d.updateImage.isEmpty {
                        HStack(spacing: 12) {
                            Text("\(Text(bundled ? "A newer Valkey bundle is available." : "Valkey's bundle adds JSON documents, search and Bloom filters.").fontWeight(.medium)) \(Text("Same data, applied with a deploy. If the image cannot load the data, the database keeps running as it is.").foregroundStyle(Theme.fgMuted))")
                                .font(.ui.caption)
                                .foregroundStyle(Theme.fg)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if session.isAdmin { SmallButton(title: "Update", busy: updating) { Task { await update() } } }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            } else {
                OldSkeletonRows(rows: 2)
            }
        }
        .task(id: "\(context.service.id)-\(nonce)-\(context.dbRunning)") {
            guard context.dbRunning else { return }
            do {
                info = try await context.client.get("\(context.dbPath)/database/version", query: context.query)
                failure = nil
            } catch {
                if !dbCancelled(error) { failure = error.localizedDescription }
            }
        }
        .toast($toast)
    }

    private func update() async {
        updating = true
        defer { updating = false }
        do {
            try await context.client.post("\(context.dbPath)/database/update-image", query: context.query)
            toast = Toast(text: "Deploy the database to run Valkey's bundle")
            await context.reload()
            nonce += 1
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// What a MySQL or MariaDB database runs (MySQLVersionSetting.tsx), and the upgrade in place to a newer
/// LTS release: one way, applied with a deploy that backs the database up first.
struct DBMySQLVersionSetting: View {
    let context: ServiceContext
    @Environment(Session.self) private var session
    @State private var info: DBMySQLVersion?
    @State private var failure: String?
    @State private var target: String?
    @State private var nonce = 0
    @State private var toast: Toast?

    private var name: String {
        if let info { return info.flavor == "mariadb" ? "MariaDB" : "MySQL" }
        return context.service.template == "mariadb" ? "MariaDB" : "MySQL"
    }

    var body: some View {
        PaneSection("Version", detail: "The \(name) release this database runs. A newer LTS release is an upgrade in place.") {
            if !context.dbRunning {
                Text("Start the database to see its version.").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
            } else if let failure, info == nil {
                DBErrorBox(message: failure) { nonce += 1 }
            } else if let d = info {
                DBFactList {
                    DBFactRow(label: "Version") { Text("\(name) \(d.version)").fontWeight(.medium) }
                    if DBSupportRow.shows(d.support), let support = d.support { DBSupportRow(name: name, support: support) }
                    if let next = d.upgrades.first {
                        HStack(spacing: 12) {
                            Text("\(Text("\(name) \(next) LTS is available.").fontWeight(.medium)) \(Text("An upgrade in place, with a backup first.").foregroundStyle(Theme.fgMuted))")
                                .font(.ui.caption)
                                .foregroundStyle(Theme.fg)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if session.isAdmin { SmallButton(title: "Upgrade…") { target = next } }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            } else {
                OldSkeletonRows(rows: 2)
            }
        }
        .confirmationDialog("Upgrade to \(name) \(target ?? "")?", isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
                            titleVisibility: .visible, presenting: target) { version in
            Button("Upgrade", role: .destructive) { Task { await upgrade(version) } }
        } message: { version in
            Text("The upgrade applies with the next deploy: the database is backed up, restarts on \(name) \(version) and converts its data when it opens it, which takes a moment for a large one. There is no way back to \(info?.version ?? ""): to undo it, restore the backup into a new database. Check the release notes for changes your application may notice.")
        }
        .task(id: "\(context.service.id)-\(nonce)-\(context.dbRunning)") {
            guard context.dbRunning else { return }
            do {
                info = try await context.client.get("\(context.dbPath)/database/version", query: context.query)
                failure = nil
            } catch {
                if !dbCancelled(error) { failure = error.localizedDescription }
            }
        }
        .toast($toast)
    }

    private func upgrade(_ version: String) async {
        guard await OwnerCheck.confirm("Upgrade \(context.service.name) to \(name) \(version)") else { return }
        do {
            try await context.client.send("POST", "\(context.dbPath)/database/update-image", query: context.query, body: ["version": version])
            toast = Toast(text: "Deploy the database to upgrade it")
            await context.reload()
            nonce += 1
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// Lays its children out left to right, starting a new line when one does not fit.
private struct DBWrap: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += line + lineSpacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += line + lineSpacing
                x = bounds.minX
                line = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}
