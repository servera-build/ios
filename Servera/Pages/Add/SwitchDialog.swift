import SwiftUI

/// The switch before it happens (ADR 0025): what will be done, in order, with every record it changes, for all
/// environments of the move that are not here yet. It runs on the server; the panel follows it. One from Dokploy then
/// waits for a command, which takes the place of the steps here.
struct SwitchDialog: View {
    let follow: MoveFollow
    /// The move has several environments, so one alone is named.
    let several: Bool
    /// Leaves out the one in view, which is here.
    let rest: Bool
    @State private var waits = false

    var body: some View {
        if waits { SwitchCommandDialog(follow: follow).dialogStep() } else {
            SwitchReview(follow: follow, several: several, rest: rest) { withAnimation(.panel) { waits = true } }.dialogStep()
        }
    }
}

private struct SwitchReview: View {
    let follow: MoveFollow
    let several: Bool
    let rest: Bool
    /// It runs, and waits for the command of the copy.
    let waits: () -> Void

    /// An environment that this can move.
    private struct Target: Identifiable {
        let id: UUID
        let name: String
        let move: Move
        /// Services that do not answer here yet: it is left out at first.
        let unwell: [String]
        var note: String? { unwell.isEmpty ? nil : "\(ImportWords.names(unwell)) \(unwell.count > 1 ? "are" : "is") not online here" }
    }
    /// While it starts them they stand still: one that has started is no longer among the rest.
    @State private var working: [Target]?
    /// The dialog was left: nothing new is started.
    @State private var left = Left()
    private final class Left { var said = false }
    @State private var plans: [UUID: SwitchPlan] = [:]
    /// Which ones go. It is settled as each comes into the list: after that only a person turns one on, so nothing
    /// moves that was not looked at.
    @State private var picked: [UUID: Bool] = [:]
    /// Once there was a choice it stays one, also when the others are gone from it meanwhile.
    @State private var chooses = false
    @State private var failure: String?
    /// What went wrong when it was pressed.
    @State private var refused: String?
    @State private var refusedHeight: CGFloat = 0
    @State private var chosen: Bool?
    /// Off leaves out the last copy from Dokploy, where all of it is here already.
    @State private var copy = true
    @State private var token = ""
    /// Nil until it is known, and where nobody needs to know.
    @State private var cloudflare: Bool?
    @Environment(\.dismiss) private var dismiss
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts: Toasts?

    /// The one in view first, and with it, or in its place, the others that are not here yet.
    private var targets: [Target] {
        if let working { return working }
        guard let move = follow.move, let here = follow.project.environment else { return [] }
        let others = move.along.map { Target(id: $0.id, name: $0.name, move: $0.move, unwell: $0.unwell) }
        let inView = Target(id: here.id, name: here.name, move: move, unwell: [])
        let free = rest ? others : (move.env.canSwitch ? [inView] : []) + (move.domains.isEmpty ? [] : others)
        // With none left, the plan of the one in view says what stands in the way.
        return free.isEmpty ? [inView] : free
    }
    private var isRead: Bool { !targets.isEmpty && targets.allSatisfy { plans[$0.id] != nil } }
    private var going: [Target] {
        guard isRead else { return [] }
        let targets = targets
        return targets.filter { plans[$0.id]?.blocker == nil && (!(chooses || targets.count > 1) || picked[$0.id] == true) }
    }
    /// Each environment starts with what is best for it.
    private var parts: [(id: UUID, part: SwitchPlan.Part)] {
        going.compactMap { one in plans[one.id].map { (one.id, .init(name: one.name, plan: $0, pause: !$0.apps.isEmpty && (chosen ?? $0.pausesAtFirst(copy: copy)))) } }
    }
    private var plan: SwitchPlan? { .together(going.compactMap { plans[$0.id] }) }
    /// Nothing can go while each of them has something in its way.
    private var blocker: String? { isRead && targets.allSatisfy { plans[$0.id]?.blocker != nil } ? plans[targets[0].id]?.blocker : nil }

    var body: some View {
        let targets = targets, parts = parts, going = going
        // Without a domain there is nobody to lead here: it brings the data once more.
        let leads = targets.contains { !$0.move.domains.isEmpty }
        let where_ = several && targets.count == 1 ? targets[0].name : nil
        let plan = plan, from = follow.migration?.from ?? .railway
        let pause = parts.contains(where: \.part.pause)
        let needsToken = plan?.needsToken(pause: pause, owes: going.contains { $0.move.env.cutover?.stopped?.isEmpty == false }) == true
        let steps = SwitchPlan.steps(parts.map(\.part), copyTook: going.compactMap { $0.move.env.lastCopyTook(from) }.max(), copy: copy)
        DialogFrame(leads ? "Switch\(where_.map { " \($0)" } ?? "") to Servera" : "Copy\(where_.map { " \($0)’s" } ?? " the") Data a Last Time") {
            DialogScroll(spare: refused == nil ? 0 : refusedHeight) {
                VStack(alignment: .leading, spacing: 0) {
                    if let blocker {
                        HStack(spacing: 10) {
                            // For Dokploy it can also be something that only a person ends.
                            if from == .railway { Dot(.warning, busy: true) }
                            Text(blocker).type(.body).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                        }
                    } else if isRead {
                        if chooses || targets.count > 1 {
                            Pane { ForEach(targets) { choice(of: $0) } }.padding(.bottom, 16)
                        } else if let note = targets.first?.note {
                            Text(note).type(.body).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true).padding(.bottom, 16)
                        }
                        if needsToken { MoveTokenField(from: from, token: $token, note: from.tokenNote).padding(.bottom, 24) }
                        if !steps.isEmpty {
                            Pane {
                                ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                                    SwitchStep(n: i + 1, step: step, on: step.id == .pause ? pause : step.id != .copy || copy, choice: choice(of: step.id, pause), cloudflare: cloudflare) {
                                        dismiss()
                                        route.open(settings: .domains)
                                    }
                                }
                            }
                        }
                    } else if let failure {
                        PageError(failure) { self.failure = nil; await read(again: true) }
                    } else {
                        SkeletonRows(4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Not in the part that scrolls: under the records of several environments nobody would see it.
            if let refused { Text(refused).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 16)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { refusedHeight = $0 } }
        } footer: {
            if !steps.isEmpty {
                Text("If it fails, \(from.name) goes on as before").type(.caption).foregroundStyle(.fgMuted).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            }
            Button("Cancel") { left.said = true; dismiss() }.dialogButton(leaves: true)
            WorkButton(leads ? "Switch" : pause ? "Pause and Copy" : "Copy", .primary) { await begin(parts, asks: steps.contains { $0.id == .command }) }
                .dialogButton()
                .keyboardShortcut(.defaultAction)
                .disabled(plan == nil || (needsToken && from == .railway && token.isBlank))
        }
        .animation(.surface, value: pause)
        .animation(.surface, value: copy)
        .animation(.surface, value: picked)
        .onAppear { left.said = false }
        .onDisappear { left.said = true }
        .onChange(of: targets.map(\.id), initial: true) {
            if targets.count > 1 { chooses = true }
            for one in targets where picked[one.id] == nil { picked[one.id] = one.unwell.isEmpty }
        }
        // Another one may only be known by now.
        .task(id: targets.map(\.id)) { await read() }
        // What stands in the way ends by itself, also what came up only when it was pressed.
        .task(id: plans.values.contains { $0.blocker != nil }) {
            while !Task.isCancelled, plans.values.contains(where: { $0.blocker != nil }) {
                try? await Task.sleep(for: .seconds(3))
                await read()
            }
        }
        .task(id: plan?.domains.contains { $0.note != nil }) { await askCloudflare() }
    }

    /// Only what is not known yet, or has something in its way: a plan that was looked at stays as it was.
    private func read(again: Bool = false) async {
        guard working == nil else { return }
        do {
            var new = plans
            for one in targets where again || plans[one.id].map({ $0.blocker != nil }) != false { new[one.id] = try await follow.plan(of: one.id) }
            guard working == nil else { return }
            plans = new
            if chooses || targets.count > 1, blocker == nil { for one in targets where new[one.id]?.blocker != nil { picked[one.id] = false } }
            if blocker != nil { refused = nil }
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { if !isRead { failure = error.localizedDescription } }
    }

    private func choice(of target: Target) -> some View {
        let blocked = plans[target.id]?.blocker, note = blocked ?? target.note
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(target.name).type(.body, .medium).foregroundStyle(.fg)
                if let note { Text(note).type(.caption).foregroundStyle(.fgMuted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(isOn: Binding { going.contains { $0.id == target.id } } set: { picked[target.id] = $0 }) { EmptyView() }
                .toggleStyle(.design).disabled(blocked != nil).accessibilityLabel(target.name)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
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

    /// Each environment is a switch of its own. One that does not start leaves those before it running, and is named.
    /// `asks`: its copy is a command that a person runs.
    private func begin(_ parts: [(id: UUID, part: SwitchPlan.Part)], asks: Bool) async {
        refused = nil
        working = targets
        let several = targets.count > 1
        for (id, one) in parts {
            if left.said { return }
            do {
                try await follow.begin(one.plan, of: id, pause: one.pause, copy: copy, token: token.said)
            } catch {
                let said = (several ? "\(one.name): " : "") + error.localizedDescription
                if left.said { toasts?.show(said, tone: .danger); return }
                withAnimation(.surface) {
                    refused = said
                    working = nil
                }
                // The records are others by now: they are read again.
                if (error as? APIError)?.status == 409 { await read(again: true) }
                return
            }
        }
        if left.said { return }
        if asks { waits() } else { dismiss() }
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
