import SwiftUI

// The steps after creating the installation (features/welcome): one page each, every one optional
// and saved on its own. The steps whose work is a Settings pane open Settings; the last one starts
// a project.

/// A welcome step, in order (steps.ts, WELCOME_STEPS).
enum HomeWelcomeStep: String, CaseIterable, Identifiable, Hashable {
    case security, backups, notifications, cloudflare, github, project

    var id: String { rawValue }

    var label: String {
        switch self {
        case .security: "Sign-in"
        case .backups: "Backups"
        case .notifications: "Notifications"
        case .cloudflare: "Cloudflare"
        case .github: "GitHub"
        case .project: "First project"
        }
    }

    var title: String {
        switch self {
        case .security: "Protect your sign-in"
        case .backups: "Keep backups off this server"
        case .notifications: "Hear about problems"
        case .cloudflare: "Connect Cloudflare"
        case .github: "Connect GitHub"
        case .project: "Bring in a project"
        }
    }

    var why: String {
        switch self {
        case .security: "This dashboard controls every server, database and secret here. Add a code from your phone after the password."
        case .backups: "Servera backs up every database daily. Add a place to copy them to, encrypted, and keep the key that opens them."
        case .notifications: "A channel for failed deploys, crashes, an offline server, a full or failing disk."
        case .cloudflare: "If your domains are on Cloudflare, Servera sets their DNS up for you after you confirm each change."
        case .github: "Private repositories build on this server and deploy on every push."
        case .project: "Everything is ready. Import a whole project from Railway, or start one here."
        }
    }

    /// The checklist items the step completes.
    var items: [String] {
        switch self {
        case .security: ["two-step"]
        case .backups: ["backups", "recovery-key"]
        case .notifications: ["notifications"]
        case .cloudflare: ["cloudflare"]
        case .github: ["github"]
        case .project: ["project"]
        }
    }

    /// Where its work is done in Settings.
    var settingsPane: String? {
        switch self {
        case .security: "Account"
        case .backups: "Backups"
        case .notifications: "Notifications"
        case .cloudflare: "Cloudflare"
        case .github: "Git"
        case .project: nil
        }
    }
}

/// An item of the setup checklist, in the dashboard's words (steps.ts, SETUP_ITEMS).
struct HomeSetupItem {
    let title: String
    let why: String
    let step: HomeWelcomeStep

    static let all: [String: HomeSetupItem] = [
        "two-step": HomeSetupItem(title: "Two-step sign-in", why: "A code from your phone after the password, so a stolen password alone does not open this installation.", step: .security),
        "backups": HomeSetupItem(title: "Off-site backups", why: "Every database backup is encrypted and copied off this server, so it survives losing the machine.", step: .backups),
        "recovery-key": HomeSetupItem(title: "Recovery key", why: "The key that decrypts those backups. Keep it somewhere that does not depend on this server.", step: .backups),
        "notifications": HomeSetupItem(title: "Notifications", why: "Where Servera tells you about failed deploys, an offline server, a full or failing disk.", step: .notifications),
        "cloudflare": HomeSetupItem(title: "Cloudflare", why: "Custom domains on Cloudflare are set up from the dashboard in one step, and can be moved back.", step: .cloudflare),
        "github": HomeSetupItem(title: "GitHub", why: "Build private repositories and deploy on every push.", step: .github),
        "project": HomeSetupItem(title: "First project", why: "Import a project from Railway, or deploy from GitHub or a Docker image.", step: .project),
    ]
}

/// "Set up Servera": the steps in a row that scrolls sideways, the step under it, Back and Continue
/// (or Skip for Now) at the foot. What is done comes from the server, read again every few seconds.
struct HomeWelcomeSheet: View {
    @State var step: HomeWelcomeStep
    /// The last step's two ways in: import from Railway, or a new project.
    let start: (HomeNewRoute?) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var checklist: HomeChecklist?

    private var index: Int { HomeWelcomeStep.allCases.firstIndex(of: step) ?? 0 }
    private var next: HomeWelcomeStep? {
        let all = HomeWelcomeStep.allCases
        return index + 1 < all.count ? all[index + 1] : nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                steps
                PaneScroll {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Step \(index + 1) of \(HomeWelcomeStep.allCases.count)\(step != .project ? " · Optional" : "")")
                            .font(.ui.caption.weight(.medium))
                            .foregroundStyle(Theme.fgSubtle)
                        Text(step.title).font(.ui.largeTitle.weight(.bold)).foregroundStyle(Theme.fg)
                        Text(step.why).font(.ui.body).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                    .id(step)
                    .transition(.opacity)
                    content
                }
            }
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom) { footer }
            .navigationTitle("Set up Servera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Finish Later") { dismiss() } }
            }
            .task {
                while !Task.isCancelled {
                    if let c: HomeChecklist = try? await session.client.get("/setup/checklist") { checklist = c }
                    try? await Task.sleep(for: .seconds(4))
                }
            }
        }
        .sensoryFeedback(.selection, trigger: step)
    }

    private func done(_ s: HomeWelcomeStep) -> Bool {
        s.items.allSatisfy { id in checklist?.items.first { $0.id == id }?.done == true }
    }

    private var steps: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(HomeWelcomeStep.allCases.enumerated()), id: \.element) { i, s in
                        let current = s == step
                        Button {
                            withAnimation(.snappy) { step = s }
                        } label: {
                            HStack(spacing: 8) {
                                ZStack {
                                    Circle().fill(done(s) ? Theme.success : current ? Theme.fg : Theme.surface3)
                                    if done(s) {
                                        Image(systemName: "checkmark").font(.ui.caption2.weight(.heavy)).foregroundStyle(Theme.bg)
                                    } else {
                                        Text("\(i + 1)").font(.ui.caption.weight(.semibold)).monospacedDigit()
                                            .foregroundStyle(current ? Theme.bg : Theme.fgMuted)
                                    }
                                }
                                .frame(width: 22, height: 22)
                                Text(s.label)
                                    .font(.ui.subheadline.weight(current ? .medium : .regular))
                                    .foregroundStyle(current ? Theme.fg : Theme.fgMuted)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                            .background(current ? Theme.surface2 : .clear, in: .rect(cornerRadius: Theme.control))
                        }
                        .buttonStyle(.plain)
                        .id(s)
                        .accessibilityAddTraits(current ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .onChange(of: step, initial: true) { withAnimation { proxy.scrollTo(step, anchor: .center) } }
        }
    }

    @ViewBuilder
    private var content: some View {
        if step == .project {
            CardList {
                LinkRow(label: "Import from Railway", detail: "Every environment, service, variable and domain, with the database data.",
                        systemImage: "square.and.arrow.down") { start(.railway) }
                LinkRow(label: "New project", detail: "Deploy from a Git repository, a Docker image or a database.",
                        systemImage: "folder.badge.plus") { start(nil) }
            }
        } else if step.settingsPane != nil {
            VStack(alignment: .leading, spacing: 12) {
                if done(step) {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .font(.ui.subheadline.weight(.medium))
                        .foregroundStyle(Theme.success)
                }
                NavigationLink {
                    SetPaneView(pane: .github)
                } label: {
                    Text("Open Settings → \(step.settingsPane ?? "")")
                }
                .buttonStyle(SecondaryButtonStyle())
                Text("Every step is optional and saved as you go. All of it stays in Settings.")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgSubtle)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if index > 0 {
                Button {
                    withAnimation(.snappy) { step = HomeWelcomeStep.allCases[index - 1] }
                } label: {
                    Label("Back", systemImage: "arrow.left")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            if let next {
                if done(step) {
                    Button("Continue") { withAnimation(.snappy) { step = next } }.buttonStyle(PrimaryButtonStyle())
                } else {
                    Button("Skip for Now") { withAnimation(.snappy) { step = next } }.buttonStyle(SecondaryButtonStyle())
                }
            } else {
                Button("Go to Projects") { dismiss() }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Theme.bg)
    }
}
