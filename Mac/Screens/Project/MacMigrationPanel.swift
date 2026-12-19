import SwiftUI

/// "Moving from Railway" on the Mac (MigrationPanel.tsx): the steps of the move for the environment
/// in view, floating over the canvas's top left corner until the move is finished, folding into a
/// pill. The steps and their states are the shared panel's (ProjMigrationPanel); this is the
/// dashboard's look and the Mac's dialogs.
struct MacMigrationPanel: View {
    @Environment(LiveChanges.self) private var live: LiveChanges?
    @Environment(Session.self) private var session
    @Environment(AppModel.self) private var model
    let context: ProjectContext
    /// The most the panel may be tall: it scrolls inside beyond it.
    let maxHeight: CGFloat
    @State private var migration: ProjMigration?
    @State private var canvas: ProjCanvas?
    @State private var folded = false
    @State private var contentHeight: CGFloat = 0
    @State private var switching = false
    @State private var confirmBack = false
    @State private var confirmFinish = false
    @State private var asking: ProjMigrationPanel.TokenAsk?
    @State private var token = ""
    @State private var busy: ProjMigrationPanel.TokenAsk?
    @State private var finishing = false
    @State private var toast: Toast?

    private typealias Step = ProjMigrationPanel.Step
    private var foldKey: String { "servera.migration.\(context.project.id.uuidString.lowercased()).folded" }
    private var env: ProjMigration.Env? { migration?.environments.first { $0.environmentId == context.environmentID } }
    private var services: [ProjCanvas.Item] { canvas?.services ?? [] }
    /// Something moves on its own: read as often as the dashboard does while it does.
    private var working: Bool {
        guard let env else { return false }
        return env.copies.contains { $0.state == "running" } || ["running", "moving-back"].contains(env.cutover?.state ?? "")
            || services.contains { s in env.services.contains { $0.serviceId == s.id } && ProjMigrationPanel.serviceStatus(s).busy }
    }

    var body: some View {
        // A container with a view of its own, so the loading task runs before there is a move to show.
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: 0, height: 0)
            if let migration, migration.finishedAt == nil, let env {
                let steps = ProjMigrationPanel.steps(env, services: services)
                let done = steps.filter { $0.state == .done }.count
                if folded {
                    pill(done: done, of: steps.count)
                } else {
                    card(migration, env, steps: steps, done: done)
                }
            }
        }
        .animation(.dsSoft(DS.Motion.slideIn), value: folded)
        .task(id: context.environmentID) {
            folded = UserDefaults.standard.bool(forKey: foldKey)
            while !Task.isCancelled {
                await load()
                await LiveChanges.wait(live, seconds: working ? 3 : 10, project: context.project.id)
            }
        }
        .dsDialog(isPresented: $switching) {
            if let environment = context.environment {
                ProjCutoverSheet(context: context, environmentName: environment.name) { migration = $0 }
            }
        }
        .dsConfirm(isPresented: $confirmBack, title: "Move back to Railway?",
                   description: "Servera points the domains back at Railway\((env?.cutover?.stopped.isEmpty ?? true) ? "" : " and starts the apps on Railway again"). What was written on Servera since the switch stays here; it is not copied back to \(migration?.railwayProjectName ?? "Railway").",
                   confirmLabel: "Move Back") { Task { await run(.back, token: nil) } }
        .dsConfirm(isPresented: $confirmFinish, title: "Finish the move?",
                   description: "Servera drops the Railway token it kept and this panel goes away. Nothing on Railway changes; remove the project there yourself.",
                   confirmLabel: "Finish") { Task { await finish() } }
        .toast($toast)
    }

    // MARK: Card

    private func pill(done: Int, of total: Int) -> some View {
        Button { fold(false) } label: {
            HStack(spacing: 10) {
                DSIcon(.arrowRightLeft, size: 14).foregroundStyle(DS.fgMuted)
                Text("Moving from Railway").ds(DS.Text.body, .semibold, leading: .none).foregroundStyle(DS.fg)
                Text("\(done) of \(total)").ds(DS.Text.body, leading: .none).monospacedDigit().foregroundStyle(DS.fgMuted)
                DSIcon(.chevronDown, size: 14).foregroundStyle(DS.fgSubtle)
            }
            .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dsMaterial(radius: DS.Radius.card)
        .accessibilityLabel("Moving from Railway, \(done) of \(total) done")
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
    }

    private func card(_ m: ProjMigration, _ env: ProjMigration.Env, steps: [Step], done: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Moving from Railway").ds(DS.Text.subtitle, .semibold, leading: .none).foregroundStyle(DS.fg)
                    Text("\(m.railwayProjectName) · \(env.name) · \(done) of \(steps.count) done")
                        .ds(DS.Text.caption, leading: .none).foregroundStyle(DS.fgMuted).lineLimit(1)
                }
                Spacer(minLength: 0)
                DSIconButton(.chevronUp, label: "Fold", size: .sm) { fold(true) }
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                        stepRow(step, last: i == steps.count - 1, m: m, env: env)
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // As tall as the steps, up to the room there is.
            .frame(height: min(contentHeight, max(maxHeight - 72, 120)))
        }
        .frame(width: 380)
        .dsMaterial(radius: DS.Radius.panel)
        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .topLeading)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Moving from Railway")
    }

    private func stepRow(_ step: Step, last: Bool, m: ProjMigration, env: ProjMigration.Env) -> some View {
        HStack(alignment: .top, spacing: 12) {
            mark(step.state).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title).ds(DS.Text.body, .medium, leading: .none)
                    .foregroundStyle(step.state == .pending ? DS.fgSubtle : DS.fg)
                if let detail = step.detail {
                    Text(detail).ds(DS.Text.caption).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
                if step.state != .pending {
                    Group {
                        switch step.id {
                        case "data": dataStep(m, env)
                        case "services": servicesStep(env)
                        case "switch": switchStep(m, env)
                        case "finish": finishStep(m)
                        default: EmptyView()
                        }
                    }
                    .padding(.top, 6)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 10)
        // The line down to the next step's mark, under this one's.
        .background(alignment: .topLeading) {
            if !last { DS.border.frame(width: 1).padding(.top, 36).padding(.leading, 19) }
        }
    }

    private func mark(_ state: ProjMigrationPanel.StepState) -> some View {
        ZStack {
            switch state {
            case .done:
                Circle().fill(DS.success)
                DSIcon(.check, size: 12, stroke: 3).foregroundStyle(DS.bg)
            case .failed:
                Circle().fill(DS.danger)
                DSIcon(.x, size: 12, stroke: 3).foregroundStyle(.white)
            case .running:
                Circle().fill(DS.surface)
                Circle().strokeBorder(DS.warning, lineWidth: 1.5)
                StatusDot(tone: DS.warning, pulsing: true).scaleEffect(0.6)
            case .current:
                Circle().fill(DS.surface)
                Circle().strokeBorder(DS.fg, lineWidth: 1.5)
            case .pending:
                Circle().fill(DS.surface)
                Circle().strokeBorder(DS.borderStrong, lineWidth: 1.5)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }

    /// A line with a state dot: what it is, and what it says; a service's opens it.
    private func line(_ name: String, _ text: String, tone: ProjTone, busy: Bool = false, serviceID: UUID? = nil) -> some View {
        let body = HStack(alignment: .top, spacing: 8) {
            StatusDot(tone: tone.color, pulsing: busy).scaleEffect(0.75).frame(width: 12, height: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).ds(DS.Text.caption, .medium).foregroundStyle(DS.fg)
                Text(text).ds(DS.Text.caption, leading: .snug)
                    .foregroundStyle(tone == .danger || tone == .warning ? tone.text : DS.fgMuted)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .help(text.count > 120 ? text : "")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .contentShape(.rect)
        return Group {
            if let serviceID {
                Button { open(serviceID) } label: { body }.buttonStyle(MacMigrationLineStyle())
            } else {
                body
            }
        }
        .padding(.horizontal, -6)
    }

    private func note(_ text: String, tone: Color = DS.fgMuted) -> some View {
        Text(text).ds(DS.Text.caption, leading: .snug).foregroundStyle(tone).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Steps

    @ViewBuilder
    private func dataStep(_ m: ProjMigration, _ env: ProjMigration.Env) -> some View {
        let switched = ["running", "switched", "moving-back"].contains(env.cutover?.state ?? "")
        let running = env.copies.contains { $0.state == "running" }
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(env.services.filter { $0.engine != nil }, id: \.serviceId) { d in
                    let c = env.copies.first { $0.serviceId == d.serviceId }
                    let s = ProjMigrationPanel.copySummary(c, engine: d.engine ?? "postgres")
                    let when = c?.finishedAt.map { c?.state != "running" ? " · \(projRelative($0))" : "" } ?? ""
                    line(d.name, s.text + when, tone: s.tone, busy: s.busy, serviceID: d.serviceId)
                }
            }
            if session.isAdmin, !switched {
                HStack(spacing: 8) {
                    DSButton(env.copies.isEmpty ? "Copy the Data" : "Copy Again", size: .sm, loading: busy == .copy) {
                        Task { await run(.copy, token: nil) }
                    }
                    .disabled(running)
                    note("Replaces the data here; a backup is taken first.")
                }
            }
            if asking == .copy { tokenPrompt(.copy) }
            if switched {
                note("Traffic moved here: copying again would overwrite what was written since.")
            } else if !m.hasToken, asking == nil {
                note("The Railway token was dropped; copying asks for it.")
            }
        }
    }

    @ViewBuilder
    private func servicesStep(_ env: ProjMigration.Env) -> some View {
        let ours = services.filter { s in env.services.contains { $0.serviceId == s.id } }
        let status = ours.map { ($0, ProjMigrationPanel.serviceStatus($0)) }
        VStack(alignment: .leading, spacing: 4) {
            note("\(status.filter { $0.1.tone == .success }.count) of \(ours.count) running. Open each on its generated address before switching.")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(status.filter { $0.1.tone != .success }, id: \.0.id) { s, info in
                    line(s.service.name, info.label, tone: info.tone, busy: info.busy, serviceID: s.id)
                }
            }
        }
    }

    @ViewBuilder
    private func switchStep(_ m: ProjMigration, _ env: ProjMigration.Env) -> some View {
        let co = env.cutover
        let busyNow = co?.state == "running" || co?.state == "moving-back"
        let domains = services.filter { s in env.services.contains { $0.serviceId == s.id } }
            .flatMap { $0.domains ?? [] }.filter { $0.kind == "custom" }
        let manual = co?.state == "switched" ? (co?.domains ?? []).filter { $0.mode == "manual" } : []
        let canMoveBack = co.map { ($0.state == "switched" || $0.state == "failed") && ($0.domains.contains { $0.switched } || !$0.stopped.isEmpty) } ?? false
        VStack(alignment: .leading, spacing: 6) {
            if busyNow, let co { cutoverSteps(co) }
            if co?.state == "failed" {
                note(co?.error ?? "", tone: DS.danger).lineLimit(4)
                if let co, !co.steps.isEmpty { cutoverSteps(co) }
            }
            if co?.state == "switched", let at = co?.finishedAt {
                note("Switched \(projRelative(at))\(co?.pause == true ? ". The apps on Railway are paused." : ".")")
            }
            if co?.state == "moved-back", let at = co?.finishedAt {
                note("Moved back to Railway \(projRelative(at)).")
            }
            if !busyNow {
                if domains.isEmpty, co?.state != "switched" {
                    note("No custom domains: switching pauses Railway and copies the data a last time.")
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(domains, id: \.id) { d in
                        let st = ProjDNS.state(d.dns?.state, provider: d.dns?.provider)
                        let mine = manual.contains { $0.domainId == d.id } && d.dns?.state != "live"
                        line(d.hostname, mine ? "\(st.label): change its record (in its domain settings)" : st.label, tone: st.tone, busy: st.busy)
                    }
                }
            }
            if session.isAdmin, !busyNow {
                HStack(spacing: 8) {
                    if co?.state != "switched" {
                        DSButton(co?.state == "failed" ? "Try Again…" : "Switch…", variant: .primary, size: .sm) { switching = true }
                    }
                    if canMoveBack {
                        DSButton("Move Back", variant: .outline, size: .sm, loading: busy == .back) { confirmBack = true }
                    }
                }
                .padding(.top, 2)
            }
            if asking == .back { tokenPrompt(.back) }
        }
    }

    private func cutoverSteps(_ co: ProjCutover) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(co.steps, id: \.id) { st in
                let words = ["pending": "Waiting", "running": "In progress…", "done": "Done", "failed": "Failed", "skipped": "Skipped"]
                let detail = st.state == "failed" && co.state == "failed" ? "" : (st.detail ?? "")
                line(st.title, detail.isEmpty ? words[st.state] ?? st.state : detail,
                     tone: st.state == "done" ? .success : st.state == "failed" ? .danger : st.state == "running" ? .warning : .neutral,
                     busy: st.state == "running")
            }
        }
    }

    private func finishStep(_ m: ProjMigration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            note("Once everything works here, remove \(m.railwayProjectName) on Railway so it stops running and billing.")
            HStack(spacing: 8) {
                DSButton("Open on Railway", variant: .outline, size: .sm, icon: .externalLink) {
                    let id = m.railwayProjectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
                    if let url = URL(string: "https://railway.com/project/\(id)/settings") { NSWorkspace.shared.open(url) }
                }
                if session.isAdmin {
                    DSButton("Finish", size: .sm, loading: finishing) { confirmFinish = true }
                }
            }
        }
    }

    /// The move no longer keeps the Railway token: it is asked for here, for this request only.
    private func tokenPrompt(_ action: ProjMigrationPanel.TokenAsk) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Railway API token").ds(DS.Text.caption, .medium).foregroundStyle(DS.fg)
            DSTextField("", text: $token, secure: true, autofocus: true, onSubmit: { submit(action) })
            note("The move no longer keeps it. It is used for this request only.")
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                DSButton("Cancel", variant: .ghost, size: .sm) { asking = nil; token = "" }
                DSButton("Continue", size: .sm, loading: busy == action) { submit(action) }
                    .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(12)
        .background(DS.surface2.opacity(0.7), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        .padding(.top, 4)
    }

    // MARK: Actions

    private func fold(_ on: Bool) {
        folded = on
        UserDefaults.standard.set(on, forKey: foldKey)
    }

    private func open(_ serviceID: UUID) {
        model.open(Destination(installationID: context.installation.id, projectID: context.project.id,
                               environmentID: context.environmentID, serviceID: serviceID))
    }

    private func submit(_ action: ProjMigrationPanel.TokenAsk) {
        let value = token.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        Task { await run(action, token: value) }
    }

    private func load() async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["PROJ_SAMPLE_MIGRATION"] == "1" {
            migration = ProjMigration.sample(environmentID: context.environmentID)
            if let fresh = try? await context.client.projCanvas(context) { canvas = fresh }
            return
        }
        #endif
        // Only a project imported from Railway has a move; any other answers 404.
        migration = try? await context.client.get("/projects/\(context.project.id.uuidString)/migration")
        guard let migration, migration.finishedAt == nil, env != nil else { return }
        if let fresh = try? await context.client.projCanvas(context) { canvas = fresh }
    }

    private struct TokenBody: Encodable, Sendable { let token: String? }

    /// Copies the data or moves back; a missing token is asked for rather than reported.
    private func run(_ action: ProjMigrationPanel.TokenAsk, token: String?) async {
        busy = action
        defer { busy = nil }
        let path = "/projects/\(context.project.id.uuidString)/migration/\(action == .copy ? "copy" : "move-back")"
        do {
            migration = try await context.client.call("POST", path, query: context.query, body: TokenBody(token: token))
            asking = nil
            self.token = ""
        } catch {
            if error.localizedDescription.range(of: "token is needed", options: .caseInsensitive) != nil {
                asking = action
            } else {
                toast = Toast(text: error.localizedDescription, failed: true)
            }
        }
    }

    private func finish() async {
        finishing = true
        defer { finishing = false }
        do {
            migration = try await context.client.call("POST", "/projects/\(context.project.id.uuidString)/migration/finish", body: Empty())
            toast = Toast(text: "The move from Railway is finished")
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// A line that opens a service: the row lights as the pointer passes, as hover:bg-surface-2.
private struct MacMigrationLineStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background((hovered || configuration.isPressed) ? DS.surface2 : .clear, in: .rect(cornerRadius: 8, style: .continuous))
            .onHover { hovered = $0 }
    }
}
