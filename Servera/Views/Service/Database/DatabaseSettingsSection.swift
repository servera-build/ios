import SwiftUI

/// A database's settings inside its service's Settings tab (SettingsTab.tsx, the Database section):
/// its credentials, password, version, high availability, connection pooling and extensions. A
/// standby is its database's copy: its version, extensions and password are the database's, changed
/// there, so it shows its credentials and high availability only.
struct DatabaseSettingsSection: View {
    let context: ServiceContext
    @State private var model = DBServiceModel()

    var body: some View {
        let engine = model.support?.engine ?? dbEngine(template: context.service.template)
        VStack(alignment: .leading, spacing: 28) {
            DBCredentialsSetting(context: context)
            if context.service.standbyOf != nil {
                DBHighAvailabilitySetting(context: context)
            } else {
                DBPasswordSetting(context: context)
                switch engine {
                case "postgres":
                    DBPGVersionSetting(context: context)
                    DBHighAvailabilitySetting(context: context)
                case "redis":
                    DBRedisVersionSetting(context: context)
                case "mysql":
                    DBMySQLVersionSetting(context: context)
                default:
                    EmptyView()
                }
                if engine == "postgres" {
                    DBPoolingSetting(context: context)
                    DBExtensionsSetting(context: context)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: context.service.id) { await model.load(context) }
    }
}

/// The credentials, from the database's own variables: shown, copied, never guessed.
private struct DBCredentialsSetting: View {
    let context: ServiceContext
    @State private var variables: [String: String] = [:]
    @State private var shown = false

    private struct Spec { var user: String?; var userDefault: String?; let password: String; var database: String? }

    private var spec: Spec? {
        switch context.service.template {
        case "postgres": Spec(user: "POSTGRES_USER", password: "POSTGRES_PASSWORD", database: "POSTGRES_DB")
        case "valkey", "redis": Spec(userDefault: "default", password: "REDIS_PASSWORD")
        case "mysql", "mariadb": Spec(userDefault: "root", password: "MYSQL_ROOT_PASSWORD", database: "MYSQL_DATABASE")
        case "mongo": Spec(user: "MONGO_INITDB_ROOT_USERNAME", password: "MONGO_INITDB_ROOT_PASSWORD")
        default: nil
        }
    }

    var body: some View {
        if let spec {
            PaneSection("Credentials", detail: "What apps connect with. Services in this project use them through references.") {
                #if os(macOS)
                HStack(alignment: .top, spacing: 12) {
                    macField("Username", spec.user.flatMap { variables[$0] } ?? spec.userDefault)
                    macField("Password", variables[spec.password], secret: true)
                    if let key = spec.database, variables[key] != nil {
                        macField("Database", variables[key])
                    }
                }
                #else
                CardList {
                    row("Username", spec.user.flatMap { variables[$0] } ?? spec.userDefault)
                    row("Password", variables[spec.password], secret: true)
                    if let key = spec.database, variables[key] != nil {
                        row("Database", variables[key])
                    }
                }
                #endif
            }
            .task(id: context.service.id) {
                if let v: DBVariables = try? await context.client.get("\(context.dbPath)/variables", query: context.query) {
                    variables = Dictionary(v.variables.map { ($0.key, $0.value) }, uniquingKeysWith: { $1 })
                }
            }
        }
    }

    #if os(macOS)
    /// One credential as the dashboard shows it: its label, then a read-only field with copy.
    private func macField(_ label: String, _ value: String?, secret: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
            HStack(spacing: 4) {
                Text(value.map { secret && !shown ? String(repeating: "•", count: 14) : $0 } ?? "—")
                    .ds(DS.Text.body, design: .mono, leading: .none)
                    .foregroundStyle(DS.fg)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                if secret, value != nil {
                    DSIconButton(shown ? .eyeOff : .eye, label: shown ? "Hide the password" : "Show the password", size: .sm, iconSize: 14) {
                        shown.toggle()
                    }
                }
                if let value { DSCopyButton(value: value, label: "Copy the \(label.lowercased())") }
            }
            .padding(.leading, 12).padding(.trailing, 4)
            .frame(height: DS.Control.field)
            .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        }
        .frame(maxWidth: .infinity)
    }
    #endif

    private func row(_ label: String, _ value: String?, secret: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).frame(width: 90, alignment: .leading)
            Text(value.map { secret && !shown ? String(repeating: "•", count: 14) : $0 } ?? "—")
                .font(.ui.footnote.monospaced())
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
            if secret, value != nil {
                Button { withAnimation(.snappy(duration: 0.2)) { shown.toggle() } } label: {
                    Image(systemName: shown ? "eye.slash" : "eye").font(.ui.footnote).frame(width: 30, height: 30).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.fgSubtle)
                .accessibilityLabel(shown ? "Hide the password" : "Show the password")
            }
            if let value { DBCopyButton(value: value, label: "Copy the \(label.lowercased())") }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(minHeight: 46)
    }
}

/// A new password, applied in the database and in every service that uses it; the last rotation's
/// state, followed while it runs.
private struct DBPasswordSetting: View {
    let context: ServiceContext
    @State private var rotation: DBPasswordRotation?
    @State private var confirming = false
    @State private var resetting = false
    @State private var toast: Toast?

    var body: some View {
        PaneSection(title: "Password", detail: "A new password, applied in the database and in every service that uses it.") {
            SmallButton(title: "Reset Password", busy: resetting) { confirming = true }
                .disabled(rotation?.status == "running" || !context.dbRunning)
                .opacity(rotation?.status == "running" || !context.dbRunning ? 0.4 : 1)
        } content: {
            if let r = rotation {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        StatusDot(tone: r.status == "failed" ? Theme.danger : r.status == "running" ? Theme.warning : Theme.success,
                                  pulsing: r.status == "running")
                        Text("Last rotation \(r.status) · \(relativeTime(r.startedAt))").font(.ui.subheadline).foregroundStyle(Theme.fg)
                    }
                    if let steps = r.steps, !steps.isEmpty {
                        Text(steps.joined(separator: " · ")).font(.ui.caption).foregroundStyle(Theme.fgMuted).padding(.leading, 26)
                    }
                    if let error = r.error, !error.isEmpty {
                        Text(error).font(.ui.caption).foregroundStyle(Theme.danger).padding(.leading, 26)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.card))
            }
        }
        .confirmationDialog("Reset the password of \(context.service.name)?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Reset Password", role: .destructive) { Task { await reset() } }
        } message: {
            Text("Open connections keep working. Services that use it are redeployed with the new password; until then, their new connections fail (usually under a minute).")
        }
        .task(id: context.service.id) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(rotation?.status == "running" ? 1.5 : 15))
            }
        }
        .toast($toast)
    }

    private func load() async {
        rotation = try? await context.client.get("\(context.dbPath)/database/password-rotation", query: context.query)
    }

    private func reset() async {
        guard await OwnerCheck.confirm("Reset the password of \(context.service.name)") else { return }
        resetting = true
        defer { resetting = false }
        do {
            rotation = try await context.client.call("POST", "\(context.dbPath)/database/reset-password", query: context.query, body: Empty())
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// PgBouncer beside a Postgres database (ADR 0062). It takes effect as it is switched, without a
/// deploy, and the database keeps running; apps opt in by using DATABASE_POOL_URL. A dragged pool
/// size settles before it is saved: one request, not one per step.
private struct DBPoolingSetting: View {
    let context: ServiceContext
    @State private var loaded = false
    @State private var on = false
    @State private var saved = 20
    @State private var size: Double = 20
    @State private var saving = false
    @State private var toast: Toast?

    var body: some View {
        // A stack, not a Group: an empty Group never appears, and its tasks would never start.
        VStack(alignment: .leading, spacing: 0) {
            if loaded {
                PaneSection(title: "Connection Pooling",
                            detail: "PgBouncer in front of the database. Apps that use DATABASE_POOL_URL share its connections.") {
                    Toggle("Connection Pooling", isOn: Binding(get: { on }, set: { value in Task { await toggle(value) } }))
                        .labelsHidden()
                        .tint(Theme.success)
                        .disabled(saving)
                } content: {
                    if on {
                        CardList {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Pool size").font(.ui.subheadline).foregroundStyle(Theme.fg)
                                    Spacer()
                                    Text("\(Int(size)) connections").font(.ui.subheadline.monospacedDigit()).foregroundStyle(Theme.fgMuted)
                                }
                                Slider(value: $size, in: 5...200, step: 5).tint(Theme.fg).accessibilityLabel("Pool size")
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            ValueRow(label: "Reference", value: "${{\(context.service.name).DATABASE_POOL_URL}}", mono: true, copyable: true)
                        }
                    }
                }
            }
        }
        .task(id: context.service.id) { await load() }
        .task(id: size) {
            guard loaded, on, Int(size) != saved else { return }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await put(enabled: true, poolSize: Int(size), message: "Pool size set to \(Int(size))")
        }
        .toast($toast)
    }

    private func load() async {
        guard let config: JSONValue = try? await context.client.get("\(context.dbPath)/config", query: context.query) else { return }
        on = config["database.pooling.enabled"].bool ?? false
        saved = config["database.pooling.poolSize"].int.flatMap { $0 > 0 ? $0 : nil } ?? 20
        size = Double(saved)
        loaded = true
    }

    private func toggle(_ enabled: Bool) async {
        on = enabled
        await put(enabled: enabled, poolSize: saved, message: enabled ? "Connection pooling is on" : "Connection pooling is off")
    }

    private func put(enabled: Bool, poolSize: Int, message: String) async {
        struct Pooling: Codable, Sendable { let enabled: Bool; let poolSize: Int? }
        saving = true
        defer { saving = false }
        do {
            let p: Pooling = try await context.client.call("PUT", "\(context.dbPath)/pooling", query: context.query,
                                                           body: Pooling(enabled: enabled, poolSize: poolSize))
            on = p.enabled
            if let s = p.poolSize, s > 0 { saved = s }
            toast = Toast(text: message)
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
            await load()
        }
    }
}
