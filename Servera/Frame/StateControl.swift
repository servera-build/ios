import SwiftUI

/// How everything is, in a dot and a few words, at the end of the bar at every distance. It opens the
/// one list of what needs a person, or what makes "All fine" true (ADR 0101).
struct StateControl: View {
    /// The project in view: its rows come first.
    let project: UUID?
    @Environment(InstallationModel.self) private var model
    @Environment(\.isWide) private var wide
    @Environment(Route.self) private var route

    private var known: Bool { model.needs != nil || model.needsUnanswered }

    var body: some View {
        let word = model.state
        let calm = word.tone == .success || word.tone == .neutral
        Button { route.showingState = true } label: {
            HStack(spacing: 8) {
                Dot(known ? word.tone : .neutral)
                if known {
                    if wide {
                        Text(word.label).contentTransition(.numericText())
                    } else if !calm, let count = model.needs?.count {
                        // On a phone the dot says that all is well; a number says how many need someone.
                        Text(verbatim: "\(count)").contentTransition(.numericText())
                    }
                }
            }
            .type(.body, .medium)
            .monospacedDigit()
            .foregroundStyle(calm ? .fgMuted : .fg)
            .padding(.horizontal, wide ? 12 : 10)
            .frame(minWidth: 36)
            .frame(height: 36)
            .padding(.vertical, (Size.target - 36) / 2)
            .fixedSize()
        }
        .buttonStyle(QuietRound())
        .animation(.surface, value: word)
        .accessibilityLabel(known ? "\(word.label). Show the list" : "Checking how things are")
        .accessibilityIdentifier("state")
        .popover(isPresented: Bindable(route).showingState, arrowEdge: .bottom) {
            StateList(project: project) { route.showingState = false }
                .modifier(StateSurface())
        }
        .onChange(of: route.showingState) { if route.showingState { Task { await model.loadNeeds() } } }
    }
}

/// On a phone the list is a sheet as tall as what is in it; elsewhere it hangs from its control.
private struct StateSurface: ViewModifier {
    @Environment(\.isWide) private var wide
    @State private var height: CGFloat = 320

    func body(content: Content) -> some View {
        #if os(macOS)
        content.frame(width: 440).frame(maxHeight: 560).onOver()
        #else
        if wide {
            content.frame(width: 440).frame(maxHeight: 560).onOver()
        } else {
            ScrollView { content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 } }
                .scrollBounceBehavior(.basedOnSize)
                .presentationCompactAdaptation(.sheet)
                .presentationDetents([.height(min(height + 12, 640)), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(Corner.dialog)
                .presentationBackground { Rectangle().fill(.surface).environment(\.ground, .over) }
                .onOver()
        }
        #endif
    }
}

struct StateList: View {
    let project: UUID?
    let leave: () -> Void
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        if let list = model.needs, !model.needsUnanswered {
            VStack(alignment: .leading, spacing: 0) {
                scrolling {
                    VStack(alignment: .leading, spacing: 0) {
                        if list.state != "needs" { facts(list) }
                        ForEach(groups(list), id: \.rank) { group in
                            if group.rank != groups(list).first?.rank || list.state != "needs" { Hairline() }
                            NeedGroup(rank: group.rank, rows: group.rows, open: open)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, wide ? 0 : 8)
                }
                if let at = list.checkedAt {
                    Hairline()
                    Text("Checked \(Format.ago(at))").type(.caption).monospacedDigit().foregroundStyle(.fgSubtle).padding(.horizontal, 20).padding(.vertical, 10)
                }
            }
        } else {
            VStack(spacing: 16) {
                VStack(spacing: 4) {
                    Text(model.state.label).type(.lead, .semibold).foregroundStyle(.fg)
                    Text("Servera did not answer. Your apps may be fine; this page cannot tell.").type(.body).foregroundStyle(.fgMuted)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                WorkButton("Try Again", .secondary, .small) { await model.loadNeeds() }
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    /// The sheet of a phone scrolls as a whole; a popover keeps its foot in place.
    @ViewBuilder
    private func scrolling(@ViewBuilder _ content: () -> some View) -> some View {
        if wide { ScrollView { content() }.scrollBounceBehavior(.basedOnSize).fixedSize(horizontal: false, vertical: true) } else { content() }
    }

    /// Broken first, then what waits, then ideas; within each the project in view comes first.
    private func groups(_ list: NeedsList) -> [(rank: String, rows: [NeedsList.Need])] {
        ["broken", "waiting", "idea"].compactMap { rank in
            let rows = list.rows.filter { $0.rank == rank }
            guard !rows.isEmpty else { return nil }
            return (rank, rows.filter { $0.projectId == project && project != nil } + rows.filter { $0.projectId != project || project == nil })
        }
    }

    /// What makes "All fine" true, each with when it was last seen when that was too long ago.
    private func facts(_ list: NeedsList) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(list.word.label).type(.title, .semibold).foregroundStyle(.fg).padding(.bottom, 2)
            ForEach(list.facts) { fact in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Group {
                        if fact.fresh { DrawnCheck(size: 16).foregroundStyle(.success) } else { Dot(.neutral).frame(width: 16) }
                    }
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                    Text(fact.fresh ? fact.text : "\(fact.text) · last seen \(Format.ago(fact.at))").type(.body)
                        .foregroundStyle(fact.fresh ? .fg : .fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private func open(_ need: NeedsList.Need) {
        leave()
        guard let url = URL(string: need.action.url), let place = Place(address: url) else { return }
        route.go(to: place)
    }
}

private struct NeedGroup: View {
    let rank: String
    let rows: [NeedsList.Need]
    let open: (NeedsList.Need) -> Void
    /// Ideas after the first three wait behind a row: what needs someone is what the list is for.
    @State private var all = false
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let shown = rank == "idea" && !all ? Array(rows.prefix(3)) : rows
        VStack(alignment: .leading, spacing: 0) {
            Text(Words.rank(rank).label).type(.caption, .medium).foregroundStyle(.fgSubtle).padding(.top, 16).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(shown) { need in
                if need.id != shown.first?.id { Hairline() }
                HStack(alignment: .top, spacing: 12) {
                    Dot(rank == "broken" ? .danger : rank == "waiting" ? .warning : .neutral).padding(.top, 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(need.title).type(.body, .medium).foregroundStyle(.fg)
                        if let detail = need.detail { Text(detail).type(.body).foregroundStyle(.fgMuted) }
                        if let foot = foot(need) { Text(foot).type(.caption).monospacedDigit().foregroundStyle(.fgSubtle) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 4) {
                        Button(need.action.label) { open(need) }.buttonStyle(.pill(.secondary, .small))
                        if need.snoozable {
                            Button("Not Now") { Task { do { try await model.snooze(need) } catch { toasts.fail(error) } } }
                                .buttonStyle(.plain).type(.caption).foregroundStyle(.fgSubtle).padding(.trailing, 14)
                        }
                    }
                }
                .padding(.vertical, 12)
            }
            if rows.count > shown.count {
                Button("Show \(rows.count - shown.count) More") { withAnimation(.panel) { all = true } }
                    .buttonStyle(.plain).type(.caption, .medium).foregroundStyle(.fgMuted).padding(.vertical, 8).padding(.bottom, 4)
            }
        }
    }

    private func foot(_ need: NeedsList.Need) -> String? {
        let parts = [need.where, rank == "idea" ? nil : need.since.map { Format.ago($0) }].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
