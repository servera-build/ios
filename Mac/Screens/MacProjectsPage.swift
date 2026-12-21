import SwiftUI

/// ProjectsPage.tsx: every project of the workspace as a card with a glance at what it runs and
/// whether it is online, favourites first, filterable and sortable; or as a list.
struct MacProjectsPage: View {
    let installation: Installation
    /// The current workspace's projects; nil while they load.
    let projects: [ProjectSummary]?
    let createdAt: [UUID: Date]
    let failure: String?
    /// Whether the person has projects in other workspaces (an empty workspace is not a first run).
    let elsewhere: Bool
    let open: (ProjectSummary) -> Void
    let openService: (ProjectSummary, UUID) -> Void
    let openWindow: (ProjectSummary) -> Void
    let newProject: (HomeNewRoute?) -> Void
    let toggleStar: (ProjectSummary) -> Void
    let retry: () -> Void
    var notices: AnyView = AnyView(EmptyView())
    @Environment(Session.self) private var session
    @AppStorage("projects.sort") private var sort: MacProjectSort = .activity
    @AppStorage("projects.view") private var layout: MacProjectLayout = .grid
    @State private var query = ""
    @State private var onlyFailing = false
    @FocusState private var filterFocused: Bool

    private var all: [ProjectSummary] { projects ?? [] }
    private var failing: Int { all.filter { $0.failing > 0 }.count }

    private var list: [ProjectSummary] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = all.filter { p in
            (!onlyFailing || p.failing > 0) && (q.isEmpty || p.name.lowercased().contains(q)
                || (p.description ?? "").lowercased().contains(q)
                || (p.preview ?? []).contains { $0.name.lowercased().contains(q) })
        }
        switch sort {
        case .activity: return rows.sorted { $0.lastActivity > $1.lastActivity }
        case .name: return rows.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        case .created: return rows.sorted { (createdAt[$0.id] ?? .distantPast) > (createdAt[$1.id] ?? .distantPast) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // This Mac's own begins with the drop and nothing else.
                if installation.local == nil || !all.isEmpty { notices }
                if !all.isEmpty { toolbar.padding(.bottom, 32) }
                content
            }
            .padding(.top, 32).padding(.bottom, 96)
            .macPageColumn()
        }
        .scrollIndicators(.automatic)
        .background(DS.bg)
        // "/" goes to the filter, as on the dashboard.
        .onKeyPress("/") {
            guard !filterFocused else { return .ignored }
            filterFocused = true
            return .handled
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 8) {
            filterField
            if failing > 0 {
                MacQuietToggle(on: onlyFailing, spacing: 8, action: { onlyFailing.toggle() }) {
                    Circle().fill(DS.danger).frame(width: 8, height: 8)
                    Text("\(failing) failing")
                }
            }
            Menu {
                Picker("Sort", selection: $sort) {
                    ForEach(MacProjectSort.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                MacQuietLabel {
                    DSIcon(.arrowUpDown, size: 14)
                    Text(sort.title)
                    DSIcon(.chevronDown, size: 14)
                }
            }
            .menuStyle(.button).toggleStyle(.automatic)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                layoutButton(.grid, icon: .layoutGrid, label: "Grid")
                layoutButton(.list, icon: .list, label: "List")
            }
            .padding(2)
            .frame(height: 36)
            .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        }
    }

    private var filterField: some View {
        HStack(spacing: 0) {
            DSIcon(.search, size: 14).foregroundStyle(DS.fgSubtle).padding(.leading, 12).padding(.trailing, 8)
            TextField("", text: $query, prompt: Text("Filter \(all.count) projects").foregroundStyle(DS.fgSubtle))
                .textFieldStyle(.plain)
                .focused($filterFocused)
                .ds(DS.Text.body, leading: .none)
                .foregroundStyle(DS.fg)
                .onKeyPress(.escape) {
                    query = ""
                    filterFocused = false
                    return .handled
                }
            if query.isEmpty { DSKbd("/").padding(.trailing, 10) }
        }
        .frame(width: 288, height: 36)
        .contentShape(.rect)
        .onTapGesture { filterFocused = true }
        .dsFieldChrome(focused: filterFocused)
        .accessibilityLabel("Filter projects")
    }

    private func layoutButton(_ value: MacProjectLayout, icon: DSIcons, label: String) -> some View {
        MacLayoutButton(on: layout == value, icon: icon, label: label) { layout = value }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if projects == nil, let failure {
            DSErrorState(message: failure, retry: retry)
        } else if projects == nil {
            DSMarkLoader(minHeight: 420)
                .padding(.top, 68)
                .accessibilityLabel("Loading projects")
        } else if all.isEmpty {
            if installation.local != nil, !elsewhere {
                MacFirstDrop(newProject: newProject)
            } else {
                MacFirstRun(workspace: elsewhere ? session.workspace?.name : nil, newProject: { newProject(nil) })
            }
        } else if list.isEmpty {
            Text("No projects match “\(query)”.").ds(DS.Text.lead).foregroundStyle(DS.fgMuted)
                .frame(maxWidth: .infinity).padding(.vertical, 80)
        } else {
            let starred = list.filter { $0.favorite == true }
            let rest = list.filter { $0.favorite != true }
            VStack(alignment: .leading, spacing: 40) {
                if !starred.isEmpty { group("Favorites", starred) }
                if !rest.isEmpty { group(starred.isEmpty ? nil : "All Projects", rest) }
            }
        }
    }

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: 320), spacing: 20, alignment: .top)] }

    private func group(_ title: String?, _ rows: [ProjectSummary]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let title { Text(title).ds(DS.Text.body, .semibold).foregroundStyle(DS.fgMuted).padding(.horizontal, 4) }
            if layout == .grid {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(rows) { p in
                        MacProjectCard(installation: installation, project: p, open: { open(p) },
                                       openService: { openService(p, $0) }, star: { toggleStar(p) })
                            .contextMenu { contextMenu(p) }
                            .macDropCard(p.id)
                    }
                }
            } else {
                MacProjectTable(installation: installation, projects: rows, open: open, openService: openService,
                                star: toggleStar, contextMenu: { AnyView(contextMenu($0)) })
            }
        }
    }

    @ViewBuilder
    private func contextMenu(_ p: ProjectSummary) -> some View {
        Button("Open") { open(p) }
        Button("Open in New Window") { openWindow(p) }
        Divider()
        Button(p.favorite == true ? "Remove from Favorites" : "Add to Favorites") { toggleStar(p) }
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(Destination(installationID: installation.id, projectID: p.id).url.absoluteString, forType: .string)
        }
    }
}

enum MacProjectSort: String, CaseIterable {
    case activity, name, created
    var title: String {
        switch self {
        case .activity: "Recent Activity"
        case .name: "Name"
        case .created: "Date Created"
        }
    }
}

enum MacProjectLayout: String { case grid, list }

/// The look of a quiet 36-point trigger (the sort menu's), muted, surface-2 under the pointer.
struct MacQuietLabel<Label: View>: View {
    @ViewBuilder var label: Label
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) { label }
            .ds(DS.Text.body, .medium, leading: .none)
            .foregroundStyle(hovering ? DS.fg : DS.fgMuted)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(hovering ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}

/// A quiet 36-point button that holds a state (the failing filter, the sort menu's trigger).
struct MacQuietToggle<Label: View>: View {
    /// Pressed (aria-pressed): surface-3 and the text colour.
    let on: Bool
    /// A menu open from it (data-state=open): surface-2, the text stays muted.
    var open = false
    var spacing: CGFloat = 6
    let action: () -> Void
    @ViewBuilder var label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: spacing) { label }
                .ds(DS.Text.body, .medium, leading: .none)
                .foregroundStyle(on || hovering ? DS.fg : DS.fgMuted)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(on ? DS.surface3 : hovering || open ? DS.surface2 : .clear,
                            in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: hovering)
    }
}

private struct MacLayoutButton: View {
    let on: Bool
    let icon: DSIcons
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            DSIcon(icon, size: 16)
                .foregroundStyle(on || hovering ? DS.fg : DS.fgMuted)
                .frame(width: 36, height: 32)
                .background(on ? DS.surface3 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .dsTooltip(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Card

/// The services a preview of `slots` tiles shows: failing and deploying first among those kept, the
/// last tile "+N" when there are more.
func macFitPreview(_ services: [ServicePreview], slots: Int) -> (shown: [ServicePreview], more: Int) {
    guard services.count > slots else { return (services, 0) }
    let room = slots - 1
    func rank(_ s: ServicePreview) -> Int {
        s.status == "failed" || s.status == "crashed" ? 0 : ["queued", "building", "deploying"].contains(s.status ?? "") ? 1 : 2
    }
    let keep = Set(services.enumerated().sorted { rank($0.element) < rank($1.element) || (rank($0.element) == rank($1.element) && $0.offset < $1.offset) }
        .prefix(room).map(\.element.id))
    return (services.filter { keep.contains($0.id) }, services.count - room)
}

struct MacProjectCard: View {
    private static let lift: DynamicShadow = {
        let layer = [ShadowLayer(x: 0, y: 20, blur: 44, spread: -26, color: RGBA(0, 0, 0, 0.55))]
        return DynamicShadow(light: layer, dark: layer)
    }()
    private static let none = DynamicShadow(light: [], dark: [])
    let installation: Installation
    let project: ProjectSummary
    let open: () -> Void
    let openService: (UUID) -> Void
    let star: () -> Void
    @State private var hovering = false

    var body: some View {
        let services = project.preview ?? []
        let fit = macFitPreview(services, slots: 8)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                MacProjectLogo(address: project.logo, installation: installation, size: .lg)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg).lineLimit(1)
                    Text((project.description ?? "").isEmpty ? " " : project.description!)
                        .ds(DS.Text.caption).foregroundStyle(DS.fgMuted).lineLimit(1)
                }
                Spacer(minLength: 0)
                MacStarButton(on: project.favorite == true, visible: hovering, name: project.name, action: star)
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 12)
            ZStack {
                MacDotGrid(spacing: 11)
                if services.isEmpty {
                    Text("No services yet").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
                        .padding(.horizontal, 12).padding(.vertical, 4)
                        .background(DS.surface2, in: .capsule)
                } else {
                    MacTileFlow(spacing: 12) {
                        ForEach(fit.shown) { s in MacServiceTile(service: s, size: .md) { openService(s.id) } }
                        if fit.more > 0 { MacMoreTile(count: fit.more, size: .md) }
                    }
                    .frame(maxWidth: 260)
                    .padding(.horizontal, 24)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 172)
            .background(DS.bg.opacity(0.7), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
            .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
            HStack(spacing: 12) {
                MacEnvLine(environments: project.environments ?? [])
                Spacer(minLength: 0)
                Text(DSFormat.relative(project.lastActivity)).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).fixedSize()
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 6)
        }
        .padding(10)
        .background(DS.surface2.opacity(hovering ? 0.8 : 0.5), in: .rect(cornerRadius: DS.Radius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous)
            .strokeBorder(hovering ? DS.borderStrong : DS.border, lineWidth: 1))
        // hover: 0 20px 44px -26px rgb(0 0 0 / .55), outside the card only, as CSS draws it.
        .dsShadow(hovering ? Self.lift : Self.none, radius: DS.Radius.panel)
        .offset(y: hovering ? -1 : 0)
        .contentShape(.rect(cornerRadius: DS.Radius.panel))
        .onHover { hovering = $0 }
        .onTapGesture(perform: open)
        .animation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.2), value: hovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open \(project.name)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Open", open)
    }
}

/// The card's dot grid: the text colour at 22%, one-point dots every `spacing`, centred.
struct MacDotGrid: View {
    var spacing: CGFloat = 11
    var color: Color = DS.fg.opacity(0.22)

    var body: some View {
        SwiftUI.Canvas { ctx, size in
            let cols = Int(size.width / spacing) + 2, rows = Int(size.height / spacing) + 2
            let ox = (size.width / 2).truncatingRemainder(dividingBy: spacing), oy = (size.height / 2).truncatingRemainder(dividingBy: spacing)
            var path = Path()
            for r in 0..<rows {
                for c in 0..<cols {
                    let x = ox + CGFloat(c) * spacing, y = oy + CGFloat(r) * spacing
                    // radial-gradient(circle, ink 1px, transparent 1.3px): a dot of about 1.25 points, as bright overall.
                    path.addEllipse(in: CGRect(x: x - 1.25, y: y - 1.25, width: 2.5, height: 2.5))
                }
            }
            ctx.fill(path, with: .color(color))
        }
        .allowsHitTesting(false)
    }
}

/// Tiles in centred, wrapping rows (flex-wrap justify-center).
struct MacTileFlow: Layout {
    var spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.midX - row.width / 2
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        var current: (items: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            let next = current.items.isEmpty ? size.width : current.width + spacing + size.width
            if next > width && !current.items.isEmpty {
                rows.append(current)
                current = ([i], size.width, size.height)
            } else {
                current = (current.items + [i], next, max(current.height, size.height))
            }
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}

enum MacTileSize { case md, sm }

/// A service in its logo; hover names it, a click opens it in its project.
struct MacServiceTile: View {
    let service: ServicePreview
    let size: MacTileSize
    let open: () -> Void
    @State private var hovering = false

    private var dot: Color? {
        switch service.status {
        case "failed", "crashed": DS.danger
        case "queued", "building", "deploying": DS.warning
        default: nil
        }
    }

    private var state: String {
        switch service.status {
        case nil, "": "not deployed"
        case "active": "online"
        case "removed": "stopped"
        default: service.status!
        }
    }

    var body: some View {
        let side: CGFloat = size == .md ? 48 : 32
        let radius = size == .md ? DS.Radius.card : DS.Radius.control
        Button(action: open) {
            ServiceIcon(service, size: size == .md ? 28 : 18)
                .frame(width: side, height: side)
                .background(DS.surface, in: .rect(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(DS.borderStrong, lineWidth: 0.5))
                .background {
                    // 0 2px 8px -3px rgb(0 0 0 / .35)
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.black.opacity(0.35))
                        .padding(3).offset(y: 2).blur(radius: 4)
                }
                .opacity(service.status == nil || service.status == "removed" ? 0.6 : 1)
                .overlay(alignment: .topTrailing) {
                    if let dot {
                        DSStatusDot(tone: dot == DS.danger ? .danger : .warning, busy: dot == DS.warning, size: size == .md ? 12 : 8)
                            .background(Circle().strokeBorder(DS.surface2, lineWidth: 2).padding(-2))
                            .offset(x: 4, y: -4)
                    }
                }
                .scaleEffect(hovering ? 1.06 : 1)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: hovering)
        .dsTooltip("\(service.name) · \(state)")
        .accessibilityLabel("Open \(service.name)")
    }
}

/// The "+N" tile, shaped like the tiles beside it.
struct MacMoreTile: View {
    let count: Int
    let size: MacTileSize

    var body: some View {
        let side: CGFloat = size == .md ? 48 : 32
        let radius = size == .md ? DS.Radius.card : DS.Radius.control
        Text("+\(count)")
            .ds(size == .md ? DS.Text.body : DS.Text.micro, .medium, leading: .none)
            .monospacedDigit()
            .foregroundStyle(DS.fgMuted)
            .frame(width: side, height: side)
            .background(DS.surface2, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
            .accessibilityLabel("\(count) more")
    }
}

/// "production · 4/4 online", or what is wrong there; other environments as "+1".
struct MacEnvLine: View {
    let environments: [EnvironmentSummary]

    var body: some View {
        if environments.isEmpty {
            Text("No environments").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
        } else {
            let worst = environments.sorted { ($0.failing, $0.deploying) > ($1.failing, $1.deploying) }[0]
            let main = worst.failing > 0 || worst.deploying > 0 ? worst : environments[0]
            let tone: DSTone = main.failing > 0 ? .danger : main.deploying > 0 ? .warning
                : main.services > 0 && main.running == main.services ? .success : .neutral
            let text = main.failing > 0 ? "\(main.failing) failed" : main.deploying > 0 ? "deploying"
                : main.services == 0 ? "no services" : "\(main.running)/\(main.services) online"
            HStack(spacing: 6) {
                DSStatusDot(tone: tone, busy: main.deploying > 0 && main.failing == 0, size: 6)
                Text("\(Text(main.name).foregroundStyle(DS.fg))\(Text(" · \(text)").foregroundStyle(main.failing > 0 ? DS.danger : DS.fgMuted))")
                    .ds(DS.Text.caption)
                    .lineLimit(1)
                if environments.count > 1 {
                    Text("+\(environments.count - 1)").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).fixedSize()
                        .hoverTip(environments.filter { $0.id != main.id }.map(\.name).joined(separator: ", "))
                }
            }
        }
    }
}

/// The star: shown on hover, amber and filled once starred.
struct MacStarButton: View {
    let on: Bool
    let visible: Bool
    let name: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            DSStarIcon(filled: on)
                .foregroundStyle(on ? DS.warning : hovering ? DS.fg : DS.fgSubtle)
                .frame(width: 32, height: 32)
                .background(hovering ? DS.surface3 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(on || visible || hovering ? 1 : 0)
        .onHover { hovering = $0 }
        .dsTooltip(on ? "Remove from Favorites" : "Add to Favorites")
        .accessibilityLabel(on ? "Remove \(name) from favorites" : "Add \(name) to favorites")
    }
}

/// lucide's star, filled when on (fill-current).
struct DSStarIcon: View {
    let filled: Bool
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            if filled { DSIconShape(icon: .star).fill() }
            DSIconShape(icon: .star).stroke(style: StrokeStyle(lineWidth: 2 * size / 24, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Table

private struct MacProjectTable: View {
    let installation: Installation
    let projects: [ProjectSummary]
    let open: (ProjectSummary) -> Void
    let openService: (ProjectSummary, UUID) -> Void
    let star: (ProjectSummary) -> Void
    let contextMenu: (ProjectSummary) -> AnyView

    var body: some View {
        VStack(spacing: 0) {
            MacTableColumns {
                Text("Project"); Text("Services"); Text("Status")
                Text("Activity").frame(maxWidth: .infinity, alignment: .trailing)
                Color.clear
            }
            .ds(DS.Text.caption, .medium)
            .foregroundStyle(DS.fgSubtle)
            .padding(.horizontal, 20).padding(.vertical, 12)
            .dsHairline(.bottom)
            ForEach(Array(projects.enumerated()), id: \.element.id) { index, p in
                MacProjectTableRow(installation: installation, project: p, open: { open(p) },
                                   openService: { openService(p, $0) }, star: { star(p) })
                    .contextMenu { contextMenu(p) }
                    .overlay(alignment: .top) { if index > 0 { DS.border.frame(height: 1) } }
            }
        }
        .background(DS.surface2.opacity(0.5), in: .rect(cornerRadius: DS.Radius.panel, style: .continuous))
        .clipShape(.rect(cornerRadius: DS.Radius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
    }
}

/// The table's columns: 1.6fr 1.4fr 1.4fr 7rem 2rem, 16 points apart.
private struct MacTableColumns: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 800
        let widths = columnWidths(width)
        let height = subviews.enumerated().map { $1.sizeThatFits(ProposedViewSize(width: widths[min($0, 4)], height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = columnWidths(bounds.width)
        var x = bounds.minX
        for (i, view) in subviews.enumerated() where i < 5 {
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: widths[i], height: nil))
            x += widths[i] + 16
        }
    }

    private func columnWidths(_ width: CGFloat) -> [CGFloat] {
        let fixed: CGFloat = 112 + 32 + 16 * 4
        let fr = max(0, width - fixed) / 4.4
        return [1.6 * fr, 1.4 * fr, 1.4 * fr, 112, 32]
    }
}

private struct MacProjectTableRow: View {
    let installation: Installation
    let project: ProjectSummary
    let open: () -> Void
    let openService: (UUID) -> Void
    let star: () -> Void
    @State private var hovering = false

    var body: some View {
        let services = project.preview ?? []
        let fit = macFitPreview(services, slots: 6)
        MacTableColumns {
            HStack(spacing: 12) {
                MacProjectLogo(address: project.logo, installation: installation, size: .lg)
                VStack(alignment: .leading, spacing: 0) {
                    Text(project.name).ds(DS.Text.lead, .medium).foregroundStyle(DS.fg).lineLimit(1)
                    if let d = project.description, !d.isEmpty {
                        Text(d).ds(DS.Text.caption).foregroundStyle(DS.fgMuted).lineLimit(1)
                    }
                }
            }
            HStack(spacing: 6) {
                ForEach(fit.shown) { s in MacServiceTile(service: s, size: .sm) { openService(s.id) } }
                if fit.more > 0 { MacMoreTile(count: fit.more, size: .sm) }
                if services.isEmpty { Text("None").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle) }
            }
            MacEnvLine(environments: project.environments ?? [])
            Text(DSFormat.relative(project.lastActivity)).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
                .frame(maxWidth: .infinity, alignment: .trailing)
            MacStarButton(on: project.favorite == true, visible: hovering, name: project.name, action: star)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(hovering ? DS.surface3.opacity(0.4) : .clear)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open \(project.name)")
    }
}

// MARK: - First run

/// This Mac's own Servera, with nothing on it yet: a folder is the way in.
private struct MacFirstDrop: View {
    let newProject: (HomeNewRoute?) -> Void
    @Environment(\.macOpenFolder) private var openFolder

    var body: some View {
        VStack(spacing: 0) {
            DSIcon(.folderDown, size: 32, stroke: 1.5).foregroundStyle(DS.fgMuted)
            Text("Drop a project folder here")
                .ds(DS.Text.title, .semibold, tracking: -0.01).foregroundStyle(DS.fg).padding(.top, 20)
            Text("It runs on this Mac.").ds(DS.Text.body).foregroundStyle(DS.fgMuted).padding(.top, 4)
            HStack(spacing: 8) {
                DSButton("Choose Folder", variant: .outline) { choose() }
                DSButton("From GitHub", variant: .outline) { newProject(.repo("")) }
                DSButton("Database", variant: .outline) { newProject(.database) }
            }
            .padding(.top, 20)
        }
        .frame(maxWidth: .infinity)
        .containerRelativeFrame(.vertical) { height, _ in max(360, height - 120) }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose"
        panel.message = "Choose the project’s folder."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openFolder(url)
    }
}

/// FirstRun: an empty installation or workspace, one way in.
private struct MacFirstRun: View {
    let workspace: String?
    let newProject: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text(workspace.map { "\($0) has no projects yet" } ?? "Put your first app online")
                .ds(DS.Text.heading, .semibold, tracking: -0.01).foregroundStyle(DS.fg)
            Text(workspace == nil ? "A project holds an app and everything it needs." : "Start one here, or move a project in from its settings.")
                .ds(DS.Text.subtitle, leading: .relaxed).foregroundStyle(DS.fgMuted).padding(.top, 8)
                .multilineTextAlignment(.center)
            DSButton("New Project", variant: .primary, icon: .plus, action: newProject).padding(.top, 32)
        }
        .frame(maxWidth: 448)
        .frame(maxWidth: .infinity)
        .padding(.top, 96)
    }
}
