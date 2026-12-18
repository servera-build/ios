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
                Button { showAttention = true } label: {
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
                Button { showMigration = true } label: { Image(systemName: "arrow.left.arrow.right").foregroundStyle(Theme.fgMuted) }
                    .accessibilityLabel("Moving from Railway")
                    .sheet(isPresented: $showMigration) {
                        NavigationStack { ProjMigrationPanel(context: context, migration: $migration, canvas: canvas) }
                            .presentationDetents([.medium, .large])
                    }
            }
            Button { showActivity = true } label: { Image(systemName: "waveform.path.ecg").foregroundStyle(Theme.fgMuted) }
                .accessibilityLabel("Activity")
                .accessibilityIdentifier("proj-activity")
                .popover(isPresented: $showActivity) {
                    NavigationStack { ProjActivityFeed(context: context, canvas: canvas) }
                        .frame(minWidth: sizeClass == .regular ? 380 : nil, minHeight: sizeClass == .regular ? 420 : nil)
                        .presentationDetents([.medium, .large])
                }
            Button { showNotifications = true } label: { Image(systemName: "bell").foregroundStyle(Theme.fgMuted) }
                .accessibilityLabel("Notifications")
                .popover(isPresented: $showNotifications) {
                    ProjNotificationsNote {
                        showNotifications = false
                        showWebhooks = true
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
