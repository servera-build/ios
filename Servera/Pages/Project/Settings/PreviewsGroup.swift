import SwiftUI

/// The switch for previews, what they are copies of, and the pull requests there are.
struct PreviewsGroup: View {
    let project: ProjectModel
    let model: PreviewsModel
    let delete: (ProjEnvironment) -> Void
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(\.isWide) private var wide
    @State private var turningOff = false
    @State private var changing = false
    @State private var approving: Previews.Request?
    @State private var all = false

    private static let title = "Pull request previews"

    var body: some View {
        if let previews = model.previews, model.known {
            content(previews)
        } else if let failure = model.failure {
            Pane {
                Row(Self.title, note: failure, tone: .danger) {
                    WorkButton("Try Again", .secondary, .small) { await model.load(project) }
                }
            }
        } else {
            // The row stands from the start; what it can do comes with the answers.
            Pane { Row(Self.title) }
        }
    }

    @ViewBuilder
    private func content(_ previews: Previews) -> some View {
        let admin = session.administers(project), installs = session.isAdmin
        let need = previews.need(model.reach)
        let on = model.turning ?? previews.settings.enabled
        let live = previews.previews.count { $0.environmentId != nil }
        Pane {
            Row(Self.title, note: need.flatMap { admin || on ? note($0, installs: installs) : nil }, tone: on ? .warning : nil,
                value: model.checking ? "Checking…" : model.checked && on ? "Checked" : admin ? nil : on ? "On" : "Off") {
                if admin, let need { connect(need, installs: installs) }
                if admin, need == nil || on {
                    Toggle(isOn: Binding { on } set: { next in if !next, live > 0 { turningOff = true } else { turn(next) } }) { EmptyView() }
                        .toggleStyle(.design).accessibilityLabel(Self.title).disabled(model.turning != nil)
                }
                if on, need == nil, session.deploys(in: project) {
                    RowMenu("More for previews") {
                        Button { act { try await model.check(project) } } label: {
                            Text("Check Now")
                            Text(previews.minutes == 1 ? "By itself, every minute" : "By itself, every five minutes")
                        }
                    }
                }
            }
            if on, need == nil {
                each(previews, admin: admin)
                ForEach(previews.unread ?? [], id: \.self) { repo in
                    Row(Repository.label(repo), note: "Servera cannot read its pull requests", tone: .warning) { if installs { sources } }
                }
                ForEach(previews.withoutApp(model.reach), id: \.self) { account in
                    Row(account, note: "The GitHub app is not installed there", tone: .warning) {
                        if installs, let url = model.reach?.installUrl.flatMap(URL.init(string:)) {
                            Button("Install…") { openURL(url) }.buttonStyle(.pill(.secondary, .small))
                        }
                    }
                }
                requests(previews, admin: admin)
            }
        }
        .confirm("Turn Off Previews?", isPresented: $turningOff,
                 text: "\(live == 1 ? "The open one is deleted with its" : "The \(live) open ones are deleted with their") data. Pull requests get new ones when previews are on again.",
                 action: "Turn Off") {
            turningOff = false
            turn(false)
        }
        .dialog(isPresented: $changing) { PreviewSettingsDialog(project: project, model: model, previews: previews) }
        .dialog(item: $approving, size: .small) { ApproveDialog(project: project, model: model, request: $0, base: previews.base?.name) }
    }

    private func note(_ need: PreviewsNeed, installs: Bool) -> String {
        if case .source = need, !installs { return need.line + ". An administrator of this Servera can change that." }
        return need.line
    }

    private func turn(_ on: Bool) { act { try await model.turn(on, project) } }

    private func act(_ work: @escaping @MainActor () async throws -> Void) {
        Task { do { try await work() } catch { toasts.fail(error) } }
    }

    // MARK: What is missing

    private var sources: some View { Button("Connect…") { route.open(settings: .sources) }.buttonStyle(.pill(.secondary, .small)) }

    /// The way to an account that can read the repositories, or to a service that could be built from one.
    @ViewBuilder
    private func connect(_ need: PreviewsNeed, installs: Bool) -> some View {
        switch need {
        case .source: if installs { sources }
        case .repository(let apps):
            if apps.isEmpty {
                Button("Add Service…") { route.add() }.buttonStyle(.pill(.secondary, .small))
            } else if apps.count == 1 {
                Button("Connect…") { source(of: apps[0]) }.buttonStyle(.pill(.secondary, .small))
            } else {
                Menu {
                    ForEach(apps) { app in Button(app.name) { source(of: app) } }
                } label: {
                    HStack(spacing: 6) { Text("Connect"); Icon(.chevronDown, size: 14).foregroundStyle(.fgMuted) }
                }
                .menuIndicator(.hidden).menuStyle(.button).buttonStyle(.pill(.secondary, .small)).fixedSize()
            }
        }
    }

    private func source(of app: Previews.App) {
        let base = model.previews?.base?.id
        route.go { $0.environment = base }
        route.open(service: app.id, at: .settings, section: "source")
    }

    // MARK: What there is

    private func each(_ previews: Previews, admin: Bool) -> some View {
        let gone = (previews.databases ?? []).filter { $0.seed?.missing == true }.map(\.name)
        let withData = (previews.databases ?? []).contains { $0.seed.map { $0.missing != true } ?? false }
        let base = previews.base?.name ?? "production"
        return Row("Each preview",
                   note: gone.isEmpty ? nil : "The backup chosen for \([String].listed(gone)) is gone: \(gone.count > 1 ? "they start" : "it starts") empty", tone: .warning,
                   value: "\(wide ? "Copy of " : "")\(base)\(withData ? ", with data" : "")", action: admin ? { changing = true } : nil)
    }

    @ViewBuilder
    private func requests(_ previews: Previews, admin: Bool) -> some View {
        let rows = previews.inOrder
        if rows.isEmpty { EmptyRow(model.turning != nil ? "Looking for pull requests…" : "No open pull requests") {} }
        ForEach(rows.firstOnes(all: all)) { request in
            RequestRow(project: project, request: request, repo: previews.repos.count > 1 ? request.repo.map(Repository.label) : nil, admin: admin,
                       approve: { approving = request }, delete: delete)
        }
        MoreRow(rows, all: $all)
    }
}

private struct RequestRow: View {
    let project: ProjectModel
    let request: Previews.Request
    /// Named only where there are several.
    let repo: String?
    let admin: Bool
    let approve: () -> Void
    let delete: (ProjEnvironment) -> Void
    @Environment(Route.self) private var route
    @Environment(\.openURL) private var openURL
    @Environment(\.isWide) private var wide

    var body: some View {
        let asks = request.asks, problem = asks == nil ? request.problem : nil
        // On a phone its title needs the whole line.
        let line = [repo, asks, wide || problem != nil ? nil : request.word].compactMap(\.self).joined(separator: " · ")
        TextRow(title: Text("\(Text(verbatim: "#\(request.number)").foregroundStyle(.fgMuted)) \(request.title)"),
                note: problem ?? (line.isEmpty ? nil : line), tone: problem == nil ? nil : .warning, value: wide ? request.word : nil, lines: wide ? 1 : 2,
                action: request.environmentId.map { id in { route.open(project: project.id, environment: id) } }) {} trail: {
            HStack(spacing: 16) {
                if asks != nil, admin { Button("Run…", action: approve).buttonStyle(.pill(.secondary, .small)) }
                RowMenu("More for #\(request.number)") {
                    MenuFacts(request.facts)
                    if let url = URL(string: request.url) { Button(Repository.view(request.repo ?? "")) { openURL(url) } }
                    if admin, let environment = project.environments.first(where: { $0.id == request.environmentId }) {
                        Button("Delete Preview…", role: .destructive) { delete(environment) }
                    }
                }
            }
        }
    }
}

/// A fork's pull request runs somebody else's code: at the commit that is shown, and only when asked.
private struct ApproveDialog: View {
    let project: ProjectModel
    let model: PreviewsModel
    let request: Previews.Request
    let base: String?
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DialogFrame(request.question, text: "Commit \(request.headSha.prefix(7)) runs with a copy of the variables of \(base ?? "production"), except sealed ones. The next commit asks again.") {
            if let url = URL(string: request.url) {
                Button { openURL(url) } label: {
                    HStack(spacing: 6) {
                        Text("Read the Changes").type(.body, .medium)
                        Icon(.externalLink, size: 14).foregroundStyle(.fgMuted)
                    }
                    .foregroundStyle(.fg)
                    .frame(minHeight: Size.target)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Run", .primary) {
                try await model.approve(request, project)
                dismiss()
            }
        }
    }
}
