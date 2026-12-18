import SwiftUI

// ProjectLayout.tsx and ProjectPickers.tsx: inside a project, a 56-point bar names the project and
// the environment (both switchable), a rail of icons leads to the project's places, and the place
// sits in a framed panel.

// MARK: - Searchable picker

/// One row of a picker.
struct MacPickerRow: Identifiable {
    let id: String
    var group: String?
    /// What the search matches.
    let search: String
    let content: AnyView
    let select: () -> Void
}

/// ProjectPickers.tsx's Picker: a popover with a search field, a list and a footer of actions;
/// ↑ ↓ ⏎ and typing work as in the dashboard's command list.
struct MacSearchPicker: View {
    let placeholder: String
    let rows: [MacPickerRow]
    let footer: [MacPickerRow]
    let close: () -> Void
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    private var shown: [MacPickerRow] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let words = q.split(separator: " ")
        let list = q.isEmpty ? rows : rows.filter { row in words.allSatisfy { row.search.lowercased().contains($0) } }
        return list + footer
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("", text: $query, prompt: Text(placeholder).foregroundStyle(DS.fgSubtle))
                .textFieldStyle(.plain)
                .focused($focused)
                .ds(DS.Text.lead, leading: .none)
                .foregroundStyle(DS.fg)
                .padding(.horizontal, 16)
                .frame(height: 48)
                .dsHairline(.bottom)
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.return) {
                    if shown.indices.contains(selected) { shown[selected].select() }
                    return .handled
                }
                .onKeyPress(.escape) { close(); return .handled }
                .onChange(of: query) { selected = 0 }
            let list = Array(shown.prefix(shown.count - footer.count))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if list.isEmpty {
                        Text("Nothing found").ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                            .frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, row in
                        if let group = row.group, index == 0 || list[index - 1].group != group {
                            Text(group).ds(DS.Text.micro, .semibold).foregroundStyle(DS.fgSubtle)
                                .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 4)
                        }
                        item(row, index: index)
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)
            if !footer.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(footer.enumerated()), id: \.element.id) { i, row in item(row, index: list.count + i) }
                }
                .padding(6)
                .dsHairline(.top)
            }
        }
        .onAppear { focused = true }
    }

    private func item(_ row: MacPickerRow, index: Int) -> some View {
        row.content
            .ds(DS.Text.lead, leading: .none)
            .foregroundStyle(DS.fg)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected == index ? DS.surface3 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .contentShape(.rect)
            .onHover { if $0 { selected = index } }
            .onTapGesture { row.select() }
            .accessibilityAddTraits(.isButton)
    }

    private func move(_ by: Int) {
        guard !shown.isEmpty else { return }
        selected = (selected + by + shown.count) % shown.count
    }
}

/// The bar's picker trigger: what is chosen in subtitle type, a chevron, surface-2 on hover or open.
struct MacPickerTrigger<Label: View>: View {
    let open: Bool
    let action: () -> Void
    @ViewBuilder var label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                label
                DSIcon(.chevronDown, size: 16).foregroundStyle(DS.fgSubtle)
            }
            .ds(DS.Text.subtitle, .semibold, leading: .none)
            .foregroundStyle(DS.fg)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(hovering || open ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// The bar's 36-point icon buttons: an 18-point icon at 1.75, surface-2 on hover or open.
struct MacBarIconButton<Label: View>: View {
    let label: String
    let open: Bool
    var tint: Color?
    let action: () -> Void
    @ViewBuilder var content: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) { content }
                .foregroundStyle(tint ?? (hovering || open ? DS.fg : DS.fgMuted))
                .padding(.horizontal, Label.self == DSIcon.self ? 0 : 10)
                .frame(minWidth: 36, minHeight: 36)
                .background(hovering || open ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .dsTooltip(open ? nil : label, side: .bottom)
        .accessibilityLabel(label)
    }
}

/// Attention (only when there is something), Activity and Notifications.
struct MacProjectBarButtons: View {
    let context: ProjectContext
    @Environment(LiveChanges.self) private var live
    @Environment(MacProjectCommands.self) private var commands
    @State private var canvas: ProjCanvas?
    @State private var showAttention = false
    @State private var showActivity = false
    @State private var showNotifications = false

    private var attention: [ProjCanvas.Item] { (canvas?.services ?? []).filter { !($0.attention ?? []).isEmpty } }
    private var count: Int { attention.reduce(0) { $0 + ($1.attention?.count ?? 0) } }

    var body: some View {
        HStack(spacing: 4) {
            if count > 0 {
                let label = "\(projPlural(count, "item")) need attention"
                MacBarIconButton(label: label, open: showAttention, tint: DS.warning, action: { showAttention.toggle() }) {
                    DSIcon(.triangleExclamationPoint, size: 18, stroke: 1.75)
                    Text("\(count)").ds(DS.Text.body, .semibold, leading: .none).monospacedDigit()
                }
                .dsPopover(isPresented: $showAttention, align: .end, width: 384) {
                    MacPopoverHeader("Needs Attention")
                    MacAttentionList(context: context, items: attention) { showAttention = false }
                }
            }
            MacBarIconButton(label: "Activity", open: showActivity, action: { showActivity.toggle() }) {
                DSIcon(.activity, size: 18, stroke: 1.75)
            }
            .dsPopover(isPresented: $showActivity, align: .end, width: 384) {
                MacPopoverHeader("Activity")
                MacActivityFeed(context: context, canvas: canvas)
            }
            MacBarIconButton(label: "Notifications", open: showNotifications, action: { showNotifications.toggle() }) {
                DSIcon(.bell, size: 18, stroke: 1.75)
            }
            .dsPopover(isPresented: $showNotifications, align: .end, width: 320) {
                MacPopoverHeader("Notifications")
                VStack(spacing: 12) {
                    Text("Deploys, crashes and recoveries are sent through this project’s webhooks.")
                        .ds(DS.Text.body, leading: .relaxed).foregroundStyle(DS.fgMuted).multilineTextAlignment(.center)
                    Button("Set up webhooks") {
                        showNotifications = false
                        commands.section = .settings
                        MacLinks.shared.section = (context.project.id, .settings, .webhooks, nil)
                    }
                    .buttonStyle(.plain)
                    .ds(DS.Text.body, .medium)
                    .foregroundStyle(DS.fg)
                }
                .padding(.horizontal, 16).padding(.vertical, 24)
            }
        }
        .task {
            #if DEBUG
            // -macOpenPanel opens one of these at launch, for captures.
            try? await Task.sleep(for: .seconds(2))
            switch UserDefaults.standard.string(forKey: "macOpenPanel") {
            case "activity": showActivity = true
            case "attention": showAttention = true
            case "notifications": showNotifications = true
            default: break
            }
            #endif
        }
        .task(id: context.environmentID) {
            while !Task.isCancelled {
                if let fresh = try? await context.client.projCanvas(context) { canvas = fresh }
                await LiveChanges.wait(live, seconds: 15, project: context.project.id)
            }
        }
    }
}

/// A popover's title over a hairline (border-b px-4 py-3 text-body font-semibold).
struct MacPopoverHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).ds(DS.Text.body, .semibold).foregroundStyle(DS.fg)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsHairline(.bottom)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Attention and activity

struct MacAttentionList: View {
    let context: ProjectContext
    let items: [ProjCanvas.Item]
    let close: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.service.name).ds(DS.Text.micro, .semibold).foregroundStyle(DS.fgSubtle)
                            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
                        ForEach(item.attention ?? [], id: \.self) { a in
                            MacAttentionRow(attention: a) { open(item, a) }
                        }
                    }
                    .padding(.bottom, 4)
                }
            }
            .padding(6)
        }
        .frame(maxHeight: 448)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func open(_ item: ProjCanvas.Item, _ a: ProjAttention) {
        close()
        if let section = a.section { MacLinks.shared.serviceSection = (item.id, section) }
        model.open(Destination(installationID: context.installation.id, projectID: context.project.id,
                               environmentID: context.environmentID, serviceID: item.id,
                               tab: PanelTab(slug: a.tab) ?? .overview))
    }
}

private struct MacAttentionRow: View {
    let attention: ProjAttention
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                DSIcon(.triangleExclamationPoint, size: 14).foregroundStyle(DS.warning).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(attention.title).ds(DS.Text.body, .medium).foregroundStyle(DS.fg).fixedSize(horizontal: false, vertical: true)
                    if let detail = attention.detail, !detail.isEmpty {
                        Text(detail).ds(DS.Text.caption, leading: .snug).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 0) {
                    Text(attention.place)
                    DSIcon(.chevronRight, size: 14)
                }
                .ds(DS.Text.caption, leading: .none)
                .foregroundStyle(hovering ? DS.fg : DS.fgSubtle)
                .padding(.top, 2)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(hovering ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// ActivityFeed.tsx: changes deployed together and the other deployments, newest first.
struct MacActivityFeed: View {
    let context: ProjectContext
    let canvas: ProjCanvas?
    @State private var sets: [ProjChangeSets.ChangeSet]?
    @State private var failure: String?
    @State private var open: Set<UUID> = []

    private enum Item: Identifiable {
        case set(ProjChangeSets.ChangeSet)
        case deploy(String, ProjCanvas.Item.Deployment)
        var id: UUID { switch self { case .set(let s): s.id; case .deploy(_, let d): d.id } }
        var at: Date { switch self { case .set(let s): s.createdAt; case .deploy(_, let d): d.createdAt } }
    }

    private static let order = ["failed", "crashed", "queued", "waiting", "building", "deploying", "active", "removed"]

    var body: some View {
        Group {
            if let sets {
                let items = items(sets)
                if items.isEmpty {
                    Text("Nothing has happened here yet.").ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                        .frame(maxWidth: .infinity).padding(.horizontal, 16).padding(.vertical, 32)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(items) { item in
                                switch item {
                                case .set(let set): setRow(set)
                                case .deploy(let name, let d): deployRow(name, d)
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 448)
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else if let failure {
                DSErrorState(message: failure, retry: { Task { await load() } }).padding(12)
            } else {
                VStack(spacing: 8) { ForEach(0..<4, id: \.self) { _ in DSSkeleton(height: 40) } }.padding(12)
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            let answer: ProjChangeSets = try await context.client.get("/projects/\(context.project.id.uuidString)/change-sets", query: context.query)
            sets = answer.changeSets
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func items(_ sets: [ProjChangeSets.ChangeSet]) -> [Item] {
        let deploys = (canvas?.services ?? []).compactMap { s -> Item? in
            guard let d = s.deployment, d.changeSetId == nil else { return nil }
            return .deploy(s.service.name, d)
        }
        return Array((sets.map(Item.set) + deploys).sorted { $0.at > $1.at }.prefix(20))
    }

    private func tone(_ status: String) -> (DSTone, Bool) {
        let info = projDeploymentStatus(status)
        let tone: DSTone = switch info.tone {
        case .success: .success
        case .warning: .warning
        case .danger: .danger
        default: .neutral
        }
        return (tone, info.busy)
    }

    private func deployRow(_ name: String, _ d: ProjCanvas.Item.Deployment) -> some View {
        let status = projDeploymentStatus(d.status)
        let (t, busy) = tone(d.status)
        let trigger = triggerName(d.trigger)
        return HStack(alignment: .top, spacing: 12) {
            DSStatusDot(tone: t, busy: busy).padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(name).fontWeight(.medium).foregroundStyle(DS.fg)) \(Text(status.label.lowercased()).foregroundStyle(DS.fgMuted))")
                    .ds(DS.Text.body).lineLimit(1)
                Text([trigger, DSFormat.relative(d.createdAt)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    private func setRow(_ set: ProjChangeSets.ChangeSet) -> some View {
        let status = set.deployments.map(\.status).min { (Self.order.firstIndex(of: $0) ?? 99) < (Self.order.firstIndex(of: $1) ?? 99) } ?? "removed"
        let names = Dictionary((canvas?.services ?? []).map { ($0.id, $0.service.name) }, uniquingKeysWith: { a, _ in a })
        let services = set.summary.isEmpty ? set.deployments.map { names[$0.serviceId] ?? "a service" } : set.summary.map(\.name)
        let count = set.summary.reduce(0) { $0 + $1.settings.count + $1.variables.count + $1.shared.count }
        let title = set.message.isEmpty ? "Changes to \(services.joined(separator: ", "))" : set.message
        let line = [set.author ?? "", set.message.isEmpty ? "" : services.joined(separator: ", "),
                    count > 0 ? projPlural(count, "change") : "", DSFormat.relative(set.createdAt)].filter { !$0.isEmpty }.joined(separator: " · ")
        let expanded = open.contains(set.id)
        let (t, busy) = tone(status)
        return VStack(alignment: .leading, spacing: 0) {
            MacActivityRowButton(enabled: count > 0, action: {
                withAnimation(.dsSoft(DS.Motion.expand)) { if expanded { open.remove(set.id) } else { open.insert(set.id) } }
            }) {
                DSStatusDot(tone: t, busy: busy).padding(.top, 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).ds(DS.Text.body, set.message.isEmpty ? .regular : .medium).foregroundStyle(DS.fg)
                        .lineLimit(expanded ? nil : 1).fixedSize(horizontal: false, vertical: expanded)
                    Text(line).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).lineLimit(1)
                }
                Spacer(minLength: 0)
                if count > 0 {
                    DSIcon(.chevronRight, size: 14).foregroundStyle(DS.fgSubtle)
                        .rotationEffect(.degrees(expanded ? 90 : 0)).padding(.top, 4)
                }
            }
            if expanded && count > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(set.summary, id: \.serviceId) { s in
                        VStack(alignment: .leading, spacing: 0) {
                            if set.summary.count > 1 { Text(s.name).ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted) }
                            DSGroupRows {
                                ForEach(s.settings, id: \.path) { f in
                                    HStack(spacing: 12) {
                                        Text(ProjSetting.label(f.path)).foregroundStyle(DS.fg).lineLimit(1)
                                        Spacer(minLength: 0)
                                        Text("\(ProjSetting.value(f.path, f.from) ?? "not set") → \(ProjSetting.value(f.path, f.to) ?? "not set")")
                                            .font(.system(size: DS.Text.caption, design: .monospaced)).foregroundStyle(DS.fgMuted).lineLimit(1)
                                    }
                                    .padding(.vertical, 4)
                                }
                                ForEach(Array((s.variables + s.shared).enumerated()), id: \.offset) { i, v in
                                    HStack(spacing: 12) {
                                        Text(v.key).font(.system(size: DS.Text.caption, design: .monospaced)).foregroundStyle(DS.fg).lineLimit(1)
                                        Spacer(minLength: 0)
                                        Text((i >= s.variables.count ? "shared, " : "") + v.change).foregroundStyle(DS.fgMuted)
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                            .ds(DS.Text.caption)
                        }
                    }
                }
                .padding(.leading, 39).padding(.trailing, 10).padding(.bottom, 8)
                .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
    }
}

private struct MacActivityRowButton<Content: View>: View {
    let enabled: Bool
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) { content }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(hovering ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .disabled(!enabled)
    }
}

/// Rows divided by hairlines, without the pane's bleed (divide-y).
struct DSGroupRows<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    row.overlay(alignment: .top) { if index > 0 { DS.border.frame(height: 1) } }
                }
            }
        }
    }
}

// MARK: - Rail

extension MacProjectSection {
    var dsIcon: DSIcons {
        switch self {
        case .architecture: .network
        case .observability: .chartNoAxesColumn
        case .logs: .scrollText
        case .settings: .settings
        }
    }
}

/// ProjectLayout.tsx's rail: the project's places as icons down the page's leading edge, the place
/// in view on surface-2, its name and ⌘1–⌘4 as a tooltip.
struct MacProjectRail: View {
    @Binding var selection: MacProjectSection
    /// Back to the projects: the Servera mark on top, as the dashboard's logo leads home.
    var home: (() -> Void)?

    var body: some View {
        VStack(spacing: 4) {
            if let home {
                MacProjectRailHome(action: home)
                DS.border.frame(width: 20, height: 1).padding(.vertical, 6)
            }
            ForEach(Array(MacProjectSection.allCases.enumerated()), id: \.element) { index, section in
                MacProjectRailItem(section: section, selected: selection == section, shortcut: index + 1) {
                    selection = section
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .frame(width: 52)
        .frame(maxHeight: .infinity)
        .background(DS.bgSubtle)
        .dsHairline(.trailing)
    }
}

private struct MacProjectRailHome: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Mark(motion: .still)
                .foregroundStyle(hovering ? DS.fg : DS.fgMuted)
                .frame(width: 18, height: 18)
                .frame(width: 36, height: 36)
                .background(hovering ? DS.fg.opacity(0.05) : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: hovering)
        .help("All Projects")
        .accessibilityLabel("All Projects")
        .accessibilityIdentifier("project-rail-home")
    }
}

private struct MacProjectRailItem: View {
    let section: MacProjectSection
    let selected: Bool
    let shortcut: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            DSIcon(section.dsIcon, size: 18, stroke: 1.75)
                .foregroundStyle(selected || hovering ? DS.fg : DS.fgSubtle)
                .frame(width: 36, height: 36)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.surface2)
                    } else if hovering {
                        RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(DS.fg.opacity(0.05))
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: hovering)
        .help("\(section.rawValue) (⌘\(shortcut))")
        .accessibilityLabel(section.rawValue)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}


// MARK: - Pickers

/// The toolbar's project and environment: each the dashboard's picker trigger (its name in
/// subtitle type and a chevron), opening a native popover with a search field and the list.
struct MacProjectPickers: View {
    let installation: Installation
    let project: ProjectSummary
    let projects: [ProjectSummary]
    @Binding var environmentID: UUID?
    let environments: [ProjEnvironment]
    let newProject: () -> Void
    let openProject: (UUID) -> Void
    @Environment(MacProjectCommands.self) private var commands
    @State private var pickingProject = false
    @State private var pickingEnvironment = false

    private var current: ProjEnvironment? { environments.first { $0.id == environmentID } }

    var body: some View {
        HStack(spacing: 2) {
            MacPickerTrigger(open: pickingProject, action: { pickingProject.toggle() }) {
                MacProjectLogo(address: project.logo, installation: installation, size: .sm)
                Text(project.name).lineLimit(1).frame(maxWidth: 200, alignment: .leading).fixedSize()
            }
            .accessibilityLabel("Project: \(project.name). Switch project")
            .popover(isPresented: $pickingProject, arrowEdge: .bottom) {
                MacSearchPicker(placeholder: "Find a project…", rows: projects.map { p in
                    MacPickerRow(id: p.id.uuidString, search: "\(p.name) \(p.id)", content: AnyView(HStack(spacing: 10) {
                        MacProjectLogo(address: p.logo, installation: installation, size: .sm)
                        Text(p.name).lineLimit(1)
                        Spacer(minLength: 0)
                        if p.id == project.id { DSIcon(.check, size: 16).foregroundStyle(DS.fgMuted) }
                    }), select: { pickingProject = false; openProject(p.id) })
                }, footer: [MacPickerRow(id: "__new", search: "", content: AnyView(HStack(spacing: 10) {
                    DSIcon(.plus, size: 16).foregroundStyle(DS.fgMuted)
                    Text("New Project")
                }), select: { pickingProject = false; newProject() })], close: { pickingProject = false })
                .frame(width: 320)
                .dsPopoverBackground()
            }
            if let current {
                Text("/").ds(DS.Text.title, .light, leading: .none).foregroundStyle(DS.fgSubtle)
                MacPickerTrigger(open: pickingEnvironment, action: { pickingEnvironment.toggle() }) {
                    if let preview = current.preview {
                        DSIcon(.gitPullRequest, size: 16).foregroundStyle(DS.fgMuted)
                        Text("#\(preview.number) \(preview.title)").lineLimit(1).frame(maxWidth: 200, alignment: .leading).fixedSize()
                    } else {
                        Text(current.name).lineLimit(1).frame(maxWidth: 180, alignment: .leading).fixedSize()
                    }
                }
                .accessibilityLabel("Environment: \(current.name). Switch environment")
                .popover(isPresented: $pickingEnvironment, arrowEdge: .bottom) {
                    environmentPicker(current).frame(width: 320).dsPopoverBackground()
                }
            }
        }
        // A group of its own in the toolbar, so each picker keeps its own name.
        .accessibilityElement(children: .contain)
    }

    private func environmentPicker(_ current: ProjEnvironment) -> some View {
        var rows: [MacPickerRow] = environments.filter { $0.preview == nil }.map { e in
            MacPickerRow(id: e.id.uuidString, group: "Environments", search: "\(e.name) \(e.id)", content: AnyView(HStack {
                Text(e.name).lineLimit(1)
                Spacer(minLength: 0)
                if e.id == current.id { DSIcon(.check, size: 16).foregroundStyle(DS.fgMuted) }
            }), select: { pickingEnvironment = false; environmentID = e.id })
        }
        rows += environments.filter { $0.preview != nil }.map { e in
            MacPickerRow(id: e.id.uuidString, group: "Pull Requests", search: "#\(e.preview!.number) \(e.preview!.title) \(e.name)",
                         content: AnyView(HStack(spacing: 10) {
                             DSIcon(.gitPullRequest, size: 16).foregroundStyle(DS.fgMuted)
                             Text("#\(e.preview!.number)").foregroundStyle(DS.fgMuted)
                             Text(e.preview!.title).lineLimit(1)
                             Spacer(minLength: 0)
                             if e.id == current.id { DSIcon(.check, size: 16).foregroundStyle(DS.fgMuted) }
                         }), select: { pickingEnvironment = false; environmentID = e.id })
        }
        var footer: [MacPickerRow] = []
        if environments.count > 1 {
            footer.append(MacPickerRow(id: "__sync", search: "", content: AnyView(HStack(spacing: 10) {
                DSIcon(.arrowDownToLine, size: 16).foregroundStyle(DS.fgMuted)
                Text("Sync \(current.preview == nil ? current.name : "This Environment") From…")
            }), select: { pickingEnvironment = false; commands.environmentSheet = "sync" }))
        }
        footer.append(MacPickerRow(id: "__new", search: "", content: AnyView(HStack(spacing: 10) {
            DSIcon(.plus, size: 16).foregroundStyle(DS.fgMuted)
            Text("New Environment…")
        }), select: { pickingEnvironment = false; commands.environmentSheet = "new" }))
        return MacSearchPicker(placeholder: "Find an environment…", rows: rows, footer: footer, close: { pickingEnvironment = false })
    }
}
