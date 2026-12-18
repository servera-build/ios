import SwiftUI

/// The project's Logs (LogsPage.tsx, ADR 0020): every service of the environment in one stream,
/// searchable over any range the store keeps, with a histogram of volume by level, a line's full
/// detail, the lines around it, live tail, and export.
struct ProjectLogsScreen: View {
    let context: ProjectContext

    var body: some View {
        ProjLogsView(context: context)
    }
}

/// The Logs page itself; Observability opens it with a block's search and range.
struct ProjLogsView: View {
    let context: ProjectContext
    var initialQuery = ""
    var initialFrom = "15m"
    @State private var q: String?
    @State private var text = ""
    @State private var from: String?
    @State private var until: String?
    @State private var live = true
    @State private var stream: ProjLogStream?
    @State private var histogram: ProjLogHistogramData?
    @State private var attributes: [String] = []
    @State private var services: [String] = []
    @State private var selected: ProjLogRecord?
    @State private var customRange = false
    @State private var atBottom = true
    @State private var failure: String?
    @State private var toast: Toast?

    private var query: String { q ?? initialQuery }
    private var range: String { from ?? initialFrom }
    private var relative: Bool { ProjLogFormat.isRelative(range) }
    private var key: String { "\(context.environmentID)|\(query)|\(range)|\(until ?? "")" }

    var body: some View {
        VStack(spacing: 0) {
            #if os(macOS)
            macHeader.zIndex(1)
            #else
            header.zIndex(1)
            #endif
            Rectangle().fill(Theme.border).frame(height: 1)
            if let around = stream?.around {
                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        withAnimation { stream?.around = nil }
                    } label: {
                        Label("Back to the search", systemImage: "arrow.left").font(.ui.subheadline.weight(.medium))
                    }
                    .foregroundStyle(Theme.fg)
                    Text("The lines just before and after the selected one, from the same service.")
                        .font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Theme.surface2.opacity(0.5))
                .id(around.focus)
            }
            #if os(macOS)
            // The line opens beside the list, as on the dashboard (list 42%, detail 58%).
            GeometryReader { geo in
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        macColumns
                        list
                    }
                    .frame(width: selected == nil ? geo.size.width : geo.size.width * 0.42)
                    if let line = selected {
                        Rectangle().fill(Theme.border).frame(width: 1)
                        ProjLogDetail(context: context, lines: stream?.shown ?? [line], current: line, openContext: openContext,
                                      onClose: { selected = nil })
                            .id(line.id)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            #else
            list
            #endif
        }
        .background(Theme.bg)
        // The keyboard covers the lines rather than squeezing the page.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .toast($toast)
        .task(id: key) {
            if q == nil { text = initialQuery }
            let s = ProjLogStream(context: context, q: query, from: range, until: relative ? nil : until)
            stream = s
            await s.load()
        }
        .task(id: "\(key)|\(live)") {
            // Live tail: newer lines every two seconds.
            guard relative, live else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                await stream?.tail()
            }
        }
        .task(id: "\(key)|\(live)|histogram") {
            while !Task.isCancelled {
                await loadHistogram()
                guard relative, live else { return }
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .task(id: context.environmentID) { await loadNames() }
        #if os(iOS)
        .sheet(item: $selected) { line in
            ProjLogDetail(context: context, lines: stream?.shown ?? [line], current: line, openContext: openContext)
        }
        #endif
        .sheet(isPresented: $customRange) {
            ProjRangeSheet(from: range, until: until) { a, b in
                from = a
                until = b
            }
        }
    }

    private func openContext(_ id: Int) {
        Task {
            do {
                try await stream?.openContext(id)
                selected = nil
            } catch {
                toast = Toast(text: error.localizedDescription, failed: true)
            }
        }
    }

    // MARK: Header

    #if os(macOS)
    /// LogsPage.tsx's header: search, download, range and live on one row, the histogram under it.
    private var macHeader: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                ProjLogSearch(text: $text, services: services, attributes: attributes) { submitted in
                    q = submitted
                }
                .zIndex(1)
                exportMenu
                rangeMenu
                Button { live.toggle() } label: {
                    DSIcon(relative && live ? .pause : .play, size: 16)
                        .foregroundStyle(relative && live ? DS.success : DS.fgMuted)
                        .frame(width: 40, height: 40)
                        .background(relative && live ? DS.successSoft : .clear, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                            .strokeBorder(relative && live ? .clear : DS.borderStrong, lineWidth: 1))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(!relative)
                .opacity(relative ? 1 : 0.4)
                .dsTooltip(!relative ? "Live tail follows a quick range" : live ? "Pause live tail" : "Follow new lines", side: .bottom)
                .accessibilityLabel(live ? "Pause live tail" : "Resume live tail")
            }
            ProjLogHistogram(data: histogram) { a, b in
                from = ProjLogFormat.iso(a)
                until = ProjLogFormat.iso(b)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    /// The list's columns, named above it whatever it holds.
    private var macColumns: some View {
        HStack(spacing: 16) {
            Text("Time (\(ProjLogFormat.zone()))").frame(width: 176, alignment: .leading)
            Text("Service").frame(width: 140, alignment: .leading)
            Text("Data").frame(maxWidth: .infinity, alignment: .leading)
        }
        .ds(DS.Text.caption, .medium)
        .foregroundStyle(DS.fgMuted)
        .lineLimit(1)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .dsHairline(.bottom)
    }
    #endif

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProjLogSearch(text: $text, services: services, attributes: attributes) { submitted in
                q = submitted
            }
            .zIndex(1)
            HStack(spacing: 8) {
                rangeMenu
                Spacer(minLength: 0)
                exportMenu
                Button { live.toggle() } label: {
                    Image(systemName: relative && live ? "pause.fill" : "play.fill")
                        .font(.ui.subheadline)
                        .foregroundStyle(relative && live ? Theme.success : Theme.fgMuted)
                        .frame(width: 40, height: 36)
                        .background(relative && live ? Theme.success.opacity(0.14) : .clear, in: .rect(cornerRadius: Theme.control))
                        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(relative && live ? .clear : Theme.borderStrong, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(!relative)
                .opacity(relative ? 1 : 0.4)
                .accessibilityLabel(live ? "Pause live tail" : "Resume live tail")
                .accessibilityValue(!relative ? "Live tail follows a quick range" : "")
            }
            ProjLogHistogram(data: histogram) { a, b in
                from = ProjLogFormat.iso(a)
                until = ProjLogFormat.iso(b)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }

    private var rangeLabel: String {
        if relative {
            return "Last \(ProjLogFormat.quickRanges.first { $0.0 == range }?.1 ?? range)"
        }
        let a = ISO8601DateFormatter.withFraction.date(from: range) ?? ISO8601DateFormatter.plain.date(from: range)
        let b = until.flatMap { ISO8601DateFormatter.withFraction.date(from: $0) ?? ISO8601DateFormatter.plain.date(from: $0) }
        return "\(a.map { ProjLogFormat.absolute($0, seconds: false) } ?? range) – \(b.map { ProjLogFormat.absolute($0, seconds: false) } ?? "now") \(ProjLogFormat.zone())"
    }

    private var rangeMenu: some View {
        Menu {
            Section("Quick range") {
                Picker("Quick range", selection: Binding(get: { relative ? range : "" }, set: { new in
                    from = new
                    until = nil
                })) {
                    ForEach(ProjLogFormat.quickRanges, id: \.0) { id, label in Text(label).tag(id) }
                }
            }
            Button("Custom Range…", systemImage: "calendar") { customRange = true }
        } label: {
            #if os(macOS)
            HStack(spacing: 8) {
                DSIcon(.clock, size: 16).foregroundStyle(DS.fgMuted)
                Text(rangeLabel).lineLimit(1).monospacedDigit()
            }
            .ds(DS.Text.body, .medium, leading: .none)
            .foregroundStyle(DS.fg)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.borderStrong, lineWidth: 1))
            .contentShape(.rect)
            #else
            HStack(spacing: 6) {
                Image(systemName: "clock").foregroundStyle(Theme.fgMuted)
                Text(rangeLabel).lineLimit(1).monospacedDigit()
            }
            .font(.ui.subheadline.weight(.medium))
            .foregroundStyle(Theme.fg)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.borderStrong, lineWidth: 1))
            .contentShape(.rect)
            #endif
        }
        #if os(macOS)
        .menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        #endif
        .accessibilityIdentifier("proj-logs-range")
    }

    private var exportMenu: some View {
        let lines = stream?.shown ?? []
        let name = "\(context.project.name.lowercased().replacingOccurrences(of: " ", with: "-"))-\(context.environment?.name ?? "logs")-\(ProjLogFormat.iso(.now).prefix(19))"
        return Menu {
            Section("Download \(lines.count) lines as…") {
                ForEach(ProjLogFormat.Export.allCases, id: \.self) { f in
                    #if os(macOS)
                    Button(f.title) { MacSave.text(ProjLogFormat.export(lines, f), name: "\(name).\(f.fileExtension)") }
                    #else
                    ShareLink(item: ProjLogExport(lines: lines, format: f, name: name),
                              preview: SharePreview("\(name).\(f.fileExtension)")) { Text(f.title) }
                    #endif
                }
            }
            Section("Copy as…") {
                ForEach(ProjLogFormat.Export.allCases, id: \.self) { f in
                    Button(f.title) {
                        UIPasteboard.general.string = ProjLogFormat.export(lines, f)
                        toast = Toast(text: "\(projPlural(lines.count, "line")) copied")
                    }
                }
            }
        } label: {
            #if os(macOS)
            DSIcon(.download, size: 16)
                .foregroundStyle(DS.fgMuted)
                .frame(width: 40, height: 40)
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.borderStrong, lineWidth: 1))
                .contentShape(.rect)
            #else
            Image(systemName: "square.and.arrow.up")
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fgMuted)
                .frame(width: 40, height: 36)
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.borderStrong, lineWidth: 1))
                .contentShape(.rect)
            #endif
        }
        #if os(macOS)
        .menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .dsTooltip("Download or copy", side: .bottom)
        #endif
        .accessibilityLabel("Download or copy logs")
    }

    // MARK: Lines

    @ViewBuilder
    private var list: some View {
        if let stream {
            switch stream.first {
            case .loading:
                placeholder("Your logs are loading…", "Reading the range from the log store.")
            case .failed(let reason):
                placeholder("Could not read the logs", reason)
            case .loaded:
                if stream.shown.isEmpty {
                    placeholder("No lines in this range",
                                query.isEmpty ? "The services wrote nothing here. Try a wider range." : "Nothing matches the search. Try a wider range or fewer filters.")
                } else {
                    lines(stream)
                }
            }
        } else {
            placeholder("Your logs are loading…", "Reading the range from the log store.")
        }
    }

    private func lines(_ stream: ProjLogStream) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    #if os(iOS)
                    HStack {
                        Text("Time (\(ProjLogFormat.zone()))")
                        Spacer()
                        Text("Service")
                    }
                    .font(.ui.caption.weight(.medium))
                    .foregroundStyle(Theme.fgMuted)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    #endif
                    if stream.around == nil {
                        if stream.hasMore {
                            SmallButton(title: "Load older lines", systemImage: "arrow.up") { Task { await stream.loadOlder() } }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        } else {
                            edge("You reached the start of the range")
                        }
                    }
                    ForEach(stream.shown) { line in
                        ProjLogRow(line: line, selected: selected?.id == line.id, focus: stream.around?.focus == line.id)
                            .id(line.id)
                            .onTapGesture { selected = line }
                    }
                    if stream.around == nil, !(relative && live) { edge("You reached the end of the range") }
                    Color.clear.frame(height: 60).id("bottom")
                }
            }
            .defaultScrollAnchor(.bottom)
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentSize.height - g.contentOffset.y - g.containerSize.height < 80
            } action: { _, near in atBottom = near }
            .onChange(of: stream.newer.count) {
                // New lines keep the view at the bottom only when it was there.
                if atBottom { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
            .onChange(of: stream.around?.focus) { _, focus in
                if let focus { proxy.scrollTo(focus, anchor: .center) }
            }
            .overlay(alignment: .bottomTrailing) {
                VStack(spacing: 6) {
                    floating("arrow.up", label: "To the oldest line") {
                        withAnimation { proxy.scrollTo(stream.shown.first?.id, anchor: .top) }
                    }
                    floating("arrow.down", label: "To the newest line") {
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
                .padding(16)
            }
        }
    }

    private func floating(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(Theme.fgMuted)
                .frame(width: 38, height: 38)
                .background(.regularMaterial, in: .rect(cornerRadius: Theme.control))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func edge(_ text: String) -> some View {
        HStack(spacing: 12) {
            Rectangle().fill(Theme.border).frame(height: 1)
            Text(text).font(.ui.caption).foregroundStyle(Theme.fgSubtle).fixedSize()
            Rectangle().fill(Theme.border).frame(height: 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func placeholder(_ title: String, _ text: String) -> some View {
        #if os(macOS)
        VStack(spacing: 6) {
            DSIcon(.scrollText, size: 20).foregroundStyle(DS.fgSubtle).padding(.bottom, 8)
            Text(title).ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg)
            Text(text).ds(DS.Text.body).foregroundStyle(DS.fgMuted).multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #else
        VStack(spacing: 8) {
            Image(systemName: "text.alignleft").font(.ui.title).foregroundStyle(Theme.fgSubtle).padding(.bottom, 6)
            Text(title).font(.ui.title3.weight(.semibold)).foregroundStyle(Theme.fg)
            Text(text).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
    }

    // MARK: Loading

    private func loadHistogram() async {
        var params = context.query
        if !query.isEmpty { params["q"] = query }
        params["from"] = range
        if !relative, let until { params["until"] = until }
        if let data: ProjLogHistogramData = try? await context.client.get("/projects/\(context.project.id.uuidString)/logs/histogram", query: params) {
            histogram = data
        }
    }

    private func loadNames() async {
        struct Attributes: Decodable, Sendable { let attributes: [String] }
        if let a: Attributes = try? await context.client.get("/projects/\(context.project.id.uuidString)/logs/attributes", query: context.query) {
            attributes = a.attributes
        }
        if let canvas = try? await context.client.projCanvas(context) { services = canvas.services.map(\.service.name) }
    }
}

/// A line: its level's mark, time and service, and its message with the fields of structured lines.
struct ProjLogRow: View {
    let line: ProjLogRecord
    var selected = false
    var focus = false

    #if os(macOS)
    @State private var hovering = false

    /// LogsPage.tsx's LogRow: time, service and message in the header's columns, the level's bar
    /// at the left edge.
    var body: some View {
        let error = line.level == "error"
        HStack(alignment: .top, spacing: 16) {
            Text(ProjLogFormat.absolute(line.ts)).monospacedDigit().foregroundStyle(DS.fgMuted).frame(width: 176, alignment: .leading)
            Text(line.service).lineLimit(1).foregroundStyle(DS.fgMuted).frame(width: 140, alignment: .leading)
            Text(message).foregroundStyle(DS.fg).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
        .ds(DS.Text.caption, design: .mono)
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            Capsule().fill(ProjLogFormat.color(line.level)).frame(width: 3).padding(.vertical, 4).padding(.leading, 8)
        }
        .background(selected ? DS.surface3.opacity(0.7) : error ? DS.dangerSoft.opacity(hovering ? 0.7 : 0.5) : hovering ? DS.surface2.opacity(0.6) : .clear)
        .overlay { if focus { Rectangle().strokeBorder(DS.accent, lineWidth: 1) } }
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
    #else
    var body: some View {
        let error = line.level == "error"
        HStack(alignment: .top, spacing: 10) {
            Capsule().fill(ProjLogFormat.color(line.level)).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(ProjLogFormat.absolute(line.ts)).monospacedDigit()
                    Spacer(minLength: 8)
                    Text(line.service).lineLimit(1)
                }
                .foregroundStyle(Theme.fgMuted)
                Text(message).foregroundStyle(Theme.fg).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 11.5, design: .monospaced))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Theme.surface3.opacity(0.7) : error ? Theme.danger.opacity(0.08) : .clear)
        .overlay { if focus { Rectangle().strokeBorder(Theme.accent, lineWidth: 1) } }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
    #endif

    private var message: AttributedString {
        var out = AttributedString(LogLines.plain(line.message))
        for (k, v) in line.fields {
            var name = AttributedString("   \(k): ")
            name.foregroundColor = Theme.fgMuted
            var value = AttributedString(v)
            value.foregroundColor = Theme.fgSubtle
            out += name + value
        }
        return out
    }
}

/// A fixed range: From and Until, in the device's zone.
struct ProjRangeSheet: View {
    let from: String
    let until: String?
    let apply: (String, String) -> Void
    @State private var a = Date.now.addingTimeInterval(-900)
    @State private var b = Date.now
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ProjFormSheet(title: "Custom Range", action: "Apply Range", enabled: b > a, detents: [.medium, .large], run: {
            apply(ProjLogFormat.iso(a), ProjLogFormat.iso(b))
            dismiss()
        }) {
            CardList {
                FormRow(label: "From", detail: ProjLogFormat.zone()) {
                    DatePicker("From", selection: $a, in: ...b).labelsHidden()
                }
                FormRow(label: "Until", detail: ProjLogFormat.zone()) {
                    DatePicker("Until", selection: $b, in: a...).labelsHidden()
                }
            }
        }
        .onAppear {
            // The fields start from the range shown.
            let now = Date.now
            if ProjLogFormat.isRelative(from) {
                a = now.addingTimeInterval(-ProjLogFormat.duration(from))
            } else if let d = ISO8601DateFormatter.withFraction.date(from: from) ?? ISO8601DateFormatter.plain.date(from: from) {
                a = d
            }
            b = until.flatMap { ISO8601DateFormatter.withFraction.date(from: $0) ?? ISO8601DateFormatter.plain.date(from: $0) } ?? now
        }
    }
}
