import SwiftUI

/// The panel's Settings, as the dashboard lays them out (SettingsTab.tsx): one scrolling page of
/// sections (General, Source, Networking, Build, Deploy, Scale, Storage, …, Danger Zone) under a
/// filter and a row that jumps to each. Edits collect in one draft of the service's configuration,
/// saved together and applied on the next deploy; what takes effect at once (domains, a volume, a
/// move, monitors) does so on its own.
struct ServiceSettingsTab: View {
    let context: ServiceContext
    @State private var state: Loadable<JSONValue> = .loading
    @State private var toast: Toast?

    var body: some View {
        Group {
            if context.service.kind == "bucket" {
                SvcSettingsPage(sections: [.general, .danger], dirty: false, toast: $toast, footer: { EmptyView() }) {
                    SvcSection(.general) { SvcGeneralSettings(context: context) }
                    SvcSection(.danger) { SvcDangerSettings(context: context) }
                }
            } else {
                switch state {
                case .loaded(let initial):
                    SvcConfigEditor(context: context, initial: initial, reloadConfig: load)
                        .id(initial)
                case .loading:
                    ScrollView { OldSkeletonRows(rows: 6).padding(20) }
                case .failed(let reason):
                    ScrollView {
                        LoadableView(state: Loadable<Int>.failed(reason), retry: load) { _ in EmptyView() }.padding(20)
                    }
                }
            }
        }
        .task(id: context.service.id) {
            if context.service.kind != "bucket" { await load() }
        }
        #if os(macOS)
        .environment(\.macServiceID, context.service.id)
        #endif
    }

    private func load() async {
        do {
            let config: JSONValue = try await context.client.get("/services/\(context.service.id.uuidString)/config", query: context.query)
            state = .loaded(config)
        } catch {
            if state.value == nil { state = .failed(error.localizedDescription) }
        }
    }
}

/// A section of the settings page, as the jump row names it.
enum SvcSectionID: String, CaseIterable, Identifiable {
    case general, source, networking, build, deploy, scale, storage, database, backups, alerts, danger
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .source: "Source"
        case .networking: "Networking"
        case .build: "Build"
        case .deploy: "Deploy"
        case .scale: "Scale"
        case .storage: "Storage"
        case .database: "Database"
        case .backups: "Backups"
        case .alerts: "Alerts"
        case .danger: "Danger Zone"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .source: "chevron.left.forwardslash.chevron.right"
        case .networking: "globe"
        case .build: "shippingbox"
        case .deploy: "paperplane"
        case .scale: "gauge.with.dots.needle.67percent"
        case .storage: "externaldrive"
        case .database: "cylinder"
        case .backups: "archivebox"
        case .alerts: "bell.badge"
        case .danger: "exclamationmark.triangle"
        }
    }

    #if os(macOS)
    /// The dashboard's mark for the section (SettingsTab.tsx).
    var dsIcon: DSIcons {
        switch self {
        case .general: .settings2
        case .source: .code
        case .networking: .globe
        case .build: .box
        case .deploy: .rocket
        case .scale: .gauge
        case .storage: .hardDrive
        case .database: .database
        case .backups: .archive
        case .alerts: .bellRing
        case .danger: .triangleExclamationPoint
        }
    }
    #endif
}

extension EnvironmentValues {
    /// The last section on the settings page: its rail line stops at its mark.
    @Entry var svcLastSection: SvcSectionID?
}

/// The draft of a service's configuration: every section edits it, Save Changes writes it whole.
private struct SvcConfigEditor: View {
    let context: ServiceContext
    let initial: JSONValue
    let reloadConfig: () async -> Void
    @State private var draft: JSONValue
    @State private var epoch = 0
    @State private var saving = false
    @State private var toast: Toast?

    init(context: ServiceContext, initial: JSONValue, reloadConfig: @escaping () async -> Void) {
        self.context = context
        self.initial = initial
        self.reloadConfig = reloadConfig
        _draft = State(initialValue: initial)
    }

    private var isDatabase: Bool { context.service.kind == "database" }
    private var standby: Bool { context.service.standbyOf != nil }
    private var dirty: Bool { svcNormalize(draft) != svcNormalize(initial) }

    /// Only the update window changed: the control plane reads it as saved, no deploy needed (ADR 0053).
    private var windowOnly: Bool {
        var a = draft
        var b = initial
        a["source.autoUpdate"] = .null
        b["source.autoUpdate"] = .null
        return dirty && svcNormalize(a) == svcNormalize(b)
    }

    private var sections: [SvcSectionID] {
        var list: [SvcSectionID] = [.general]
        if !isDatabase { list.append(.source) }
        list.append(.networking)
        if draft["source.type"].string == "repo" { list.append(.build) }
        list += [.deploy, .scale, .storage]
        if isDatabase {
            list.append(.database)
            if !standby { list.append(.backups) }
        }
        return list + [.alerts, .danger]
    }

    var body: some View {
        SvcSettingsPage(sections: sections, dirty: dirty || saving, toast: $toast) {
            saveBar
        } content: {
            Group {
                SvcSection(.general) { SvcGeneralSettings(context: context) }
                if !isDatabase {
                    SvcSection(.source) { SvcSourceSettings(context: context, draft: $draft) }
                }
                SvcSection(.networking) { SvcNetworkingSettings(context: context, draft: $draft) }
                if draft["source.type"].string == "repo" {
                    SvcSection(.build) { SvcBuildSettings(draft: $draft) }
                }
                SvcSection(.deploy) { SvcDeploySettings(draft: $draft, isDatabase: isDatabase) }
                SvcSection(.scale) { SvcScaleSettings(context: context, draft: $draft) }
                SvcSection(.storage) { SvcVolumeSettings(context: context, onClosed: { if !dirty { await reloadConfig() } }) }
            }
            Group {
                if isDatabase {
                    SvcSection(.database) {
                        // The database's own settings (credentials, password, version, availability,
                        // pooling, extensions); a standby's image and updates are its database's.
                        DatabaseSettingsSection(context: context)
                            .svcFiltered("Database", "connection credentials password version high availability standby pooling extensions")
                        if !standby {
                            SvcImageUpdate(context: context, isDatabase: true)
                            SvcAutoUpdateSetting(isDatabase: true, draft: $draft)
                        }
                    }
                    if !standby {
                        SvcSection(.backups) { SvcBackupScheduleSettings(draft: $draft) }
                    }
                }
                SvcSection(.alerts) { SvcMonitorsSection(context: context) }
                SvcSection(.danger) { SvcDangerSettings(context: context) }
            }
            .id(epoch)
        }
    }

    /// "Unsaved changes" and the ways out: on one row where it fits, the buttons under the words where not.
    private var saveBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                saveLabel.fixedSize()
                Spacer(minLength: 6)
                saveButtons
            }
            VStack(alignment: .leading, spacing: 8) {
                saveLabel
                HStack(spacing: 8) {
                    Spacer()
                    saveButtons
                }
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.borderStrong, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var saveLabel: some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.change).frame(width: 8, height: 8)
            Text("Unsaved changes \(Text("· \(windowOnly ? "apply when saved" : "apply on the next deploy")").foregroundStyle(Theme.fgMuted))")
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
        }
    }

    private var saveButtons: some View {
        HStack(spacing: 6) {
            SmallButton(title: "Discard") {
                draft = initial
                epoch += 1
            }
            .disabled(saving)
            SmallButton(title: "Save Changes", primary: true, busy: saving) { Task { await save() } }
                .accessibilityIdentifier("settings-save")
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            let _: JSONValue = try await context.client.call("PUT", "/services/\(context.service.id.uuidString)/config",
                                                            query: context.query, body: svcNormalize(draft))
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
            return
        }
        toast = Toast(text: "Settings saved")
        SvcEvents.post()
        await context.reload()
        await reloadConfig()
    }
}

/// The settings page: a filter and a row of sections that jumps to each, the sections, and a bar
/// that floats at the bottom while there is something to save.
struct SvcSettingsPage<Content: View, Footer: View>: View {
    let sections: [SvcSectionID]
    let dirty: Bool
    @Binding var toast: Toast?
    @ViewBuilder var footer: Footer
    @ViewBuilder var content: Content
    @State private var filter = ""
    @State private var active: SvcSectionID = .general
    @State private var visible = 1
    @State private var jumping = false
    @State private var atBottom = false
    #if os(macOS)
    /// The service the page is for: a link or a "needs attention" fix can ask for one of its sections.
    @Environment(\.macServiceID) private var serviceID
    @FocusState private var filterFocused: Bool
    @State private var links = MacLinks.shared
    #endif

    /// Brings a section into view, as its chip does.
    private func jump(to section: SvcSectionID, _ proxy: ScrollViewProxy) {
        jumping = true
        active = section
        withAnimation(.snappy(duration: 0.35)) { proxy.scrollTo(section, anchor: .top) }
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            jumping = false
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content
                    if !filter.isEmpty, visible == 0 {
                        Text("No settings match “\(filter)”.")
                            .font(.ui.subheadline)
                            .foregroundStyle(Theme.fgMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    }
                }
                #if os(macOS)
                .padding(.horizontal, 32)
                .padding(.top, 32)
                .padding(.bottom, 24)
                .frame(maxWidth: 720 + 64, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.svcLastSection, sections.last)
                .environment(\.kitInSettingsPage, true)
                #else
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 40)
                #endif
                .environment(\.svcFilter, filter)
                .onPreferenceChange(SvcVisibleSettings.self) { visible = $0 }
                .onPreferenceChange(SvcSectionTops.self) { values in
                    guard !jumping else { return }
                    // At the end of the page the last section is the one in view, however short.
                    let current = atBottom ? sections.last ?? .general
                        : sections.last { (values[$0] ?? .infinity) <= 40 } ?? sections.first ?? .general
                    if current != active { active = current }
                }
            }
            .coordinateSpace(.named("svc-settings"))
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.containerSize.height >= geo.contentSize.height - 4
            } action: { _, bottom in
                atBottom = bottom
                if bottom, !jumping, filter.isEmpty, let last = sections.last { active = last }
            }
            .onChange(of: filter) {
                if let first = sections.first { proxy.scrollTo(first, anchor: .top) }
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top, spacing: 0) { bar(proxy) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if dirty { footer }
            }
            .animation(.snappy(duration: 0.3), value: dirty)
            #if os(macOS)
            // "/" focuses the filter, as on the dashboard (Esc in it clears it).
            .macKey(character: "/") { filterFocused = true }
            .task(id: links.serviceSection?.section) {
                guard let asked = links.serviceSection, asked.service == serviceID,
                      let section = SvcSectionID(rawValue: asked.section), sections.contains(section) else { return }
                links.serviceSection = nil
                filter = ""
                try? await Task.sleep(for: .milliseconds(400))
                jump(to: section, proxy)
            }
            #endif
        }
        .environment(\.svcToast, $toast)
        .toast($toast)
    }

    private func bar(_ proxy: ScrollViewProxy) -> some View {
        #if os(macOS)
        macBar(proxy)
        #else
        iosBar(proxy)
        #endif
    }

    #if os(macOS)
    /// The sticky bar (SettingsTab.tsx): the filter with its "/" key, then the sections as chips.
    private func macBar(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                DSIcon(.search, size: 14).foregroundStyle(DS.fgSubtle)
                TextField("", text: $filter, prompt: Text("Filter settings").foregroundStyle(DS.fgSubtle))
                    .textFieldStyle(.plain)
                    .ds(DS.Text.body, leading: .none)
                    .foregroundStyle(DS.fg)
                    .focused($filterFocused)
                    .onExitCommand { filter = ""; filterFocused = false }
                    .accessibilityIdentifier("settings-filter")
                    .accessibilityLabel("Filter settings")
                if filter.isEmpty { DSKbd("/") }
            }
            .padding(.leading, 12).padding(.trailing, 10)
            .frame(height: DS.Control.field)
            .contentShape(.rect)
            .onTapGesture { filterFocused = true }
            .dsFieldChrome(focused: filterFocused)
            if filter.isEmpty {
                ScrollViewReader { chips in
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(sections) { section in
                                MacSectionChip(section: section, active: active == section) { jump(to: section, proxy) }
                                    .id(section)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                    .scrollIndicators(.never)
                    .padding(.horizontal, -4)
                    .onChange(of: active) { withAnimation { chips.scrollTo(active, anchor: .center) } }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Settings sections")
            }
        }
        .padding(.horizontal, 32).padding(.top, 16).padding(.bottom, 12)
        .background(DS.surface.opacity(0.9))
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Rectangle().fill(DS.border).frame(height: 1) }
    }
    #endif

    private func iosBar(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.ui.footnote).foregroundStyle(Theme.fgSubtle)
                TextField("Filter settings", text: $filter)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .accessibilityIdentifier("settings-filter")
                    #if os(macOS)
                    .focused($filterFocused)
                    .onExitCommand { filter = ""; filterFocused = false }
                    #endif
                if !filter.isEmpty {
                    Button { filter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.fgSubtle) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear filter")
                }
            }
            .font(.ui.subheadline)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(Theme.field, in: .rect(cornerRadius: Theme.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
            .padding(.horizontal, 20)
            if filter.isEmpty {
                ScrollViewReader { chips in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(sections) { section in
                                Button {
                                    jump(to: section, proxy)
                                } label: {
                                    Text(section.title)
                                        .font(.ui.footnote.weight(.medium))
                                        .foregroundStyle(active == section ? Theme.fg : section == .danger ? Theme.danger.opacity(0.85) : Theme.fgMuted)
                                        .padding(.horizontal, 12)
                                        .frame(height: 28)
                                        .background(active == section ? Theme.surface3 : .clear, in: .capsule)
                                }
                                .buttonStyle(.plain)
                                .id(section)
                                .accessibilityAddTraits(active == section ? .isSelected : [])
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .onChange(of: active) { withAnimation { chips.scrollTo(active, anchor: .center) } }
                }
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }
}

#if os(macOS)
/// A section's chip in the bar: caption, medium, a full pill on surface-3 while it is the one in view.
private struct MacSectionChip: View {
    let section: SvcSectionID
    let active: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(section.title)
                .ds(DS.Text.caption, .medium, leading: .none)
                .foregroundStyle(color)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(active ? DS.surface3 : .clear, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: hovering)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var color: Color {
        if active { return DS.fg }
        if section == .danger { return hovering ? DS.danger : DS.danger.opacity(0.8) }
        return hovering ? DS.fg : DS.fgMuted
    }
}
#endif

/// Where each section's top is in the visible page, for the jump row to follow the scroll.
struct SvcSectionTops: PreferenceKey {
    static let defaultValue: [SvcSectionID: CGFloat] = [:]
    static func reduce(value: inout [SvcSectionID: CGFloat], nextValue: () -> [SvcSectionID: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// A group of settings: its mark and title, the settings under it; a section whose settings the
/// filter hides hides its title too.
struct SvcSection<Content: View>: View {
    let id: SvcSectionID
    @ViewBuilder var content: Content
    @State private var count = 1

    init(_ id: SvcSectionID, @ViewBuilder content: () -> Content) {
        self.id = id
        self.content = content()
    }

    #if os(macOS)
    @Environment(\.svcLastSection) private var last

    /// SettingsSection: the mark in a 40-point ring on a line that runs down to the next section,
    /// the title beside it, the settings 20 points under it, 36 apart.
    var body: some View {
        let danger = id == .danger
        VStack(alignment: .leading, spacing: 0) {
            if count > 0 {
                Text(id.title)
                    .ds(DS.Text.title, .semibold, leading: .none, tracking: -0.025)
                    .foregroundStyle(danger ? DS.danger : DS.fg)
                    .frame(height: 40)
                    .accessibilityAddTraits(.isHeader)
            }
            SvcColumn(spacing: 36) { content }
                .padding(.top, count > 0 ? 20 : 0)
                .padding(.bottom, count > 0 ? 56 : 0)
                .onPreferenceChange(SvcVisibleSettings.self) { count = $0 }
        }
        .padding(.leading, count > 0 ? 56 : 0)
        .overlay(alignment: .topLeading) {
            if count > 0 {
                ZStack(alignment: .top) {
                    if last != id {
                        Rectangle().fill(DS.border).frame(width: 1).padding(.top, 40)
                    }
                    DSIcon(id.dsIcon, size: 17, stroke: 1.75)
                        .foregroundStyle(danger ? DS.danger : DS.fgMuted)
                        .frame(width: 40, height: 40)
                        .background(DS.surface, in: .circle)
                        .overlay(Circle().strokeBorder(danger ? DS.danger.opacity(0.45) : DS.borderStrong, lineWidth: 1))
                }
                .frame(width: 40)
                .frame(maxHeight: .infinity, alignment: .top)
                .accessibilityHidden(true)
            }
        }
        .background {
            GeometryReader { geo in
                Color.clear.preference(key: SvcSectionTops.self, value: [id: geo.frame(in: .named("svc-settings")).minY])
            }
        }
        .id(id)
    }
    #else
    var body: some View {
        SvcColumn(spacing: 22) {
            if count > 0 {
                HStack(spacing: 10) {
                    Image(systemName: id.icon)
                        .font(.ui.title3)
                        .foregroundStyle(id == .danger ? Theme.danger : Theme.fgMuted)
                        .frame(width: 26)
                    Text(id.title)
                        .font(.ui.title3.weight(.semibold))
                        .foregroundStyle(id == .danger ? Theme.danger : Theme.fg)
                }
                .accessibilityAddTraits(.isHeader)
            }
            SvcColumn(spacing: 30) { content }
                .onPreferenceChange(SvcVisibleSettings.self) { count = $0 }
        }
        .padding(.top, count > 0 ? 28 : 0)
        .padding(.bottom, count > 0 ? 14 : 0)
        .background {
            GeometryReader { geo in
                Color.clear.preference(key: SvcSectionTops.self, value: [id: geo.frame(in: .named("svc-settings")).minY])
            }
        }
        .id(id)
    }
    #endif
}
