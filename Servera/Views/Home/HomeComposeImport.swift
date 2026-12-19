import SwiftUI
import UniformTypeIdentifiers

// Importing a Docker Compose file (features/compose): pasted, chosen from Files, or fetched from a
// URL; read by the installation as it is typed, its services listed as they will be made, each with
// its choices (a managed database, how it is reached); its variables filled or generated; then one
// import into a new project.

struct HomeComposePreview: Decodable, Sendable {
    let content: String
    let plan: HomeComposePlan
    /// Where each service's card lands on the canvas, as the project will lay them out (x, y).
    let positions: [String: [Double]]?
}

struct HomeComposePlan: Decodable, Sendable {
    struct Variable: Decodable, Sendable, Identifiable {
        let name: String
        let required: Bool
        let secret: Bool?
        let `default`: String?
        let usedBy: [String]
        var id: String { name }
    }
    struct Skipped: Decodable, Sendable { let name: String; let reason: String }
    let services: [HomeComposeService]
    let variables: [Variable]
    let skipped: [Skipped]?
    let notes: [String]?
}

struct HomeComposeService: Decodable, Sendable, Identifiable {
    struct Build: Decodable, Sendable { let context: String; let dockerfile: String? }
    struct Volume: Decodable, Sendable { let path: String; let source: String?; let bind: Bool? }
    struct Note: Decodable, Sendable { let what: String; let why: String }
    struct Rewrite: Decodable, Sendable { let variable: String; let from: String; let why: String }
    let name: String
    let slug: String
    let image: String
    var managed: Bool
    var `public`: String
    let database: String?
    let version: String?
    let build: Build?
    let port: Int?
    let startCommand: String?
    let healthcheckPath: String?
    let replicas: Int?
    let cpus: Double?
    let memoryMB: Int?
    let restart: String?
    let volumes: [Volume]?
    let variables: [String: String]
    let rewrites: [Rewrite]?
    let notCarried: [Note]?
    let uses: [String]?
    var id: String { name }

    static let databaseNames = ["postgres": "PostgreSQL", "mysql": "MySQL", "mariadb": "MariaDB", "redis": "Redis",
                                "valkey": "Redis (Valkey)", "mongo": "MongoDB"]

    /// What the planned service becomes, in a few words.
    var becomes: String {
        if managed, let database {
            return [Self.databaseNames[database] ?? database, version, "· managed"].compactMap { $0 }.joined(separator: " ")
        }
        if let build { return "Builds from \(build.context)" }
        return image
    }

    var icon: ServiceIcon {
        ServiceIcon(kind: managed ? "database" : "app", template: managed ? database : nil, icon: managed ? database : nil,
                    sourceType: !image.isEmpty ? "image" : build != nil ? "repo" : nil, repo: nil, image: image, size: 26)
    }
}

/// A choice made for one service: a managed database or the file's image, how it is reached.
struct HomeComposeChoice: Codable, Sendable, Hashable {
    var managed: Bool?
    var `public`: String?
}

private struct HomeComposeRequest: Encodable, Sendable, Hashable {
    var content: String?
    var url: String?
    var values: [String: String]
    var choices: [String: HomeComposeChoice]
}

struct HomeComposeImport: View {
    let model: HomeNewProjectModel
    /// The project the services join (the Mac's project palette and a file dropped on its canvas);
    /// nil, the import makes a new project.
    var into: (project: UUID, environment: UUID, name: String)?
    /// A file already read (dropped on the canvas).
    var initialContent: String?

    enum Source: String, CaseIterable { case paste = "Paste", file = "File", url = "URL" }

    @State private var source: Source = .paste
    @State private var content = ""
    @State private var url = ""
    @State private var values: [String: String] = [:]
    @State private var choices: [String: HomeComposeChoice] = [:]
    @State private var name = ""
    @State private var preview: HomeComposePreview?
    @State private var problem: String?
    @State private var reading = false
    @State private var fetching = false
    @State private var importing = false
    @State private var choosingFile = false
    @State private var selected: String?
    @State private var selection: TextSelection?
    @FocusState private var editorFocused: Bool

    private static let example = """
    services:
      wordpress:
        image: wordpress:6
        ports: ["80:80"]
        environment:
          WORDPRESS_DB_HOST: db
          WORDPRESS_DB_USER: wordpress
          WORDPRESS_DB_PASSWORD: ${DB_PASSWORD}
          WORDPRESS_DB_NAME: wordpress
        volumes:
          - wordpress:/var/www/html
        depends_on: [db]

      db:
        image: mariadb:11.4
        environment:
          MARIADB_DATABASE: wordpress
          MARIADB_USER: wordpress
          MARIADB_PASSWORD: ${DB_PASSWORD}
          MARIADB_RANDOM_ROOT_PASSWORD: "1"
        volumes:
          - db:/var/lib/mysql

    volumes:
      wordpress:
      db:

    """

    private var request: HomeComposeRequest { HomeComposeRequest(content: content, values: values, choices: choices) }
    private var plan: HomeComposePlan? { content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : preview?.plan }
    private var missing: [HomeComposePlan.Variable] {
        (plan?.variables ?? []).filter { $0.required && (values[$0.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    }
    private var defaultName: String {
        (plan?.services.first { !$0.managed && $0.database == nil } ?? plan?.services.first)?.name ?? "compose"
    }
    private var error: String? { content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : problem }
    /// The YAML parser names the line it stopped at.
    private var errorLine: Int? { error.flatMap { $0.firstMatch(of: /\bline (\d+)\b/).flatMap { Int($0.1) } } }
    private var canImport: Bool {
        guard let plan else { return false }
        return !plan.services.isEmpty && error == nil && missing.isEmpty && !reading && !importing
    }

    var body: some View {
        PaneScroll {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Where the file comes from", selection: $source) {
                    ForEach(Source.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                switch source {
                case .url: urlField
                case .file:
                    Button { choosingFile = true } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "doc.badge.arrow.up").font(.ui.title3)
                            Text("Choose \(Text("docker-compose.yml").font(.ui.footnote.monospaced()))").font(.ui.subheadline)
                        }
                        .foregroundStyle(Theme.fgMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 22)
                        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                case .paste: EmptyView()
                }
                editor
                if let error {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.circle")
                        Text(error).frame(maxWidth: .infinity, alignment: .leading)
                        if let line = errorLine {
                            Button("Go to Line \(line)") { goTo(line: line) }.font(.ui.caption.weight(.medium)).underline()
                        }
                    }
                    .font(.ui.caption)
                    .foregroundStyle(Theme.danger)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.danger.opacity(0.12), in: .rect(cornerRadius: Theme.control))
                }
            }
            previewSection
            if let plan, !plan.variables.isEmpty { variables(plan) }
        }
        .safeAreaInset(edge: .bottom) { footer }
        .navigationTitle("Import a Docker Compose file")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.yaml, .plainText, .text]) { result in read(result) }
        .sheet(item: Binding(get: { selected.flatMap { name in plan?.services.first { $0.name == name } } }, set: { selected = $0?.name })) { service in
            HomeComposeInspector(service: shown(service), choose: { choose(service, $0) })
        }
        .task(id: request) { await readPreview() }
        .onAppear { if let initialContent, content.isEmpty { content = initialContent } }
    }

    // MARK: Pieces

    private var urlField: some View {
        HStack(spacing: 8) {
            TextField("https://github.com/owner/repo/blob/main/compose.yaml", text: $url)
                .font(.ui.footnote.monospaced())
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit { Task { await fetch() } }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                .accessibilityLabel("URL of the Compose file")
            SmallButton(title: "Fetch", systemImage: "link", busy: fetching) { Task { await fetch() } }
                .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var editor: some View {
        TextEditor(text: $content, selection: $selection)
            .font(.ui.footnote.monospaced())
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .scrollContentBackground(.hidden)
            .focused($editorFocused)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(height: 240)
            .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.card))
            .overlay(alignment: .topLeading) {
                if content.isEmpty {
                    Text("services:\n  web:\n    image: nginx\n    ports: [\"80:80\"]")
                        .font(.ui.footnote.monospaced())
                        .foregroundStyle(Theme.fgSubtle)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: Theme.card)
                .strokeBorder(error != nil ? Theme.danger.opacity(0.5) : editorFocused ? Theme.accent : Theme.border, lineWidth: editorFocused ? 1.5 : 1))
            .accessibilityLabel("Compose file")
            #if os(macOS)
            // YAML takes no tabs: Tab indents with two spaces, as the web's editor does.
            .onKeyPress(.tab) {
                indent()
                return .handled
            }
            #endif
    }

    #if os(macOS)
    private func indent() {
        var range = content.endIndex..<content.endIndex
        if case .selection(let picked) = selection?.indices { range = picked }
        let offset = content.distance(from: content.startIndex, to: range.lowerBound) + 2
        content.replaceSubrange(range, with: "  ")
        selection = TextSelection(insertionPoint: content.index(content.startIndex, offsetBy: min(offset, content.count)))
    }
    #endif

    @ViewBuilder
    private var previewSection: some View {
        if let plan, !plan.services.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                summary(plan)
                CardList {
                    ForEach(plan.services) { s in plannedRow(shown(s)) }
                }
                .opacity(error != nil ? 0.4 : reading ? 0.8 : 1)
            }
        } else {
            VStack(spacing: 10) {
                Text(!content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && preview == nil && problem == nil ? "Reading the file…" : "Your services appear here")
                    .font(.ui.title3.weight(.semibold))
                    .foregroundStyle(Theme.fg)
                Text("Paste a Compose file, drop one, or give its URL. Each service becomes a Servera service, and its databases become managed ones, with backups. Nothing is created until you import.")
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fgMuted)
                    .multilineTextAlignment(.center)
                if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Try an Example") {
                        content = Self.example
                        source = .paste
                    }
                    .buttonStyle(HomeCompactButton())
                    .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        }
    }

    /// What the import makes, in one line, and what it leaves out.
    private func summary(_ plan: HomeComposePlan) -> some View {
        let dbs = plan.services.filter(\.managed).count
        let domains = plan.services.filter { $0.public == "domain" }.count
        let builds = plan.services.filter { $0.build != nil }.count
        let notes = plan.services.reduce(0) { $0 + ($1.notCarried?.count ?? 0) }
        let parts = [homePlural(plan.services.count, "service"),
                     dbs > 0 ? homePlural(dbs, "managed database") : nil,
                     domains > 0 ? homePlural(domains, "domain") : nil,
                     builds > 0 ? "\(builds) to connect to a repository" : nil].compactMap { $0 }
        let extra = (plan.skipped ?? []).map { "\($0.name) is left out: \($0.reason)." } + (plan.notes ?? [])
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(Theme.fgMuted)
                Text("\(parts.joined(separator: " · "))\(notes > 0 ? Text(" · \(homePlural(notes, "setting")) not carried over").foregroundStyle(Theme.warning) : Text(""))")
                    .foregroundStyle(Theme.fg)
            }
            .font(.ui.caption)
            ForEach(extra, id: \.self) { line in
                Label(line, systemImage: "info.circle").font(.ui.caption).foregroundStyle(Theme.fgMuted).labelStyle(HomeTightLabel())
            }
        }
    }

    /// A planned service as its card will look: its mark, what it becomes, how it is reached, the
    /// services it uses, and its first volume.
    private func plannedRow(_ s: HomeComposeService) -> some View {
        let reach: (String, String) = s.build != nil ? ("wrench.and.screwdriver", "Needs its repository")
            : s.public == "domain" ? ("globe", "Domain") : s.public == "tcp" ? ("cable.connector.horizontal", "TCP proxy") : ("lock", "Private")
        let notes = s.notCarried?.count ?? 0
        return Button { selected = s.name } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    s.icon
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.name).font(.ui.body.weight(.semibold)).foregroundStyle(Theme.fg).lineLimit(1)
                        Text(s.becomes).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle).padding(.top, 4)
                }
                HStack(spacing: 8) {
                    Label(reach.1, systemImage: reach.0)
                        .foregroundStyle(s.build != nil ? Theme.warning : Theme.fgMuted)
                    if s.public == "domain", let port = s.port { Text(":\(port)").font(.ui.caption.monospaced()).foregroundStyle(Theme.fgSubtle) }
                    Spacer(minLength: 8)
                    if notes > 0 {
                        Label("\(notes)", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.warning)
                            .accessibilityLabel(homePlural(notes, "setting") + " not carried over")
                    }
                }
                .font(.ui.subheadline.weight(.medium))
                .labelStyle(HomeTightLabel())
                if let uses = s.uses, !uses.isEmpty {
                    Label("Uses \(uses.joined(separator: ", "))", systemImage: "arrow.down.right")
                        .font(.ui.caption).foregroundStyle(Theme.fgSubtle).labelStyle(HomeTightLabel())
                }
                if let volume = s.volumes?.first {
                    HStack(spacing: 6) {
                        Image(systemName: "externaldrive")
                        Text(volume.path).font(.ui.caption.monospaced()).lineLimit(1)
                        if (s.volumes?.count ?? 0) > 1 { Text("+\((s.volumes?.count ?? 1) - 1)") }
                    }
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
                }
            }
            .padding(16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("planned-\(s.name)")
    }

    private func variables(_ plan: HomeComposePlan) -> some View {
        let empty = plan.variables.filter { $0.secret == true && (values[$0.name] ?? "").isEmpty }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Variables · \(plan.variables.count)").font(.ui.headline).foregroundStyle(Theme.fg)
                Spacer()
                if !empty.isEmpty {
                    SmallButton(title: empty.count == 1 ? "Generate Secret" : "Generate Secrets", systemImage: "wand.and.stars") {
                        for v in empty { values[v.name] = Self.secret() }
                    }
                }
            }
            CardList {
                ForEach(plan.variables) { v in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(v.name).font(.ui.caption.monospaced().weight(.medium)).foregroundStyle(Theme.fg)
                            if v.required && (values[v.name] ?? "").isEmpty {
                                Circle().fill(Theme.warning).frame(width: 6, height: 6).accessibilityLabel("needs a value")
                            }
                            Spacer(minLength: 8)
                            Text(v.usedBy.joined(separator: ", ")).font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(1)
                        }
                        HStack(spacing: 6) {
                            TextField(v.default.map { "\($0) (default)" } ?? (v.required ? "needs a value" : ""),
                                      text: Binding(get: { values[v.name] ?? "" }, set: { values[v.name] = $0 }))
                                .font(.ui.footnote.monospaced())
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 10)
                                .frame(height: 36)
                                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                                .accessibilityLabel(v.name)
                            if v.secret == true {
                                Button { values[v.name] = Self.secret() } label: {
                                    Image(systemName: "wand.and.stars").font(.ui.footnote).frame(width: 36, height: 36)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.fgMuted)
                                .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
                                .accessibilityLabel("Generate \(v.name)")
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let plan, !plan.services.isEmpty, into == nil {
                TextField(defaultName, text: $name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                    .accessibilityLabel("Project name")
            }
            if !missing.isEmpty {
                Text(missing.count == 1 ? "\(missing[0].name) needs a value." : "\(missing.count) variables need a value.")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.warning)
            }
            Button { Task { await runImport() } } label: {
                HStack(spacing: 8) {
                    if importing { ProgressView().tint(Theme.accentFg) }
                    Text(plan.map { $0.services.isEmpty ? "Import" : "Import \(homePlural($0.services.count, "Service"))" } ?? "Import")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canImport)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Theme.bg)
    }

    // MARK: Behaviour

    /// The person's choice shows at once; the plan that follows it arrives a moment later.
    private func shown(_ s: HomeComposeService) -> HomeComposeService {
        var s = s
        if let managed = choices[s.name]?.managed { s.managed = managed }
        if let pub = choices[s.name]?.public { s.public = pub }
        return s
    }

    private func choose(_ s: HomeComposeService, _ change: HomeComposeInspector.Change) {
        var c = choices[s.name] ?? HomeComposeChoice()
        switch change {
        case .managed(let managed):
            c.managed = managed
            c.public = managed && s.public == "domain" ? "" : nil
        case .public(let pub):
            c.public = pub
        }
        choices[s.name] = c
    }

    private func readPreview() async {
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            problem = nil
            reading = false
            return
        }
        reading = true
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        do {
            let answer: HomeComposePreview = try await model.client.post("/compose/preview", body: request)
            guard !Task.isCancelled else { return }
            preview = answer
            problem = nil
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            problem = homeMessage(error)
        }
        reading = false
    }

    private func fetch() async {
        let address = url.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty else { return }
        fetching = true
        defer { fetching = false }
        do {
            let answer: HomeComposePreview = try await model.client.post("/compose/preview",
                                                                         body: HomeComposeRequest(url: address, values: values, choices: choices))
            content = answer.content
            preview = answer
            source = .paste
            model.toast = Toast(text: "Fetched the file")
        } catch {
            model.toast = Toast(text: homeMessage(error), failed: true)
        }
    }

    private func read(_ result: Result<URL, Error>) {
        guard case .success(let file) = result else { return }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= 256 * 1024 else {
            model.toast = Toast(text: "The file is larger than 256 KiB", failed: true)
            return
        }
        if let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) {
            content = text
            source = .paste
        }
    }

    private func goTo(line: Int) {
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        let offset = lines.prefix(line - 1).reduce(0) { $0 + $1.count + 1 }
        let index = content.index(content.startIndex, offsetBy: min(offset, content.count))
        editorFocused = true
        selection = TextSelection(insertionPoint: index)
    }

    private func runImport() async {
        importing = true
        defer { importing = false }
        if let into {
            do {
                struct Body: Encodable, Sendable { let content: String; let values: [String: String]; let choices: [String: HomeComposeChoice] }
                let _: [HomeServiceRef] = try await model.client.post("/projects/\(into.project.uuidString)/compose",
                                                                      body: Body(content: content, values: values, choices: choices))
                model.onCreated(HomeCreated(projectID: into.project, environmentID: into.environment,
                                            note: "Imported \(homePlural(plan?.services.count ?? 0, "service")) into \(into.name)"))
            } catch {
                model.toast = Toast(text: homeMessage(error), failed: true)
            }
            return
        }
        do {
            let created = try await model.createProject(name: name.trimmingCharacters(in: .whitespaces).homeNonEmpty ?? defaultName)
            struct Body: Encodable, Sendable { let content: String; let values: [String: String]; let choices: [String: HomeComposeChoice] }
            let _: [HomeServiceRef] = try await model.client.post("/projects/\(created.project.id.uuidString)/compose",
                                                                  body: Body(content: content, values: values, choices: choices))
            model.onCreated(HomeCreated(projectID: created.project.id, environmentID: created.environment.id,
                                        note: "Imported \(homePlural(plan?.services.count ?? 0, "service"))"))
        } catch {
            model.toast = Toast(text: homeMessage(error), failed: true)
        }
    }

    /// A random secret of 32 letters and digits that are not mistaken for each other.
    static func secret() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        var generator = SystemRandomNumberGenerator()
        return String((0..<32).map { _ in alphabet[Int(generator.next() % UInt64(alphabet.count))] })
    }
}

/// One planned service (ComposeInspector.tsx): what it becomes, the choices it offers, and what
/// is not carried over.
struct HomeComposeInspector: View {
    let service: HomeComposeService
    let choose: (Change) -> Void
    @Environment(\.dismiss) private var dismiss

    enum Change { case managed(Bool), `public`(String) }

    var body: some View {
        let s = service
        NavigationStack {
            PaneScroll {
                HStack(alignment: .top, spacing: 14) {
                    s.icon
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.name).font(.ui.title3.weight(.semibold)).foregroundStyle(Theme.fg)
                        Text(s.becomes).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                    }
                }
                if let database = s.database, s.build == nil {
                    CardList {
                        ToggleRow(label: "Managed database",
                                  detail: s.managed
                                    ? "\(HomeComposeService.databaseNames[database] ?? database) \(s.version ?? ""), with daily backups, point-in-time recovery, the database browser and upgrades. Its credentials come from the file."
                                    : "The file's image as it is (\(s.image)): a plain container, without backups.",
                                  isOn: Binding(get: { s.managed }, set: { choose(.managed($0)) }))
                    }
                }
                group("From outside") {
                    Picker("Reached from outside", selection: Binding(get: { s.public }, set: { choose(.public($0)) })) {
                        if !s.managed && s.build == nil { Text("Domain").tag("domain") }
                        if s.build == nil { Text("TCP proxy").tag("tcp") }
                        Text("Private").tag("")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(s.public == "domain" ? "A generated domain with HTTPS, to port \(s.port.map(String.init) ?? "PORT")."
                         : s.public == "tcp" ? "A public port with TLS, and a *_PUBLIC_URL variable for databases."
                         : "Reached by other services as \(s.slug)\(s.port.map { ":\($0)" } ?? ""), and nothing outside.")
                        .font(.ui.caption)
                        .foregroundStyle(Theme.fgMuted)
                }
                group("Runs") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        if !s.image.isEmpty, !s.managed { fact("Image", s.image, mono: true) }
                        if let build = s.build {
                            fact("Build", build.context + (build.dockerfile.map { $0 != "Dockerfile" ? " (\($0))" : "" } ?? ""), mono: true)
                        }
                        if !s.managed { fact("Port", s.port.map(String.init) ?? "from PORT", mono: true) }
                        if let start = s.startCommand { fact("Start", start, mono: true) }
                        if let health = s.healthcheckPath { fact("Health", health, mono: true) }
                        if let replicas = s.replicas, replicas > 1 { fact("Replicas", "\(replicas)") }
                        if s.cpus != nil || s.memoryMB != nil {
                            fact("Limits", [s.cpus.map { "\($0.formatted()) CPU" }, s.memoryMB.map { "\($0) MB" }].compactMap { $0 }.joined(separator: " · "))
                        }
                        if let restart = s.restart { fact("Restart", restart) }
                        if s.managed { fact("Data", "its own volume, backed up every day") }
                    }
                }
                if let volumes = s.volumes, !volumes.isEmpty {
                    group("Volumes") {
                        ForEach(volumes, id: \.path) { v in
                            HStack(spacing: 8) {
                                Image(systemName: "externaldrive").foregroundStyle(Theme.fgMuted)
                                Text(v.path).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg)
                                if let source = v.source { Text("from \(source)").foregroundStyle(Theme.fgSubtle).lineLimit(1) }
                                Spacer()
                                if v.bind == true { Text("starts empty").font(.ui.caption2).foregroundStyle(Theme.warning) }
                            }
                            .font(.ui.caption)
                        }
                    }
                }
                if !s.variables.isEmpty {
                    group("Variables · \(s.variables.count)") {
                        let rewritten = Dictionary((s.rewrites ?? []).map { ($0.variable, $0) }, uniquingKeysWith: { a, _ in a })
                        ForEach(s.variables.keys.sorted(), id: \.self) { key in
                            HomeComposeVariableRow(name: key, value: s.variables[key] ?? "", rewrite: rewritten[key])
                        }
                    }
                }
                if let notes = s.notCarried, !notes.isEmpty {
                    group("Not carried over") {
                        ForEach(notes, id: \.what) { n in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.warning)
                                Text("\(Text(n.what).fontWeight(.medium).foregroundStyle(Theme.fg)): \(n.why)")
                                    .foregroundStyle(Theme.fgMuted)
                            }
                            .font(.ui.caption)
                        }
                    }
                }
            }
            .navigationTitle(s.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.ui.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(Theme.fgSubtle)
            content()
        }
    }

    private func fact(_ label: String, _ value: String, mono: Bool = false) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Theme.fgMuted)
            Text(value).font(mono ? .caption.monospaced() : .caption).foregroundStyle(Theme.fg).fixedSize(horizontal: false, vertical: true)
        }
        .font(.ui.caption)
    }
}

/// A variable; a secret is hidden until asked, and a rewritten one says what it was and why.
private struct HomeComposeVariableRow: View {
    let name: String
    let value: String
    let rewrite: HomeComposeService.Rewrite?
    @State private var shown = false

    private var isSecret: Bool {
        name.range(of: "(password|passwd|secret|token|_key$|^key$|apikey|api_key|private)", options: [.regularExpression, .caseInsensitive]) != nil
    }

    var body: some View {
        let hidden = isSecret && !value.hasPrefix("${") && !shown
        let missing = value.range(of: #"\$\{[A-Za-z_][A-Za-z0-9_]*\}"#, options: .regularExpression) != nil && !value.contains("${{")
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(name).font(.ui.caption.monospaced().weight(.medium)).foregroundStyle(Theme.fg)
                if hidden {
                    Button("••••••") { shown = true }
                        .font(.ui.caption)
                        .foregroundStyle(Theme.fgSubtle)
                        .accessibilityLabel("Show \(name)")
                } else {
                    Text(value.isEmpty ? "\"\"" : value)
                        .font(.ui.caption.monospaced())
                        .foregroundStyle(missing ? Theme.warning : Theme.fgMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            if let rewrite {
                HStack(spacing: 6) {
                    Text(isSecret ? "••••••" : rewrite.from).strikethrough().font(.ui.caption2.monospaced()).lineLimit(1)
                    Image(systemName: "arrow.right").font(.ui.caption2)
                    Text(rewrite.why).font(.ui.caption2).lineLimit(2)
                }
                .foregroundStyle(Theme.fgMuted)
            }
        }
        .padding(.horizontal, rewrite == nil ? 0 : 8)
        .padding(.vertical, rewrite == nil ? 2 : 6)
        .background(rewrite == nil ? .clear : Theme.accent.opacity(0.06), in: .rect(cornerRadius: Theme.control))
    }
}
