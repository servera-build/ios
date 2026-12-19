import SwiftUI
import UniformTypeIdentifiers

/// ComposeImportPage.tsx on the Mac: a page of its own, not a dialog. The file on the left (pasted,
/// dropped or chosen, or fetched from a URL), its variables and the import under it; on the right
/// the services drawn as the project's canvas will show them, each opening in an inspector with
/// its choices. The installation reads the file as it is typed; nothing is made until Import.
struct MacComposeImportPage: View {
    let model: HomeNewProjectModel
    /// The project the services join; nil, the import makes a new project.
    var into: (project: UUID, environment: UUID, name: String)?
    var initialContent: String?
    /// The page is the whole window: Back and the title sit in the window's bar.
    var headerInBar = false
    let back: () -> Void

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
    @State private var dropping = false
    @State private var selected: String?
    @State private var editor = MacYAMLEditorModel()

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

    private struct Request: Encodable, Sendable, Hashable {
        var content: String?
        var url: String?
        var values: [String: String]
        var choices: [String: HomeComposeChoice]
        var projectId: UUID?
    }

    private var hasContent: Bool { !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var plan: HomeComposePlan? { hasContent ? preview?.plan : nil }
    private var services: [HomeComposeService] { plan?.services ?? [] }
    private var missing: [HomeComposePlan.Variable] {
        (plan?.variables ?? []).filter { $0.required && (values[$0.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    }
    private var defaultName: String {
        (services.first { !$0.managed && $0.database == nil } ?? services.first)?.name ?? "compose"
    }
    private var error: String? {
        guard hasContent, let problem, let first = problem.first else { return nil }
        return first.uppercased() + problem.dropFirst()
    }
    private var errorLine: Int? { error.flatMap { $0.firstMatch(of: /\bline (\d+)\b/).flatMap { Int($0.1) } } }
    private var canImport: Bool { !services.isEmpty && error == nil && missing.isEmpty && !reading && !importing }
    private var selectedService: HomeComposeService? { services.first { $0.name == selected }.map(shown) }

    var body: some View {
        VStack(spacing: 0) {
            if !headerInBar { header }
            HStack(spacing: 0) {
                aside
                    .frame(width: 440)
                    .frame(minHeight: 0, maxHeight: .infinity)
                    .dsHairline(.trailing)
                // Its own size never decides the window's: what is shown fits what the window has.
                main
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            }
            .dsHairline(.top, color: headerInBar ? DS.border : .clear)
        }
        .background(DS.bg)
        .toolbar {
            if headerInBar {
                ToolbarItem(placement: .navigation) { headerItems.padding(.leading, 4) }
                    .sharedBackgroundVisibility(.hidden)
            }
        }
        .task(id: Request(content: content, values: values, choices: choices, projectId: into?.project)) { await readPreview() }
        .onAppear {
            if let initialContent, content.isEmpty { content = initialContent }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.yaml, .plainText, .data]) { read($0) }
        .onExitCommand { if selected != nil { selected = nil } }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            headerItems
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .dsHairline(.bottom)
    }

    private var headerItems: some View {
        HStack(spacing: 12) {
            DSButton("Back", variant: .ghost, size: .sm, icon: .arrowLeft, action: back)
                .keyboardShortcut("[", modifiers: .command)
            Text("Import a Docker Compose file").ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg).fixedSize()
            if let into {
                Text("into \(into.name)").ds(DS.Text.body).foregroundStyle(DS.fgMuted).fixedSize()
            }
        }
    }

    // MARK: The file

    private var aside: some View {
        VStack(alignment: .leading, spacing: 0) {
            DSSegmented(selection: $source, options: Source.allCases.map { ($0, $0.rawValue) })
                .fixedSize()
                .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 12)
            switch source {
            case .url:
                HStack(spacing: 8) {
                    DSTextField("https://github.com/owner/repo/blob/main/compose.yaml", text: $url, mono: true, autofocus: true) {
                        Task { await fetch() }
                    }
                    DSButton("Fetch", variant: .outline, icon: .link, loading: fetching) { Task { await fetch() } }
                        .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 20).padding(.bottom, 12)
            case .file:
                drop.padding(.horizontal, 20).padding(.bottom, 12)
            case .paste:
                EmptyView()
            }
            MacYAMLEditor(text: $content, model: editor, placeholder: "services:\n  web:\n    image: nginx\n    ports: [\"80:80\"]",
                          invalid: error != nil, errorLine: errorLine)
                .frame(maxHeight: .infinity)
                .padding(.horizontal, 20).padding(.bottom, 12)
            if let error { errorBox(error) }
            if let plan, !plan.variables.isEmpty { variables(plan) }
            footer
        }
    }

    private var drop: some View {
        Button { choosingFile = true } label: {
            VStack(spacing: 6) {
                DSIcon(.fileUp, size: 20)
                Text("Drop \(Text("docker-compose.yml").font(.system(size: DS.Text.caption, design: .monospaced))) here, or choose it")
                    .ds(DS.Text.body)
            }
            .foregroundStyle(dropping ? DS.fg : DS.fgMuted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .background(dropping ? DS.accent.opacity(0.08) : .clear, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(dropping ? DS.accent : DS.borderStrong, style: StrokeStyle(lineWidth: dropping ? 1.5 : 1, dash: dropping ? [] : [5, 4]))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in read(.success(url)) }
            }
            return true
        }
    }

    private func errorBox(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            DSIcon(.circleExclamationPoint, size: 14).padding(.top, 1)
            Text(error).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            if let line = errorLine {
                Button("Go to Line \(line)") { editor.goTo(line: line) }
                    .buttonStyle(.plain)
                    .underline()
                    .fontWeight(.medium)
            }
        }
        .ds(DS.Text.caption, leading: .snug)
        .foregroundStyle(DS.danger)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(DS.dangerSoft, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        .padding(.horizontal, 20).padding(.bottom, 12)
    }

    private func variables(_ plan: HomeComposePlan) -> some View {
        let empty = plan.variables.filter { $0.secret == true && (values[$0.name] ?? "").isEmpty }
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("VARIABLES · \(plan.variables.count)").ds(DS.Text.micro, .semibold, tracking: 0.05).foregroundStyle(DS.fgSubtle)
                    Spacer()
                    if !empty.isEmpty {
                        DSButton(empty.count == 1 ? "Generate Secret" : "Generate Secrets", variant: .ghost, size: .xs, icon: .wandSparkles) {
                            for v in empty { values[v.name] = HomeComposeImport.secret() }
                        }
                    }
                }
                ForEach(plan.variables) { v in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(v.name).ds(DS.Text.caption, .medium, design: .mono).foregroundStyle(DS.fg)
                            if v.required, (values[v.name] ?? "").isEmpty {
                                Circle().fill(DS.warning).frame(width: 6, height: 6).accessibilityLabel("needs a value")
                            }
                            Spacer(minLength: 8)
                            Text(v.usedBy.joined(separator: ", ")).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).lineLimit(1)
                        }
                        HStack(spacing: 6) {
                            DSTextField(v.default.map { "\($0) (default)" } ?? (v.required ? "needs a value" : ""),
                                        text: Binding(get: { values[v.name] ?? "" }, set: { values[v.name] = $0 }), mono: true, height: 32)
                            if v.secret == true {
                                DSIconButton(.wandSparkles, label: "Generate \(v.name)", size: .sm, iconSize: 14) {
                                    values[v.name] = HomeComposeImport.secret()
                                }
                                .frame(width: 32, height: 32)
                                .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).strokeBorder(DS.borderStrong, lineWidth: 1))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .scrollIndicators(.automatic)
        .frame(maxHeight: 260)
        .fixedSize(horizontal: false, vertical: true)
        .dsHairline(.top)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if into == nil, !services.isEmpty {
                DSTextField(defaultName, text: $name)
                    .accessibilityLabel("Project name")
            }
            if !missing.isEmpty {
                Text(missing.count == 1 ? "\(missing[0].name) needs a value." : "\(missing.count) variables need a value.")
                    .ds(DS.Text.caption).foregroundStyle(DS.warning)
            }
            DSButton(services.isEmpty ? "Import" : "Import \(homePlural(services.count, "Service"))", variant: .primary,
                     loading: importing, fill: true) { Task { await runImport() } }
                .disabled(!canImport)
                .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .dsHairline(.top)
    }

    // MARK: The services

    private var main: some View {
        ZStack(alignment: .topLeading) {
            DS.bg
            if let preview, !services.isEmpty {
                MacComposeCanvas(preview: preview, services: services.map(shown), selected: $selected, inspectorOpen: selectedService != nil)
                    .opacity(error != nil ? 0.4 : reading ? 0.8 : 1)
                    .animation(.easeOut(duration: 0.2), value: reading)
            } else {
                empty
            }
            if let plan, !services.isEmpty { summary(plan).padding(16) }
            if let s = selectedService {
                MacComposeInspector(service: s, onClose: { selected = nil }, choose: { choose(s, $0) })
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .trailing)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(.dsSoft(0.2), value: selectedService?.name)
    }

    private var empty: some View {
        let loading = hasContent && preview == nil && problem == nil
        return VStack(spacing: 8) {
            Text(loading ? "Reading the file…" : "Your services appear here").ds(DS.Text.title, .semibold).foregroundStyle(DS.fg)
            Text("Paste a Compose file, drop one, or give its URL. Each service becomes a Servera service, and its databases become managed ones, with backups. Nothing is created until you import.")
                .ds(DS.Text.lead, leading: .relaxed)
                .foregroundStyle(DS.fgMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !loading {
                DSButton("Try an Example", variant: .outline) {
                    content = Self.example
                    source = .paste
                }
                .padding(.top, 12)
            }
        }
        .frame(width: 384)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// What the import makes, in one line, and what it leaves out.
    private func summary(_ plan: HomeComposePlan) -> some View {
        let s = plan.services
        let dbs = s.filter { $0.managed && $0.database != "bucket" }.count
        let buckets = s.filter { $0.managed && $0.database == "bucket" }.count
        let domains = s.filter { $0.public == "domain" }.count
        let builds = s.filter { $0.build != nil }.count
        let notes = s.reduce(0) { $0 + ($1.notCarried?.count ?? 0) }
        let parts = [homePlural(s.count, "service"),
                     dbs > 0 ? homePlural(dbs, "managed database") : "",
                     buckets > 0 ? homePlural(buckets, "bucket") : "",
                     domains > 0 ? homePlural(domains, "domain") : "",
                     builds > 0 ? "\(builds) to connect to a repository" : ""].filter { !$0.isEmpty }
        let extra = (plan.skipped ?? []).map { "\($0.name) is left out: \($0.reason)." } + (plan.notes ?? [])
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                DSIcon(.sparkles, size: 14).foregroundStyle(DS.fgMuted)
                Text(parts.joined(separator: " · ")).foregroundStyle(DS.fg)
                if notes > 0 { Text("· \(homePlural(notes, "setting")) not carried over").foregroundStyle(DS.warning) }
            }
            .ds(DS.Text.caption)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .dsMaterial(radius: 999)
            ForEach(extra, id: \.self) { e in
                HStack(alignment: .top, spacing: 8) {
                    DSIcon(.info, size: 14).padding(.top, 1)
                    Text(e)
                }
                .ds(DS.Text.caption)
                .foregroundStyle(DS.fgMuted)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .dsMaterial(radius: DS.Radius.control)
            }
        }
        .frame(maxWidth: 560, alignment: .leading)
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
        guard hasContent else {
            problem = nil
            reading = false
            return
        }
        reading = true
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        do {
            let answer: HomeComposePreview = try await model.client.post(
                "/compose/preview", body: Request(content: content, values: values, choices: choices, projectId: into?.project))
            guard !Task.isCancelled else { return }
            preview = answer
            problem = nil
            if let selected, !answer.plan.services.contains(where: { $0.name == selected }) { self.selected = nil }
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
            let answer: HomeComposePreview = try await model.client.post(
                "/compose/preview", body: Request(url: address, values: values, choices: choices, projectId: into?.project))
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

    private func runImport() async {
        guard canImport else { return }
        importing = true
        defer { importing = false }
        struct Body: Encodable, Sendable { let content: String; let values: [String: String]; let choices: [String: HomeComposeChoice] }
        let count = services.count
        do {
            if let into {
                let _: [HomeServiceRef] = try await model.client.post("/projects/\(into.project.uuidString)/compose",
                                                                      body: Body(content: content, values: values, choices: choices))
                model.onCreated(HomeCreated(projectID: into.project, environmentID: into.environment,
                                            note: "Imported \(homePlural(count, "service")) into \(into.name)"))
                return
            }
            let created = try await model.createProject(name: name.trimmingCharacters(in: .whitespaces).homeNonEmpty ?? defaultName)
            let _: [HomeServiceRef] = try await model.client.post("/projects/\(created.project.id.uuidString)/compose",
                                                                  body: Body(content: content, values: values, choices: choices))
            model.onCreated(HomeCreated(projectID: created.project.id, environmentID: created.environment.id,
                                        note: "Imported \(homePlural(count, "service"))"))
        } catch {
            model.toast = Toast(text: homeMessage(error), failed: true)
        }
    }
}

/// The import as the window's page (New Project → Docker Compose): no sidebar, Back and the
/// title in the window's bar, as the dashboard gives it the whole screen.
struct MacComposeImportScreen: View {
    let installation: Installation
    let workspaceID: UUID?
    let onCreated: (HomeCreated) -> Void
    let back: () -> Void
    @State private var model: HomeNewProjectModel?

    var body: some View {
        ZStack {
            DS.bg
            if let model {
                MacComposeImportPage(model: model, headerInBar: true, back: back)
                    .toast(Binding(get: { model.toast }, set: { model.toast = $0 }))
            }
        }
        .navigationTitle("Import a Docker Compose file")
        .toolbar(removing: .title)
        .macToolbarGround()
        .onAppear {
            if model == nil { model = HomeNewProjectModel(installation: installation, workspaceID: workspaceID, onCreated: onCreated) }
        }
    }
}

// MARK: - Canvas

/// ComposePreviewCanvas: the plan drawn as the canvas will look, on the canvas's dots, at the
/// positions the project will give the cards. It fits what is in view; an open inspector narrows
/// it, and the chosen card comes to the middle of what is left.
private struct MacComposeCanvas: View {
    let preview: HomeComposePreview
    let services: [HomeComposeService]
    @Binding var selected: String?
    let inspectorOpen: Bool
    @State private var heights: [String: CGFloat] = [:]

    private static let width = ProjectCanvas.nodeWidth

    private var boxes: [String: CGRect] {
        var out: [String: CGRect] = [:]
        for (i, s) in services.enumerated() {
            let p = preview.positions?[s.name] ?? [Double(i % 3) * 340, Double(i / 3) * 220]
            out[s.name] = CGRect(x: p.first ?? 0, y: p.count > 1 ? p[1] : 0, width: Self.width, height: heights[s.name] ?? 140)
        }
        return out
    }

    private var neighbours: Set<String> {
        guard let sel = services.first(where: { $0.name == selected }) else { return [] }
        var out = Set(sel.uses ?? [])
        for s in services where s.uses?.contains(sel.name) == true { out.insert(s.name) }
        return out
    }

    var body: some View {
        GeometryReader { geo in
            let visible = CGSize(width: max(200, geo.size.width - (inspectorOpen ? 432 : 0)), height: geo.size.height)
            let boxes = self.boxes
            let camera = camera(boxes: boxes, in: visible)
            let neighbours = self.neighbours
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { selected = nil }
                DotsShape(offset: camera.offset, scale: camera.scale)
                    .fill(Theme.canvasDotPlain)
                    .allowsHitTesting(false)
                ZStack(alignment: .topLeading) {
                    edges(boxes: boxes)
                    ForEach(services) { s in
                        let box = boxes[s.name] ?? .zero
                        MacPlannedNode(service: s, selected: selected == s.name,
                                       dimmed: selected != nil && selected != s.name && !neighbours.contains(s.name),
                                       linked: neighbours.contains(s.name))
                            .onGeometryChange(for: CGFloat.self, of: \.size.height) { h in
                                // The card alone, without its volume strip, is where its lines meet.
                                if heights[s.name] != h { heights[s.name] = h }
                            }
                            .onTapGesture { selected = selected == s.name ? nil : s.name }
                            .offset(x: box.minX, y: box.minY)
                    }
                }
                .scaleEffect(camera.scale, anchor: .topLeading)
                .offset(x: camera.offset.x, y: camera.offset.y)
            }
            .animation(.smooth(duration: 0.3), value: camera.scale)
            .animation(.smooth(duration: 0.3), value: camera.offset)
        }
        .clipped()
    }

    /// The whole plan fitted (up to its own size), or the chosen card in the middle of what the
    /// inspector leaves.
    private func camera(boxes: [String: CGRect], in size: CGSize) -> (offset: CGPoint, scale: CGFloat) {
        guard let first = boxes.values.first else { return (.zero, 1) }
        if let selected, let box = boxes[selected] {
            let scale = min(1, max(0.6, size.width * 0.6 / box.width))
            return (CGPoint(x: size.width / 2 - box.midX * scale, y: size.height / 2 - box.midY * scale), scale)
        }
        let bounds = boxes.values.dropFirst().reduce(first) { $0.union($1) }
        let scale = min(1, max(0.25, min(size.width * 0.82 / bounds.width, size.height * 0.82 / bounds.height)))
        return (CGPoint(x: size.width / 2 - bounds.midX * scale, y: size.height / 2 - bounds.midY * scale), scale)
    }

    private func edges(boxes: [String: CGRect]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(services) { s in
                ForEach(s.uses ?? [], id: \.self) { target in
                    if let from = boxes[s.name], let to = boxes[target] {
                        let touches = selected != nil && (s.name == selected || target == selected)
                        let route = EdgeRoute.route(from: from, to: to)
                        let color = touches ? Theme.fg : Theme.edge
                        ZStack(alignment: .topLeading) {
                            EdgeRoute.rounded(route.points, radius: 5)
                                .stroke(color, style: StrokeStyle(lineWidth: touches ? 1.5 : 1.25, dash: [5, 5]))
                            EdgeRoute.arrow(tip: route.tip, direction: route.direction).fill(color)
                        }
                        .opacity(selected != nil && !touches ? 0.12 : 1)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// PlannedNode: a service as its card will be, with how it is reached and what is not carried
/// over; its first volume hangs under it.
private struct MacPlannedNode: View {
    let service: HomeComposeService
    let selected: Bool
    let dimmed: Bool
    let linked: Bool
    @State private var hovering = false

    private var reach: (icon: DSIcons, label: String) {
        let s = service
        if s.build != nil { return (.wrench, "Needs its repository") }
        if s.managed, s.database == "bucket" { return (.hardDrive, "Storage endpoint") }
        switch s.public {
        case "domain": return (.globe, "Domain")
        case "tcp": return (.ethernetPort, "TCP proxy")
        default: return (.lock, "Private")
        }
    }

    var body: some View {
        let s = service
        let notes = s.notCarried?.count ?? 0
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 14) {
                    s.icon.frame(width: 28, height: 28).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.name).ds(DS.Text.subtitle, .semibold, leading: .tight).foregroundStyle(DS.fg).lineLimit(1)
                        Text(s.becomes).ds(DS.Text.body).foregroundStyle(DS.fgMuted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    DSIcon(reach.icon, size: 18)
                    Text(reach.label).ds(DS.Text.body, .medium)
                    if s.public == "domain", let port = s.port {
                        Text(":\(port)").ds(DS.Text.caption, design: .mono).opacity(0.8)
                    }
                    Spacer(minLength: 0)
                    if notes > 0 {
                        HStack(spacing: 4) {
                            DSIcon(.triangleExclamationPoint, size: 15)
                            Text("\(notes)").ds(DS.Text.caption, .semibold, leading: .none).monospacedDigit()
                        }
                        .foregroundStyle(DS.warning)
                        .help((s.notCarried ?? []).map(\.what).joined(separator: "\n"))
                    }
                }
                .foregroundStyle(s.build != nil ? DS.warning : DS.fgMuted)
                .padding(.top, 28)
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 18)
            .background(DS.surface, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .strokeBorder(linked ? DS.fg.opacity(0.3) : hovering ? DS.fg.opacity(0.22) : DS.borderStrong, lineWidth: 1))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: DS.Radius.card + 1.5, style: .continuous).strokeBorder(DS.accent, lineWidth: 1.5).padding(-1.5)
                }
            }
            .zIndex(1)
            if let volume = s.volumes?.first {
                HStack(spacing: 10) {
                    DSIcon(.hardDrive, size: 16)
                    Text(volume.path).ds(DS.Text.caption, design: .mono).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if (s.volumes?.count ?? 0) > 1 { Text("+\((s.volumes?.count ?? 1) - 1)").ds(DS.Text.caption) }
                }
                .foregroundStyle(DS.fgMuted)
                .padding(.horizontal, 20).padding(.top, 26).padding(.bottom, 12)
                .background(UnevenRoundedRectangle(bottomLeadingRadius: DS.Radius.card, bottomTrailingRadius: DS.Radius.card, style: .continuous)
                    .fill(DS.fg.opacity(0.03))
                    .background(UnevenRoundedRectangle(bottomLeadingRadius: DS.Radius.card, bottomTrailingRadius: DS.Radius.card, style: .continuous).fill(DS.bg)))
                .overlay(UnevenRoundedRectangle(bottomLeadingRadius: DS.Radius.card, bottomTrailingRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(DS.borderStrong, lineWidth: 1))
                .padding(.top, -16)
                .help((s.volumes ?? []).map(\.path).joined(separator: "\n"))
            }
        }
        .frame(width: ProjectCanvas.nodeWidth)
        .background {
            if hovering && !selected {
                RoundedRectangle(cornerRadius: DS.Radius.card + 8, style: .continuous).fill(DS.fg.opacity(0.13)).padding(-8)
            }
        }
        .scaleEffect(selected ? 1.03 : dimmed ? 0.97 : 1)
        .opacity(dimmed ? 0.4 : 1)
        .saturation(dimmed ? 0 : 1)
        .zIndex(selected ? 1 : 0)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.2), value: selected)
        .animation(.easeOut(duration: 0.2), value: dimmed)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(s.name): \(s.becomes), \(reach.label)\(notes > 0 ? ", \(notes) not carried over" : "")")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Inspector

/// ComposeInspector: one planned service, what it becomes, the choices it offers, and what is not
/// carried over; on the material beside the canvas.
private struct MacComposeInspector: View {
    let service: HomeComposeService
    let onClose: () -> Void
    let choose: (HomeComposeInspector.Change) -> Void

    private static var secretName: Regex<Substring> { /(?i)(?:password|passwd|secret|token|_key$|^key$|apikey|api_key|private)/ }

    var body: some View {
        let s = service
        let bucket = s.managed && s.database == "bucket"
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                s.icon.frame(width: 28, height: 28).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg).lineLimit(1)
                    Text(s.becomes).ds(DS.Text.body).foregroundStyle(DS.fgMuted).lineLimit(1)
                }
                Spacer(minLength: 0)
                DSIconButton(.x, label: "Close", size: .sm, iconSize: 16, action: onClose)
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 16)
            .dsHairline(.bottom)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let database = s.database, s.build == nil { managed(s, database) }
                    section("From outside") {
                        if bucket {
                            Text("Through the storage endpoint, with the bucket's own key.").ds(DS.Text.caption, leading: .snug).foregroundStyle(DS.fgMuted)
                        } else {
                            reach(s)
                        }
                    }
                    section("Runs") { runs(s, bucket: bucket) }
                    if let volumes = s.volumes, !volumes.isEmpty {
                        section("Volumes") {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(volumes, id: \.path) { v in
                                    HStack(spacing: 10) {
                                        DSIcon(.hardDrive, size: 14).foregroundStyle(DS.fgMuted)
                                        Text(v.path).ds(DS.Text.caption, design: .mono).foregroundStyle(DS.fg).lineLimit(1)
                                        if let source = v.source { Text("from \(source)").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).lineLimit(1) }
                                        Spacer(minLength: 0)
                                        if v.bind == true { Text("starts empty").ds(DS.Text.micro).foregroundStyle(DS.warning) }
                                    }
                                }
                            }
                        }
                    }
                    if !s.variables.isEmpty {
                        let rewritten = Dictionary((s.rewrites ?? []).map { ($0.variable, $0) }, uniquingKeysWith: { a, _ in a })
                        section("Variables · \(s.variables.count)") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(s.variables.keys.sorted(), id: \.self) { k in
                                    MacComposeVariableRow(name: k, value: s.variables[k] ?? "", rewrite: rewritten[k],
                                                          secretName: k.contains(Self.secretName))
                                }
                            }
                        }
                    }
                    if let notes = s.notCarried, !notes.isEmpty {
                        section("Not carried over") {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(notes, id: \.what) { n in
                                    HStack(alignment: .top, spacing: 10) {
                                        DSIcon(.circleExclamationPoint, size: 14).foregroundStyle(DS.warning).padding(.top, 1)
                                        Text("\(Text(n.what).fontWeight(.medium).foregroundStyle(DS.fg))\(Text(": \(n.why)").foregroundStyle(DS.fgMuted))")
                                            .ds(DS.Text.caption, leading: .snug)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 400)
        .frame(maxHeight: .infinity, alignment: .top)
        .dsMaterial(radius: DS.Radius.panel)
    }

    private func managed(_ s: HomeComposeService, _ database: String) -> some View {
        let name = HomeComposeService.databaseNames[database] ?? database
        let detail = !s.managed
            ? "The file's image as it is (\(s.image)): a plain container, without backups."
            : database == "bucket"
                ? "One bucket with its own key, copied off-site every hour. The services that use it get its endpoint and key, and browsers may upload to it."
                : "\(name) \(s.version ?? ""), with daily backups, point-in-time recovery, the database browser and upgrades. Its credentials come from the file."
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(database == "bucket" ? "Servera bucket" : "Managed database").ds(DS.Text.lead, .medium).foregroundStyle(DS.fg)
                Text(detail).ds(DS.Text.caption, leading: .snug).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(database == "bucket" ? "Servera bucket" : "Managed database",
                   isOn: Binding(get: { s.managed }, set: { choose(.managed($0)) }))
                .toggleStyle(.ds)
                .labelsHidden()
        }
    }

    private func reach(_ s: HomeComposeService) -> some View {
        let canDomain = !s.managed && s.build == nil
        let options: [(value: String, label: String, icon: DSIcons, disabled: Bool)] = [
            ("domain", "Domain", .globe, !canDomain), ("tcp", "TCP proxy", .ethernetPort, s.build != nil), ("", "Private", .lock, false),
        ]
        let detail = s.public == "domain" ? "A generated domain with HTTPS, to port \(s.port.map(String.init) ?? "PORT")."
            : s.public == "tcp" ? "A public port with TLS, and a *_PUBLIC_URL variable for databases."
            : "Reached by other services as \(s.slug)\(s.port.map { ":\($0)" } ?? ""), and nothing outside."
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(options, id: \.value) { o in
                    let on = s.public == o.value
                    Button { choose(.public(o.value)) } label: {
                        HStack(spacing: 6) {
                            DSIcon(o.icon, size: 14)
                            Text(o.label).ds(DS.Text.caption, .medium)
                        }
                        .foregroundStyle(on ? DS.fg : DS.fgMuted)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(on ? DS.surface3 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(o.disabled)
                    .opacity(o.disabled ? 0.4 : 1)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(4)
            .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.control + 2, style: .continuous))
            Text(detail).ds(DS.Text.caption, leading: .snug).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func runs(_ s: HomeComposeService, bucket: Bool) -> some View {
        var facts: [(String, String, Bool)] = []
        if !s.image.isEmpty, !s.managed { facts.append(("Image", s.image, true)) }
        if let b = s.build {
            let file = b.dockerfile.flatMap { $0 != "Dockerfile" ? " (\($0))" : nil } ?? ""
            facts.append(("Build", b.context + file, true))
        }
        if !s.managed { facts.append(("Port", s.port.map(String.init) ?? "from PORT", true)) }
        if let start = s.startCommand { facts.append(("Start", start, true)) }
        if let health = s.healthcheckPath { facts.append(("Health", health, true)) }
        if let r = s.replicas, r > 1 { facts.append(("Replicas", String(r), false)) }
        if s.cpus != nil || s.memoryMB != nil {
            facts.append(("Limits", [s.cpus.map { "\($0.formatted()) CPU" }, s.memoryMB.map { "\($0) MB" }].compactMap { $0 }.joined(separator: " · "), false))
        }
        if let restart = s.restart { facts.append(("Restart", restart, false)) }
        if s.managed { facts.append(("Data", bucket ? "a bucket, copied off-site every hour" : "its own volume, backed up every day", false)) }
        return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
            ForEach(facts, id: \.0) { f in
                GridRow {
                    Text(f.0).ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                    Text(f.1).ds(DS.Text.caption, design: f.2 ? .mono : .sans).foregroundStyle(DS.fg)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).ds(DS.Text.micro, .semibold, tracking: 0.05).foregroundStyle(DS.fgSubtle)
            content()
        }
    }
}

/// A variable; a secret is hidden until asked, and a rewritten one says what it was and why.
private struct MacComposeVariableRow: View {
    let name: String
    let value: String
    let rewrite: HomeComposeService.Rewrite?
    let secretName: Bool
    @State private var shown = false

    var body: some View {
        let secret = secretName && !value.hasPrefix("${")
        let missing = value.contains(/\$\{[A-Za-z_][A-Za-z0-9_]*\}/) && !value.contains("${{")
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(name).ds(DS.Text.caption, .medium, design: .mono).foregroundStyle(DS.fg).fixedSize()
                if secret && !shown {
                    Button("••••••") { shown = true }
                        .buttonStyle(.plain)
                        .ds(DS.Text.caption)
                        .foregroundStyle(DS.fgSubtle)
                        .accessibilityLabel("Show \(name)")
                } else {
                    Text(value.isEmpty ? "\"\"" : value).ds(DS.Text.caption, design: .mono)
                        .foregroundStyle(missing ? DS.warning : DS.fgMuted)
                        .lineLimit(1).truncationMode(.middle)
                        .help(value)
                }
            }
            if let rewrite {
                HStack(spacing: 6) {
                    Text(secretName ? "••••••" : rewrite.from).ds(DS.Text.micro, design: .mono).strikethrough(color: DS.fgSubtle.opacity(0.6))
                        .lineLimit(1)
                    DSIcon(.arrowRight, size: 12)
                    Text(rewrite.why).ds(DS.Text.micro).lineLimit(1)
                }
                .foregroundStyle(DS.fgMuted)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rewrite != nil ? DS.accent.opacity(0.08) : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
    }
}
