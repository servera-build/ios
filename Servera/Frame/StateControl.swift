import SwiftUI

/// How everything is, in a dot and a few words, at the end of the bar at every distance. It opens the
/// one list of what needs a person, or what makes "All fine" true (ADR 0101).
struct StateControl: View {
    @Environment(InstallationModel.self) private var model
    @Environment(\.isWide) private var wide
    @Environment(\.isTight) private var tight
    @Environment(Route.self) private var route

    private static let height = max(36, Size.target)

    private var known: Bool { model.needs != nil || model.needsUnanswered }

    var body: some View {
        let word = model.state, trouble = word.tone == .danger || word.tone == .warning
        Button { route.showingState = true } label: {
            HStack(spacing: 8) {
                Dot(known ? word.tone : .neutral, busy: !known)
                if wide, !tight {
                    // Until it is known, the room its word will take, so that nothing beside it moves.
                    Text(known ? word.label : "All fine").contentTransition(.numericText()).opacity(known ? 1 : 0)
                } else if trouble, let count = model.needs?.count {
                    // Where there is little room the dot says that all is well; a number says how many need someone.
                    Text(verbatim: "\(count)").contentTransition(.numericText())
                } else if model.needsUnanswered {
                    // That nobody can say has its words everywhere.
                    Text(word.label)
                }
            }
            .type(.body, .medium)
            .monospacedDigit()
            .foregroundStyle(trouble || route.showingState ? .fg : .fgMuted)
            .padding(.horizontal, wide && !tight ? 12 : 10)
            .frame(minWidth: Self.height)
            .frame(height: Self.height)
            .background { if route.showingState, wide { Capsule().fill(.surface2) } }
            .padding(.vertical, (Size.target - Self.height) / 2)
            .fixedSize()
        }
        .buttonStyle(QuietRound())
        .disabled(wide && route.covered)
        .animation(.surface, value: word)
        .animation(.surface, value: known)
        .accessibilityLabel(known ? "\(word.label). Show the list" : "Checking how things are")
        .accessibilityIdentifier("state")
        .onChange(of: route.showingState) { if route.showingState { Task { await model.loadNeeds() } } }
    }
}

/// The list, hung under its control over a laptop's page.
struct StateLayer: View {
    @Environment(Route.self) private var route
    /// The person stands after it in the bar.
    private static let after: CGFloat = Size.target > 40 ? 56 : 44
    /// A Mac's window keeps its bar clear by itself.
    #if os(macOS)
    private static let under: CGFloat = 4
    #else
    private static let under: CGFloat = Size.bar - 2
    #endif

    var body: some View {
        FloatLayer(alignment: .topTrailing, inset: EdgeInsets(top: Self.under, leading: 12, bottom: 12, trailing: Self.after)) { route.showingState = false } content: {
            UpTo(height: 560) { ScrollView { StateList { route.showingState = false } }.scrollBounceBehavior(.basedOnSize).modifier(GoesOn()) }
                .frame(width: 460)
        }
    }
}

/// As high as what is in it, up to a height it then scrolls in.
struct UpTo: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: size.width, height: min(size.height, height, proposal.height ?? height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// A list longer than its room fades at the foot, until its end is in sight.
private struct GoesOn: ViewModifier {
    @State private var more = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY < $0.contentSize.height - 8 } action: { more = $1 }
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(more ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 36)
                }
                .ignoresSafeArea()
                .animation(.press, value: more)
            }
    }
}

/// The list as a phone's sheet, as tall as what is in it.
struct StateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 240

    var body: some View {
        ScrollView {
            StateList { dismiss() }
                .padding(.top, 20)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .modifier(GoesOn())
        #if os(iOS)
        .presentationDetents([.height(min(height, 640))])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Corner.dialog)
        #endif
        .presentationBackground { Rectangle().fill(.surface).environment(\.ground, .over) }
        .onOver()
        .modifier(ToastLayer())
    }
}

/// What needs someone, each row the way to where it is mended; when nothing does, what was checked and
/// at most one thing worth doing.
struct StateList: View {
    let leave: () -> Void
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    /// What was put aside is not answered with the next one at once: that waits for another day.
    @State private var aside = false
    /// The row the arrows went to.
    @State private var chosen: String?
    @FocusState private var focused: Bool
    @Environment(\.isWide) private var wide

    var body: some View {
        Group {
            if let failure = model.needsFailure {
                HStack(spacing: 16) {
                    Text(failure.text).type(.body).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if !failure.offline { WorkButton("Try Again", .secondary, .small) { await model.loadNeeds() } }
                }
                .frame(minHeight: 40)
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
            } else if let list = model.needs {
                VStack(alignment: .leading, spacing: 0) {
                    if list.state == "needs" {
                        ForEach(troubles(list)) { NeedRow(need: $0, quiet: quiet($0), chosen: chosen == $0.id, open: open) }
                    } else {
                        facts(list)
                        if let idea = idea(list) {
                            Hairline().padding(.bottom, 6)
                            NeedRow(need: idea, quiet: place(idea) ?? "", chosen: chosen == idea.id, open: open, later: idea.snoozable ? { later(idea) } : nil)
                        }
                    }
                }
            } else {
                Text("Checking…").type(.body).foregroundStyle(.fgMuted).padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusable(wide)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.downArrow) { step(1) }
        .onKeyPress(.upArrow) { step(-1) }
        .onKeyPress(.return) {
            guard let need = rows.first(where: { $0.id == chosen }) else { return .ignored }
            open(need)
            return .handled
        }
        .onAppear { focused = wide }
    }

    /// The rows that lead somewhere, as they stand.
    private var rows: [NeedsList.Need] {
        guard let list = model.needs, !model.needsUnanswered else { return [] }
        return list.state == "needs" ? troubles(list) : [idea(list)].compactMap(\.self)
    }

    private func step(_ by: Int) -> KeyPress.Result {
        let rows = rows
        guard !rows.isEmpty else { return .ignored }
        let at = rows.firstIndex { $0.id == chosen } ?? (by > 0 ? -1 : rows.count)
        chosen = rows[min(max(at + by, 0), rows.count - 1)].id
        return .handled
    }

    /// At most one thing worth doing.
    private func idea(_ list: NeedsList) -> NeedsList.Need? {
        aside || list.state != "fine" ? nil : list.rows.first { $0.rank == "idea" }
    }

    /// What is broken before what waits, and in a project its own before the others.
    private func troubles(_ list: NeedsList) -> [NeedsList.Need] {
        let project = route.place.project
        return ["broken", "waiting"].flatMap { rank in
            let rows = list.rows.filter { $0.rank == rank }
            return rows.filter { $0.projectId == project && project != nil } + rows.filter { $0.projectId != project || project == nil }
        }
    }

    /// Why, and what it is in, on one quiet line; the open project need not be named.
    private func quiet(_ need: NeedsList.Need) -> String {
        let detail = need.detail.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }
        return [detail, place(need)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\u{A0}· ")
    }

    private func place(_ need: NeedsList.Need) -> String? {
        let own = need.projectId != nil && need.projectId == route.place.project
        return own ? need.where?.components(separatedBy: " · ").dropFirst().joined(separator: " · ") : need.where
    }

    /// What makes "All fine" true. How much traffic there is does not, unless that cannot be told.
    private func facts(_ list: NeedsList) -> some View {
        let facts = list.facts.filter { $0.id != "requests" || !$0.fresh }
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(facts) { fact in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Mark(fresh: fact.fresh)
                    // One that is too old proves nothing: it says when it was last seen.
                    Text(fact.fresh ? fact.text : "\(fact.text), last seen \(Format.ago(fact.at))").type(.body)
                        .foregroundStyle(fact.fresh ? .fg : .fgMuted).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if facts.isEmpty { Text(list.state == "fine" ? "Nothing runs here yet" : "Nothing was checked yet").type(.body).foregroundStyle(.fgMuted) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private struct Mark: View {
        let fresh: Bool
        var body: some View {
            Group { if fresh { DrawnCheck(size: 16).foregroundStyle(.success) } else { Dot(.neutral) } }
                .frame(width: 16)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
        }
    }

    private func open(_ need: NeedsList.Need) {
        leave()
        guard let url = URL(string: need.action.url), let place = Place(address: url) else { return }
        route.follow(place)
    }

    private func later(_ need: NeedsList.Need) {
        Task {
            do {
                try await model.snooze(need)
                withAnimation(.panel) { aside = true }
            } catch { toasts.fail(error) }
        }
    }
}

/// One sentence and why, all of it the way to where it is mended. What is only worth doing stays as calm
/// as the facts above it: one line.
private struct NeedRow: View {
    let need: NeedsList.Need
    let quiet: String
    let chosen: Bool
    let open: (NeedsList.Need) -> Void
    var later: (() -> Void)?
    @State private var hovered = false
    @Environment(\.dynamicTypeSize) private var size

    init(need: NeedsList.Need, quiet: String, chosen: Bool, open: @escaping (NeedsList.Need) -> Void, later: (() -> Void)? = nil) {
        (self.need, self.quiet, self.chosen, self.open, self.later) = (need, quiet, chosen, open, later)
    }

    private var idea: Bool { need.rank == "idea" }

    var body: some View {
        Button { open(need) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Dot(need.rank == "broken" ? .danger : .warning).opacity(idea ? 0 : 1)
                    .frame(width: 16)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        title.layoutPriority(1)
                        Spacer(minLength: 0)
                        if later != nil {
                            // Its room; the button itself lies over the row's.
                            aside.hidden()
                        } else if !size.isAccessibilitySize {
                            since
                        }
                    }
                    if !idea, !quiet.isEmpty { Text(quiet).type(.caption).foregroundStyle(.fgMuted) }
                    // Beside large words there is no room for it.
                    if size.isAccessibilitySize, later == nil { since }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(NeedPress(hovered: hovered || chosen))
        .help(idea ? need.detail ?? "" : "")
        .overlay(alignment: .topTrailing) {
            if let later {
                Button(action: later) { aside.padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 12).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .help("Hides this for 30 days")
            }
        }
        .onHover { hovered = $0 }
    }

    @ViewBuilder
    private var title: some View {
        if idea {
            Text("\(Text(need.says).foregroundStyle(.fg))\(Text(verbatim: quiet.isEmpty ? "" : "  \(quiet)").foregroundStyle(.fgSubtle))").type(.body)
        } else {
            Text(need.says).type(.body, .medium).foregroundStyle(.fg)
        }
    }

    @ViewBuilder
    private var since: some View {
        if let since = need.since { Text(Format.ago(since)).type(.caption).monospacedDigit().foregroundStyle(.fgSubtle).lineLimit(1).fixedSize() }
    }

    private var aside: some View { Text("Not Now").type(.body).foregroundStyle(.fgSubtle).lineLimit(1).fixedSize() }

    private struct NeedPress: ButtonStyle {
        let hovered: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background { if hovered || configuration.isPressed { RoundedRectangle(cornerRadius: Corner.menu, style: .continuous).fill(.surface2) } }
                .animation(.press, value: hovered)
        }
    }
}
