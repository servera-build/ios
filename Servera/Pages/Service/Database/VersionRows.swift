import SwiftUI

/// What a database runs, by its engine, and the way to a newer one.
struct VersionRows: View {
    let settings: DatabaseSettings
    @Environment(Session.self) private var session

    var body: some View {
        if session.role == "viewer" {
            // Only a member may ask the database itself: its image tells enough.
            VersionRow(settings: settings) { EmptyView() }
        } else {
            rows
        }
    }

    @ViewBuilder
    private var rows: some View {
        switch settings.version {
        case .postgres(let v) where settings.running: PostgresVersion(settings: settings, version: v)
        case .mysql(let v) where settings.running: InPlaceVersion(settings: settings, upgrade: InPlaceUpgrade(v))
        case .mongo(let v) where settings.running:
            InPlaceVersion(settings: settings, upgrade: InPlaceUpgrade(v))
            FinishUpgrade(settings: settings, version: v)
        case .redis(let v) where settings.running: RedisVersion(settings: settings, version: v)
        case .some where settings.running: VersionRow(settings: settings) { EmptyView() }
        default:
            if settings.running, let failure = settings.versionFailure {
                Row("Version", note: failure, tone: .danger) { Button("Try Again") { settings.again() }.buttonStyle(.pill(.secondary, .small)) }
            } else if settings.running {
                Row("Version") { Skeleton(width: 112) }
            } else {
                VersionRow(settings: settings) { EmptyView() }
            }
        }
    }
}

/// The version, how long it gets security fixes, and under it whatever is not as it should be: what
/// the row was given, an image that waits for a deploy, support that ends.
private struct VersionRow<End: View>: View {
    let settings: DatabaseSettings
    /// What else to say to whoever points at it.
    var facts: [String] = []
    var busy: String?
    var note: String?
    var tone: Tone?
    var action: (() -> Void)?
    @ViewBuilder var end: End
    @Environment(\.isWide) private var wide

    var body: some View {
        let version = settings.running ? settings.version : nil, support = version?.support?.words
        let name = version?.name ?? DatabaseImage.name(settings.item.deployment?.config?["source.image"].string ?? settings.item.config?.source?.image ?? "")
        let waits = settings.imageWaits.map { DatabaseImage.name($0) == version?.image.map(DatabaseImage.name) ? "A newer image waits for a deploy" : "\(DatabaseImage.name($0)) waits for a deploy" }
        let quiet = support.flatMap { $0.ends ? nil : $0.text }
        // A phone has nothing to point with: there it stands under the name.
        let said = note ?? waits ?? (support?.ends == true || !wide ? support?.text : nil)
        let ink = note != nil ? tone : waits != nil ? .change : support?.ends == true ? .warning : nil
        // A phone's row has no room for a name, a version and a button: there the version is the name.
        let row = Row(wide ? "Version" : busy ?? (name.isEmpty ? "Version" : name), note: said, tone: ink, value: wide && busy == nil ? name : nil) {
            if let busy { if wide { BusyWords(busy) } else { Spinner(size: 16) } }
            if action != nil { Chevron().padding(.leading, 8) }
            end
        }
        Group {
            // The whole row opens, its end too.
            if let action { Button(action: action) { row.contentShape(.rect) }.buttonStyle(RowPressStyle()) } else { row }
        }
        .help(([quiet].compactMap { $0 } + facts).joined(separator: " · "))
    }
}

extension DBSupportWindow {
    /// How long the release gets security fixes, and whether that is a reason to act: from half a
    /// year before the end.
    var words: (text: String, ends: Bool)? {
        guard let eol, state != "unknown", let date = try? Date(eol, strategy: .iso8601.year().month().day()) else { return nil }
        var style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: .gmt)
        style = style.day().month(.abbreviated).year()
        let day = date.formatted(style)
        return switch state {
        case "supported": ("Security fixes until \(day)", false)
        case "ended": ("No security fixes since \(day)", true)
        default: ("Security fixes end on \(day)", true)
        }
    }
}

enum DatabaseImage {
    private static let names = [("valkey", "Valkey"), ("redis", "Redis"), ("mariadb", "MariaDB"), ("mysql", "MySQL"), ("mongo", "MongoDB"), ("postgres", "PostgreSQL")]

    /// "Valkey 9" from "valkey/valkey-bundle:9-alpine"
    static func name(_ image: String) -> String {
        let plain = String(image.split(separator: "@").first ?? ""), parts = plain.groups(#"^(.*?)(?::([^:/]*))?$"#)
        let path = parts?[1] ?? plain, version = parts?[2]?.groups(#"^\d+(\.\d+)*"#)?[0]
        guard let name = names.first(where: { path.contains($0.0) })?.1 else { return path }
        return [name, version].compactMap { $0 }.joined(separator: " ")
    }

    /// "0.9.1 → 0.9.2" from two builds of Servera's image ("servera-postgres:17-0.9.1")
    static func change(_ from: String, _ to: String) -> String {
        func build(_ image: String) -> String? { String(image.split(separator: "@").first ?? "").groups(#":\d+-(.+)$"#)?[1] }
        guard let next = build(to) else { return name(to) }
        return build(from).map { "\($0) → \(next)" } ?? next
    }

    private static let modules = ["json": "JSON", "rejson": "JSON", "search": "Search", "bf": "Bloom filters", "ldap": "LDAP", "timeseries": "Time series", "vectorset": "Vector sets"]
    static func module(_ id: String) -> String { modules[id.lowercased()] ?? id }
}

// MARK: - PostgreSQL

/// A rebuild (ADR 0027) in words.
enum RebuildState {
    /// `done`: how many of its steps are behind.
    case running(title: String, step: String, done: Int)
    /// It runs on the new data, and the old is kept until someone says that all is well.
    case switched(title: String, text: String, problem: String?)
    /// `after`: what it did to the database, where the reason does not say it.
    case failed(text: String, why: String, after: String?)

    var isRunning: Bool { if case .running = self { true } else { false } }
}

extension DBPGVersion {
    /// There is a newer version to go to; else only the image or the sorting can change.
    var goesUp: Bool { targets.contains { $0 != major } }

    /// Why a rebuild cannot begin yet, and the row of the settings where that is seen to.
    @MainActor
    func heldBack(_ settings: DatabaseSettings) -> (why: String, show: String)? {
        // Its copy would go on following the old data.
        if settings.project.services?.contains(where: { $0.service.standbyOf == settings.service.id }) == true { return ("Remove its standby first, and add it again after.", "Standby") }
        if freeBytes > 0, freeBytes < needBytes { return ("The volume has \(Format.bytes(Double(freeBytes))) free, and the copy needs \(Format.bytes(Double(needBytes))).", "Volume") }
        return nil
    }
}

extension DBRebuild {
    var upgrades: Bool { doc.fromMajor != doc.toMajor }
    /// It copies, counts, switches or goes back.
    var isWorking: Bool { status == "running" || (status == "switched" && !step.isEmpty) }

    /// A failure is told for three days; then the database has long been running as before.
    var state: RebuildState? {
        if isWorking {
            let steps: [String: (Int, String)] = [
                "checking": (0, "Checking the image"), "read-only": (0, "Pausing writes"), "copying": (1, "Copying every database. Reads work, writes wait."),
                "verifying": (2, "Counting the rows on both sides. Reads work, writes wait."), "switching": (3, "Restarting on the copy"), "rolling-back": (0, "Restarting on the old data"),
            ]
            let (done, words) = steps[step] ?? (0, "Starting")
            return .running(title: step == "rolling-back" ? "Going back" : upgrades ? "Upgrading to \(doc.toMajor)" : "Rebuilding", step: words, done: done)
        }
        if status == "switched" {
            return .switched(title: upgrades ? "Upgraded from \(doc.fromVersion ?? doc.fromMajor)" : "Rebuilt \(Format.ago(switchedAt))",
                             text: "\(doc.rows > 0 ? "All \(Format.plural(Int(doc.rows), "row")) are there. " : "")The old data stays until you finish.", problem: detail.isEmpty ? nil : detail)
        }
        if status == "failed", let finishedAt, finishedAt.timeIntervalSinceNow > -3 * 86_400 {
            let why = detail.hasSuffix(".") ? String(detail.dropLast()) : detail
            // Where it takes no writes yet, or going back failed too, it does not run as before, and the reason says so.
            let after = doc.readOnly?.isEmpty == false || why.contains("runs as before") || why.contains("going back failed") ? nil : "The database runs as before."
            let text = "The \(upgrades ? "upgrade" : "rebuild") failed \(Format.ago(finishedAt)): \(why)."
            return .failed(text: [text, after].compactMap { $0 }.joined(separator: " "), why: "\(why.sentence).", after: after)
        }
        return nil
    }
}

private struct PostgresVersion: View {
    let settings: DatabaseSettings
    let version: DBPGVersion
    @State private var open = false
    @Environment(Session.self) private var session

    var body: some View {
        let state = version.rebuild?.state
        let facts = ["Sorted \(version.codePoint ? "by code point" : "as \(version.collation)")"]
        Group {
            switch state {
            case .running(let title, let step, _):
                // Going back is one step; there is nothing more to see of it.
                VersionRow(settings: settings, facts: facts, busy: title, note: step, action: version.rebuild?.step == "rolling-back" ? nil : { open = true }) { EmptyView() }
            case .failed(let text, _, _): VersionRow(settings: settings, facts: facts, note: text, tone: .danger) { if free(state) { move } }
            default: VersionRow(settings: settings, facts: facts) { if free(state) { move } }
            }
        }
        .dialog(isPresented: $open, size: state == nil && version.heldBack(settings) != nil ? .medium : .large) { RebuildDialog(settings: settings, version: version) }
        if case .switched(let title, let text, let problem) = state, let rebuild = version.rebuild {
            OldData(settings: settings, rebuild: rebuild, title: title, note: problem ?? text, failed: problem != nil)
        }
        if free(state), !version.updateImage.isEmpty {
            Row("Newer image", value: DatabaseImage.change(version.image, version.updateImage)) {
                WorkButton("Update", .secondary, .small) { try await settings.updateImage() }
            }
        }
    }

    private var move: some View {
        Button(version.goesUp ? "Upgrade…" : "Rebuild…") { open = true }.buttonStyle(.pill(.secondary, .small)).accessibilityIdentifier("rebuild")
    }

    private func free(_ state: RebuildState?) -> Bool {
        if case .switched = state { return false }
        return session.isWorkspaceAdmin && state?.isRunning != true && settings.imageWaits == nil
    }
}

/// After a rebuild: the old data is there until it is finished, and can be put back until then.
private struct OldData: View {
    let settings: DatabaseSettings
    let rebuild: DBRebuild
    let title: String
    let note: String
    let failed: Bool
    @State private var back = false
    @State private var finish = false
    @Environment(Session.self) private var session

    var body: some View {
        let name = settings.service.name, what = rebuild.upgrades ? "upgrade" : "rebuild"
        Row(title, note: note, tone: failed ? .danger : nil, stacks: true) {
            if session.isWorkspaceAdmin {
                HStack(spacing: 8) {
                    Button("Put Back…") { back = true }.buttonStyle(.pill(.secondary, .small))
                    Button("Finish…") { finish = true }.buttonStyle(.pill(.secondary, .small))
                }
            }
        }
        .confirm(rebuild.upgrades ? "Put \(name) Back on \(rebuild.doc.fromVersion ?? rebuild.doc.fromMajor)?" : "Put the Old Data of \(name) Back?", isPresented: $back,
                 text: "It restarts on the data from before the \(what), \(Format.ago(rebuild.switchedAt)). What was written since then is lost.", action: "Put Back") {
            try await owner("Put the old data of \(name) back")
            try await settings.endRebuild(back: true)
        }
        .confirm("Finish the \(what.capitalized)?", isPresented: $finish, text: "The old data (\(Format.bytes(Double(rebuild.doc.sizeBytes)))) is deleted and can no longer be put back.", action: "Finish", danger: false) {
            try await owner("Finish the \(what) of \(name)")
            try await settings.endRebuild(back: false)
        }
    }
}

/// Moves a Postgres to another version, image or sorting (ADR 0027). It asks for that first, then
/// stays to show how far it is; closed and opened again it is where the rebuild is.
private struct RebuildDialog: View {
    let settings: DatabaseSettings
    let version: DBPGVersion
    /// One that was started here is told to its end; an older one is the row's to tell.
    @State private var started: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(Route.self) private var route

    /// What a rebuild does, in order. While it does, the same lines tick one after another.
    static func steps(_ size: Int64, counted: String = "Every table is counted on both sides. If one differs, nothing changes.") -> [String] {
        ["Writes wait until it is done; reads keep working.", "Every database is copied (\(Format.bytes(Double(size)))), on the same volume.", counted, "It restarts on the copy, within seconds.",
         "The old data stays until you finish, so it can be put back."]
    }

    var body: some View {
        let name = settings.service.name, rebuild = version.rebuild
        if let rebuild, let state = rebuild.state, state.isRunning || (started != nil && rebuild.id == started) {
            let what = rebuild.upgrades ? "upgrade" : "rebuild"
            switch state {
            case .running(_, _, let done):
                DialogFrame("\(rebuild.upgrades ? "Upgrading" : "Rebuilding") \(name)") {
                    NumberedSteps(steps: Self.steps(rebuild.doc.sizeBytes), done: done, busy: true)
                } footer: { Button("Close") { dismiss() }.dialogButton(leaves: true) }
            case .switched:
                DialogFrame("\(name) runs PostgreSQL \(rebuild.doc.toMajor)") {
                    NumberedSteps(steps: Self.steps(rebuild.doc.sizeBytes, counted: "\(Format.plural(rebuild.doc.tables, "table")) and \(Format.plural(Int(rebuild.doc.rows), "row")), the same on both sides."), done: 4)
                } footer: { Button("Done") { dismiss() }.dialogButton(leaves: true) }
            case .failed(_, let why, let after):
                DialogFrame("The \(what) failed", text: after) { Trouble(why) } footer: {
                    Button("Close") { dismiss() }.dialogButton(leaves: true)
                    Button("Try Again") { started = nil }.buttonStyle(.pill(.primary)).dialogButton()
                }
            }
        } else if let held = version.heldBack(settings) {
            DialogFrame("\(version.goesUp ? "Upgrade" : "Rebuild") \(name)", text: held.why) { EmptyView() } footer: {
                Button("Cancel") { dismiss() }.dialogButton(leaves: true)
                Button("Show \(held.show)") {
                    dismiss()
                    route.settle { $0.servicePlace = .settings; $0.section = nil; $0.asked.requests = held.show.lowercased() }
                }
                .buttonStyle(.pill(.primary)).dialogButton()
            }
        } else {
            RebuildAsk(settings: settings, version: version) { started = $0 }
        }
    }
}

private struct RebuildAsk: View {
    let settings: DatabaseSettings
    let version: DBPGVersion
    let onStarted: (String?) -> Void
    @State private var target: String?
    @State private var own = false
    @State private var image = ""
    @State private var keep = false
    /// Its button was pressed without the image it needs.
    @State private var missing = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWide) private var wide

    var body: some View {
        let name = settings.service.name, picked = target ?? version.targets.first, custom = own || picked == nil
        let upgrade = !custom && picked != version.major
        DialogFrame("\(version.goesUp ? "Upgrade" : "Rebuild") \(name)",
                    // Where there is a choice, it says so itself.
                    text: version.codePoint || !version.keepLocale.isEmpty ? nil : "It sorts text as \(version.collation) now, and by code point after.") {
            VStack(alignment: .leading, spacing: 24) {
                if !version.targets.isEmpty || custom {
                    VStack(alignment: .leading, spacing: 16) {
                        if !version.targets.isEmpty {
                            choices {
                                ForEach(version.targets, id: \.self) { v in
                                    Choice("PostgreSQL \(v)", text: v != version.major ? "Up from \(version.major)" : version.serveraImage ? "To sort by code point" : "With Servera’s extensions",
                                           badge: v == version.major ? "Now" : v == version.targets.first ? "Newest" : nil, on: !custom && v == picked) { own = false; target = v }
                                }
                                Choice("Another image", text: "Citus, ParadeDB or your own", on: custom) { own = true }
                            }
                        }
                        if custom {
                            FormField("Image", hint: "Built on the official PostgreSQL image, with every extension this database uses.", error: missing ? "Enter an image" : nil) {
                                Field("Image", text: $image, prompt: "ghcr.io/acme/postgres:18", mono: true, wrong: missing, focusesFirst: true)
                                    .onChange(of: image) { missing = false }
                            }
                        }
                    }
                    .animation(.surface, value: custom)
                }
                if !version.keepLocale.isEmpty {
                    titled("Sorting") {
                        choices {
                            Choice("By code point", text: "The same on every server, after every update", badge: "Recommended", on: !keep) { keep = false }
                            Choice("As \(version.keepLocale)", text: "By language; a system update can change it", badge: "Now", on: keep) { keep = true }
                        }
                    }
                }
                titled("What happens") { NumberedSteps(steps: RebuildDialog.steps(version.sizeBytes)) }
                if let failure { Trouble(failure) }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton(upgrade ? "Upgrade" : "Rebuild", .primary) {
                failure = nil
                missing = custom && image.trimmingCharacters(in: .whitespaces).isEmpty
                guard !missing else { return }
                try await owner("\(upgrade ? "Upgrade" : "Rebuild") \(name)")
                do { onStarted(try await settings.rebuild(version: custom ? nil : picked, image: custom ? image.trimmingCharacters(in: .whitespaces) : nil, keep: keep).id) }
                catch { failure = error.localizedDescription }
            }
            .dialogButton()
        }
    }

    private func titled(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).type(.body, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    /// Two beside each other where there is room.
    private func choices(@ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: SwiftUI.GridItem(.flexible(), spacing: 8, alignment: .top), count: wide ? 2 : 1), spacing: 8, content: content)
    }
}

// MARK: - MySQL, MongoDB and Redis

/// MySQL, MariaDB and MongoDB upgrade on the data they have: the newer server opens it.
private struct InPlaceVersion: View {
    let settings: DatabaseSettings
    let upgrade: InPlaceUpgrade
    @State private var open = false
    @Environment(Session.self) private var session

    var body: some View {
        VersionRow(settings: settings) {
            if session.isWorkspaceAdmin, !upgrade.upgrades.isEmpty, settings.imageWaits == nil { Button("Upgrade…") { open = true }.buttonStyle(.pill(.secondary, .small)) }
        }
        .dialog(isPresented: $open) { InPlaceUpgradeDialog(settings: settings, upgrade: upgrade) }
    }
}

private struct InPlaceUpgradeDialog: View {
    let settings: DatabaseSettings
    let upgrade: InPlaceUpgrade
    @State private var picked: String?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let to = picked ?? upgrade.upgrades.first ?? ""
        DialogFrame("Upgrade to \(upgrade.product) \(to)") {
            VStack(alignment: .leading, spacing: 24) {
                if upgrade.upgrades.count > 1 {
                    VStack(spacing: 8) {
                        ForEach(upgrade.upgrades, id: \.self) { v in Choice("\(upgrade.product) \(v)", badge: v == upgrade.upgrades.first ? "Newest" : nil, on: v == to) { picked = v } }
                    }
                }
                NumberedSteps(steps: upgrade.steps(to: to))
                if let failure { Trouble(failure) }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Upgrade", .primary) {
                failure = nil
                try await owner("Upgrade \(settings.service.name)")
                do { try await settings.updateImage(to: to); dismiss() } catch { failure = error.localizedDescription }
            }
            .dialogButton()
        }
    }
}

/// After an upgrade MongoDB keeps its data as the older release has it, until it is told that all is well.
private struct FinishUpgrade: View {
    let settings: DatabaseSettings
    let version: DBMongoVersion
    @State private var asking = false
    @Environment(Session.self) private var session

    var body: some View {
        if let to = version.unfinished, settings.imageWaits == nil {
            Row("Upgrade to \(to)", note: "You can go back to \(version.compatibility) until you finish it. Do that once your apps work.") {
                if session.isWorkspaceAdmin { Button("Finish…") { asking = true }.buttonStyle(.pill(.secondary, .small)) }
            }
            .confirm("Finish the Upgrade to \(to)?", isPresented: $asking,
                     text: "Its data moves to the format of \(to), and MongoDB \(version.compatibility) can no longer open it. Nothing restarts.", action: "Finish", danger: false) {
                try await owner("Finish the upgrade of \(settings.service.name)")
                try await settings.finishUpgrade()
            }
        }
    }
}

private struct RedisVersion: View {
    let settings: DatabaseSettings
    let version: DBRedisVersion
    @State private var asking = false
    @Environment(Session.self) private var session

    var body: some View {
        let offer = version.updateImage.isEmpty ? nil : DatabaseImage.name(version.updateImage)
        // Valkey's bundle has modules that an older image lacks.
        let brings = version.updateImage.contains("bundle") && !version.modules.contains { $0 != "ldap" } ? "It brings JSON, search and Bloom filters. " : ""
        VersionRow(settings: settings) {
            if session.isWorkspaceAdmin, offer != nil, settings.imageWaits == nil { Button("Update…") { asking = true }.buttonStyle(.pill(.secondary, .small)) }
        }
        .confirm("Update \(settings.service.name) to \(offer ?? "")?", isPresented: $asking,
                 text: "\(brings)The next deploy restarts it on the new image. If that cannot load the data, it keeps running as it is.", action: "Update", danger: false) {
            try await settings.updateImage()
        }
        if !version.modules.isEmpty { Row("Modules", value: version.modules.map(DatabaseImage.module).joined(separator: ", ")) }
    }
}
