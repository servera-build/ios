import SwiftUI

/// One row of a ⌘K palette: its row, its group, and the text the search matches (cmdk's value).
/// A row that is `searchOnly` shows once something is typed (a database's earlier majors, the
/// rest of the templates).
struct MacPaletteEntry {
    let value: String
    var searchOnly = false
    let item: MacPaletteItem
}

/// How the palettes match and rank what is typed (lib/paletteFilter.ts): every word must appear,
/// a word found at the start of a word ranks above one inside a word.
enum MacPaletteFilter {
    static func score(_ value: String, _ search: String) -> Double {
        let words = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return 1 }
        let hay = value.lowercased()
        var score = 1.0
        for word in words {
            var range = hay.range(of: word)
            guard range != nil else { return 0 }
            var atStart = false
            while let r = range, !atStart {
                atStart = r.lowerBound == hay.startIndex || " -_/.:@(".contains(hay[hay.index(before: r.lowerBound)])
                if !atStart { range = hay.range(of: word, range: hay.index(after: r.lowerBound)..<hay.endIndex) }
            }
            score *= atStart ? 1 : 0.5
        }
        return hay.hasPrefix(first) ? score : score * 0.9
    }

    /// cmdk's order: the rows that match, best first within their group, and the groups by their
    /// best row.
    static func apply(_ entries: [MacPaletteEntry], _ search: String) -> [MacPaletteItem] {
        let q = search.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return entries.filter { !$0.searchOnly }.map(\.item) }
        var groups: [(name: String?, best: Double, rows: [(Double, Int, MacPaletteItem)])] = []
        for (index, entry) in entries.enumerated() {
            let s = score(entry.value, q)
            guard s > 0 else { continue }
            if let g = groups.firstIndex(where: { $0.name == entry.item.group }) {
                groups[g].rows.append((s, index, entry.item))
                groups[g].best = max(groups[g].best, s)
            } else {
                groups.append((entry.item.group, s, [(s, index, entry.item)]))
            }
        }
        return groups.enumerated()
            .sorted { $0.element.best != $1.element.best ? $0.element.best > $1.element.best : $0.offset < $1.offset }
            .flatMap { $0.element.rows.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }.map(\.2) }
    }
}

extension View {
    /// A ⌘K palette over the window, as Spotlight and Open Quickly float: near the top, on the
    /// dashboard's material; a click outside it or Esc closes it.
    func macPalette<Palette: View>(isPresented: Binding<Bool>, @ViewBuilder palette: @escaping () -> Palette) -> some View {
        overlay {
            if isPresented.wrappedValue {
                MacPaletteLayer(close: { isPresented.wrappedValue = false }, palette: palette)
            }
        }
        .animation(.dsSoft(0.2), value: isPresented.wrappedValue)
    }
}

struct MacPaletteLayer<Palette: View>: View {
    let close: () -> Void
    @ViewBuilder let palette: () -> Palette

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Color.black.opacity(0.001)
                    .contentShape(.rect)
                    .onTapGesture(perform: close)
                palette()
                    .frame(width: min(640, proxy.size.width - 32))
                    .clipShape(.rect(cornerRadius: DS.Radius.panel, style: .continuous))
                    .dsMaterial(radius: DS.Radius.panel)
                    .environment(\.dsDialogClose, close)
                    .onExitCommand(perform: close)
                    .padding(.top, max(12, proxy.size.height * 0.14))
                    // A container of its own, so its identifier does not replace the field's.
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityIdentifier("palette")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
    }
}

/// The palettes' body (cmdk): the search line, the rows in their groups, and on the project's
/// palette the keys under them. Arrows move, Return runs, Esc closes.
struct MacPalette: View {
    let placeholder: String
    let entries: [MacPaletteEntry]
    var keys = false
    var maxHeight: CGFloat = 440
    @Binding var query: String
    @Environment(\.dsDialogClose) private var close
    @State private var selected = 0

    var body: some View {
        let items = MacPaletteFilter.apply(entries, query).map(closing)
        VStack(spacing: 0) {
            MacPaletteInput(placeholder: placeholder, text: $query,
                            onMove: { selected = max(0, min(items.count - 1, selected + $0)) },
                            onSubmit: { if items.indices.contains(selected) { items[selected].action() } },
                            onEscape: { close?() }, large: true, identifier: "palette-field")
            MacPaletteList(items: items, selected: $selected, empty: "No results.", maxHeight: maxHeight, rowHeight: 44)
            if keys {
                HStack(spacing: 12) {
                    HStack(spacing: 4) { DSKbd("↑"); DSKbd("↓"); Text("navigate") }
                    HStack(spacing: 4) { DSKbd("↵"); Text("select") }
                    Spacer(minLength: 0)
                }
                .ds(DS.Text.micro, leading: .none)
                .foregroundStyle(DS.fgSubtle)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .dsHairline(.top)
            }
        }
        .onChange(of: query) { selected = 0 }
    }

    /// A row's action closes the palette first: a form it opens is a sheet of the window.
    private func closing(_ item: MacPaletteItem) -> MacPaletteItem {
        let run = item.action
        let close = self.close
        return MacPaletteItem(id: item.id, group: item.group, icon: item.icon, label: item.label, trailing: item.trailing,
                              more: item.more, busy: item.busy, tall: item.tall, iconBox: item.iconBox) {
            close?()
            DispatchQueue.main.async(execute: run)
        }
    }
}

/// The palettes' rows, as the dashboard draws them.
@MainActor
enum MacPaletteRow {
    /// A row: its icon, its title (with a quiet suffix, as a database's version), a quiet line
    /// under it or a quiet note at its end, and a badge.
    static func item(_ id: String, group: String, iconBox: CGFloat = 24, icon: some View, title: String, suffix: String? = nil,
                     detail: String? = nil, note: String? = nil, badge: (String, DSTone)? = nil,
                     action: @escaping () -> Void) -> MacPaletteItem {
        let titleText = suffix.map { Text(title) + Text("  \($0)").foregroundStyle(DS.fgSubtle) } ?? Text(title)
        let label: AnyView = if let detail {
            AnyView(VStack(alignment: .leading, spacing: 1) {
                titleText.lineLimit(1)
                Text(detail).ds(DS.Text.xs, leading: .none).foregroundStyle(DS.fgSubtle).lineLimit(1)
            })
        } else {
            AnyView(titleText.lineLimit(1))
        }
        let trailing: AnyView? = if let badge {
            AnyView(DSBadge(badge.0, tone: badge.1))
        } else if let note {
            AnyView(Text(note).ds(DS.Text.xs, leading: .none).foregroundStyle(DS.fgSubtle).lineLimit(1))
        } else {
            nil
        }
        return MacPaletteItem(id: id, group: group, icon: AnyView(icon), label: label, trailing: trailing, iconBox: iconBox,
                              action: action)
    }

    static func glyph(_ icon: DSIcons, size: CGFloat = 20) -> some View {
        DSIcon(icon, size: size).foregroundStyle(DS.fgMuted)
    }
}

/// The project's palette (CommandPalette.tsx, ⌘K in a project): add an app, a database, a
/// template or a bucket, or go to a service; on the Mac also the project's environments and
/// sections. ⌘N opens it with only the ways to add.
struct MacCommandPalette: View {
    let context: ProjectContext
    let commands: MacProjectCommands
    let addOnly: Bool
    /// Moves the project to another environment, as the bar's environment menu does.
    var switchEnvironment: ((UUID) -> Void)? = nil
    @Environment(AppModel.self) private var model
    @State private var services: [ProjCanvas.Item] = []
    @State private var templates: [ProjTemplate]?
    @State private var stacks: [ProjStack] = []
    @State private var query = ""

    private static let copyleft = /^(GPL|AGPL|SSPL|BSL|BUSL)/.ignoresCase()

    private var entries: [MacPaletteEntry] {
        typealias Row = MacPaletteRow
        var list: [MacPaletteEntry] = [
            .init(value: "git repository repo github gitlab gitea forgejo",
                  item: Row.item("repo", group: "Apps", icon: DSGitReposMark(size: 24), title: "From a Git Repository",
                                 note: "Builds every push") { commands.add(.repo) }),
            .init(value: "docker image container",
                  item: Row.item("image", group: "Apps", icon: DSDockerMark(size: 20), title: "From a Container Image",
                                 note: "Any registry") { commands.add(.image) }),
            .init(value: "function serverless code typescript javascript python bun node lambda webhook",
                  item: Row.item("function", group: "Apps", icon: Row.glyph(.braces), title: "A Function",
                                 note: "Code written here, no repository") { commands.add(.function) }),
            .init(value: "cron job schedule scheduled task periodic timer",
                  item: Row.item("cron", group: "Apps", icon: Row.glyph(.clock), title: "A Cron Job",
                                 note: "A repository or image on a schedule") { commands.add(.cron) }),
            .init(value: "docker compose yaml yml file import stack",
                  item: Row.item("compose", group: "Apps", icon: Row.glyph(.fileCodeCorner), title: "From a Docker Compose File",
                                 note: "Every service at once") { commands.add(.compose) }),
        ]
        for t in templates ?? [] {
            let versions = t.versions ?? []
            let mark = ServiceIcon(kind: "database", template: t.key, icon: t.icon, sourceType: nil, repo: nil, image: nil, size: 24)
            list.append(.init(value: "database \(t.name) \(t.key) \(versions.first ?? "")",
                              item: Row.item("db-\(t.key)", group: "Databases", icon: mark, title: t.name, suffix: versions.first,
                                             detail: t.description,
                                             badge: (t.license, t.license.firstMatch(of: Self.copyleft) != nil ? .warning : .neutral)) {
                                  commands.add(.databaseTemplate(t.key, nil))
                              }))
            // Older majors, for apps that need one: offered once the person searches.
            for v in versions.dropFirst() {
                list.append(.init(value: "database \(t.name) \(t.key) \(v)", searchOnly: true,
                                  item: Row.item("db-\(t.key)-\(v)", group: "Databases", icon: mark, title: t.name, suffix: v,
                                                 detail: "An earlier major, for apps that need it") {
                                      commands.add(.databaseTemplate(t.key, v))
                                  }))
            }
        }
        // A few templates until the person searches, so Storage and the services stay in reach.
        for (index, st) in stacks.enumerated() {
            list.append(.init(value: "template stack \(st.name) \(st.category)", searchOnly: index >= 5,
                              item: Row.item("stack-\(st.key)", group: "Templates", icon: TemplateMark(icon: st.icon, size: 24), title: st.name,
                                             detail: "\(st.services.map(\.name).joined(separator: " + ")) · \(st.description)") {
                                  commands.add(.stack(st.key))
                              }))
        }
        list.append(.init(value: "bucket s3 object storage files uploads",
                          item: Row.item("bucket", group: "Storage",
                                         icon: ServiceIcon(kind: "bucket", template: "bucket", icon: "bucket", sourceType: nil, repo: nil, image: nil, size: 24),
                                         title: "Bucket", detail: "S3-compatible object storage, one bucket per environment") {
                              commands.add(.bucket)
                          }))
        guard !addOnly else { return list }
        list += services.map { entry in
            let service = entry.service
            return .init(value: "go to \(service.name) \(service.id.uuidString)",
                         item: Row.item("service-\(service.id)", group: "Go to service",
                                        icon: ServiceIcon(kind: service.kind, template: service.template, icon: service.icon,
                                                          sourceType: entry.config?.source?.type, repo: entry.config?.source?.repo,
                                                          image: entry.config?.source?.image, size: 24),
                                        title: service.name) {
                             model.open(Destination(installationID: context.installation.id, projectID: context.project.id,
                                                    environmentID: context.environmentID, serviceID: service.id))
                         })
        }
        if let switchEnvironment {
            list += context.environments.filter { $0.id != context.environmentID }.map { environment in
                .init(value: "environment env switch \(environment.name)",
                      item: Row.item("environment-\(environment.id)", group: "Switch environment", icon: Row.glyph(.layers), title: environment.name,
                                     note: environment.services == 1 ? "1 service" : "\(environment.services) services") {
                          switchEnvironment(environment.id)
                      })
            }
        }
        list += MacProjectSection.allCases.map { section in
            .init(value: "go \(section.rawValue)",
                  item: Row.item("section-\(section.rawValue)", group: "Project", icon: Row.glyph(section.dsIcon), title: section.rawValue) {
                      commands.section = section
                  })
        }
        return list
    }

    var body: some View {
        MacPalette(placeholder: addOnly ? "Add to \(context.project.name)" : "Add an app, database or bucket, or go to a service",
                   entries: entries, keys: true, query: $query)
            .task {
                let client = context.client
                async let canvas = try? client.projCanvas(context)
                async let t: [ProjTemplate]? = try? client.get("/templates")
                async let s: [ProjStack]? = try? client.get("/stacks")
                services = await canvas?.services ?? []
                templates = await t ?? []
                stacks = await s ?? []
            }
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
    @State private var query = ""

    private var entries: [MacPaletteEntry] {
        typealias Row = MacPaletteRow
        var list: [MacPaletteEntry] = projects.map { project in
            let count = (project.preview ?? []).count
            return .init(value: "project \(project.name) \(project.description ?? "")",
                         item: Row.item("project-\(project.id)", group: "Projects", iconBox: 28,
                                        icon: MacProjectLogo(address: project.logo, installation: installation, size: .row),
                                        title: project.name, note: "\(count) services") {
                             go(.project(project.id))
                         })
        }
        list += projects.flatMap { project in
            (project.preview ?? []).map { service in
                .init(value: "service \(service.name) \(project.name) \(service.id.uuidString)",
                      item: Row.item("service-\(service.id)", group: "Services",
                                     icon: ServiceIcon(kind: service.kind, template: service.template, icon: service.icon,
                                                       sourceType: service.sourceType, repo: service.repo, image: nil, size: 24),
                                     title: service.name, note: project.name) {
                          model.open(Destination(installationID: installation.id, projectID: project.id, serviceID: service.id))
                      })
            }
        }
        list.append(.init(value: "go projects", item: Row.item("go-projects", group: "Go to", icon: Row.glyph(.folderKanban, size: 16),
                                                                title: "Projects") { go(.projects) }))
        if isAdmin {
            list.append(.init(value: "go servers nodes", item: Row.item("go-servers", group: "Go to", icon: Row.glyph(.server, size: 16),
                                                                         title: "Servers") { go(.servers) }))
        }
        list.append(.init(value: "go agents ai mcp claude cursor codex",
                          item: Row.item("go-agents", group: "Go to", icon: Row.glyph(.bot, size: 16), title: "Agents") { go(.agents) }))
        list.append(.init(value: "go settings",
                          item: Row.item("go-settings", group: "Go to", icon: Row.glyph(.settings, size: 16), title: "Settings", action: openSettings)))
        list.append(.init(value: "new project create",
                          item: Row.item("new-project", group: "Create", icon: Row.glyph(.plus, size: 16), title: "New Project…") { newProject(nil) }))
        list.append(.init(value: "import railway",
                          item: Row.item("import-railway", group: "Create", icon: Row.glyph(.download, size: 16),
                                         title: "Import from Railway…") { newProject(.railway) }))
        return list
    }

    var body: some View {
        MacPalette(placeholder: "Go to a project or service", entries: entries, maxHeight: 460, query: $query)
    }
}
