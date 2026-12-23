import SwiftUI

/// Who did what, and when, for the workspace's owners and admins. The installation's administrator
/// reads its own entries (sign-ins, servers, updates) with them.
struct ActivityPane: View {
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @State private var narrowed = Narrowed()
    /// What the entries in view were asked for.
    @State private var shown = Narrowed()
    @State private var entries: [LogEntry]?
    @State private var people: [LogActor] = []
    @State private var next: String?
    @State private var failure: String?
    @State private var narrowing = false
    @State private var older = false
    /// Why the older ones could not be read.
    @State private var unread: String?
    @State private var open: LogEntry?

    fileprivate struct Narrowed: Hashable { var who: UUID?; var kind: String? }
    /// What a list of entries depends on.
    private struct Asked: Hashable { let narrowed: Narrowed; let by: UUID? }
    private struct Day { let label: String; var entries: [LogEntry] }

    private var kinds: [LogKind] { LogKind.all.filter { session.isAdmin || !$0.installation } }

    private var days: [Day] {
        (entries ?? []).reduce(into: []) { days, entry in
            let label = Format.dayLabel(entry.at)
            if days.last?.label != label { days.append(Day(label: label, entries: [])) }
            days[days.count - 1].entries.append(entry)
        }
    }

    var body: some View {
        Group {
            if session.user == nil {
                UnknownPerson()
            } else if !session.isWorkspaceAdmin, !session.isAdmin {
                EmptyState("Only administrators can open this") {}
            } else if entries != nil {
                log
            } else if let failure {
                PageError(failure, retry: load)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Skeleton(width: 56, height: 12).frame(height: Size.smallButton).padding(.horizontal, 4)
                    SkeletonRows(8, marks: true)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            // In the line of the page's name; a phone has that in its bar, and the filter beside the first day.
            if wide, let entries, !entries.isEmpty || narrowed != Narrowed() {
                filter.frame(height: Size.target).offset(y: -16 - (max(Size.button, Size.target) + Size.target) / 2)
            }
        }
        .task(id: Asked(narrowed: narrowed, by: session.user?.id)) { await load() }
        .readsAgain(load)
        .dialog(item: $open) { EntryDialog(entry: $0) }
    }

    @ViewBuilder
    private var log: some View {
        let days = days
        // Where one person did everything, who it was says nothing.
        let several = Set((entries ?? []).map(\.actor.whose)).count > 1
        if days.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if narrowed != Narrowed(), !wide { head("") }
                Pane {
                    if narrowed == Narrowed() { EmptyRow("Nothing has been changed yet") } else {
                        EmptyRow("Nothing like that has happened") { Button("Show Everything") { narrowed = Narrowed() }.buttonStyle(.pill(.secondary, .small)) }
                    }
                }
            }
        } else {
            Groups {
                ForEach(days, id: \.label) { day in
                    VStack(alignment: .leading, spacing: 10) {
                        head(day.label, filtered: day.label == days.first?.label)
                        Pane {
                            ForEach(day.entries) { entry in LogRow(entry: entry, names: several) { open = entry } }
                            if next != nil, day.label == days.last?.label {
                                if let unread { UnreadRow("Older entries", unread) { await more() } } else {
                                    ListAction("Show Older", .chevronDown, width: 32) { Task { await more() } }.disabled(older)
                                }
                            }
                        }
                    }
                }
            }
            .opacity(narrowing ? 0.6 : 1)
            .animation(.surface, value: narrowing)
        }
    }

    /// A day, quieter than a heading: the log has one after the other. The first has the filter.
    private func head(_ day: String, filtered: Bool = true) -> some View {
        HStack(spacing: 12) {
            Text(day).type(.body, .medium).foregroundStyle(.fgMuted).accessibilityAddTraits(.isHeader).fixedSize()
            Spacer(minLength: 0)
            if filtered, !wide { filter }
        }
        .frame(minHeight: Size.smallButton)
        .padding(.horizontal, 4)
    }

    private var filter: some View { ActivityFilter(narrowed: $narrowed, people: people, kinds: kinds) }

    private func page(_ before: String?) async throws -> ActivityPage {
        guard let workspace = session.workspace else { throw CancellationError() }
        var query = ["category": kinds.first { $0.id == narrowed.kind }?.actions ?? "", "actor": narrowed.who?.uuidString.lowercased() ?? "", "before": before ?? ""]
        if session.isAdmin { query["installation"] = "true" }
        return try await session.client.get("/workspaces/\(workspace.id.uuidString)/audit-log", query: query.filter { !$0.value.isEmpty })
    }

    private func load() async {
        guard session.isWorkspaceAdmin || session.isAdmin else { return }
        let asked = narrowed
        narrowing = entries != nil && asked != shown
        defer { narrowing = false }
        do {
            let first = try await page(nil)
            // Older ones that were asked for stay when there is only something newer.
            if asked == shown, let had = entries, let last = first.entries.last, let from = had.firstIndex(where: { $0.id == last.id }), had.count > from + 1 {
                entries = first.entries + had[(from + 1)...]
            } else {
                entries = first.entries
                next = first.next.flatMap { $0.isEmpty ? nil : $0 }
            }
            people = first.actors ?? []
            shown = asked
            failure = nil
            unread = nil
        } catch {
            if Task.isCancelled { return }
            if entries == nil { failure = Unread.why(error) } else if asked != shown {
                toasts.fail(error)
                narrowed = shown
            }
        }
    }

    private func more() async {
        guard !older, let before = next else { return }
        older = true
        defer { older = false }
        do {
            let page = try await page(before)
            entries = (entries ?? []) + page.entries
            next = page.next.flatMap { $0.isEmpty ? nil : $0 }
            unread = nil
        } catch { if !Task.isCancelled { unread = Unread.why(error) } }
    }
}

/// The log by person and by kind. While it is narrowed, the button says to what.
private struct ActivityFilter: View {
    @Binding var narrowed: ActivityPane.Narrowed
    let people: [LogActor]
    let kinds: [LogKind]

    var body: some View {
        let says = [people.first { $0.id == narrowed.who && narrowed.who != nil }?.person, kinds.first { $0.id == narrowed.kind }?.label].compactMap { $0 }.joined(separator: " · ")
        Menu {
            Picker("Who", selection: $narrowed.who) {
                Text("Everyone").tag(UUID?.none)
                ForEach(people.filter { $0.id != nil }, id: \.id) { Text($0.person).tag($0.id) }
            }
            .pickerStyle(.menu)
            Picker("What", selection: $narrowed.kind) {
                Text("Everything").tag(String?.none)
                ForEach(kinds) { Text($0.label).tag(String?.some($0.id)) }
            }
            .pickerStyle(.menu)
            if !says.isEmpty {
                Divider()
                Button("Clear") { narrowed = .init() }
            }
        } label: {
            Text(says.isEmpty ? "Filter" : says).lineLimit(1)
        }
        .menuStyle(.button)
        .toggleStyle(.automatic)
        .menuIndicator(.hidden)
        .buttonStyle(.pill(says.isEmpty ? .ghost : .secondary, .small))
        .padding(.trailing, says.isEmpty ? -8 : 0)
        .accessibilityLabel(says.isEmpty ? "Filter" : "Filter, \(says)")
    }
}

/// Who, what, when. A long one wraps: what happened is never cut.
private struct LogRow: View {
    let entry: LogEntry
    /// Several people are in the list.
    let names: Bool
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        // The largest letters leave no room beside the words: the time goes under them.
        let under = type.isAccessibilitySize
        Button(action: open) {
            HStack(spacing: 16) {
                if names { ActorMark(actor: entry.actor) }
                VStack(alignment: .leading, spacing: 2) {
                    ((names ? Text(entry.who).font(.step(.body, .medium)) + Text(" \(LogWords.sentence(entry))") : Text(LogWords.alone(entry)))
                        + Text(inProject).foregroundStyle(.fgMuted))
                        .font(.step(.body)).foregroundStyle(.fg).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if under { time }
                }
                if !under { time }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: Size.row)
            .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
    }

    private var time: some View {
        Text(Format.time(entry.at, seconds: false)).type(.body).monospacedDigit().foregroundStyle(.fgMuted).fixedSize()
    }

    private var inProject: String {
        guard let project = entry.project, !project.isEmpty, !["project", "approval"].contains(entry.targetKind) else { return "" }
        return " in \(project)"
    }
}

/// Who did it at a glance: a person's picture, an agent's own mark, a key, or Servera's.
private struct ActorMark: View {
    let actor: LogActor

    var body: some View {
        Group {
            if actor.kind == "system" {
                Mark().frame(width: 22, height: 22).foregroundStyle(.fg)
            } else if actor.kind == "token" {
                if let agent = Agent.named("\(actor.agent ?? "") \(actor.token ?? "")") { AgentMark(id: agent.id, size: 24) } else { Icon(.keyRound, size: 20).foregroundStyle(.fgMuted) }
            } else {
                PersonPicture(name: actor.person, address: actor.avatar)
            }
        }
        .frame(width: 32)
        .accessibilityHidden(true)
    }
}

/// One entry in full: what its line has no room for.
private struct EntryDialog: View {
    let entry: LogEntry

    var body: some View {
        let (facts, more) = LogWords.details(entry)
        let by = [entry.actor.name, entry.actor.email].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        DialogFrame("\(entry.who) \(LogWords.sentence(entry))") {
            VStack(alignment: .leading, spacing: 20) {
                FactList([("When", Format.dateTime(entry.at)), ("Who", by), (entry.actor.kind == "device" ? "In the app on" : "With", entry.actor.token ?? ""),
                          ("Agent", entry.actor.agent.flatMap { entry.actor.token?.contains($0) == true ? nil : $0 } ?? ""), ("Project", entry.project ?? "")] + facts)
                if let more { CodeBlock(more, .json, title: "As stored") }
            }
        }
    }
}
