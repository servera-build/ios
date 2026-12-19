import SwiftUI

/// "Moving from Railway" (MigrationPanel.tsx): the steps of the move for the environment in view,
/// each read from the real state, from the import to removing the project on Railway.
struct ProjMigrationPanel: View {
    let context: ProjectContext
    @Binding var migration: ProjMigration?
    let canvas: ProjCanvas?
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var switching = false
    @State private var confirmBack = false
    @State private var confirmFinish = false
    @State private var asking: TokenAsk?
    @State private var token = ""
    @State private var busy: TokenAsk?
    @State private var failure: String?

    /// The actions that need the Railway token when the move no longer keeps it.
    enum TokenAsk: String, Identifiable { case copy, back; var id: String { rawValue } }

    enum StepState { case done, current, running, failed, pending }

    struct Step: Identifiable {
        let id: String
        let title: String
        var detail: String?
        var state: StepState
    }

    private var env: ProjMigration.Env? { migration?.environments.first { $0.environmentId == context.environmentID } }

    var body: some View {
        ScrollView {
            if let migration, let env {
                let steps = Self.steps(env, services: canvas?.services ?? [])
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(migration.railwayProjectName) · \(env.name) · \(steps.filter { $0.state == .done }.count) of \(steps.count) done")
                        .font(.ui.footnote)
                        .foregroundStyle(Theme.fgMuted)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                            stepRow(step, last: i == steps.count - 1, migration: migration, env: env)
                        }
                    }
                }
                .padding(20)
            }
        }
        .navigationTitle("Moving from Railway")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .sheet(isPresented: $switching) {
            if let environment = context.environment {
                ProjCutoverSheet(context: context, environmentName: environment.name) { migration = $0 }
            }
        }
        .confirmationDialog("Move back to Railway?", isPresented: $confirmBack, titleVisibility: .visible) {
            Button("Move Back") { Task { await run(.back, token: nil) } }
        } message: {
            Text("Servera points the domains back at Railway\((env?.cutover?.stopped.isEmpty ?? true) ? "" : " and starts the apps on Railway again"). What was written on Servera since the switch stays here; it is not copied back to \(migration?.railwayProjectName ?? "Railway").")
        }
        .confirmationDialog("Finish the move?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Finish") { Task { await finish() } }
        } message: {
            Text("Servera drops the Railway token it kept and this panel goes away. Nothing on Railway changes; remove the project there yourself.")
        }
        .alert("Railway API token", isPresented: Binding(present: $asking)) {
            SecureField("Token", text: $token)
            Button("Cancel", role: .cancel) { token = "" }
            Button("Continue") {
                let ask = asking
                Task { if let ask { await run(ask, token: token.trimmingCharacters(in: .whitespaces)) } }
            }
        } message: {
            Text("The move no longer keeps it. It is used for this request only.")
        }
        .alert("Not done", isPresented: Binding(present: $failure)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    // MARK: Steps

    static func steps(_ env: ProjMigration.Env, services: [ProjCanvas.Item]) -> [Step] {
        let dbs = env.services.filter { $0.engine != nil }
        var steps = [Step(id: "imported", title: "Services and settings",
                          detail: "\(projPlural(env.services.count, "service")) with their variables, domains and volumes.", state: .done)]
        if !dbs.isEmpty {
            let copies = dbs.map { d in env.copies.first { $0.serviceId == d.serviceId } }
            let summaries = zip(dbs, copies).map { copySummary($1, engine: $0.engine ?? "postgres") }
            steps.append(Step(id: "data", title: "Copy the data",
                              state: copies.contains { $0?.state == "running" } ? .running
                                  : copies.contains { $0?.state == "failed" } ? .failed
                                  : summaries.allSatisfy { $0.tone == .success } ? .done : .current))
        }
        let ours = services.filter { s in env.services.contains { $0.serviceId == s.id } }
        let status = ours.map { serviceStatus($0) }
        steps.append(Step(id: "services", title: "Check the services",
                          state: status.contains { $0.tone == .danger } ? .failed
                              : status.contains { $0.busy } ? .running
                              : !status.isEmpty && status.allSatisfy { $0.tone == .success } ? .done : .current))
        let co = env.cutover
        // Without a custom domain there is no traffic to switch: the step stops Railway's apps and
        // copies the data a last time; with no data either, there is nothing for it to do.
        let domains = customDomains(env, services: services)
        let needed = co != nil || !domains.isEmpty || !dbs.isEmpty
        if needed {
            steps.append(Step(id: "switch", title: domains.isEmpty ? "Stop Railway and copy a last time" : "Switch traffic",
                              state: co?.state == "switched" ? .done
                                  : co?.state == "running" || co?.state == "moving-back" ? .running
                                  : co?.state == "failed" ? .failed : .current))
        }
        steps.append(Step(id: "finish", title: "Remove the project on Railway", state: co?.state == "switched" || !needed ? .current : .pending))
        // Only the first step not done is "current"; later ones wait.
        var seen = false
        for i in steps.indices where steps[i].state != .done {
            if seen, steps[i].state == .current { steps[i].state = .pending }
            seen = true
        }
        return steps
    }

    /// The custom domains of the services the move brought over: what switching points here.
    static func customDomains(_ env: ProjMigration.Env, services: [ProjCanvas.Item]) -> [ProjCanvas.Item.Domain] {
        services.filter { s in env.services.contains { $0.serviceId == s.id } }
            .flatMap { $0.domains ?? [] }.filter { $0.kind == "custom" }
    }

    static func serviceStatus(_ s: ProjCanvas.Item) -> (label: String, tone: ProjTone, busy: Bool) {
        guard let d = s.deployment else { return ("Not deployed", .neutral, false) }
        if d.status == "removed" { return ("Stopped", .neutral, false) }
        if s.asleep == true, d.status == "active" { return ("Asleep", .neutral, false) }
        if s.idle == true, d.status == "active" { return ("Idle", .neutral, false) }
        return projDeploymentStatus(d.status)
    }

    /// What a copy of a database from Railway did and verified, in a phrase and a tone (migration.ts).
    static func copySummary(_ copy: ProjMigration.Env.Copy?, engine: String) -> (text: String, tone: ProjTone, busy: Bool) {
        guard let copy else { return ("Not copied yet", .neutral, false) }
        if copy.state == "running" { return ("Copying…", .warning, true) }
        if copy.state == "failed" { return (copy.error?.isEmpty == false ? copy.error! : "The copy failed", .danger, false) }
        let counts = copy.counts ?? []
        if counts.isEmpty { return ("Copied", .success, false) }
        let units = ["postgres": ("table", "row"), "mysql": ("table", "row"), "mongo": ("collection", "document"), "redis": ("database", "key")]
        let (unit, item) = units[engine] ?? ("table", "row")
        let total = counts.reduce(0) { $0 + max($1.target, 0) }
        let differ = counts.filter { $0.source >= 0 && $0.target >= 0 && $0.source != $0.target }
        func n(_ v: Int, _ word: String) -> String { "\(v.formatted(.number.locale(Locale(identifier: "en_US")))) \(v == 1 ? word : word + "s")" }
        let head = engine == "redis" ? n(total, item) : "\(n(counts.count, unit)), \(n(total, item))"
        if !differ.isEmpty {
            return ("\(head): \(differ.count == 1 ? "\(differ[0].name) differs" : "\(differ.count) differ") from Railway", .warning, false)
        }
        if counts.contains(where: { $0.source < 0 || $0.target < 0 }) { return ("\(head), not all counted on Railway", .success, false) }
        return ("\(head), the same as on Railway", .success, false)
    }

    private func stepRow(_ step: Step, last: Bool, migration: ProjMigration, env: ProjMigration.Env) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                mark(step.state)
                if !last { Rectangle().fill(Theme.border).frame(width: 1).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title).font(.ui.subheadline.weight(.medium)).foregroundStyle(step.state == .pending ? Theme.fgSubtle : Theme.fg)
                if let detail = step.detail { Text(detail).font(.ui.caption).foregroundStyle(Theme.fgMuted) }
                if step.state != .pending {
                    Group {
                        switch step.id {
                        case "data": dataStep(migration, env)
                        case "services": servicesStep(env)
                        case "switch": switchStep(migration, env)
                        case "finish": finishStep(migration)
                        default: EmptyView()
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.bottom, last ? 0 : 18)
            Spacer(minLength: 0)
        }
    }

    private func mark(_ state: StepState) -> some View {
        ZStack {
            switch state {
            case .done:
                Circle().fill(Theme.success)
                Image(systemName: "checkmark").font(.ui.caption2.weight(.heavy)).foregroundStyle(Theme.bg)
            case .failed:
                Circle().fill(Theme.danger)
                Image(systemName: "xmark").font(.ui.caption2.weight(.heavy)).foregroundStyle(.white)
            case .running:
                Circle().strokeBorder(Theme.warning, lineWidth: 1.5)
                ProjDot(tone: .warning, busy: true)
            case .current:
                Circle().strokeBorder(Theme.fg, lineWidth: 1.5)
            case .pending:
                Circle().strokeBorder(Theme.borderStrong, lineWidth: 1.5)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }

    /// A line with a state dot: what it is, and what it says.
    private func line(_ name: String, _ text: String, tone: ProjTone, busy: Bool = false, serviceID: UUID? = nil) -> some View {
        let body = HStack(alignment: .firstTextBaseline, spacing: 8) {
            ProjDot(tone: tone, busy: busy)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.ui.caption.weight(.medium)).foregroundStyle(Theme.fg)
                Text(text).font(.ui.caption).foregroundStyle(tone.text).lineLimit(3)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .contentShape(.rect)
        return Group {
            if let serviceID {
                Button { open(serviceID) } label: { body }.buttonStyle(.plain)
            } else {
                body
            }
        }
    }

    @Environment(AppModel.self) private var model

    private func open(_ serviceID: UUID) {
        dismiss()
        model.open(Destination(installationID: context.installation.id, projectID: context.project.id,
                               environmentID: context.environmentID, serviceID: serviceID))
    }

    @ViewBuilder
    private func dataStep(_ m: ProjMigration, _ env: ProjMigration.Env) -> some View {
        let switched = ["running", "switched", "moving-back"].contains(env.cutover?.state ?? "")
        let running = env.copies.contains { $0.state == "running" }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(env.services.filter { $0.engine != nil }, id: \.serviceId) { d in
                let c = env.copies.first { $0.serviceId == d.serviceId }
                let s = Self.copySummary(c, engine: d.engine ?? "postgres")
                let when = c?.finishedAt.map { c?.state != "running" ? " · \(projRelative($0))" : "" } ?? ""
                line(d.name, s.text + when, tone: s.tone, busy: s.busy, serviceID: d.serviceId)
            }
            if session.isAdmin, !switched {
                HStack(spacing: 8) {
                    SmallButton(title: env.copies.isEmpty ? "Copy the Data" : "Copy Again", busy: busy == .copy) {
                        Task { await run(.copy, token: nil) }
                    }
                    .disabled(running)
                    Text("Replaces the data here; a backup is taken first.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
            }
            if switched {
                Text("Traffic moved here: copying again would overwrite what was written since.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
            } else if !m.hasToken {
                Text("The Railway token was dropped; copying asks for it.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
            }
        }
    }

    @ViewBuilder
    private func servicesStep(_ env: ProjMigration.Env) -> some View {
        let ours = (canvas?.services ?? []).filter { s in env.services.contains { $0.serviceId == s.id } }
        let status = ours.map { ($0, Self.serviceStatus($0)) }
        VStack(alignment: .leading, spacing: 4) {
            Text("\(status.filter { $0.1.tone == .success }.count) of \(ours.count) running. Open each on its generated address before switching.")
                .font(.ui.caption).foregroundStyle(Theme.fgMuted)
            ForEach(status.filter { $0.1.tone != .success }, id: \.0.id) { s, info in
                line(s.service.name, info.label, tone: info.tone, busy: info.busy, serviceID: s.id)
            }
        }
    }

    @ViewBuilder
    private func switchStep(_ m: ProjMigration, _ env: ProjMigration.Env) -> some View {
        let co = env.cutover
        let busyNow = co?.state == "running" || co?.state == "moving-back"
        let domains = Self.customDomains(env, services: canvas?.services ?? [])
        let manual = co?.state == "switched" ? (co?.domains ?? []).filter { $0.mode == "manual" } : []
        let canMoveBack = co.map { ($0.state == "switched" || $0.state == "failed") && ($0.domains.contains { $0.switched } || !$0.stopped.isEmpty) } ?? false
        VStack(alignment: .leading, spacing: 6) {
            if busyNow, let co { cutoverSteps(co) }
            if co?.state == "failed" {
                Text(co?.error ?? "").font(.ui.caption).foregroundStyle(Theme.danger).lineLimit(4)
                if let co, !co.steps.isEmpty { cutoverSteps(co) }
            }
            if co?.state == "switched", let at = co?.finishedAt {
                Text("\(domains.isEmpty ? "Done" : "Switched") \(projRelative(at))\(co?.pause == true ? ". The apps on Railway are paused." : ".")").font(.ui.caption).foregroundStyle(Theme.fgMuted)
            }
            if co?.state == "moved-back", let at = co?.finishedAt {
                Text("Moved back to Railway \(projRelative(at)).").font(.ui.caption).foregroundStyle(Theme.fgMuted)
            }
            if !busyNow {
                if domains.isEmpty, co?.state != "switched" {
                    Text("So nothing written on Railway since the copy is lost. No domain to switch.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
                ForEach(domains, id: \.id) { d in
                    let st = ProjDNS.state(d.dns?.state, provider: d.dns?.provider)
                    let mine = manual.contains { $0.domainId == d.id } && d.dns?.state != "live"
                    line(d.hostname, mine ? "\(st.label): change its record (in its domain settings)" : st.label, tone: st.tone, busy: st.busy)
                }
            }
            if session.isAdmin, !busyNow {
                HStack(spacing: 8) {
                    if co?.state != "switched" {
                        SmallButton(title: co?.state == "failed" ? "Try Again…" : domains.isEmpty ? "Stop and Copy…" : "Switch…", primary: true) { switching = true }
                    }
                    if canMoveBack {
                        SmallButton(title: "Move Back", busy: busy == .back) { confirmBack = true }
                    }
                }
            }
        }
    }

    private func cutoverSteps(_ co: ProjCutover) -> some View {
        VStack(alignment: .leading, spacing: 2) {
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
            Text("Once everything works here, remove \(m.railwayProjectName) on Railway so it stops running and billing.")
                .font(.ui.caption).foregroundStyle(Theme.fgMuted)
            HStack(spacing: 8) {
                if let url = URL(string: "https://railway.com/project/\(m.railwayProjectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")/settings") {
                    Link(destination: url) {
                        Label("Open on Railway", systemImage: "arrow.up.right.square").font(.ui.subheadline.weight(.medium))
                    }
                    .foregroundStyle(Theme.fg)
                }
                if session.isAdmin {
                    SmallButton(title: "Finish") { confirmFinish = true }
                }
            }
        }
    }

    // MARK: Actions

    private struct TokenBody: Encodable, Sendable { let token: String? }

    /// Copies the data or moves back; a missing token is asked for rather than reported.
    private func run(_ action: TokenAsk, token: String?) async {
        busy = action
        defer { busy = nil }
        let path = "/projects/\(context.project.id.uuidString)/migration/\(action == .copy ? "copy" : "move-back")"
        do {
            migration = try await context.client.call("POST", path, query: context.query, body: TokenBody(token: token?.isEmpty == false ? token : nil))
            self.token = ""
        } catch {
            if error.localizedDescription.range(of: "token is needed", options: .caseInsensitive) != nil {
                asking = action
            } else {
                failure = error.localizedDescription
            }
        }
    }

    private func finish() async {
        do {
            migration = try await context.client.call("POST", "/projects/\(context.project.id.uuidString)/migration/finish", body: Empty())
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// A domain's state in words (lib/domainState.ts): only "live" is the good state.
enum ProjDNS {
    static func state(_ state: String?, provider: String?) -> (label: String, tone: ProjTone, busy: Bool) {
        switch state {
        case "live": ("Live", .success, false)
        case "local": ("Local", .neutral, false)
        case "ready": ("Waiting for certificate", .warning, true)
        case "proxied": ("Behind Cloudflare proxy", .warning, false)
        case "elsewhere": (provider.map { "Points to \($0)" } ?? "Points elsewhere", .warning, false)
        case "missing": ("No DNS record", .warning, false)
        case "error": ("Check failed", .danger, false)
        default: ("Checking…", .neutral, true)
        }
    }
}

/// "Switch to Servera" for one environment of a move from Railway (CutoverDialog.tsx, ADR 0025):
/// what will happen, in order, with every DNS change shown before it is made.
struct ProjCutoverSheet: View {
    let context: ProjectContext
    let environmentName: String
    let started: (ProjMigration) -> Void
    @State private var plan: Loadable<ProjCutoverPlan> = .loading
    @State private var pause: Bool?
    @State private var token = ""
    @State private var busy = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    private var manual: Bool { plan.value?.domains.contains { $0.mode == "manual" } ?? false }
    private var pauseOn: Bool { pause ?? !manual }
    private var needsToken: Bool {
        guard let p = plan.value else { return false }
        return !p.hasToken && ((pauseOn && !p.apps.isEmpty) || !p.databases.isEmpty)
    }

    var body: some View {
        ProjFormSheet(title: "Switch \(environmentName) to Servera",
                      detail: "Servera does this in order. If a step fails before the domains are live, it puts everything back as it was.",
                      action: "Switch to Servera",
                      enabled: plan.value != nil && plan.value?.blocker == nil && (!needsToken || !token.trimmingCharacters(in: .whitespaces).isEmpty),
                      busy: busy, failure: failure, run: start) {
            LoadableView(state: plan, skeletonRows: 4, retry: load) { p in
                VStack(alignment: .leading, spacing: 24) {
                    if let blocker = p.blocker { Text(blocker).font(.ui.subheadline).foregroundStyle(Theme.danger) }
                    if !p.apps.isEmpty {
                        PaneSection("Railway's apps during the switch") {
                            CardList {
                                choice(on: pauseOn, title: "Pause them", badge: manual ? nil : "Recommended",
                                       text: manual ? "Nothing written on Railway is lost, but the site is down until you change the records below."
                                           : "Nothing written on Railway is lost. The site is unavailable for a minute or two.") { pause = true }
                                choice(on: !pauseOn, title: "Keep them running",
                                       text: "No downtime. Anything written on Railway after the last copy starts is not brought over.") { pause = false }
                            }
                            Text("On Railway: \(p.apps.joined(separator: ", ")). Move Back starts them again.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                        }
                    }
                    PaneSection("What happens") {
                        CardList {
                            ForEach(Array(Self.steps(p, pause: pauseOn, manual: manual).enumerated()), id: \.offset) { i, st in
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text("\(i + 1)").font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fgSubtle).monospacedDigit()
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(st.0).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                                        if let d = st.1 { Text(d).font(.ui.caption).foregroundStyle(Theme.fgMuted) }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(14)
                            }
                        }
                    }
                    if !p.domains.isEmpty {
                        PaneSection("Domains") {
                            CardList { ForEach(p.domains) { domainRow($0) } }
                        }
                    }
                    if needsToken {
                        ProjField(label: "Railway API token", hint: "The move no longer keeps one; it is needed to pause the apps and copy the data.",
                                  text: $token, secure: true)
                    }
                }
            }
        }
        .task { await load() }
    }

    static func steps(_ p: ProjCutoverPlan, pause: Bool, manual: Bool) -> [(String, String?)] {
        let cloudflare = p.domains.filter { $0.mode == "cloudflare" }
        var out: [(String, String?)] = []
        if pause, !p.apps.isEmpty { out.append(("Pause the apps on Railway", nil)) }
        if !p.databases.isEmpty {
            out.append(("Copy the data a last time", "\(p.databases.joined(separator: ", ")). A backup of each is taken here first, and the rows are counted on both sides."))
        }
        if !cloudflare.isEmpty {
            out.append(("Point the domains here", "In Cloudflare, as shown below. The records they replace are kept for Move Back."))
            out.append(("Wait for the certificates", "Usually under a minute. Without them, everything is put back."))
        }
        if cloudflare.contains(where: \.proxy) { out.append(("Turn Cloudflare's proxy back on", nil)) }
        if manual { out.append(("You change the remaining records", "Shown below; each domain shows Live once it points here.")) }
        if out.isEmpty { out.append(("Mark the environment as moved", "There is no data to copy and no domain to switch.")) }
        return out
    }

    private func choice(on: Bool, title: String, badge: String? = nil, text: String, select: @escaping () -> Void) -> some View {
        Button(action: select) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Theme.fg : Theme.fgSubtle)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fg)
                        if let badge { ProjTag(text: badge, tone: .success) }
                    }
                    Text(text).font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func domainRow(_ d: ProjCutoverPlan.Domain) -> some View {
        let now = ProjDNS.state(d.state, provider: d.provider)
        let changes = (d.plan?.changes ?? []).filter { $0.action != "keep" }
        func record(_ r: ProjCutoverPlan.Domain.Plan.Change.Rec?) -> String {
            guard let r else { return "" }
            return "\(r.type) \(r.content)\(r.proxied ? " (proxied)" : "")"
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.hostname).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg).lineLimit(1)
                    Text("\(d.service) · \(Text(now.label).foregroundStyle(now.tone.text))").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
                Spacer(minLength: 8)
                switch d.mode {
                case "cloudflare": Label("Servera switches it", systemImage: "cloud").font(.ui.caption.weight(.medium)).foregroundStyle(Theme.fgMuted)
                case "manual": Label("You change it", systemImage: "hand.raised").font(.ui.caption.weight(.medium)).foregroundStyle(Theme.fgMuted)
                default: Label("Already points here", systemImage: "checkmark").font(.ui.caption.weight(.medium)).foregroundStyle(Theme.success)
                }
            }
            if d.mode == "cloudflare", !changes.isEmpty {
                ForEach(Array(changes.enumerated()), id: \.offset) { _, c in
                    HStack(spacing: 5) {
                        if c.before != nil { Text(record(c.before)).strikethrough(c.action == "delete") }
                        if c.before != nil, c.after != nil { Image(systemName: "arrow.right").font(.ui.caption2) }
                        if c.after != nil { Text(record(c.after)).foregroundStyle(Theme.fg) }
                    }
                    .font(.ui.caption2.monospaced())
                    .foregroundStyle(Theme.fgMuted)
                }
                if d.proxy { Text("The proxy goes back on once the certificate is in place.").font(.ui.caption2).foregroundStyle(Theme.fgMuted) }
            }
            if d.mode == "manual" {
                ForEach(d.records ?? [], id: \.self) { r in
                    ValueRow(label: "\(r.type) \(r.name)", value: r.value, mono: true, copyable: true)
                        .padding(.horizontal, -16)
                }
                if let note = d.note { Text(note).font(.ui.caption).foregroundStyle(Theme.fgMuted) }
            }
        }
        .padding(14)
    }

    private func load() async {
        do {
            plan = .loaded(try await context.client.get("/projects/\(context.project.id.uuidString)/migration/cutover", query: context.query))
        } catch {
            plan = .failed(error.localizedDescription)
        }
    }

    private struct Payload: Encodable, Sendable {
        let pause: Bool
        let hashes: [String: String]
        let token: String?
    }

    private func start() {
        guard let p = plan.value else { return }
        var hashes: [String: String] = [:]
        for d in p.domains where d.mode == "cloudflare" { if let plan = d.plan { hashes[d.domainId.uuidString.lowercased()] = plan.hash } }
        let body = Payload(pause: pauseOn && !p.apps.isEmpty, hashes: hashes, token: token.trimmingCharacters(in: .whitespaces).isEmpty ? nil : token.trimmingCharacters(in: .whitespaces))
        Task {
            busy = true
            defer { busy = false }
            do {
                let m: ProjMigration = try await context.client.call("POST", "/projects/\(context.project.id.uuidString)/migration/cutover",
                                                                    query: context.query, body: body)
                started(m)
                dismiss()
            } catch {
                failure = error.localizedDescription
                if (error as? APIError)?.status == 409 { await load() }
            }
        }
    }
}

#if DEBUG
extension ProjMigration {
    /// A move under way, for looking at the panel on an installation that imported nothing.
    static func sample(environmentID: UUID) -> ProjMigration {
        let db = UUID()
        return ProjMigration(
            railwayProjectId: "sample", railwayProjectName: "shop-on-railway", hasToken: false,
            environments: [Env(environmentId: environmentID, name: "production",
                               services: [.init(serviceId: db, name: "Postgres", kind: "database", engine: "postgres"),
                                          .init(serviceId: UUID(), name: "web", kind: "app", engine: nil)],
                               copies: [.init(serviceId: db, state: "done", error: nil, finishedAt: .now.addingTimeInterval(-3600),
                                              counts: [.init(name: "orders", source: 1200, target: 1200), .init(name: "users", source: 88, target: 88)])],
                               cutover: nil)],
            finishedAt: nil)
    }
}
#endif
