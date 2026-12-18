import SwiftUI

/// Adding to the project, as the dashboard's command palette offers it (CommandPalette.tsx): apps
/// from a repository, an image, a function, a cron job or a Compose file; databases; templates;
/// a bucket; and the way to any service already here.
struct ProjAddMenu: View {
    let context: ProjectContext
    let canvasGiven: ProjCanvas?
    let reload: () async -> Void
    @Environment(AppModel.self) private var model
    @State private var form: Form?
    @State private var templates: [ProjTemplate] = []
    @State private var stacks: [ProjStack] = []
    @State private var creating = false
    @State private var failure: String?
    @State private var done = 0
    /// The canvas as this menu last loaded it, where none was given (the Mac's form host).
    @State private var loadedCanvas: ProjCanvas?
    #if os(macOS)
    /// The Mac shows its forms from a host in the window's content: a sheet on a toolbar item never
    /// shows there. The toolbar's menu asks the host (`presents` false); the host shows the forms.
    var presents = true
    #endif

    private var canvas: ProjCanvas? { canvasGiven ?? loadedCanvas }

    init(context: ProjectContext, canvas: ProjCanvas?, reload: @escaping () async -> Void) {
        self.context = context
        self.canvasGiven = canvas
        self.reload = reload
    }

    #if os(macOS)
    init(context: ProjectContext, canvas: ProjCanvas?, reload: @escaping () async -> Void, presents: Bool) {
        self.init(context: context, canvas: canvas, reload: reload)
        self.presents = presents
    }
    #endif

    /// Opens a form: here, or on the Mac through the host when this is the toolbar's menu.
    private func choose(_ f: Form) {
        #if os(macOS)
        if !presents, let commands {
            switch f {
            case .repo: commands.add(.repo)
            case .image: commands.add(.image)
            case .function: commands.add(.function)
            case .cron: commands.add(.cron)
            case .database: commands.add(.database)
            case .template: commands.add(.template)
            }
            return
        }
        #endif
        form = f
    }
    #if os(macOS)
    /// The Mac's palette and New Service command ask for a form through here.
    @Environment(MacProjectCommands.self) private var commands: MacProjectCommands?
    #endif

    enum Form: String, Identifiable {
        case repo, image, function, cron, database, template
        var id: String { rawValue }
    }

    var body: some View {
        Menu {
            Section("Apps") {
                Button { choose(.repo) } label: {
                    Label("From a Git Repository", systemImage: "arrow.triangle.branch")
                    Text("Builds every push")
                }
                Button { choose(.image) } label: {
                    Label("From a Container Image", systemImage: "shippingbox")
                    Text("Any registry")
                }
                Button { choose(.function) } label: {
                    Label("A Function", systemImage: "curlybraces")
                    Text("Code written here, no repository")
                }
                Button { choose(.cron) } label: {
                    Label("A Cron Job", systemImage: "clock")
                    Text("A repository or image on a schedule")
                }
                // The Compose import is its own screen, wired in where the app's screens meet: the
                // Mac's project window; the iPhone imports into a new project from Home.
                Button {
                    #if os(macOS)
                    commands?.composeContent = ""
                    #endif
                } label: {
                    Label("From a Docker Compose File", systemImage: "doc.text")
                    Text("Every service at once")
                }
            }
            Section {
                Button { choose(.database) } label: {
                    Label("Database…", systemImage: "cylinder")
                    Text(templates.map(\.name).joined(separator: ", "))
                }
                Button { choose(.template) } label: {
                    Label("Template…", systemImage: "square.stack.3d.up")
                    Text(stacks.isEmpty ? "Apps with their databases, ready to run" : "Search all \(stacks.count) templates")
                }
                Button { Task { await createBucket() } } label: {
                    Label("Bucket", systemImage: "archivebox")
                    Text("S3-compatible object storage, one bucket per environment")
                }
            }
            if let services = canvas?.services, !services.isEmpty {
                Menu("Go to Service", systemImage: "arrow.right.circle") {
                    ForEach(services) { s in
                        Button(s.service.name) { open(s.id) }
                    }
                }
            }
        } label: {
            if creating {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "plus")
            }
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Add")
        .accessibilityIdentifier("proj-add")
        .disabled(creating)
        .sensoryFeedback(.success, trigger: done)
        .task { await loadCatalog() }
        #if os(macOS)
        .onChange(of: commands?.addRequest) {
            guard presents, let request = commands?.addRequest else { return }
            commands?.addRequest = nil
            switch request.kind {
            case .repo: form = .repo
            case .image: form = .image
            case .function: form = .function
            case .cron: form = .cron
            case .database: form = .database
            case .template: form = .template
            case .bucket: Task { await createBucket() }
            case .compose: commands?.composeContent = ""
            case let .databaseTemplate(key, version):
                Task {
                    if templates.isEmpty { await loadCatalog() }
                    if let t = templates.first(where: { $0.key == key }) { await createTemplate(t, version: version) }
                }
            case let .stack(key):
                Task {
                    if stacks.isEmpty { await loadCatalog() }
                    if let s = stacks.first(where: { $0.key == key }) { await createStack(s) }
                }
            }
            if canvasGiven == nil { Task { loadedCanvas = try? await context.client.projCanvas(context) } }
        }
        #endif
        .sheet(item: $form) { form in
            switch form {
            case .repo: ProjSourceForm(context: context, canvas: canvas, cron: false, created: created, mode: .repo)
            case .image: ProjSourceForm(context: context, canvas: canvas, cron: false, created: created, mode: .image)
            case .cron: ProjSourceForm(context: context, canvas: canvas, cron: true, created: created, mode: .repo)
            case .function: ProjFunctionForm(context: context, canvas: canvas, created: { created($0, $1, tab: .code) })
            case .database, .template:
                ProjCatalogSheet(databases: form == .database, templates: templates, stacks: stacks,
                                 createTemplate: { t, v in Task { await createTemplate(t, version: v) } },
                                 createStack: { s in Task { await createStack(s) } })
            }
        }
        .alert("Not created", isPresented: Binding(present: $failure)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func loadCatalog() async {
        async let t: [ProjTemplate]? = try? context.client.get("/templates")
        async let s: [ProjStack]? = try? context.client.get("/stacks")
        templates = await t ?? []
        stacks = await s ?? []
    }

    /// A form created its service: the form closes and the service opens, a function on its code.
    private func created(_ service: ProjCreated, _ deployFailure: String?) { created(service, deployFailure, tab: nil) }

    private func created(_ service: ProjCreated, _ deployFailure: String?, tab: PanelTab?) {
        form = nil
        done += 1
        failure = deployFailure
        Task { await reload() }
        open(service.id, tab: tab)
    }

    private func open(_ serviceID: UUID, tab: PanelTab? = nil) {
        model.open(Destination(installationID: context.installation.id, projectID: context.project.id,
                               environmentID: context.environmentID, serviceID: serviceID, tab: tab))
    }

    /// A database: the server deploys templates itself.
    private func createTemplate(_ t: ProjTemplate, version: String?) async {
        form = nil
        await run { try await ProjCreator(context: context, canvas: canvas).create(ProjCreateService(template: t.key, version: version), deploy: false).0 }
    }

    /// A bucket: the server creates the bucket.
    private func createBucket() async {
        await run { try await ProjCreator(context: context, canvas: canvas).create(ProjCreateService(template: "bucket"), deploy: false).0 }
    }

    private func createStack(_ s: ProjStack) async {
        form = nil
        await run {
            let made = try await ProjCreator(context: context, canvas: canvas).createStack(s.key)
            guard let first = made.first else { throw APIError(status: 0, message: "Nothing was created.") }
            return first
        }
    }

    private func run(_ make: () async throws -> ProjCreated) async {
        guard !creating else { return }
        creating = true
        defer { creating = false }
        do {
            let service = try await make()
            created(service, nil)
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// Every database and template, searched (the palette's lists): a database's earlier majors once
/// the person searches, as the dashboard offers them.
struct ProjCatalogSheet: View {
    /// Databases, or templates of several services.
    let databases: Bool
    let templates: [ProjTemplate]
    let stacks: [ProjStack]
    let createTemplate: (ProjTemplate, String?) -> Void
    let createStack: (ProjStack) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private static let copyleft = #"^(GPL|AGPL|SSPL|BSL|BUSL)"#

    private func matches(_ words: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty || q.split(separator: " ").allSatisfy { words.lowercased().contains($0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
                    let dbs = (databases ? templates : []).flatMap { t -> [(id: String, t: ProjTemplate, version: String?)] in
                        let first = matches("database \(t.name) \(t.key) \(t.versions?.first ?? "")") ? [(id: t.key, t: t, version: nil as String?)] : []
                        let older = searching
                            ? (t.versions ?? []).dropFirst().filter { matches("database \(t.name) \(t.key) \($0)") }.map { (id: "\(t.key)@\($0)", t: t, version: Optional($0)) }
                            : []
                        return first + older
                    }
                    let shown = (databases ? [] : stacks).filter { matches("template stack \($0.name) \($0.category)") }
                    if !dbs.isEmpty {
                        VStack(alignment: .leading) {
                            CardList {
                                ForEach(dbs, id: \.id) { db in
                                    databaseRow(db.t, version: db.version)
                                }
                            }
                        }
                    }
                    if !shown.isEmpty {
                        VStack(alignment: .leading) {
                            CardList {
                                ForEach(shown) { s in
                                    Button { createStack(s) } label: {
                                        row(icon: Image(systemName: "square.stack.3d.up").font(.ui.title3).foregroundStyle(Theme.fgMuted).frame(width: 24),
                                            title: s.name, detail: "\(s.services.map(\.name).joined(separator: " + ")) · \(s.description)")
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if dbs.isEmpty, shown.isEmpty {
                        ProjEmpty(text: "No results.")
                    }
                }
                .padding(16)
            }
            .background(Theme.bg)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: databases ? "Find a database" : "Find a template")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationTitle(databases ? "Databases" : "Templates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func databaseRow(_ t: ProjTemplate, version: String?) -> some View {
        Button { createTemplate(t, version) } label: {
            HStack(spacing: 12) {
                ServiceIcon(kind: "database", template: t.key, icon: t.icon, sourceType: nil, repo: nil, image: nil, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(t.name) \(Text(version ?? t.versions?.first ?? "").foregroundStyle(Theme.fgSubtle))")
                        .font(.ui.subheadline).foregroundStyle(Theme.fg).lineLimit(1)
                    Text(version == nil ? t.description : "An earlier major, for apps that need it")
                        .font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(1)
                }
                Spacer(minLength: 8)
                if version == nil {
                    ProjTag(text: t.license, tone: t.license.range(of: Self.copyleft, options: [.regularExpression, .caseInsensitive]) != nil ? .warning : nil)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func row(icon: some View, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui.subheadline).foregroundStyle(Theme.fg).lineLimit(1)
                Text(detail).font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 52)
        .contentShape(.rect)
    }
}
