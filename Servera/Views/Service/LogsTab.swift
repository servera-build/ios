import SwiftUI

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
