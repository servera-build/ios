import Charts
import SwiftUI

/// The log search (SearchBox.tsx): free text plus @tag:value filters. While a word starting with @
/// is typed, suggestions list the tags, the fields of structured lines, and once a tag is chosen,
/// its values. Return runs the search.
struct ProjLogSearch: View {
    @Binding var text: String
    let services: [String]
    let attributes: [String]
    let submit: (String) -> Void
    @FocusState private var focused: Bool

    private static let tags = [("service", "Filter by service"), ("level", "Filter by severity"),
                               ("deployment", "Filter by deploy"), ("replica", "Filter by replica")]

    private struct Suggestion: Identifiable {
        let label: String
        let insert: String
        var hint: String?
        let group: String
        var id: String { label }
    }

    /// The word being typed: the text after the last space.
    private var word: String { text.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init) ?? "" }

    private var suggestions: [Suggestion] {
        let neg = word.hasPrefix("-")
        let bare = neg ? String(word.dropFirst()) : word
        let sign = neg ? "-" : ""
        var out: [Suggestion] = []
        if bare.hasPrefix("@"), let colon = bare.firstIndex(of: ":") {
            let tag = String(bare[bare.index(after: bare.startIndex)..<colon])
            let part = String(bare[bare.index(after: colon)...]).lowercased()
            let values = tag == "service" ? services : tag == "level" ? ProjLogFormat.levels : []
            for v in values where v.lowercased().hasPrefix(part) {
                let quoted = v.contains(" ") ? "\"\(v)\"" : v
                out.append(Suggestion(label: "@\(tag):\(v)", insert: "\(sign)@\(tag):\(quoted) ", group: "Values"))
            }
            return out
        }
        if bare.isEmpty || bare.hasPrefix("@") {
            let part = String(bare.dropFirst()).lowercased()
            for (key, hint) in Self.tags where key.hasPrefix(part) {
                out.append(Suggestion(label: "@\(key)", insert: "\(sign)@\(key):", hint: hint, group: "Tags"))
            }
            for a in attributes where a.lowercased().hasPrefix(part) {
                out.append(Suggestion(label: "@\(a)", insert: "\(sign)@\(a):", group: "Attributes"))
            }
        }
        return out
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.fgMuted)
            TextField("Filter and search logs", text: $text)
                #if os(macOS)
                .ds(DS.Text.body, design: text.isEmpty ? .sans : .mono, leading: .none)
                #else
                .font(text.isEmpty ? .subheadline : .subheadline.monospaced())
                #endif
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
                .onSubmit {
                    focused = false
                    submit(text.trimmingCharacters(in: .whitespaces))
                }
                .accessibilityIdentifier("proj-logs-search")
                #if os(macOS)
                .macKey(character: "/") { focused = true }
                #endif
            #if os(macOS)
            if text.isEmpty { DSKbd("/") }
            #endif
            if !text.isEmpty {
                Button {
                    text = ""
                    submit("")
                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.fgSubtle) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.field, in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(focused ? Theme.accent : Theme.border, lineWidth: focused ? 1.5 : 1))
        .overlay(alignment: .topLeading) {
            if focused { panel.offset(y: 48).transition(.opacity) }
        }
        .animation(.snappy(duration: 0.2), value: focused)
    }

    /// The suggestions and the search's syntax, floating under the field as the dashboard's do.
    private var panel: some View {
        let list = suggestions
        return VStack(alignment: .leading, spacing: 0) {
            if !list.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                            if i > 0 { Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 14) }
                            Button { choose(s) } label: {
                                HStack {
                                    Text(s.label).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg)
                                    Spacer(minLength: 8)
                                    Text(s.hint ?? s.group).font(.ui.caption).foregroundStyle(Theme.fgMuted)
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 40)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 200)
                .fixedSize(horizontal: false, vertical: true)
                Rectangle().fill(Theme.border).frame(height: 1)
            }
            ProjFlow(spacing: 6) {
                Text("Tags:")
                ForEach(Self.tags, id: \.0) { code("@\($0.0)") }
                Text("Operators:")
                ForEach(["-", "AND", "OR", "\"…\"", "*"], id: \.self) { code($0) }
            }
            .font(.ui.caption)
            .foregroundStyle(Theme.fgMuted)
            .padding(12)
        }
        .background(Theme.surface, in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }

    private func code(_ s: String) -> some View {
        Text(s).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Theme.fg.opacity(0.07), in: .rect(cornerRadius: 4))
    }

    private func choose(_ s: Suggestion) {
        text = String(text.dropLast(word.count)) + s.insert
    }
}

/// How many lines each step of the range holds, stacked by level, errors on top in red
/// (Histogram.tsx). A finger held on it reads a step's counts; a tap narrows the range to that step.
struct ProjLogHistogram: View {
    let data: ProjLogHistogramData?
    let pick: (Date, Date) -> Void
    @State private var selected: Int?

    private var buckets: [ProjLogHistogramData.Bucket] { data?.buckets ?? [] }
    private var step: TimeInterval { buckets.count > 1 ? buckets[1].ts.timeIntervalSince(buckets[0].ts) : 60 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            readout.frame(height: 16)
            if buckets.isEmpty {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(0..<60, id: \.self) { _ in SkeletonBlock(radius: 1).frame(height: 4) }
                }
                .frame(height: 48, alignment: .bottom)
            } else {
                chart
            }
            HStack {
                Text(buckets.first.map { edge($0.ts) } ?? "–")
                Spacer()
                Text(buckets.last.map { edge($0.ts) } ?? "–")
            }
            .font(.ui.caption2.monospacedDigit())
            .foregroundStyle(Theme.fgSubtle)
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    /// An end of the range: its time, and its day when the range spans most of one or more.
    private func edge(_ date: Date) -> String {
        let span = (buckets.last?.ts ?? date).timeIntervalSince(buckets.first?.ts ?? date)
        guard span >= 20 * 3600 else { return Clock.time(date, seconds: false) }
        return "\(date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).day().month(.abbreviated))), \(Clock.time(date, seconds: false))"
    }

    @ViewBuilder
    private var readout: some View {
        if let selected, buckets.indices.contains(selected) {
            let b = buckets[selected]
            HStack(spacing: 10) {
                Text(ProjLogFormat.absolute(b.ts)).foregroundStyle(Theme.fgMuted)
                if b.total == 0 { Text("No lines").foregroundStyle(Theme.fgSubtle) }
                ForEach(ProjLogFormat.levels, id: \.self) { l in
                    if b.count(l) > 0 {
                        HStack(spacing: 4) {
                            Circle().fill(ProjLogFormat.color(l)).frame(width: 6, height: 6)
                            Text("\(l) \(b.count(l))").foregroundStyle(Theme.fg)
                        }
                    }
                }
            }
            .font(.ui.caption2.monospacedDigit())
            .lineLimit(1)
        }
    }

    private var chart: some View {
        let top = max(1, buckets.map(\.total).max() ?? 1)
        return Chart {
            ForEach(Array(buckets.enumerated()), id: \.offset) { i, b in
                if b.total == 0 {
                    BarMark(x: .value("Step", String(i)), yStart: .value("Lines", 0), yEnd: .value("Lines", Double(top) * 0.05), width: .ratio(0.8))
                        .foregroundStyle(Theme.surface3)
                } else {
                    // Bottom to top: debug, info, warnings, errors.
                    ForEach(ProjLogFormat.levels.reversed(), id: \.self) { l in
                        if b.count(l) > 0 {
                            BarMark(x: .value("Step", String(i)), y: .value("Lines", b.count(l)), width: .ratio(0.8))
                                .foregroundStyle(ProjLogFormat.color(l).opacity(selected == nil || selected == i ? 1 : 0.45))
                        }
                    }
                }
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...Double(top))
        .chartLegend(.hidden)
        .frame(height: 48)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(.rect)
                    .modifier(ProjHoldToRead { point in
                        selected = index(proxy, geo, point.x)
                    } ended: {
                        selected = nil
                    })
                    // A tap narrows the range to its step.
                    .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                        if let i = index(proxy, geo, tap.location.x), buckets[i].total > 0 {
                            pick(buckets[i].ts, buckets[i].ts.addingTimeInterval(step))
                        }
                    })
            }
        }
        #if os(macOS)
        .macPlotHover { fraction in
            let i = Int((fraction * CGFloat(buckets.count)).rounded(.down))
            selected = buckets.indices.contains(i) ? i : buckets.indices.last
        } ended: {
            selected = nil
        }
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Lines over the range")
        .accessibilityValue("\(buckets.map(\.total).reduce(0, +)) lines")
    }

    private func index(_ proxy: ChartProxy, _ geo: GeometryProxy, _ x: CGFloat) -> Int? {
        guard let frame = proxy.plotFrame.map({ geo[$0] }) else { return nil }
        let fraction = (x - frame.minX) / max(frame.width, 1)
        let i = Int((fraction * CGFloat(buckets.count)).rounded(.down))
        return buckets.indices.contains(i) ? i : nil
    }
}

/// One line in full (LogDetail.tsx): its message and fields, Servera's metadata, its raw form; the
/// lines before and after it, and the way to the lines around it.
struct ProjLogDetail: View {
    let context: ProjectContext
    let lines: [ProjLogRecord]
    @State var current: ProjLogRecord
    let openContext: (Int) -> Void
    /// Beside the list rather than in a sheet (the Mac's logs, as the dashboard's): its own bar
    /// with Close in place of a navigation bar.
    var onClose: (() -> Void)?
    @State private var tab = "attributes"
    @State private var showMeta = false
    @State private var toast: Toast?
    @Environment(\.dismiss) private var dismiss

    private var index: Int? { lines.firstIndex { $0.id == current.id } }
    private var json: String { ProjLogFormat.json(current, project: context.project.id, environment: context.environmentID, pretty: true) }
    private var permalink: String {
        let base = context.installation.server.absoluteString.hasSuffix("/") ? String(context.installation.server.absoluteString.dropLast()) : context.installation.server.absoluteString
        return "\(base)/projects/\(context.project.id.uuidString.lowercased())/logs?env=\(context.environmentID.uuidString.lowercased())&log=\(current.id)"
    }

    var body: some View {
        if let onClose {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Button { step(-1) } label: { Image(systemName: "chevron.up") }
                        .disabled((index ?? 0) <= 0)
                        .help("Previous line")
                    Button { step(1) } label: { Image(systemName: "chevron.down") }
                        .disabled((index ?? lines.count) >= lines.count - 1)
                        .help("Next line")
                    Spacer()
                    Button("View in Context") { openContext(current.id) }
                    Menu {
                        Button("Copy Log as JSON", systemImage: "doc.on.doc") { copy(json, "Log") }
                        Button("Copy Permalink", systemImage: "link") { copy(permalink, "Permalink") }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .fixedSize()
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .help("Close")
                }
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(Theme.fg)
                .padding(.horizontal, 16)
                .frame(height: 44)
                Rectangle().fill(Theme.border).frame(height: 1)
                content
            }
            .background(Theme.bg)
            .toast($toast)
        } else {
            sheet
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(current.service).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                    HStack(spacing: 10) {
                        Text(ProjLogFormat.absolute(current.ts)).font(.ui.title3.monospaced().weight(.semibold)).foregroundStyle(Theme.fg)
                        Text(ProjLogFormat.label(current.level))
                            .font(.ui.caption.weight(.semibold))
                            .foregroundStyle(ProjLogFormat.color(current.level))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(ProjLogFormat.color(current.level).opacity(0.16), in: .rect(cornerRadius: 5))
                    }
                }
                Picker("View", selection: $tab) {
                    Text("Attributes").tag("attributes")
                    Text("Raw Data").tag("raw")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if tab == "attributes" { attributesView } else { raw(json) }
            }
            .padding(20)
        }
        .background(Theme.bg)
    }

    private var sheet: some View {
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        Button { step(-1) } label: { Image(systemName: "chevron.up") }
                            .disabled((index ?? 0) <= 0)
                            .accessibilityLabel("Previous line")
                        Button { step(1) } label: { Image(systemName: "chevron.down") }
                            .disabled((index ?? lines.count) >= lines.count - 1)
                            .accessibilityLabel("Next line")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("View in Context") { openContext(current.id) }
                        Menu {
                            Button("Copy Log as JSON", systemImage: "doc.on.doc") { copy(json, "Log") }
                            Button("Copy Permalink", systemImage: "link") { copy(permalink, "Permalink") }
                            ShareLink(item: json) { Label("Share", systemImage: "square.and.arrow.up") }
                        } label: { Image(systemName: "ellipsis.circle") }
                            .accessibilityLabel("More")
                    }
                }
                .tint(Theme.fg)
        }
        .toast($toast)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sensoryFeedback(.selection, trigger: current.id)
    }

    private func step(_ d: Int) {
        guard let i = index, lines.indices.contains(i + d) else { return }
        current = lines[i + d]
    }

    private func copy(_ text: String, _ what: String) {
        UIPasteboard.general.string = text
        toast = Toast(text: "\(what) copied")
    }

    private var attributesView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                Text(LogLines.plain(current.message)).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg).textSelection(.enabled)
                Spacer(minLength: 8)
                Button { copy(current.message, "Message") } label: { Image(systemName: "doc.on.doc").font(.ui.footnote) }
                    .foregroundStyle(Theme.fgMuted)
                    .accessibilityLabel("Copy message")
            }
            .padding(14)
            .background(Theme.surface2.opacity(0.5), in: .rect(cornerRadius: Theme.card))
            if !current.fields.isEmpty {
                CardList {
                    HStack {
                        Text("Name").frame(width: 120, alignment: .leading)
                        Text("Value")
                        Spacer()
                    }
                    .font(.ui.caption.weight(.medium))
                    .foregroundStyle(Theme.fgMuted)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    ForEach(current.fields, id: \.0) { k, v in
                        HStack(alignment: .top) {
                            Text(k).foregroundStyle(Theme.fgMuted).frame(width: 120, alignment: .leading)
                            Text(v).foregroundStyle(Theme.fg).textSelection(.enabled)
                            Spacer(minLength: 0)
                        }
                        .font(.ui.footnote.monospaced())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                }
            }
            DisclosureGroup("Servera metadata", isExpanded: $showMeta) {
                CardList {
                    ForEach(meta, id: \.0) { k, v in
                        HStack(alignment: .top) {
                            Text(k).foregroundStyle(Theme.fgMuted).frame(width: 96, alignment: .leading)
                            Text(v).foregroundStyle(Theme.fg).textSelection(.enabled)
                            Spacer(minLength: 0)
                        }
                        .font(.ui.caption.monospaced())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                    }
                }
                .padding(.top, 8)
            }
            .font(.ui.subheadline.weight(.medium))
            .tint(Theme.fgMuted)
        }
    }

    private var meta: [(String, String)] {
        [("service", "\(current.service) (\(current.serviceId.uuidString.lowercased()))"),
         ("deployment", current.deploymentId?.uuidString.lowercased() ?? "–"),
         ("replica", current.replica.isEmpty ? "–" : current.replica), ("stream", current.stream),
         ("environment", context.environmentID.uuidString.lowercased()), ("project", context.project.id.uuidString.lowercased())]
    }

    private func raw(_ json: String) -> some View {
        Text(json)
            .font(.ui.caption.monospaced())
            .foregroundStyle(Theme.fg)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.surface2.opacity(0.5), in: .rect(cornerRadius: Theme.card))
            .overlay(alignment: .topTrailing) {
                Button { copy(json, "Log") } label: { Image(systemName: "doc.on.doc").font(.ui.footnote) }
                    .foregroundStyle(Theme.fgMuted)
                    .padding(12)
                    .accessibilityLabel("Copy JSON")
            }
    }
}
