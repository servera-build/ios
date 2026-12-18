import SwiftUI

/// The project bar's buttons (ProjectLayout.tsx): what needs attention (only when something does),
/// the environment's activity, the move from Railway while one is under way, and adding to the
/// project. On a wide window, the pointer to the webhooks as well.
struct ProjectActions: View {
    /// Changes made elsewhere wake the loop below (the Mac); without, it polls.
    @Environment(LiveChanges.self) private var live: LiveChanges?
    let context: ProjectContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var canvas: ProjCanvas?
    @State private var migration: ProjMigration?
    @State private var showAttention = false
    @State private var showActivity = false
    @State private var showMigration = false
    @State private var showNotifications = false
    @State private var showWebhooks = false
    #if os(macOS)
    /// The Mac shows these from a host in the window's content: a popover or a sheet on a toolbar
    /// item never shows there. The toolbar's buttons (`presents` false) ask the host.
    @Environment(MacProjectCommands.self) private var commands: MacProjectCommands?
    var presents = true
    @State private var macPanel: MacProjectCommands.Panel?
    #endif

    private var attention: [ProjCanvas.Item] { (canvas?.services ?? []).filter { !($0.attention ?? []).isEmpty } }
    private var attentionCount: Int { attention.reduce(0) { $0 + ($1.attention?.count ?? 0) } }
    private var moving: Bool {
        guard let migration, migration.finishedAt == nil else { return false }
        return migration.environments.contains { $0.environmentId == context.environmentID }
    }

    /// One control group in the bar: the system's own segmented buttons, so a tap lands at once, and
    /// one item, so the bar keeps them together at the top (an iPhone Duo puts separate items in its
    /// side column, over the project's tabs).
    var body: some View {
        ControlGroup { buttons }
            .controlGroupStyle(.navigation)
            #if os(macOS)
            .onChange(of: commands?.panel) {
                guard presents, let panel = commands?.panel else { return }
                commands?.panel = nil
                macPanel = panel
            }
            .sheet(item: $macPanel) { macSheet($0) }
            #endif
            .task(id: context.environmentID) {
                await loadMigration()
                while !Task.isCancelled {
                    await load()
                    await LiveChanges.wait(live, seconds: 15, project: context.project.id)
                }
            }
    }

    @ViewBuilder
    private var buttons: some View {
            if attentionCount > 0 {
                Button { open(.attention) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle")
                        Text("\(attentionCount)").monospacedDigit().fontWeight(.semibold)
                    }
                    .foregroundStyle(Theme.warning)
                }
                .accessibilityLabel("\(projPlural(attentionCount, "item")) need attention")
                .accessibilityIdentifier("proj-attention")
                .popover(isPresented: $showAttention) {
                    NavigationStack { ProjAttentionList(context: context, items: attention) }
                        .frame(minWidth: sizeClass == .regular ? 360 : nil, minHeight: sizeClass == .regular ? 320 : nil)
                        .presentationDetents([.medium, .large])
                }
            }
            if moving {
                Button { open(.migration) } label: { Image(systemName: "arrow.left.arrow.right").foregroundStyle(Theme.fgMuted) }
                    .accessibilityLabel("Moving from Railway")
                    .sheet(isPresented: $showMigration) {
                        NavigationStack { ProjMigrationPanel(context: context, migration: $migration, canvas: canvas) }
                            .presentationDetents([.medium, .large])
                    }
            }
            Button { open(.activity) } label: { Image(systemName: "waveform.path.ecg").foregroundStyle(Theme.fgMuted) }
                .accessibilityLabel("Activity")
                .accessibilityIdentifier("proj-activity")
                .popover(isPresented: $showActivity) {
                    NavigationStack { ProjActivityFeed(context: context, canvas: canvas) }
                        .frame(minWidth: sizeClass == .regular ? 380 : nil, minHeight: sizeClass == .regular ? 420 : nil)
                        .presentationDetents([.medium, .large])
                }
            Button { open(.notifications) } label: { Image(systemName: "bell").foregroundStyle(Theme.fgMuted) }
                .accessibilityLabel("Notifications")
                .popover(isPresented: $showNotifications) {
                    ProjNotificationsNote {
                        showNotifications = false
                        open(.webhooks)
                    }
                }
                .sheet(isPresented: $showWebhooks) {
                    NavigationStack {
                        ProjSettingsSectionView(context: context, section: .webhooks)
                            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showWebhooks = false } } }
                    }
                }
            #if os(macOS)
            // The Mac's forms open from the project window's own host (MacProjectDetail).
            ProjAddMenu(context: context, canvas: canvas, reload: load, presents: false)
                .foregroundStyle(Theme.fgMuted)
            #else
            ProjAddMenu(context: context, canvas: canvas, reload: load)
                .foregroundStyle(Theme.fgMuted)
            #endif
    }

    /// Shows one of the bar's panels: here, or on the Mac through the host.
    private func open(_ panel: MacProjectPanel) {
        #if os(macOS)
        if !presents, let commands {
            commands.panel = panel
            return
        }
        if presents {
            macPanel = panel
            return
        }
        #endif
        switch panel {
        case .attention: showAttention = true
        case .activity: showActivity = true
        case .migration: showMigration = true
        case .notifications: showNotifications = true
        case .webhooks: showWebhooks = true
        }
    }

    #if os(macOS)
    /// The host's panels, as sheets with a Done button.
    @ViewBuilder
    private func macSheet(_ panel: MacProjectPanel) -> some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Done") { macPanel = nil }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            Group {
                switch panel {
                case .attention: NavigationStack { ProjAttentionList(context: context, items: attention) }
                case .activity: NavigationStack { ProjActivityFeed(context: context, canvas: canvas) }
                case .migration: NavigationStack { ProjMigrationPanel(context: context, migration: $migration, canvas: canvas) }
                case .notifications: ProjNotificationsNote { macPanel = .webhooks }
                case .webhooks: NavigationStack { ProjSettingsSectionView(context: context, section: .webhooks) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: panel == .webhooks || panel == .migration ? 680 : 460, height: panel == .notifications ? 300 : 600)
        .background(Theme.bg)
    }
    #endif

    private func load() async {
        if let fresh = try? await context.client.projCanvas(context) { canvas = fresh }
    }

    /// Only a project imported from Railway has a move; any other answers 404.
    private func loadMigration() async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["PROJ_SAMPLE_MIGRATION"] == "1" {
            migration = ProjMigration.sample(environmentID: context.environmentID)
            return
        }
        #endif
        migration = try? await context.client.get("/projects/\(context.project.id.uuidString)/migration")
    }
}

/// One of the project bar's panels.
enum MacProjectPanel: String, Identifiable, Sendable {
    case attention, activity, migration, notifications, webhooks
    var id: String { rawValue }
}
