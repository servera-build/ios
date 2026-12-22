import SwiftUI

/// On a Postgres database whose tables disappeared: one line that says so, with the way back
/// (ADR 0107). First they are opened in a copy, then brought back from it.
struct LostTables: View {
    let project: ProjectModel
    let item: CanvasService

    var body: some View {
        let open = project.losses.all.open(in: item.id), failure = project.losses.failure
        if failure != nil || !open.isEmpty {
            Pane {
                if let failure { UnreadRow("Whether tables are missing", failure) { await project.losses.load(project) } }
                ForEach(open) { LossRow(project: project, loss: $0) }
            }
        }
    }
}

/// One loss, on the database's page and, without its dot, on the copy's.
struct LossRow: View {
    let project: ProjectModel
    let loss: DataLoss
    var onCopy = false
    @State private var asking = false
    @State private var dismissing = false
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let words = LossWords(loss, now: project.losses.now, elsewhere: onCopy)
        let button = words.step != nil && session.isWorkspaceAdmin, menu = !onCopy && !words.busy && session.canDeploy
        Group {
            // Too much to say beside a button on a phone: it goes under the words, in line with them. Very
            // large type has no room for the menu either.
            if button ? !wide || size.isAccessibilitySize : menu && size.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    line(words) { EmptyView() }
                    HStack(spacing: 16) {
                        if button { next(words) }
                        Spacer(minLength: 0)
                        if menu { more }
                    }
                    .padding(.leading, onCopy ? 0 : 24)
                }
            } else {
                line(words) {
                    if button { next(words) }
                    if menu { more }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
        .accessibilityElement(children: .contain)
        .dialog(isPresented: $asking, size: .small) { BringBackDialog(project: project, loss: loss) { try await act("bring-back") } }
    }

    private func line(_ words: LossWords, @ViewBuilder end: () -> some View) -> some View {
        // Very large type makes a tall row: the dot stays at its first line.
        HStack(alignment: size.isAccessibilitySize ? .firstTextBaseline : .center, spacing: 16) {
            if !onCopy { Dot(words.busy ? .warning : .danger).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 13 } }
            VStack(alignment: .leading, spacing: 2) {
                Text(title(words)).accessibilityLabel(words.title).type(.body, .medium).foregroundStyle(.fg)
                // On the copy, what is so is plain.
                if !onCopy || words.busy || words.failed {
                    if !words.note.isEmpty { Text(words.note).type(.caption).foregroundStyle(words.failed ? .danger : .fgMuted) }
                    if let problem = words.problem { Text(problem).type(.caption).foregroundStyle(.warning) }
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            end()
        }
    }

    private func title(_ words: LossWords) -> String {
        #if os(iOS)
        words.title.breaking
        #else
        words.title
        #endif
    }

    @ViewBuilder
    private func next(_ words: LossWords) -> some View {
        let title = words.step == .back ? "Bring \(loss.them) Back…" : "Open \(loss.them) Again"
        if words.busy {
            AtWork(title: title, scale: .small)
        } else if words.step == .back {
            Button(title) { asking = true }.buttonStyle(.pill(.secondary, .small))
        } else {
            WorkButton(title, .secondary, .small) { try await act("reopen") }
        }
    }

    private var more: some View {
        RowMenu("More for \(loss.title)") {
            if loss.copy?.state == "ready", let copy = loss.copy?.serviceId { Button("Open the Copy") { route.open(service: copy) } }
            Button("Not a Loss", action: dismiss).disabled(dismissing)
        }
    }

    private func dismiss() {
        guard !dismissing else { return }
        dismissing = true
        Task {
            defer { dismissing = false }
            do {
                try await act("dismiss")
                let undo = session.isWorkspaceAdmin && loss.copy == nil
                toasts.show("Not a loss. \(loss.title)", tone: .neutral, action: undo ? "Open \(loss.them) Again" : nil) {
                    Task { do { try await act("reopen") } catch { toasts.fail(error) } }
                }
            } catch { toasts.fail(error) }
        }
    }

    /// The copy's name says its time as this row does. An installation that names it itself ignores it.
    private struct Asked: Encodable, Sendable { var name: String? }

    private func act(_ what: String) async throws {
        do {
            let asked = Asked(name: what == "reopen" ? Clocks.restoredName(loss.service, at: loss.happenedAt) : nil)
            let now: DataLoss = try await project.client.call("POST", "/losses/\(loss.id.uuidString)/\(what)", body: asked)
            withAnimation(.surface) { project.losses.put(now) }
            Task { await model.loadNeeds() }
        } catch {
            // What the row says may be from before.
            Task { await project.losses.load(project) }
            throw error
        }
    }
}

/// A button whose work goes on at the server: as it looks while it works.
private struct AtWork: View {
    let title: String
    var kind: PillStyle.Kind = .secondary
    var scale: PillStyle.Scale = .regular
    @Environment(\.fillsActions) private var fills

    var body: some View {
        Button {} label: { HStack(spacing: scale == .small ? 6 : 8) { Spinner(size: 14); Text(title) } }
            .buttonStyle(.pill(kind, fills ? .tall : scale, fill: fills))
            .environment(\.isWorking, true)
            .disabled(true)
    }
}

/// What bringing them back would do, read from both databases, before it is done.
private struct BringBackDialog: View {
    let project: ProjectModel
    let loss: DataLoss
    let bring: () async throws -> Void
    @State private var plan: BackPlan?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss
    private static let most = 5

    var body: some View {
        let left = plan?.tables.filter { $0.action == "skip" } ?? []
        let action = "Bring \(loss.them) Back"
        DialogFrame(loss.one ? "Bring It Back into \(loss.service)?" : "Bring the Tables Back into \(loss.service)?",
                    text: failure ?? plan?.words(loss.service) ?? "Looking at both databases…") {
            if let plan, !left.isEmpty {
                Pane {
                    ForEach(left.prefix(Self.most)) { LeftAlone(name: plan.name($0), why: $0.why) }
                    if left.count > Self.most { Row("\(left.count - Self.most) more", value: "Left alone") }
                }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            if plan == nil, failure == nil {
                AtWork(title: action, kind: .primary)
            } else if failure != nil || plan?.problem != nil {
                WorkButton("Look Again", .primary) { await look() }.keyboardShortcut(.defaultAction)
            } else {
                WorkButton(action, .primary) {
                    try await owner(loss.one ? "Bring it back into \(loss.service)" : "Bring the tables back into \(loss.service)")
                    try await bring()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .animation(.panel, value: plan)
        .task { await look() }
    }

    private func look() async {
        do {
            plan = try await project.client.get("/losses/\(loss.id.uuidString)/bring-back")
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { (plan, failure) = (nil, (error as? APIError)?.message.map(BackupReason.sentence) ?? error.said) }
    }
}

/// A table that stays as it is. Its name is read to its end: another one may begin the same way.
private struct LeftAlone: View {
    let name: String
    let why: String?
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let under = !wide || size.isAccessibilitySize
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name.breaking).type(.body, .medium).foregroundStyle(.fg).accessibilityLabel(name)
                if under { value }
                if let why { Text(why).type(.caption).foregroundStyle(.fgMuted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if !under { value.fixedSize() }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
        .accessibilityElement(children: .combine)
    }

    private var value: some View { Text("Left alone").type(.body).foregroundStyle(.fgMuted) }
}

/// Follows what became of lost tables while the page of a database is in view, and says once how what was
/// watched ended: its row changes, or leaves without a word. The copy's own page shows it by itself.
struct WatchesLosses: ViewModifier {
    let project: ProjectModel
    let item: CanvasService
    /// What was so before the page came into view is no news.
    @State private var watched = false
    /// The note that offers to delete the copy, for as long as this page is there to ask.
    @State private var offered: UUID?
    @Environment(LiveChanges.self) private var live: LiveChanges?
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts

    private var looks: Bool { item.service.database?.engine == "postgres" }

    func body(content: Content) -> some View {
        content.task(id: "\(looks) \(project.environmentID?.uuidString ?? "") \(project.losses.busy)") {
            guard looks else { return }
            while !Task.isCancelled {
                await project.losses.load(project) { before, now in
                    if watched { tell(before, now) }
                    watched = true
                }
                if project.losses.busy { try? await Task.sleep(for: .seconds(2)) } else { await LiveChanges.wait(live, seconds: 15, project: project.id) }
            }
        }
        .onDisappear { if let offered { toasts.remove(offered) } }
    }

    private func tell(_ before: [DataLoss], _ now: [DataLoss]) {
        for l in now where l.serviceId == item.id {
            guard let was = before.first(where: { $0.id == l.id }) else { continue }
            let copy = l.copy?.serviceId
            if was.copy?.state == "preparing", l.copy?.state == "ready", let copy {
                Task { await project.loadServices() }
                toasts.show(l.one ? "It is open again in a copy" : "The tables are open again in a copy", news: true, action: "Open the Copy") { route.open(service: copy) }
            }
            if was.bringBack?.state == "running", l.bringBack?.state == "done" {
                let detail = l.bringBack?.detail ?? ""
                let done = session.isWorkspaceAdmin ? copy : nil
                let note = toasts.show(l.backIn + (detail.isEmpty ? "" : ". \(detail)"), stays: true, news: true, action: done == nil ? nil : "Delete the Copy…") {
                    if let done { route.asking = ServiceQuestion(kind: .delete, project: project.id, service: done) }
                }
                offered = note
                Task { try? await Task.sleep(for: .seconds(20)); toasts.remove(note) }
            }
        }
    }
}
