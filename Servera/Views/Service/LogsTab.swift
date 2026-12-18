import SwiftUI

/// The panel's Logs: the service's output as it happens, from its log stream, with a filter.
struct LogsTab: View {
    let context: ServiceContext
    @State private var lines: [RuntimeLogLine] = []
    @State private var query = ""
    @State private var connected = false
    @State private var lost = false
    #if os(macOS)
    /// Paused: the lines on screen stay; new ones wait until Resume.
    @State private var frozen: [RuntimeLogLine]?
    @FocusState private var filterFocused: Bool
    /// The Mac's Output and HTTP switch, at the head of the toolbar (LogsTab.tsx's `lead`).
    var macLead: AnyView?
    #endif

    private static let limit = 2000

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    private var iosBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.fgSubtle)
                    TextField("Filter logs", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(Theme.fg)
                        #if os(macOS)
                        // `/` finds, Esc clears (LogViewer.tsx).
                        .focused($filterFocused)
                        .onExitCommand { query = ""; filterFocused = false }
                        .help("Filter logs (/)")
                        #endif
                }
                .font(.ui.subheadline)
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                HStack(spacing: 6) {
                    Circle().fill(connected ? Theme.success : lost ? Theme.danger : Theme.fgSubtle).frame(width: 7, height: 7)
                    Text(connected ? "Live" : lost ? "Reconnecting" : "Connecting")
                }
                .font(.ui.caption.weight(.medium))
                .foregroundStyle(Theme.fgMuted)
                #if os(macOS)
                macTools
                #endif
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            #if os(macOS)
            if frozen != nil {
                Text("Paused · new lines wait until you resume")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            #endif
            #if os(macOS)
            LogLines(lines: filtered.map { ($0.ts, macStream($0), macText($0)) },
                     empty: connected ? (query.isEmpty ? "No output yet" : "No line matches") : "Connecting…",
                     highlight: query.trimmingCharacters(in: .whitespaces))
                // Another filter is another list: it starts at its newest line, following.
                .id(query.trimmingCharacters(in: .whitespaces))
            #else
            LogLines(lines: filtered.map { ($0.ts, $0.level == "error" ? "stderr" : $0.stream ?? "stdout", $0.line) },
                     empty: connected ? (query.isEmpty ? "No output yet" : "No line matches") : "Connecting…")
            #endif
        }
        #if os(macOS)
        .macKey(44, modifiers: []) { filterFocused = true }
        #endif
        .task(id: context.service.id) { await follow() }
    }

    private var filtered: [RuntimeLogLine] {
        let q = query.trimmingCharacters(in: .whitespaces)
        #if os(macOS)
        let lines = frozen ?? self.lines
        #endif
        return q.isEmpty ? lines : lines.filter { $0.line.localizedCaseInsensitiveContains(q) }
    }

    #if os(macOS)
    /// The line's kind for its colour: errors as stderr, warnings apart (LogViewer.tsx's level bar).
    private func macStream(_ line: RuntimeLogLine) -> String {
        if line.level == "error" { return "stderr" }
        if line.level == "warn", line.stream != "system" { return "warn" }
        return line.stream ?? "stdout"
    }

    /// With several replicas, which one wrote it: "#1 …" (LogsTab.tsx).
    private func macText(_ line: RuntimeLogLine) -> String {
        guard (context.item.replicas?.count ?? 0) > 1, let source = line.source,
              let range = source.range(of: #"^srv-[^-]+-[0-9a-f]+-"#, options: .regularExpression) else { return line.line }
        return "#\(source[range.upperBound...]) \(line.line)"
    }

    /// The Mac's tools beside the filter (LogViewer.tsx): pause, download what is shown, and the
    /// project's Logs searching this service.
    private var macTools: some View {
        HStack(spacing: 2) {
            Button { frozen = frozen == nil ? lines : nil } label: {
                Image(systemName: frozen == nil ? "pause" : "play").frame(width: 28, height: 28).contentShape(.rect)
            }
            .help(frozen == nil ? "Pause" : "Resume")
            Button {
                let text = filtered.map { "\(ISO8601DateFormatter.withFraction.string(from: $0.ts)) \($0.line)" }.joined(separator: "\n")
                MacSave.text(text, name: "\(context.service.name)-logs.txt")
            } label: {
                Image(systemName: "arrow.down.to.line").frame(width: 28, height: 28).contentShape(.rect)
            }
            .help("Download the lines shown")
            .disabled(filtered.isEmpty)
            Button {
                let name = context.service.name
                let query = "@service:" + (name.contains(" ") ? "\"\(name)\"" : name)
                MacLinks.shared.section = (context.projectID, .logs, nil, query)
            } label: {
                Image(systemName: "arrow.up.right").frame(width: 28, height: 28).contentShape(.rect)
            }
            .help("Open in the project's Logs")
        }
        .buttonStyle(.plain)
        .font(.ui.footnote.weight(.semibold))
        .foregroundStyle(Theme.fgMuted)
    }
    #endif

    /// Follows the stream; on a dropped connection, waits a moment and follows again, starting over
    /// from the lines the server replays.
    private func follow() async {
        while !Task.isCancelled {
            let stream = context.client.events("/services/\(context.service.id.uuidString)/logs",
                                               query: context.query.merging(["tail": "500"]) { $1 })
            var first = true
            do {
                for try await event in stream where event.name == "logs" {
                    guard let batch = try? APIClient.decode([RuntimeLogLine].self, from: event.data) else { continue }
                    if first { lines = []; first = false }
                    connected = true
                    lost = false
                    lines.append(contentsOf: batch)
                    if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
                }
            } catch {}
            connected = false
            guard !Task.isCancelled else { return }
            lost = true
            try? await Task.sleep(for: .seconds(2))
        }
    }
}

/// Lines of output in a terminal's type, newest at the bottom, kept in view as more arrive.
struct LogLines: View {
    let lines: [(Date, String, String)]
    let empty: String
    #if os(macOS)
    /// What the filter matched, marked in each line (LogViewer.tsx).
    var highlight = ""
    /// Following the newest line: true while the view is at its bottom (LogViewer.tsx's follow mode).
    @State private var following = true
    @State private var atTop = true
    #endif

    var body: some View {
        #if os(macOS)
        // LogViewer.tsx: the log in a box on --log-bg, its columns named at the top.
        let multiDay = lines.first.map { first in !Calendar.current.isDate(first.0, inSameDayAs: lines.last?.0 ?? first.0) } ?? false
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Time").padding(.leading, 12).frame(width: multiDay ? 152 : 100, alignment: .leading)
                Text("Message").frame(maxWidth: .infinity, alignment: .leading)
            }
            .ds(DS.Text.micro, .medium)
            .foregroundStyle(DS.fgSubtle)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .dsHairline(.bottom)
            content
        }
        .background(DS.logBg, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
        #else
        content
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if lines.isEmpty {
            Text(empty)
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fgSubtle)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView([.vertical]) {
                    #if os(macOS)
                    let multiDay = lines.first.map { first in !Calendar.current.isDate(first.0, inSameDayAs: lines.last?.0 ?? first.0) } ?? false
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            macRow(line, multiDay: multiDay).id(index)
                        }
                    }
                    .padding(.vertical, 6)
                    #else
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(Clock.time(line.0))
                                    .foregroundStyle(Theme.fgSubtle)
                                Text(Self.plain(line.2))
                                    .foregroundStyle(tone(line.1))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .font(.system(size: 11.5, design: .monospaced))
                            .id(index)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    #endif
                }
                #if os(iOS)
                .background(Theme.bgSubtle)
                #endif
                .onAppear { proxy.scrollTo(lines.count - 1, anchor: .bottom) }
                #if os(macOS)
                // New lines keep the view at the bottom only while it is there: reading older lines,
                // it stays put, and a button goes back to the newest.
                .onScrollGeometryChange(for: Bool.self) { geo in
                    geo.contentOffset.y + geo.containerSize.height >= geo.contentSize.height - 24
                } action: { _, atBottom in
                    following = atBottom
                }
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y <= 24 } action: { _, top in atTop = top }
                .onChange(of: lines.count) { if following { proxy.scrollTo(lines.count - 1, anchor: .bottom) } }
                // The lazy rows' heights are guessed until drawn: once they are, land on the newest again.
                .task {
                    try? await Task.sleep(for: .milliseconds(200))
                    proxy.scrollTo(lines.count - 1, anchor: .bottom)
                    following = true
                }
                .overlay(alignment: .bottomTrailing) {
                    VStack(alignment: .trailing, spacing: 6) {
                    if !atTop {
                        Button {
                            following = false
                            withAnimation(.snappy) { proxy.scrollTo(0, anchor: .top) }
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.ui.caption.weight(.semibold))
                                .foregroundStyle(Theme.fg)
                                .frame(width: 28, height: 28)
                                .background(.regularMaterial, in: .circle)
                                .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("Jump to the first line")
                    }
                    if !following {
                        Button {
                            following = true
                            withAnimation(.snappy) { proxy.scrollTo(lines.count - 1, anchor: .bottom) }
                        } label: {
                            Label("Newest", systemImage: "arrow.down")
                                .font(.ui.caption.weight(.semibold))
                                .foregroundStyle(Theme.fg)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(.regularMaterial, in: .capsule)
                                .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("Go to the newest line and follow")
                    }
                    }
                    .padding(12)
                }
                #else
                .onChange(of: lines.count) { proxy.scrollTo(lines.count - 1, anchor: .bottom) }
                #endif
            }
        }
    }

    private func tone(_ stream: String) -> Color {
        switch stream {
        case "stderr": Theme.danger
        case "system": Theme.fgMuted
        default: Theme.fg
        }
    }

    #if os(macOS)
    /// One line as the web's log viewer draws it: a bar in its level's colour (errors and warnings
    /// stand out), the day when the lines span several, the time, and the text.
    private func macRow(_ line: (Date, String, String), multiDay: Bool) -> some View {
        let bar: Color = switch line.1 {
        case "stderr": Theme.danger
        case "warn": Theme.warning
        default: Theme.borderStrong
        }
        let tone: Color = switch line.1 {
        case "stderr": DS.logStderr
        case "system": DS.logSystem
        default: DS.fg
        }
        return HStack(alignment: .top, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(bar).frame(width: 3).padding(.vertical, 3)
                Text(multiDay ? "\(line.0.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).day().month(.abbreviated))) \(Clock.time(line.0))" : Clock.time(line.0))
                    .foregroundStyle(DS.fgSubtle)
                    .monospacedDigit()
                    .help(line.0.formatted(date: .abbreviated, time: .standard))
            }
            .frame(width: multiDay ? 152 : 100, alignment: .leading)
            Text(Self.marked(Self.plain(line.2), highlight))
                .foregroundStyle(tone)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
        .font(.system(size: DS.Text.caption, design: .monospaced))
        .lineHeight(.exact(points: DS.Text.caption * 1.65))
        .padding(.horizontal, 16)
        .background(line.1 == "stderr" ? DS.dangerSoft.opacity(0.4) : .clear)
    }

    /// The line with each match of the filter on a warning-coloured ground, case ignored.
    static func marked(_ line: String, _ query: String) -> AttributedString {
        var text = AttributedString(line)
        guard !query.isEmpty else { return text }
        var from = line.startIndex
        while let range = line.range(of: query, options: .caseInsensitive, range: from..<line.endIndex) {
            if let lower = AttributedString.Index(range.lowerBound, within: text),
               let upper = AttributedString.Index(range.upperBound, within: text) {
                text[lower..<upper].backgroundColor = Theme.warning.opacity(0.32)
            }
            from = range.upperBound
        }
        return text
    }
    #endif

    /// Without terminal colour codes, which the phone draws in its own colours.
    static func plain(_ line: String) -> String {
        line.replacingOccurrences(of: #"\u001B\[[0-9;]*[A-Za-z]"#, with: "", options: .regularExpression)
    }
}

#if os(macOS)
extension LogsTab {
    /// LogsTab.tsx on the Mac: the filter with its `/` key, Output and HTTP, pause, the project's
    /// Logs and download on one line; the log in its box; whether it is live under it.
    var macBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                MacLogFilter(query: $query, focused: $filterFocused)
                if let macLead { macLead }
                DSIconButton(frozen == nil ? .pause : .play, label: frozen == nil ? "Pause" : "Resume", iconSize: 16) {
                    frozen = frozen == nil ? lines : nil
                }
                DSIconButton(.arrowUpRight, label: "Open in the project's Logs", iconSize: 16) {
                    let name = context.service.name
                    let query = "@service:" + (name.contains(" ") ? "\"\(name)\"" : name)
                    MacLinks.shared.section = (context.projectID, .logs, nil, query)
                }
                DSIconButton(.download, label: "Download the lines shown", iconSize: 16) {
                    let text = filtered.map { "\(ISO8601DateFormatter.withFraction.string(from: $0.ts)) \($0.line)" }.joined(separator: "\n")
                    MacSave.text(text, name: "\(context.service.name)-logs.txt")
                }
                .disabled(filtered.isEmpty)
            }
            LogLines(lines: filtered.map { ($0.ts, macStream($0), macText($0)) },
                     empty: connected ? (query.isEmpty ? "Nothing written yet. New lines appear as the service writes them." : "No lines match “\(query)”.") : lost ? "Reconnecting…" : "Connecting…",
                     highlight: query.trimmingCharacters(in: .whitespaces))
                .id(query.trimmingCharacters(in: .whitespaces))
            HStack(spacing: 8) {
                if connected, frozen == nil {
                    Circle().fill(DS.success).frame(width: 6, height: 6)
                    Text("Live")
                } else if connected {
                    Text("Paused · new lines wait until you resume")
                } else {
                    Text(lost ? "Reconnecting…" : "Connecting…")
                }
            }
            .ds(DS.Text.caption)
            .foregroundStyle(DS.fgMuted)
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 20)
        .macKey(44, modifiers: []) { filterFocused = true }
        .task(id: context.service.id) { await follow() }
    }
}

/// The log's filter (LogViewer.tsx): a field with a search icon, `/` shown until something is
/// typed; Esc clears it.
struct MacLogFilter: View {
    @Binding var query: String
    var focused: FocusState<Bool>.Binding
    var placeholder = "Filter logs"

    var body: some View {
        HStack(spacing: 8) {
            DSIcon(.search, size: 14).foregroundStyle(DS.fgSubtle)
            TextField("", text: $query, prompt: Text(placeholder).foregroundStyle(DS.fgSubtle))
                .textFieldStyle(.plain)
                .ds(DS.Text.body, leading: .none)
                .foregroundStyle(DS.fg)
                .focused(focused)
                .onExitCommand { query = ""; focused.wrappedValue = false }
            if query.isEmpty { DSKbd("/") }
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(height: DS.Control.field)
        .background(DS.field, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .strokeBorder(focused.wrappedValue ? DS.fgSubtle : DS.borderStrong, lineWidth: 1)
        }
        .help("Filter logs (/)")
        .macKey(character: "/") { focused.wrappedValue = true }
    }
}
#endif
