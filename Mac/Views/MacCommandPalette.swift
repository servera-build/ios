import SwiftUI

/// One row of a palette: its group, title, the line beside it, an icon or a project's logo, and
/// what it does.
struct MacPaletteEntry: Identifiable {
    let id: String
    let section: String
    let title: String
    var detail: String?
    var icon: String = "circle"
    var logo: (address: String?, installation: Installation)?
    /// Words that find it besides its title and detail.
    var keywords: String = ""
    let run: () -> Void
}

/// The dashboard's palettes (cmdk): a field, then the rows in their groups. Type to narrow, arrows
/// to move, Return to run, Esc to close.
struct MacPalette: View {
    let placeholder: String
    let entries: [MacPaletteEntry]
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private var shown: [MacPaletteEntry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return entries }
        let words = q.lowercased().split(separator: " ")
        return entries.filter { entry in
            let text = "\(entry.title) \(entry.detail ?? "") \(entry.section) \(entry.keywords)".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    var body: some View {
        let shown = self.shown
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.fgSubtle)
                TextField(placeholder, text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { run(shown) }
                    .onKeyPress(.downArrow) { highlighted = min(highlighted + 1, max(shown.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { highlighted = max(highlighted - 1, 0); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
                    .accessibilityIdentifier("palette-field")
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            Rectangle().fill(Theme.border).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        let sections = shown.map(\.section).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                        ForEach(sections, id: \.self) { section in
                            Text(section)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.fgSubtle)
                                .padding(.horizontal, 16)
                                .padding(.top, 12)
                                .padding(.bottom, 4)
                            ForEach(shown.filter { $0.section == section }) { entry in
                                let index = shown.firstIndex { $0.id == entry.id } ?? 0
                                row(entry, highlighted: index == highlighted)
                                    .id(entry.id)
                                    .onTapGesture { highlighted = index; run(shown) }
                                    .onHover { if $0 { highlighted = index } }
                            }
                        }
                        if shown.isEmpty {
                            Text("Nothing matches “\(query)”.")
                                .font(.callout)
                                .foregroundStyle(Theme.fgMuted)
                                .padding(16)
                        }
                    }
                    .padding(.bottom, 8)
                }
                .onChange(of: highlighted) { if shown.indices.contains(highlighted) { proxy.scrollTo(shown[highlighted].id) } }
            }
            Rectangle().fill(Theme.border).frame(height: 1)
            HStack(spacing: 14) {
                Text("↑↓ navigate")
                Text("↵ select")
                Text("esc close")
                Spacer()
            }
            .font(.caption)
            .foregroundStyle(Theme.fgSubtle)
            .padding(.horizontal, 16)
            .frame(height: 30)
        }
        .frame(width: 580, height: 440)
        .background(Theme.surface)
        .onChange(of: query) { highlighted = 0 }
        .onAppear { focused = true }
    }

    private func row(_ entry: MacPaletteEntry, highlighted: Bool) -> some View {
        HStack(spacing: 12) {
            if let logo = entry.logo {
                ProjectLogo(address: logo.address, installation: logo.installation, size: 20)
                    .frame(width: 22)
            } else {
                Image(systemName: entry.icon)
                    .font(.body)
                    .foregroundStyle(Theme.fgMuted)
                    .frame(width: 22)
            }
            Text(entry.title)
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
            if let detail = entry.detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(Theme.fgSubtle)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if highlighted {
                Image(systemName: "return").font(.caption).foregroundStyle(Theme.fgSubtle)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(highlighted ? Theme.surface3 : .clear, in: .rect(cornerRadius: 8))
        .padding(.horizontal, 6)
        .contentShape(.rect)
    }

    private func run(_ shown: [MacPaletteEntry]) {
        guard shown.indices.contains(highlighted) else { return }
        let entry = shown[highlighted]
        dismiss()
        // The palette's sheet closes first: a form it opens is a sheet of its own.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { entry.run() }
    }
}

/// The project's palette (CommandPalette.tsx, ⌘K in a project): add an app, a database or a
/// bucket, or go to a service. ⌘N opens it with only the ways to add.
struct MacCommandPalette: View {
    let context: ProjectContext
    let commands: MacProjectCommands
    let addOnly: Bool
    /// Moves the project to another environment, as the bar's environment menu does.
    var switchEnvironment: ((UUID) -> Void)? = nil
    @Environment(AppModel.self) private var model
    @State private var services: [ProjCanvas.Item] = []

    private var entries: [MacPaletteEntry] {
        var list: [MacPaletteEntry] = [
            MacPaletteEntry(id: "repo", section: "Add", title: "From a Git Repository", detail: "Builds every push", icon: "arrow.triangle.branch",
                            keywords: "github gitlab app") { commands.add(.repo) },
            MacPaletteEntry(id: "image", section: "Add", title: "From a Container Image", detail: "Any registry", icon: "shippingbox",
                            keywords: "docker app") { commands.add(.image) },
            MacPaletteEntry(id: "function", section: "Add", title: "A Function", detail: "Code written here, no repository", icon: "curlybraces",
                            keywords: "serverless code") { commands.add(.function) },
            MacPaletteEntry(id: "cron", section: "Add", title: "A Cron Job", detail: "A repository or image on a schedule", icon: "clock",
                            keywords: "schedule") { commands.add(.cron) },
            MacPaletteEntry(id: "compose", section: "Add", title: "From a Docker Compose File", detail: "Every service at once", icon: "doc.text",
                            keywords: "docker compose yaml yml") { commands.add(.compose) },
            MacPaletteEntry(id: "database", section: "Add", title: "Database", detail: "PostgreSQL, MySQL, Redis, MongoDB…", icon: "cylinder",
                            keywords: "postgres mysql mariadb redis valkey mongo") { commands.add(.database) },
            MacPaletteEntry(id: "template", section: "Add", title: "Template", detail: "Apps with their databases, ready to run",
                            icon: "square.stack.3d.up") { commands.add(.template) },
            MacPaletteEntry(id: "bucket", section: "Add", title: "Bucket", detail: "S3-compatible object storage", icon: "archivebox",
                            keywords: "s3 storage") { commands.add(.bucket) },
        ]
        if !addOnly {
            list += services.map { item in
                MacPaletteEntry(id: item.id.uuidString, section: "Go to Service", title: item.service.name, detail: item.service.kind.capitalized,
                                icon: item.service.kind == "database" ? "cylinder" : item.service.kind == "bucket" ? "archivebox" : "app") {
                    model.open(Destination(installationID: context.installation.id, projectID: context.project.id,
                                           environmentID: context.environmentID, serviceID: item.id))
                }
            }
            if let switchEnvironment {
                list += context.environments.filter { $0.id != context.environmentID }.map { environment in
                    MacPaletteEntry(id: "environment-\(environment.id)", section: "Switch Environment", title: environment.name,
                                    detail: environment.services == 1 ? "1 service" : "\(environment.services) services",
                                    icon: "square.stack.3d.down.right",
                                    keywords: "environment env") {
                        switchEnvironment(environment.id)
                    }
                }
            }
            list += MacProjectSection.allCases.map { section in
                MacPaletteEntry(id: "section-\(section.rawValue)", section: "Project", title: section.rawValue, icon: section.icon) {
                    commands.section = section
                }
            }
        }
        return list
    }

    var body: some View {
        MacPalette(placeholder: addOnly ? "Add to \(context.project.name)…" : "Add an app, database or bucket, or go to a service…",
                   entries: entries)
            .task { services = (try? await context.client.projCanvas(context))?.services ?? [] }
    }
}

/// The global search (GlobalSearch in HomeBar.tsx, ⌘K outside a project): every project and
/// service, the places, and what can be made.
struct MacGlobalPalette: View {
    let installation: Installation
    let projects: [ProjectSummary]
    let isAdmin: Bool
    let go: (MacNav) -> Void
    let newProject: (HomeNewRoute?) -> Void
    let openSettings: () -> Void
    @Environment(AppModel.self) private var model

    private var entries: [MacPaletteEntry] {
        var list: [MacPaletteEntry] = projects.sorted { $0.lastActivity > $1.lastActivity }.map { project in
            MacPaletteEntry(id: "project-\(project.id)", section: "Projects", title: project.name,
                            detail: project.services == 1 ? "1 service" : "\(project.services) services",
                            logo: (project.logo, installation), keywords: project.description ?? "") {
                go(.project(project.id))
            }
        }
        list += projects.flatMap { project in
            (project.preview ?? []).map { service in
                MacPaletteEntry(id: "service-\(service.id)", section: "Services", title: service.name, detail: project.name,
                                icon: service.kind == "database" ? "cylinder" : service.kind == "bucket" ? "archivebox" : "app") {
                    model.open(Destination(installationID: installation.id, projectID: project.id, serviceID: service.id))
                }
            }
        }
        list.append(MacPaletteEntry(id: "go-projects", section: "Go to", title: "Projects", icon: "square.grid.2x2") { go(.projects) })
        if isAdmin {
            list.append(MacPaletteEntry(id: "go-servers", section: "Go to", title: "Servers", icon: "server.rack") { go(.servers) })
        }
        list.append(MacPaletteEntry(id: "go-agents", section: "Go to", title: "Agents", icon: "sparkles") { go(.agents) })
        list.append(MacPaletteEntry(id: "go-settings", section: "Go to", title: "Settings", icon: "gearshape", run: openSettings))
        list.append(MacPaletteEntry(id: "new-project", section: "Create", title: "New Project…", icon: "plus") { newProject(nil) })
        list.append(MacPaletteEntry(id: "import-railway", section: "Create", title: "Import from Railway…", icon: "arrow.down.to.line",
                                    keywords: "migrate move") { newProject(.railway) })
        return list
    }

    var body: some View {
        MacPalette(placeholder: "Go to a project or service…", entries: entries)
    }
}
