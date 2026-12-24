import SwiftUI

/// The switch of one environment before it happens (ADR 0025): what will be done, in order, with every
/// record it changes. It runs on the server; the panel follows it. One from Dokploy then waits for a command, which
/// takes the place of the steps here.
struct SwitchDialog: View {
    let follow: MoveFollow
    /// Its name, when the move has other environments, each with a switch of its own.
    let environment: String?
    @State private var waits = false

    var body: some View {
        if waits { SwitchCommandDialog(follow: follow).dialogStep() } else {
            SwitchReview(follow: follow, environment: environment) { withAnimation(.panel) { waits = true } }.dialogStep()
        }
    }
}

private struct SwitchReview: View {
    let follow: MoveFollow
    let environment: String?
    /// It runs, and waits for the command of the copy.
    let waits: () -> Void
    @State private var plan: SwitchPlan?
    @State private var failure: String?
    /// What went wrong when it was pressed.
    @State private var refused: String?
    @State private var chosen: Bool?
    /// Off leaves out the last copy from Dokploy, where all of it is here already.
    @State private var copy = true
    @State private var token = ""
    /// Nil until it is known, and where nobody needs to know.
    @State private var cloudflare: Bool?
    @Environment(\.dismiss) private var dismiss
    @Environment(Route.self) private var route

    var body: some View {
        // Without a domain there is nobody to lead here: it brings the data once more.
        let leads = plan?.domains.isEmpty != true
        let where_ = environment.map { " \($0)" } ?? ""
        let env = follow.move?.env, from = plan?.from ?? .railway
        let pause = plan.map { !$0.apps.isEmpty && (chosen ?? $0.pausesAtFirst(copy: copy)) } ?? false
        let needsToken = plan?.needsToken(pause: pause, owes: env?.cutover?.stopped?.isEmpty == false) == true
        let steps = plan.map { $0.steps(pause: pause, copyTook: env?.lastCopyTook(from), copy: copy) } ?? []
        DialogFrame(leads ? "Switch\(where_) to Servera" : "Copy\(environment.map { " \($0)’s" } ?? " the") Data a Last Time") {
            DialogScroll {
                VStack(alignment: .leading, spacing: 0) {
                    if let blocker = plan?.blocker {
                        HStack(spacing: 10) {
                            // For Dokploy it can also be something that only a person ends.
                            if from == .railway { Dot(.warning, busy: true) }
                            Text(blocker).type(.body).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                        }
                    } else if plan != nil {
                        if needsToken { MoveTokenField(from: from, token: $token, note: from.tokenNote).padding(.bottom, 24) }
                        Pane {
                            ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                                SwitchStep(n: i + 1, step: step, on: step.id == .pause ? pause : step.id != .copy || copy, choice: choice(of: step.id, pause), cloudflare: cloudflare) {
                                    dismiss()
                                    route.open(settings: .domains)
                                }
                            }
                        }
                        if let refused { Text(refused).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).padding(.top, 16) }
                    } else if let failure {
                        PageError(failure) { self.failure = nil; await read() }
                    } else {
                        SkeletonRows(4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } footer: {
            if !steps.isEmpty, plan?.blocker == nil {
                Text("If it fails, \(from.name) goes on as before").type(.caption).foregroundStyle(.fgMuted).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            }
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton(leads ? "Switch" : pause ? "Pause and Copy" : "Copy", .primary) { await begin(pause, asks: steps.contains { $0.id == .command }) }
                .dialogButton()
                .keyboardShortcut(.defaultAction)
                .disabled(plan == nil || plan?.blocker != nil || (needsToken && from == .railway && token.isBlank))
        }
        .animation(.surface, value: pause)
        .animation(.surface, value: copy)
        .task { await read() }
        // What stands in the way ends by itself, also what came up only when it was pressed.
        .task(id: plan?.blocker != nil) {
            if plan?.blocker != nil { refused = nil }
            while !Task.isCancelled, plan?.blocker != nil {
                try? await Task.sleep(for: .seconds(3))
                await read()
            }
        }
        .task(id: plan?.domains.contains { $0.note != nil }) { await askCloudflare() }
    }

    private func read() async {
        do {
            plan = try await follow.plan()
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { if plan == nil { failure = error.localizedDescription } }
    }

    private func choice(of step: SwitchPlan.Step.Kind, _ pause: Bool) -> Binding<Bool>? {
        switch step {
        case .pause: Binding { pause } set: { chosen = $0 }
        case .copy where plan?.from == .dokploy && plan?.copied == true:
            Binding { copy } set: {
                copy = $0
                // Without a copy a pause saves nothing, so it goes off too; it can still be turned on.
                if chosen == true { chosen = nil }
            }
        default: nil
        }
    }

    /// `asks`: its copy is a command that a person runs.
    private func begin(_ pause: Bool, asks: Bool) async {
        guard let plan else { return }
        refused = nil
        do {
            try await follow.begin(plan, pause: pause, copy: copy, token: token.said)
            if asks { waits() } else { dismiss() }
        } catch {
            withAnimation(.surface) { refused = error.localizedDescription }
            // The records are others by now: they are read again.
            if (error as? APIError)?.status == 409 { await read() }
        }
    }

    private func askCloudflare() async {
        struct Status: Decodable, Sendable { let connected: Bool }
        guard plan?.domains.contains(where: { $0.note != nil }) == true, cloudflare == nil else { return }
        let status: Status? = try? await follow.project.client.get("/settings/cloudflare")
        cloudflare = status?.connected
    }
}

private struct SwitchStep: View {
    let n: Int
    let step: SwitchPlan.Step
    let on: Bool
    let choice: Binding<Bool>?
    let cloudflare: Bool?
    let connect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text("\(n)").type(.body).monospacedDigit().foregroundStyle(.fgSubtle).frame(width: 10, alignment: .leading).opacity(on ? 1 : 0.5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title).type(.body, .medium).foregroundStyle(.fg).opacity(on ? 1 : 0.5)
                        if let note = step.note { Text(note).type(.caption).foregroundStyle(.fgMuted) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let choice { Toggle(isOn: choice) { EmptyView() }.toggleStyle(.design).accessibilityLabel(step.title) }
            }
            if !step.domains.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(step.domains) { d in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.hostname).type(.body).foregroundStyle(.fg)
                            if d.mode == "cloudflare" { changes(d) } else { records(d) }
                        }
                    }
                    if step.id == .hand { couldBeOurs }
                }
                .padding(.leading, 26)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What changes in Cloudflare: the record there now, and the one that takes its place.
    @ViewBuilder
    private func changes(_ d: SwitchPlan.Domain) -> some View {
        ForEach(Array((d.plan?.changes ?? []).filter { $0.action != "keep" }.enumerated()), id: \.offset) { _, c in
            // A record is not broken between its type and its value.
            let before = c.before.map { "\($0.type)\u{A0}\($0.content)" }, after = c.after.map { "\($0.type)\u{A0}\($0.content)" }
            Text("\(before ?? "")\(before != nil && after != nil ? " → " : "")\(after ?? "")\(after == nil ? " removed" : before == nil ? " added" : "")")
                .type(.caption).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// What to enter where the domain's DNS is.
    @ViewBuilder
    private func records(_ d: SwitchPlan.Domain) -> some View {
        ForEach(d.records ?? [], id: \.self) { r in
            HStack(spacing: 4) {
                Text("\(Text("\(r.type)  \(r.name) → ").foregroundStyle(.fgMuted))\(Text(r.value).foregroundStyle(.fg))").type(.caption).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if !r.value.contains(" ") { CopyButton(r.value).frame(height: 28) }
            }
        }
    }

    /// Domains whose DNS is on Cloudflare could be changed by Servera, if it were connected.
    @ViewBuilder
    private var couldBeOurs: some View {
        let notes = step.domains.compactMap(\.note).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !notes.isEmpty, cloudflare == false {
            Text(connecting).type(.caption).foregroundStyle(.fgMuted).tint(Ink.fg.color()).fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { _ in connect(); return .handled })
        } else {
            ForEach(notes, id: \.self) { Text($0).type(.caption).foregroundStyle(.warning).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var connecting: AttributedString {
        var link = AttributedString("Connect Cloudflare")
        link.link = URL(string: "servera:domains")
        link.underlineStyle = .single
        return link + AttributedString(" and Servera changes the records that are there")
    }
}
