import SwiftUI

/// The project's Settings (SettingsPage.tsx): one page per section, the sections a row of pills
/// above it on a phone and a column beside it on a wide window, as the dashboard lays them out.
struct ProjectSettingsScreen: View {
    let context: ProjectContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var section: ProjSettingsSection

    /// `start`: the section to open on (a link names one); General without.
    init(context: ProjectContext, start: ProjSettingsSection? = nil) {
        self.context = context
        _section = State(initialValue: start ?? .general)
    }
    @Namespace private var pillSpace

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        Group {
            if sizeClass == .regular {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(ProjSettingsSection.allCases) { s in sideItem(s) }
                        Spacer()
                    }
                    .padding(12)
                    .padding(.top, 12)
                    .frame(width: 230)
                    Rectangle().fill(Theme.border).frame(width: 1).ignoresSafeArea(edges: .bottom)
                    page
                }
            } else {
                VStack(spacing: 0) {
                    pills
                    Rectangle().fill(Theme.border).frame(height: 1)
                    page
                }
            }
        }
        .background(Theme.bg)
        .sensoryFeedback(.selection, trigger: section)
    }

    private var page: some View {
        ProjSettingsSectionView(context: context, section: section)
            .id(section)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pills: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ProjSettingsSection.allCases) { s in
                        let on = section == s
                        Button {
                            withAnimation(.snappy(duration: 0.25)) { section = s }
                        } label: {
                            Label(s.title, systemImage: s.icon)
                                .labelStyle(.titleAndIcon)
                                .font(.ui.subheadline.weight(.medium))
                                .foregroundStyle(on ? (s == .danger ? Theme.danger : Theme.accentFg) : s == .danger ? Theme.danger.opacity(0.8) : Theme.fgMuted)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background {
                                    if on {
                                        Capsule().fill(s == .danger ? Theme.danger.opacity(0.16) : Theme.accent).matchedGeometryEffect(id: "pill", in: pillSpace)
                                    } else {
                                        Capsule().fill(Theme.fg.opacity(0.06))
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .id(s)
                        .accessibilityIdentifier("proj-settings-\(s.rawValue)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .onChange(of: section) { withAnimation { proxy.scrollTo(section, anchor: .center) } }
        }
    }

    private func sideItem(_ s: ProjSettingsSection) -> some View {
        let on = section == s
        return Button { section = s } label: {
            Label(s.title, systemImage: s.icon)
                .font(.ui.subheadline.weight(on ? .medium : .regular))
                .foregroundStyle(s == .danger ? Theme.danger : on ? Theme.fg : Theme.fgMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .frame(height: 38)
                .background(on ? (s == .danger ? Theme.danger.opacity(0.14) : Theme.surface2) : .clear, in: .rect(cornerRadius: Theme.control))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.top, s == .danger ? 16 : 0)
        .accessibilityIdentifier("proj-settings-\(s.rawValue)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The sections of the project's settings, in the dashboard's order.
enum ProjSettingsSection: String, CaseIterable, Identifiable {
    case general, variables, environments, previews, tokens, webhooks, danger

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .variables: "Shared Variables"
        case .environments: "Environments"
        case .previews: "Previews"
        case .tokens: "Tokens"
        case .webhooks: "Webhooks"
        case .danger: "Danger Zone"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .variables: "slider.horizontal.3"
        case .environments: "square.3.layers.3d"
        case .previews: "arrow.triangle.pull"
        case .tokens: "key"
        case .webhooks: "point.3.connected.trianglepath.dotted"
        case .danger: "exclamationmark.triangle"
        }
    }
}

/// The project as Settings works on it: its record and environments as they are now, reloaded after
/// each change so every section shows the same.
@MainActor
@Observable
final class ProjSettingsModel {
    var detail: Loadable<ProjDetail> = .loading

    func load(_ context: ProjectContext) async {
        do {
            detail = .loaded(try await context.client.projDetail(context.project.id))
        } catch {
            if detail.value == nil { detail = .failed(error.localizedDescription) }
        }
    }
}

/// One section's page.
struct ProjSettingsSectionView: View {
    let context: ProjectContext
    let section: ProjSettingsSection
    @State private var model = ProjSettingsModel()

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        PaneScroll {
            LoadableView(state: model.detail, retry: { await model.load(context) }) { detail in
                switch section {
                case .general: ProjGeneralSection(context: context, detail: detail, reload: reload)
                case .variables: ProjSharedVariablesSection(context: context, environments: detail.environments)
                case .environments: ProjEnvironmentsSection(context: context, environments: detail.environments, reload: reload)
                case .previews: ProjPreviewsSection(context: context, environments: detail.environments, reload: reload)
                case .tokens: ProjTokensSection(context: context)
                case .webhooks: ProjWebhooksSection(context: context, environments: detail.environments)
                case .danger: ProjDangerSection(context: context, project: detail.project)
                }
            }
        }
        .refreshable { await model.load(context) }
        .task { await model.load(context) }
    }

    private func reload() async { await model.load(context) }
}

/// A section's title, with an (i) for what it would otherwise explain in text, and its action
/// (SectionHeader).
struct ProjSectionHeader<Action: View>: View {
    let title: String
    var info: String?
    @ViewBuilder var action: Action
    @State private var showInfo = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        HStack(spacing: 8) {
            // One line, never broken inside a word: the title has the room first, a long one gets smaller.
            Text(title).font(.ui.title2.weight(.bold)).foregroundStyle(Theme.fg)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .layoutPriority(1)
            if let info {
                Button { showInfo = true } label: {
                    Image(systemName: "info.circle").font(.ui.body).foregroundStyle(Theme.fgSubtle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("About \(title)")
                .popover(isPresented: $showInfo) {
                    Text(info)
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fg)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 280)
                        .padding(16)
                        .presentationCompactAdaptation(.popover)
                }
            }
            Spacer(minLength: 8)
            action
        }
    }
}

extension ProjSectionHeader where Action == EmptyView {
    init(title: String, info: String? = nil) {
        self.title = title
        self.info = info
        self.action = EmptyView()
    }
}

/// A section's add button: "New Environment" where it fits, "New" where the title needs the room.
struct ProjNewButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        #if os(macOS)
        DSButton(title, variant: .primary, icon: .plus, action: action).fixedSize()
        #else
        ViewThatFits(in: .horizontal) {
            SmallButton(title: title, systemImage: "plus", primary: true, action: action)
            SmallButton(title: "New", systemImage: "plus", primary: true, action: action)
                .accessibilityLabel(title)
        }
        #endif
    }
}

#if os(macOS)
// MARK: - The Mac's look: the dashboard's project settings (project/settings/SettingsPage.tsx).

extension ProjSettingsSection {
    var dsIcon: DSIcons {
        switch self {
        case .general: .settings2
        case .variables: .slidersHorizontal
        case .environments: .layers
        case .previews: .gitPullRequest
        case .tokens: .keyRound
        case .webhooks: .webhook
        case .danger: .triangleExclamationPoint
        }
    }
}

extension ProjectSettingsScreen {
    /// The sections' list on the left (224 points, a hairline beside it), Danger Zone set a little
    /// apart under it with only its icon in the danger colour; the section's page beside it.
    var macBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(ProjSettingsSection.allCases.filter { $0 != .danger }) { s in
                    DSSideNavItem(title: s.title, icon: s.dsIcon, selected: section == s) { section = s }
                        .accessibilityIdentifier("proj-settings-\(s.rawValue)")
                }
                DSSideNavItem(title: ProjSettingsSection.danger.title, icon: .triangleExclamationPoint, selected: section == .danger,
                              tone: DS.danger, tintsTitle: false) { section = .danger }
                    .accessibilityIdentifier("proj-settings-danger")
                    .padding(.top, 14)
                Spacer(minLength: 0)
            }
            .padding(12).padding(.top, 12)
            .frame(width: 224)
            .dsHairline(.trailing)
            page
        }
        .background(DS.bg)
    }
}

extension ProjSettingsSectionView {
    /// A section's page: 820 points at most, 48 in from the edges, as the dashboard's.
    var macBody: some View {
        ScrollView {
            LoadableView(state: model.detail, retry: { await model.load(context) }) { detail in
                switch section {
                case .general: ProjGeneralSection(context: context, detail: detail, reload: reload)
                case .variables: ProjSharedVariablesSection(context: context, environments: detail.environments)
                case .environments: ProjEnvironmentsSection(context: context, environments: detail.environments, reload: reload)
                case .previews: ProjPreviewsSection(context: context, environments: detail.environments, reload: reload)
                case .tokens: ProjTokensSection(context: context)
                case .webhooks: ProjWebhooksSection(context: context, environments: detail.environments)
                case .danger: ProjDangerSection(context: context, project: detail.project)
                }
            }
            .frame(maxWidth: 724, alignment: .leading)
            .dsPageLeading()
            .environment(\.kitGroupedLists, true)
            .padding(.horizontal, 48).padding(.top, 48).padding(.bottom, 80)
            .frame(maxWidth: .infinity)
        }
        .background(DS.bg)
        .task { await model.load(context) }
    }
}

extension ProjSectionHeader {
    /// SectionHeader: the title (22 bold), an (i), the action on the right; 32 points above the page.
    var macBody: some View {
        HStack(spacing: 8) {
            Text(title).ds(DS.Text.heading, .bold, design: .display, leading: .tight, tracking: -0.025).foregroundStyle(DS.fg)
                .lineLimit(1)
            if let info { DSInfoTip(info) }
            Spacer(minLength: 8)
            action
        }
        .padding(.bottom, 8)
    }
}
#endif
