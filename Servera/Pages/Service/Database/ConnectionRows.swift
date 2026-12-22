import SwiftUI

/// Where the database is reached; behind it everything a client asks for, ready to copy.
struct ConnectionRow: View {
    let settings: DatabaseSettings
    @State private var open = false
    @Environment(Session.self) private var session
    @Environment(\.isWide) private var wide

    var body: some View {
        if DatabaseKind.of(settings.service) != nil {
            let host = DatabaseKind.host(settings.service)
            if session.role == "viewer" { line(host, opens: false) } else {
                Button { open = true } label: { line(host, opens: true).contentShape(.rect) }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("connection")
                    .dialog(isPresented: $open, size: .large) { ConnectionDialog(settings: settings) }
            }
        }
    }

    private func line(_ host: String, opens: Bool) -> some View {
        HStack(spacing: 16) {
            Text("Connection").type(.body, .medium).foregroundStyle(.fg)
            Spacer(minLength: 0)
            if wide || !opens { Text(host).type(.caption, mono: true).foregroundStyle(.fgMuted).lineLimit(1).truncationMode(.middle) }
            if opens { Chevron() }
        }
        .padding(.horizontal, 20)
        .frame(minHeight: Size.row)
        .accessibilityElement(children: .combine)
    }
}

/// Everything a client asks for, a press away beside the database's state. For those who may read its variables.
struct ConnectButton: View {
    let project: ProjectModel
    let item: CanvasService
    @State private var open = false
    @Environment(Session.self) private var session

    var body: some View {
        if session.canDeploy, DatabaseKind.of(item.service) != nil {
            Button("Connect") { open = true }
                .buttonStyle(.pill())
                .accessibilityIdentifier("connect")
                .dialog(isPresented: $open, size: .large) { ConnectionDialog(settings: DatabaseSettings(project, item)) }
        }
    }
}

/// How a database is reached, in one line: its connection string without the password, the public one
/// where it has one. `otherwise` stands there for whoever may not read it, and for one Servera does not know.
struct ConnectionString<Otherwise: View>: View {
    let project: ProjectModel
    let item: CanvasService
    @ViewBuilder let otherwise: Otherwise
    @State private var way: DatabaseWay?
    @State private var failed = false
    @Environment(Session.self) private var session

    var body: some View {
        if !session.canDeploy || DatabaseKind.of(item.service) == nil || item.condition.is == "none" || (failed && way == nil) { otherwise } else {
            Pane {
                HStack(spacing: 16) {
                    if let way {
                        let text = way.url ?? "\(way.host):\(way.port)"
                        Text(verbatim: DatabaseWay.masked(text, "•••")).type(.body, .medium).foregroundStyle(.fg).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if way.id == .inside { Text("Private").type(.body).foregroundStyle(.fgMuted).fixedSize() }
                        CopyButton(text, label: "Copy Connection String").padding(.trailing, -10)
                    } else {
                        Skeleton(width: 288)
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 20)
                .frame(minHeight: Size.row)
                .accessibilityIdentifier("connection-string")
            }
            // Another deployment may have come with another password or another way in.
            .task(id: "\(item.id) \(item.deployment?.id.uuidString ?? "")") {
                do {
                    way = DatabaseWay.all(item.service, try await DatabaseSettings(project, item).variables()).last { $0.id != .pooled }
                    failed = way == nil
                } catch where dbCancelled(error) {} catch { failed = true }
            }
        }
    }
}

private struct ConnectionDialog: View {
    let settings: DatabaseSettings
    @State private var ways: [DatabaseWay]?
    @State private var failure: String?
    @State private var picked = DatabaseWay.Kind.inside
    @State private var shown = false
    @Environment(\.dismiss) private var dismiss
    @Environment(Route.self) private var route

    var body: some View {
        DialogFrame("Connect to \(settings.service.name)") {
            if let ways, let way = ways.first(where: { $0.id == picked }) ?? ways.first {
                VStack(alignment: .leading, spacing: 12) {
                    if ways.count > 1 { Segmented("From", selection: $picked, options: ways.map { ($0.id, $0.id.label) }) }
                    facts(way, among: ways)
                }
            } else if let failure {
                PageError(failure) { await read() }.frame(minHeight: 280)
            } else { waiting }
        }
        .task { await read() }
    }

    private func read() async {
        failure = nil
        do { ways = DatabaseWay.all(settings.service, try await settings.variables()) } catch where dbCancelled(error) {} catch { failure = error.localizedDescription }
    }

    private func facts(_ way: DatabaseWay, among ways: [DatabaseWay]) -> some View {
        VStack(spacing: 0) {
            if let url = way.url { FactLine("URL", copies: url, shown: shown ? url : DatabaseWay.masked(url)); Hairline() }
            if let reference = way.reference { FactLine("Reference", copies: reference); Hairline() }
            FactLine("Host", copies: way.host)
            Hairline()
            FactLine("Port", copies: way.port)
            Hairline()
            FactLine("User", copies: way.user)
            Hairline()
            if let password = way.password {
                FactLine("Password", copies: password, shown: shown ? password : DatabaseWay.dots) {
                    IconButton(shown ? .eyeOff : .eye, shown ? "Hide" : "Show", size: 16) { shown.toggle() }
                }
            } else { FactLine("Password", says: "Sealed") }
            if let database = way.database { Hairline(); FactLine("Database", copies: database) }
            if !settings.isStandby, !ways.contains(where: { $0.id == .outside }) {
                Hairline()
                Button {
                    dismiss()
                    route.settle { $0.servicePlace = .settings; $0.section = "networking" }
                } label: {
                    HStack(spacing: 12) { FactLine("Public", says: "Off"); Chevron() }.contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Networking")
            }
        }
    }

    private var waiting: some View {
        VStack(spacing: 0) {
            ForEach(Array([288, 176, 208, 40, 64, 80, 48].enumerated()), id: \.offset) { index, width in
                if index > 0 { Hairline() }
                HStack(spacing: 12) {
                    Skeleton(width: 48).frame(width: 84, alignment: .leading)
                    Skeleton(width: min(CGFloat(width), 200))
                    Spacer(minLength: 0)
                }
                .frame(height: 48)
            }
        }
        .accessibilityElement().accessibilityLabel("Loading")
    }
}

/// One thing a client asks for, and its copy.
struct FactLine<End: View>: View {
    let name: String
    /// As wide as the longest name beside it.
    var column: CGFloat = 84
    let copies: String?
    let text: String
    let end: End

    init(_ name: String, copies: String, shown: String? = nil, column: CGFloat = 84, @ViewBuilder end: () -> End) {
        self.name = name
        self.column = column
        self.copies = copies
        text = shown ?? copies
        self.end = end()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(name).type(.body).foregroundStyle(.fgMuted).lineLimit(2).frame(width: column, alignment: .leading)
            words.type(copies == nil ? .body : .caption, mono: copies != nil).foregroundStyle(copies == nil ? .fgMuted : .fg)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            HStack(spacing: 0) {
                end
                if let copies { CopyButton(copies, label: "Copy \(name)") }
            }
            .padding(.trailing, -10)
        }
        .frame(minHeight: 48)
    }
}

extension FactLine {
    /// On a touch screen an address takes two lines. It may break anywhere there, or a hyphen that is
    /// not part of it would stand at the break; what is then in the text is not to be selected.
    @ViewBuilder
    fileprivate var words: some View {
        if Size.target < 40 || copies == nil { Text(verbatim: text).textSelection(.enabled) } else {
            Text(verbatim: text.map(String.init).joined(separator: "\u{200B}")).accessibilityLabel(text)
        }
    }
}

extension FactLine where End == EmptyView {
    init(_ name: String, copies: String, shown: String? = nil, column: CGFloat = 84) { self.init(name, copies: copies, shown: shown, column: column) { EmptyView() } }

    /// What cannot be copied, only said.
    init(_ name: String, says: String, column: CGFloat = 84) {
        self.name = name
        self.column = column
        copies = nil
        text = says
        end = EmptyView()
    }
}

/// How the clients of an engine name what they ask for.
struct DatabaseKind {
    let scheme: String
    let port: Int
    let user: String
    var userKey: String?
    let passwordKey: String
    var databaseKey: String?
    /// What the names of its connection variables start with.
    let prefix: String

    static func of(_ service: Service) -> DatabaseKind? {
        switch service.template {
        case "postgres": DatabaseKind(scheme: "postgresql", port: 5432, user: "postgres", userKey: "POSTGRES_USER", passwordKey: "POSTGRES_PASSWORD", databaseKey: "POSTGRES_DB", prefix: "DATABASE")
        case "mysql", "mariadb": DatabaseKind(scheme: "mysql", port: 3306, user: "root", passwordKey: "MYSQL_ROOT_PASSWORD", databaseKey: "MYSQL_DATABASE", prefix: "MYSQL")
        case "redis", "valkey": DatabaseKind(scheme: "redis", port: 6379, user: "default", passwordKey: "REDIS_PASSWORD", prefix: "REDIS")
        case "mongo": DatabaseKind(scheme: "mongodb", port: 27017, user: "mongo", userKey: "MONGO_INITDB_ROOT_USERNAME", passwordKey: "MONGO_INITDB_ROOT_PASSWORD", prefix: "MONGO")
        default: nil
        }
    }

    static func host(_ service: Service) -> String { "\(service.slug ?? service.name.lowercased()).servera.internal" }
}

/// One way to a database, from its own variables.
struct DatabaseWay: Identifiable {
    /// From inside Servera, through its pooler, or from the internet.
    enum Kind: Hashable {
        case inside, pooled, outside
        var label: String { switch self { case .inside: "Private"; case .pooled: "Pooled"; case .outside: "Public" } }
    }

    let id: Kind
    /// Not when the password is sealed: Servera does not give it out then.
    var url: String?
    /// What the variables of another service say to get it. A standby has none.
    let reference: String?
    let host: String
    let port: String
    let user: String
    let password: String?
    let database: String?

    static let dots = "••••••••"

    /// The ways that are open now, the private one first.
    static func all(_ service: Service, _ v: [String: String]) -> [DatabaseWay] {
        guard let kind = DatabaseKind.of(service) else { return [] }
        func value(_ key: String?) -> String? { key.flatMap { v[$0] }.flatMap { $0.isEmpty ? nil : $0 } }
        let user = value(kind.userKey) ?? kind.user, password = value(kind.passwordKey), database = value(kind.databaseKey)
        func way(_ id: Kind, _ name: String, _ host: String, _ port: String) -> DatabaseWay {
            DatabaseWay(id: id, url: value(name), reference: value(name) != nil || service.standbyOf == nil ? "${{\(service.name).\(name)}}" : nil,
                        host: host, port: port, user: user, password: password, database: database)
        }
        var own = way(.inside, "\(kind.prefix)_URL", DatabaseKind.host(service), String(kind.port))
        // A standby has the database's credentials and no address of its own among its variables.
        if own.url == nil, let password {
            func quoted(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_.!~*'()"))) ?? text }
            own.url = "\(kind.scheme)://\(quoted(user)):\(quoted(password))@\(own.host):\(own.port)\(database.map { "/\($0)" } ?? "")"
        }
        var ways = [own]
        // Not read as a URL: the password stands in it as it is, with whatever it holds.
        if let at = value("\(kind.prefix)_POOL_URL")?.groups(#"@([^@:/]+):(\d+)(?:/[^@]*)?$"#), let host = at[1], let port = at[2] {
            ways.append(way(.pooled, "\(kind.prefix)_POOL_URL", host, port))
        }
        if let host = value("SERVERA_TCP_PROXY_DOMAIN"), let port = value("SERVERA_TCP_PROXY_PORT") { ways.append(way(.outside, "\(kind.prefix)_PUBLIC_URL", host, port)) }
        return ways
    }

    /// The password may hold an @ of its own; the last one ends it.
    static func masked(_ url: String, _ dots: String = dots) -> String {
        guard let part = url.groups(#"^(\w+://[^:@/]*:)(.+)(@[^@]*)$"#), let before = part[1], let after = part[3] else { return url }
        return before + dots + after
    }
}

/// A new password, set in the database and in every service that uses it.
struct PasswordRow: View {
    let settings: DatabaseSettings
    @State private var asking = false
    @Environment(Session.self) private var session

    var body: some View {
        let last = settings.rotation, busy = last?.status == "running"
        if session.isWorkspaceAdmin || busy {
            Row("Password", note: busy ? last?.steps?.last : last?.status == "failed" ? "The last reset failed: \(last?.error ?? "no reason was given")" : nil,
                tone: last?.status == "failed" ? .danger : nil,
                value: busy ? nil : last?.status == "succeeded" ? "Changed \(Format.ago(last?.finishedAt ?? last?.startedAt))" : nil) {
                if busy { BusyWords("Resetting…") } else {
                    Button("Reset…") { asking = true }.buttonStyle(.pill(.secondary, .small)).disabled(!settings.running)
                        .help(settings.running ? "" : "The database has to be running")
                }
            }
            .confirm("Reset the Password of \(settings.service.name)?", isPresented: $asking,
                     text: "The services that use it are deployed again with the new one. Open connections stay; new ones fail until then, usually for less than a minute.",
                     action: "Reset", danger: false) {
                try await owner("Reset the password of \(settings.service.name)")
                try await settings.resetPassword()
            }
        }
    }
}

/// Something is under way, in a row.
struct BusyWords: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(spacing: 8) { Spinner(size: 14); Text(text).type(.body).foregroundStyle(.fgMuted).lineLimit(1) }.accessibilityElement(children: .combine)
    }
}

/// PgBouncer beside a Postgres (ADR 0062). It takes effect as it is switched, without a deploy; apps
/// go through it once they use its reference, which stands under the switch while it is on.
struct PoolingRows: View {
    let settings: DatabaseSettings
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide

    var body: some View {
        let may = session.role != "viewer", now = settings.pooling
        if may {
            SwitchRow("Connection pooling", isOn: Binding { now?.enabled ?? false } set: { save(DatabasePooling(enabled: $0, poolSize: now?.poolSize)) }).disabled(now == nil)
        } else {
            Row("Connection pooling", value: now.map { $0.enabled ? "On" : "Off" })
        }
        if now?.enabled == true {
            let reference = "${{\(settings.service.name).DATABASE_POOL_URL}}"
            Row("Pooled connection", trail: {
                if wide { Text(reference).type(.caption, mono: true).foregroundStyle(.fgMuted).lineLimit(1).truncationMode(.middle).padding(.trailing, -10) }
                CopyButton(reference, label: "Copy Reference").padding(.trailing, -10)
            })
            let size = now?.poolSize.flatMap { $0 > 0 ? $0 : nil } ?? PoolSize.usual
            if may { PoolSize(size: size) { save(DatabasePooling(enabled: true, poolSize: $0)) } } else { Row("Pool size", value: Format.count(size)) }
        }
    }

    private func save(_ next: DatabasePooling) {
        Task { do { try await settings.setPooling(next) } catch { toasts.fail(error) } }
    }
}

/// How many of the database's connections it shares out. Saved once the typing or stepping stops.
private struct PoolSize: View {
    static let usual = 20, range = 1...1000
    let size: Int
    let save: (Int) -> Void
    @State private var typed: String?
    @FocusState private var focused: Bool

    private var number: Int? { Int(typed ?? String(size)).flatMap { Self.range.contains($0) ? $0 : nil } }

    var body: some View {
        Row("Pool size", note: number == nil && typed?.isEmpty == false ? "Between 1 and 1,000" : nil, tone: .danger) {
            HStack(spacing: 0) {
                step(.minus, "Fewer connections", -1)
                TextField("Pool size", text: Binding { typed ?? String(size) } set: { typed = $0.filter(\.isNumber) })
                    .textFieldStyle(.plain).type(.body).monospacedDigit().foregroundStyle(.fg).multilineTextAlignment(.center)
                    .focused($focused).frame(width: 48)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .onSubmit(settle)
                    .onKeyPress(.upArrow) { move(1); return .handled }
                    .onKeyPress(.downArrow) { move(-1); return .handled }
                    .onKeyPress(.escape) { typed == nil ? .ignored : { typed = nil; return .handled }() }
                step(.plus, "More connections", 1)
            }
            .frame(height: Size.button)
            .modifier(FieldGround(focused: focused, wrong: number == nil && typed?.isEmpty == false))
        }
        .onChange(of: focused) { if !focused { if typed?.isEmpty == true { typed = nil } else { settle() } } }
        .onDisappear(perform: settle)
        .task(id: typed) {
            guard typed != nil else { return }
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { settle() }
        }
    }

    private func step(_ icon: Icons, _ label: String, _ by: Int) -> some View {
        Button { move(by) } label: { Icon(icon, size: 16).foregroundStyle(.fgMuted).frame(width: Size.button, height: Size.button).contentShape(.rect) }
            .buttonStyle(QuietRound()).buttonRepeatBehavior(.enabled).accessibilityLabel(label)
            .disabled(number.map { $0 + by < Self.range.lowerBound || $0 + by > Self.range.upperBound } ?? true)
    }

    /// By fives, on fives: 20, 25, 30.
    private func move(_ by: Int) {
        let now = number ?? size, next = by > 0 ? now / 5 * 5 + 5 : (now - 1) / 5 * 5
        typed = String(min(Self.range.upperBound, max(Self.range.lowerBound, next)))
    }

    private func settle() {
        guard typed != nil, let number else { return }
        if number != size { save(number) }
        typed = nil
    }
}
