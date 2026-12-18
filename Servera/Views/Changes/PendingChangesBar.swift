import SwiftUI

/// Saved but not deployed (PendingChangesBar.tsx): a bar over the canvas counts what waits across
/// the environment, opens the review of every change, deploys them in one go as one change set, or
/// discards them all.
struct PendingChangesBar: View {
    let context: ProjectContext
    let services: [CanvasService]
    let reload: @MainActor () async -> Void
    @State private var pending: [SvcPendingCanvas.Node] = []
    @State private var reviewing = false
    @State private var confirmDiscard = false
    @State private var deploying = false
    @State private var discarding = false
    @State private var toast: Toast?
    @State private var refresh = 0
    /// The shared variables that changed, and the services with changes of their own: when only
    /// shared ones wait, the bar says so, as discarding a service's changes leaves them as they are.
    @State private var sharedKeys: [String] = []
    @State private var ownChanged: Set<UUID> = []

    private var onlyShared: Bool {
        !sharedKeys.isEmpty && !waiting.isEmpty && waiting.allSatisfy { !ownChanged.contains($0.id) }
    }

    /// What waits, without what is deploying now (that deploy takes the change with it).
    private var waiting: [SvcPendingCanvas.Node] {
        pending.filter { svcPendingCount($0) > 0 && !inProgress($0.deployment?.status) }
    }

    private func inProgress(_ status: DeploymentStatus?) -> Bool {
        [.waiting, .queued, .building, .deploying].contains(status)
    }

    /// The canvas cards' state, so the bar looks again when a deploy starts or ends.
    private var signature: String {
        services.map { "\($0.id)\($0.deployment?.id.uuidString ?? "")\($0.deployment?.status.rawValue ?? "")\($0.next?.id.uuidString ?? "")" }
            .joined() + "\(refresh)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !waiting.isEmpty { bar.transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.snappy(duration: 0.3), value: waiting.isEmpty)
        .task(id: signature) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: SvcEvents.changed)) { _ in refresh += 1 }
        .sheet(isPresented: $reviewing) {
            SvcReviewChangesSheet(client: context.client, projectID: context.project.id, environmentID: context.environmentID,
                                  serviceID: nil, toast: $toast) {
                await reload()
                refresh += 1
            }
        }
        .confirmationDialog(waiting.count == 1 ? "Discard changes to \(waiting[0].service.name)?" : "Discard changes to \(waiting.count) services?",
                            isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { Task { await discardAll() } }
        } message: {
            Text("Each service goes back to the variables and settings of its running deployment. Shared variables are not touched. Nothing is redeployed.")
        }
        .toast($toast)
    }

    private var bar: some View {
        let total = waiting.reduce(0) { $0 + svcPendingCount($1) }
        let names = waiting.map(\.service.name)
        let shown = names.count > 3 ? names.prefix(3).joined(separator: ", ") + " +\(names.count - 3)" : names.joined(separator: ", ")
        let keys = sharedKeys.count > 3 ? sharedKeys.prefix(3).joined(separator: ", ") + " +\(sharedKeys.count - 3)" : sharedKeys.joined(separator: ", ")
        return HStack(spacing: 4) {
            // Blue is the state, as on the cards: a dot and the button. Shared variables have the
            // globe they have in a reference.
            if onlyShared {
                Image(systemName: "globe").font(.ui.subheadline).foregroundStyle(Theme.change).padding(.trailing, 4)
            } else {
                Circle().fill(Theme.change).frame(width: 8, height: 8).padding(.trailing, 6)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(onlyShared ? "\(SvcChangeWords.plural(sharedKeys.count, "shared variable")) to deploy"
                                : "\(SvcChangeWords.plural(total, "change")) to deploy")
                    .font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fg)
                Text(onlyShared ? "\(keys) · every service gets \(sharedKeys.count == 1 ? "it" : "them") on its next deploy" : shown)
                    .font(.ui.caption).foregroundStyle(Theme.fgMuted)
            }
            .lineLimit(1)
            .hoverTip(onlyShared ? "Shared variables changed since these services were deployed. Discarding a service's changes leaves them as they are: deploy them, or change them back in Shared Variables." : nil)
            Spacer(minLength: 4)
            #if os(macOS)
            if onlyShared {
                Button("Shared Variables") { MacLinks.shared.section = (context.project.id, .settings, .variables, nil) }
                    .font(.ui.subheadline.weight(.medium))
                    .foregroundStyle(Theme.fgMuted)
                    .padding(.horizontal, 8)
                    .frame(height: 34)
                    .fixedSize()
            }
            #endif
            if !onlyShared {
            Button("Review") { reviewing = true }
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(Theme.fgMuted)
                .padding(.horizontal, 8)
                .frame(height: 34)
                .fixedSize()
            }
            Button { Task { await deployAll() } } label: {
                Text(deploying ? "Deploying…" : "Deploy")
                    .font(.ui.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Theme.change.opacity(deploying ? 0.6 : 1), in: .rect(cornerRadius: Theme.control))
                    .fixedSize()
            }
            .buttonStyle(PressableStyle())
            .disabled(deploying)
            .accessibilityIdentifier("pending-deploy")
            #if os(macOS)
            // ⇧↵ deploys everything waiting, from anywhere on the canvas (PendingChangesBar.tsx).
            .help("Deploy all (⇧↵)")
            .macKey(36, modifiers: .shift) { if !deploying { Task { await deployAll() } } }
            #endif
            // Nothing of the services' own to discard when only shared variables changed.
            if !onlyShared {
            Menu {
                Button("Discard All Changes…", systemImage: "arrow.uturn.backward", role: .destructive) { confirmDiscard = true }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.ui.footnote.weight(.semibold))
                    .foregroundStyle(Theme.fgMuted)
                    .frame(width: 32, height: 34)
                    .contentShape(.rect)
            }
            .accessibilityLabel("More")
            .disabled(discarding)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.borderStrong, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pending-changes")
    }

    private func load() async {
        if let canvas: SvcPendingCanvas = try? await context.client.get("/projects/\(context.project.id.uuidString)/canvas", query: context.query) {
            pending = canvas.services
        }
        if let changes: SvcEnvironmentChanges = try? await context.client.get("/projects/\(context.project.id.uuidString)/changes", query: context.query) {
            let entries = changes.services ?? []
            sharedKeys = Array(Set(entries.flatMap { $0.changes.sharedList.map(\.key) })).sorted()
            ownChanged = Set(entries.filter { c in
                !c.changes.ownList.isEmpty || !c.changes.sections.isEmpty || !c.changes.fieldList.isEmpty
            }.map(\.service.id))
        }
    }

    private func deployAll() async {
        let list = waiting
        deploying = true
        defer { deploying = false }
        do {
            let res: SvcDeployChangesResponse = try await context.client.call(
                "POST", "/projects/\(context.project.id.uuidString)/changes/deploy", query: context.query,
                body: SvcDeployChangesRequest(services: list.map(\.service.id)))
            toast = svcDeployToast(res, names: list.map(\.service.name))
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
        await reload()
        refresh += 1
    }

    private func discardAll() async {
        discarding = true
        defer { discarding = false }
        var failed: [String] = []
        for node in waiting {
            do {
                try await context.client.send("POST", "/services/\(node.service.id.uuidString)/changes/discard", query: context.query,
                                              body: SvcDiscardRequest())
            } catch {
                failed.append("\(node.service.name): \(error.localizedDescription)")
            }
        }
        await load()
        if !failed.isEmpty {
            toast = Toast(text: failed.joined(separator: "\n"), failed: true)
        } else if !sharedKeys.isEmpty {
            // What stays is said, so the bar still there is no surprise.
            toast = Toast(text: "Service changes discarded. \(SvcChangeWords.plural(sharedKeys.count, "shared variable change")) \(sharedKeys.count == 1 ? "stays: deploy it, or change it" : "stay: deploy them, or change them") back in Shared Variables.")
        } else {
            toast = Toast(text: "Changes discarded")
        }
        await reload()
        refresh += 1
        SvcEvents.post()
    }
}

/// How many changes a canvas node says wait: each setting and variable, at least one when any.
func svcPendingCount(_ node: SvcPendingCanvas.Node) -> Int {
    guard let d = node.deployment, d.status != .removed, node.service.kind != "bucket" else { return 0 }
    let settings = node.settingsChanged == true
    let variables = node.variablesChanged == true
    guard settings || variables else { return 0 }
    return max(node.changes ?? 0, (settings ? 1 : 0) + (variables ? 1 : 0))
}

/// What a deploy of changes says: each failure by name, or what started.
func svcDeployToast(_ res: SvcDeployChangesResponse, names: [String]) -> Toast? {
    if let failure = res.failed?.first { return Toast(text: "\(failure.name): \(failure.error)", failed: true) }
    let started = res.deployments?.count ?? 0
    guard started > 0 else { return nil }
    return Toast(text: started == 1 ? "Deploying \(names.first ?? "")" : "Deploying \(started) services")
}

/// A service's changes waiting to be deployed, under its panel's tabs (ChangesBar.tsx): what
/// changed, by name, with the ways out: review it change by change, deploy it, or discard it.
struct ServiceChangesBar: View {
    /// Changes made elsewhere wake the loop below (the Mac); without, it polls.
    @Environment(LiveChanges.self) private var live: LiveChanges?
    let context: ServiceContext
    @State private var changes: SvcServiceChanges?
    @State private var reviewing = false
    @State private var discarding = false
    @State private var deploying = false
    @State private var failure: String?
    @State private var refresh = 0
    @State private var done = false

    private var applicable: Bool {
        guard let d = context.item.deployment else { return false }
        return d.status != .removed && context.service.kind != "bucket"
    }

    private var items: [(mono: String, text: String)] {
        guard let c = changes else { return [] }
        return c.ownList.map { ($0.key, $0.change) }
            + c.sections.map { ("", "\(SvcChangeWords.sections[$0] ?? $0) settings") }
            + c.sharedList.map { ($0.key, "shared, \($0.change)") }
    }

    private var label: String {
        let variables = !(changes?.ownList.isEmpty ?? true) || !(changes?.sharedList.isEmpty ?? true)
        let settings = !(changes?.sections.isEmpty ?? true) || !(changes?.fieldList.isEmpty ?? true)
        if variables, settings { return "Changes to deploy" }
        if variables { return "Variables changed" }
        if settings { return "Settings changed" }
        return "Changes saved"
    }

    private var canDiscard: Bool {
        guard let c = changes else { return false }
        return !c.sections.isEmpty || (!c.ownList.isEmpty && c.restorable)
    }

    private var signature: String {
        "\(context.service.id)\(context.item.deployment?.id.uuidString ?? "")\(context.item.next?.id.uuidString ?? "")\(refresh)"
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 0)
            if applicable, !items.isEmpty, !done { bar.transition(.opacity.combined(with: .move(edge: .top))) }
        }
        .animation(.snappy(duration: 0.3), value: items.isEmpty || done)
        .task(id: signature) {
            done = false
            await load()
        }
        .task(id: context.service.id) {
            // Edits made elsewhere (the dashboard, the CLI) show up here too.
            while !Task.isCancelled {
                await LiveChanges.wait(live, seconds: 15, project: context.projectID)
                await load()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: SvcEvents.changed)) { _ in refresh += 1 }
        .sheet(isPresented: $reviewing) {
            SvcReviewChangesSheet(client: context.client, projectID: context.projectID, environmentID: context.environmentID,
                                  serviceID: context.service.id, toast: .constant(nil)) {
                done = true
                await context.reload()
                refresh += 1
            }
        }
        .sheet(isPresented: $discarding) {
            if let changes {
                SvcDiscardSheet(context: context, changes: changes) {
                    await context.reload()
                    refresh += 1
                }
            }
        }
        .alert("Not deployed", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .sensoryFeedback(.success, trigger: done) { _, new in new }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.change).frame(width: 8, height: 8)
            Button { reviewing = true } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fg)
                    summary.font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Review changes")
            if let c = changes, !c.ownList.isEmpty, !c.restorable {
                SvcInfoButton(text: "These variable edits were made before Servera kept a copy of the running deployment's variables, so they cannot be discarded. Change them back by hand, or deploy.")
            }
            if canDiscard {
                Button { discarding = true } label: {
                    Label("Discard", systemImage: "arrow.uturn.backward")
                        .labelStyle(.titleOnly)
                        .font(.ui.subheadline.weight(.medium))
                        .foregroundStyle(Theme.fgMuted)
                        .padding(.horizontal, 8)
                        .frame(height: 32)
                }
                .buttonStyle(.plain)
            }
            Button { Task { await deploy() } } label: {
                Label("Deploy", systemImage: "paperplane")
                    .font(.ui.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Theme.change.opacity(deploying ? 0.6 : 1), in: .rect(cornerRadius: Theme.control))
            }
            .buttonStyle(PressableStyle())
            .disabled(deploying)
            .accessibilityIdentifier("service-deploy-changes")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("service-changes")
    }

    /// The first three changes by name, then how many more.
    private var summary: Text {
        var out = Text("")
        for (n, item) in items.prefix(3).enumerated() {
            let piece = item.mono.isEmpty ? Text(item.text) : Text("\(Text(item.mono).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg)) \(item.text)")
            out = n == 0 ? piece : Text("\(out), \(piece)")
        }
        if items.count > 3 { out = Text("\(out) +\(items.count - 3)") }
        return out
    }

    private func load() async {
        guard applicable else { changes = nil; return }
        if let c: SvcServiceChanges = try? await context.client.get("/services/\(context.service.id.uuidString)/changes", query: context.query) {
            changes = c
        }
    }

    /// Deploys what this service changed as a change set of its own.
    private func deploy() async {
        deploying = true
        defer { deploying = false }
        do {
            let res: SvcDeployChangesResponse = try await context.client.call(
                "POST", "/projects/\(context.projectID.uuidString)/changes/deploy", query: context.query,
                body: SvcDeployChangesRequest(services: [context.service.id]))
            if let f = res.failed?.first {
                failure = f.error
                return
            }
            done = true
            SvcEvents.post()
            await context.reload()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// Discarding a service's changes: what goes back, and what cannot.
private struct SvcDiscardSheet: View {
    let context: ServiceContext
    let changes: SvcServiceChanges
    let done: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("The service goes back to the variables and settings of its running deployment. Nothing is redeployed.")
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                    CardList {
                        if changes.restorable {
                            ForEach(changes.ownList, id: \.key) { v in
                                HStack {
                                    Text(v.key).font(.ui.footnote.monospaced()).foregroundStyle(Theme.fg).lineLimit(1)
                                    Spacer()
                                    Text(v.change == "added" ? "removed" : "restored").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                                }
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                            }
                        }
                        ForEach(changes.sections, id: \.self) { s in
                            FormRow(label: "\(SvcChangeWords.sections[s] ?? s) settings") {
                                Text("restored").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                            }
                        }
                    }
                    if !changes.sharedList.isEmpty || (!changes.ownList.isEmpty && !changes.restorable) {
                        Text(note).font(.ui.caption).foregroundStyle(Theme.fgMuted)
                    }
                    if let failure { SvcFailure(text: failure) }
                    Button(role: .destructive) { Task { await discard() } } label: {
                        Text(busy ? "Discarding…" : "Discard Changes")
                            .font(.ui.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Theme.danger, in: .rect(cornerRadius: Theme.card))
                    }
                    .disabled(busy)
                }
                .padding(20)
            }
            .background(Theme.bg)
            .navigationTitle("Discard changes to \(context.service.name)?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var note: String {
        var text = ""
        if !changes.ownList.isEmpty, !changes.restorable {
            text += "Variable edits made before this deployment kept a copy of its variables cannot be discarded; change them back by hand. "
        }
        if !changes.sharedList.isEmpty {
            text += "Shared variables are not touched here: they belong to every service. Change them in Shared Variables."
        }
        return text
    }

    private func discard() async {
        busy = true
        defer { busy = false }
        do {
            try await context.client.send("POST", "/services/\(context.service.id.uuidString)/changes/discard", query: context.query,
                                          body: SvcDiscardRequest())
            SvcEvents.post()
            await done()
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}
