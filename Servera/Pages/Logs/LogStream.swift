import SwiftUI

/// What is above the lines: what else can be shown, the search, and the rest at the end. On a phone
/// the first has a row of its own.
struct LogToolbar<Lead: View, Search: View, Trail: View>: View {
    @ViewBuilder var lead: Lead
    @ViewBuilder var search: Search
    @ViewBuilder var trail: Trail
    @Environment(\.isWide) private var wide
    /// Someone writes in the search.
    @State private var writing = false

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 8) {
                    lead.padding(.trailing, Lead.self == EmptyView.self ? 0 : 4)
                    search.frame(maxWidth: .infinity, alignment: .leading)
                    trail
                }
                .padding(.horizontal, 20)
                .frame(minHeight: 60)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    lead
                    SearchRow(alone: writing) {
                        search
                        HStack(spacing: 8) { trail }.opacity(writing ? 0 : 1).allowsHitTesting(!writing).accessibilityHidden(writing)
                    }
                    .onPreferenceChange(LogSearchField.Writing.self) { on in withAnimation(.surface) { writing = on } }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
            }
        }
        // As the bars of the system do, controls of one height stop growing where they would no longer fit.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        // What the search suggests lies over the bars and the lines.
        .zIndex(2)
    }
}

/// On a phone the search has all of the row while someone writes, and never less than it can be read
/// in: what stands beside it goes under it then.
private struct SearchRow: Layout {
    let alone: Bool
    private static let least: CGFloat = 144

    private func shares(_ width: CGFloat, _ subviews: Subviews) -> Bool { alone || width - subviews[1].sizeThatFits(.unspecified).width - 8 >= Self.least }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 353, height: 0)).width
        let (a, b) = (subviews[0].sizeThatFits(.init(width: width, height: nil)).height, subviews[1].sizeThatFits(.unspecified).height)
        return CGSize(width: width, height: shares(width, subviews) ? max(a, b) : a + 8 + b)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let trail = subviews[1].sizeThatFits(.unspecified), one = shares(bounds.width, subviews)
        let search = subviews[0].sizeThatFits(.init(width: bounds.width, height: nil)).height
        subviews[0].place(at: bounds.origin, proposal: .init(width: one && !alone ? bounds.width - trail.width - 8 : bounds.width, height: search))
        subviews[1].place(at: CGPoint(x: one ? bounds.maxX - trail.width : bounds.minX, y: one ? bounds.minY : bounds.minY + search + 8), proposal: .unspecified)
    }
}

/// The rest of what can be done with the lines.
struct LogMenu<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Menu { content } label: { Icon(.ellipsis).foregroundStyle(.fg).frame(width: 36, height: 36) }
            .menuIndicator(.hidden)
            .menuStyle(.button).toggleStyle(.automatic)
            .buttonStyle(QuietRound(filled: true))
            .fixedSize()
            .accessibilityLabel("More")
            .accessibilityIdentifier("logs-more")
    }
}

/// The lines and the open one: beside each other, one over the other, or on a phone in a sheet.
struct LogPlaces<Head: View, Lines: View, Detail: View>: View {
    @Binding var open: Int?
    @ViewBuilder var head: Head
    /// Given whether the open line stands beside them.
    @ViewBuilder var list: (Bool) -> Lines
    @ViewBuilder var detail: (Int, Bool) -> Detail
    @State private var width: CGFloat = 0
    @Environment(\.isWide) private var wide
    @Environment(Route.self) private var route

    var body: some View {
        let beside = width >= 1000
        VStack(spacing: 0) {
            head
            HStack(alignment: .top, spacing: 0) {
                list(beside).frame(maxWidth: .infinity, maxHeight: .infinity)
                if wide, beside, let open {
                    detail(open, true)
                        .frame(width: min(560, max(380, width * 0.34)))
                        .onPane()
                        .padding(.trailing, 16)
                        .padding(.bottom, 16)
                        .transition(.opacity)
                }
            }
        }
        .overlay {
            if wide, !beside, let open {
                detail(open, false).padding(.top, 8)
                    // The lines go to the very edge, so what covers them does too.
                    .background { Rectangle().fill(.bg).ignoresSafeArea(edges: .bottom) }
                    .transition(.opacity)
            }
        }
        .animation(.surface, value: open == nil)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bg)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #if os(macOS)
        .background { if open != nil, !route.showingState { Color.clear.macKey(53, modifiers: []) { open = nil } } }
        #else
        .modifier(DetailSheet(open: $open, active: !wide, detail: detail))
        #endif
    }
}

#if os(iOS)
/// Half the screen first, so that the lines stay in sight and another one can be pressed.
private struct DetailSheet<Detail: View>: ViewModifier {
    @Binding var open: Int?
    let active: Bool
    @ViewBuilder var detail: (Int, Bool) -> Detail
    @State private var size = PresentationDetent.medium

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding { active && open != nil } set: { if !$0 { open = nil } }) {
            Group { if let open { detail(open, false) } }
                .padding(.top, 8)
                .presentationDetents([.medium, .large], selection: $size)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationContentInteraction(.scrolls)
                .presentationCornerRadius(Corner.dialog)
                .environment(\.ground, .over)
                .presentationBackground { Rectangle().fill(.surface).environment(\.ground, .over) }
                .modifier(ToastLayer())
        }
    }
}
#endif

/// Lines on their way.
struct LogShapes: View {
    /// On a phone each has words of its own above it.
    var stacks = false
    @State private var shown = false
    @Environment(\.isWide) private var wide

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<12, id: \.self) { i in
                let stacked = stacks && !wide
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 16))
                layout {
                    Skeleton(width: stacked ? 96 : 56, height: 10)
                    Skeleton(width: (wide ? 520 : stacked ? 260 : 180) * [0.75, 1, 0.5, 0.9][i % 4], height: 10)
                }
                .frame(height: stacked ? 48 : 24)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(shown ? 1 : 0)
        .task { try? await Task.sleep(for: .milliseconds(200)); withAnimation(.press) { shown = true } }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

/// Where someone is in the lines: a search, its span, the open line.
struct LogPlace: Hashable {
    var q = ""
    var span: LogSpan?
    var line: Int?
    /// A service's requests instead of its output: "http" for all of them, "5xx" for some.
    var requests: String?
    /// The open request, by its key.
    var request: String?
}

/// The lines of a project's environment, or of one of its services: a search, how much was written
/// when, and the lines themselves, as wide as the window. A line opens beside them.
struct LogStream<Lead: View>: View {
    let project: ProjectModel
    /// The one service it shows.
    var item: CanvasService?
    @Binding var place: LogPlace
    /// A step of its own, so that Back undoes it.
    var push: (LogPlace) -> Void
    @ViewBuilder var lead: Lead

    @State private var feed: LogFeed?
    /// The lines of the search before stay until the next ones are there.
    @State private var seen: LogFeed?
    @State private var bars: [LogSource.Bar]?
    @State private var fields: [String] = []
    @State private var downloads = false
    @State private var look = LogLook.shared
    @Environment(\.isWide) private var wide
    @Environment(\.scenePhase) private var phase
    @Environment(Route.self) private var route

    private struct Asked: Hashable { let q: String; let span: LogSpan?; let environment: UUID? }
    private struct Counted: Hashable { let feed: ObjectIdentifier?; let span: LogSpan?; let wide: Bool; let any: Bool; let asleep: Bool }

    private var source: LogSource { LogSource(client: project.client, project: project.id, environment: project.query, service: item?.id) }
    private var view: LogFeed? { feed?.status == .loading ? seen ?? feed : feed }
    private var services: [CanvasService] { (project.services ?? []).filter { $0.service.kind != "bucket" } }
    private var replicas: Bool { (item.map { [$0] } ?? services).contains { ($0.replicas?.count ?? 0) > 1 } }
    private var showsReplica: Bool { replicas && (item == nil ? look.replica : look.ownReplica) }

    private var columns: [LogView.Column] {
        let longest = max(4, services.map(\.service.name.count).max() ?? 0)
        return (item == nil && look.service ? [LogView.Column(id: "service", letters: min(longest, 20))] : []) + (showsReplica ? [LogView.Column(id: "replica", letters: 3)] : [])
    }

    var body: some View {
        LogPlaces(open: $place.line) {
            toolbar
            LogHistogram(bars: bars) { span in push(LogPlace(q: place.q, span: span)) }
                .opacity(view?.records.isEmpty == false ? 1 : 0)
                .padding(.horizontal, 20)
                .padding(.top, wide ? 20 : 14)
                .padding(.bottom, wide ? 16 : 4)
                .zIndex(1)
        } list: { _ in
            lines
        } detail: { id, beside in
            LineDetail(project: project, source: source, id: id, listed: message(id), replicas: replicas, beside: beside,
                       // One service without a search shows them right beside.
                       around: item == nil || !place.q.isEmpty || !beside,
                       open: { place.line = $0 }, narrow: { place.q = LogQuery.narrowed(place.q, by: $0) },
                       all: place.q.isEmpty && place.span == nil ? nil : { place.q = ""; place.span = nil }, close: { place.line = nil })
        }
        .onChange(of: Asked(q: place.q, span: place.span, environment: project.environmentID), initial: true) { before, now in
            guard now.environment != nil else { return }
            if before.environment != now.environment { seen = nil; bars = nil; fields = [] }
            // An open line stays in sight: another search begins where it is.
            feed = LogFeed(source, q: now.q, span: now.span, at: place.line)
        }
        .task(id: [feed.map { ObjectIdentifier($0).hashValue }, phase == .background ? 1 : 0]) { if phase != .background { await feed?.run() } }
        .onChange(of: feed?.status) { if let feed, feed.status == .ready { seen = feed } else if case .failed? = feed?.status { seen = nil; bars = nil } }
        .task(id: Counted(feed: view.map(ObjectIdentifier.init), span: view?.span, wide: wide, any: view?.records.isEmpty == false, asleep: phase == .background)) { await count() }
        .task(id: project.environmentID) { if item == nil { fields = (try? await source.fields()) ?? [] } }
        .dialog(isPresented: $downloads) {
            if let view { LogDownloadDialog(name: name, feed: view, total: bars?.reduce(0) { $0 + $1.total }) }
        }
    }

    /// The message a line is part of, as far as the list has it.
    private func message(_ id: Int) -> [LogRecord] {
        guard let view, let at = view.lines.firstIndex(where: { $0.id == id }), view.lines.count == view.records.count else { return [] }
        return view.lines.message(at: at).map { view.records[$0] }
    }

    private var name: String { item?.service.name ?? [project.project?.name.lowercased().replacing(" ", with: "-"), project.environment?.slug].compactMap { $0 }.joined(separator: "-") }

    private var toolbar: some View {
        LogToolbar {
            lead
        } search: {
            LogSearchField(value: place.q, vocabulary: .init(services: item == nil ? services.map(\.service.name) : [],
                                                             fields: { [fields] in Set(fields + (view?.records.suffix(500).map { $0 } ?? []).fieldNames).sorted() },
                                                             values: { view?.records.values(of: $0) ?? [] }),
                           busy: feed?.status == .loading && seen != nil) { place.q = $0 }
        } trail: {
            LogRangeButton(span: view?.span ?? LogSpan(from: "1h"), chosen: place.span != nil) { place = LogPlace(q: place.q, span: $0) }
            LogMenu {
                Button("Download…") { downloads = true }.disabled(view?.records.isEmpty != false)
                if item != nil { Button("Show All Services") { route.open(logs: place) } }
                Divider()
                Toggle("Wrap Lines", isOn: $look.wraps)
                if item == nil { Toggle("Service", isOn: $look.service) }
                if replicas { Toggle("Replica", isOn: item == nil ? $look.replica : $look.ownReplica) }
                Toggle("Fields", isOn: $look.fields)
            }
        }
    }

    @ViewBuilder
    private var lines: some View {
        if let failure = project.failure, project.services == nil {
            PageError(failure) { await project.load() }.frame(maxHeight: .infinity)
        } else if let view, item != nil || project.services != nil {
            switch view.status {
            case .loading: LogShapes(stacks: !columns.isEmpty)
            case .failed(let message, let unreadable):
                Group {
                    if unreadable {
                        EmptyState("This search cannot be read", text: message) { Button("Clear Search") { place.q = "" }.buttonStyle(.pill()) }
                    } else { PageError(message) { await view.retry() } }
                }
                .frame(maxHeight: .infinity)
            case .ready where view.records.isEmpty:
                EmptyState(view.q.isEmpty ? place.span == nil ? "Nothing written yet" : "Nothing was written then" : "Nothing matches") {
                    if !view.q.isEmpty { Button("Clear Search") { place.q = "" }.buttonStyle(.pill()) } else if place.span != nil {
                        Button("Show the Newest") { place.span = nil }.buttonStyle(.pill())
                    }
                }
                .frame(maxHeight: .infinity)
            case .ready:
                LogView(lines: view.lines, grows: true, columns: columns, wraps: look.wraps, brief: true, showsFields: look.fields, words: view.words,
                        start: view.start, selected: place.line, onSelect: { place.line = $0 },
                        onOlder: view.hasOlder ? { Task { await view.older() } } : nil, onNewer: view.hasNewer ? { Task { await view.newer() } } : nil,
                        onNewest: { Task { await view.newest() } }, onReading: { view.reading($0) }, note: view.lost ? "Reconnecting" : nil, covered: !wide && place.line != nil)
                    .id(ObjectIdentifier(view))
            }
        } else { LogShapes(stacks: !columns.isEmpty) }
    }

    private func count() async {
        guard phase != .background, let view, !view.records.isEmpty else { return }
        while !Task.isCancelled {
            if let fresh = try? await view.source.bars(view.q, view.span, steps: wide ? 120 : 60), !Task.isCancelled, fresh != bars { bars = fresh }
            guard view.span.until == nil else { return }
            try? await Task.sleep(for: .seconds(Date.now.timeIntervalSince(view.span.start()) <= 6 * 3600 + 60 ? 10 : 60))
        }
    }
}
