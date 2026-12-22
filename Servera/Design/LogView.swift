import SwiftUI

/// Lines of a log: the clock time, the message, a red bar beside an error and nothing else coloured.
/// While `grows`, it stays at the newest line until someone reads further up; then a way back stands at
/// its foot. It fills the place it is given and scrolls by itself; thousands of lines are no trouble.
struct LogView: View {
    struct Line: Identifiable, Equatable, Sendable {
        let id: Int
        let at: Date
        let text: String
        /// `error` marks the line; everything else is plain.
        var level: String?
        /// The service or the replica that wrote it, where lines of several stand together.
        var source: String?
        /// The fields of a structured line, after its message.
        var fields: [Field] = []
        /// What stands between the time and the message, by the column it belongs to.
        var cells: [String: String] = [:]
        /// Where it was written. Lines of one place can belong together; one without a place stands alone.
        var place: String?
        /// Said by Servera, not by the program.
        var aside = false

        var fails: Bool { level == "error" }

        // Told apart by their number: what a line says never changes, and there are thousands of them.
        static func == (a: Line, b: Line) -> Bool { a.id == b.id && a.at == b.at }
    }

    struct Field: Equatable, Sendable {
        let name: String
        let value: String
    }

    /// A short word that stands at the same place in every line.
    struct Column: Equatable, Sendable {
        let id: String
        let letters: Int
        /// Its words end at the same place, as numbers do.
        var end = false
    }

    let lines: [Line]
    var grows = false
    var empty = "No lines yet"
    /// Has a search over its lines, with this as what the field says while it is empty.
    var searches = false
    /// The columns between the time and the message; without any, a line's `source` has one.
    var columns: [Column]?
    var wraps = true
    /// Only the beginning of a very long message, for a list whose lines can be opened.
    var brief = false
    var showsFields = true
    /// What was searched for, marked where it stands.
    var words: [String] = []
    /// The line to begin at, instead of the newest.
    var start: Int?
    /// The line that is open. With `onSelect`, pressing a line opens it and the arrow keys go on.
    var selected: Int?
    var onSelect: ((Int?) -> Void)?
    /// Reads further back, or further on; left out when there is nothing more.
    var onOlder: (() -> Void)?
    var onNewer: (() -> Void)?
    /// Leads to the newest line when it is not in the list.
    var onNewest: (() -> Void)?
    /// Whether someone reads what is there, or the list follows what comes.
    var onReading: ((Bool) -> Void)?
    /// What is wrong with the list while it shows: a server that has stopped answering.
    var note: String?
    /// A sheet of half the screen lies over its foot.
    var covered = false
    /// How far its words stand from its edges; without one, as far as a page's.
    var inset: CGFloat?

    @State private var driver = LogDriver()
    @State private var away = false
    @State private var search = ""
    @Environment(\.isWide) private var wide
    @Environment(\.ground) private var ground
    @Environment(\.dynamicTypeSize) private var typeSize

    private var shown: [Line] {
        let word = search.trimmingCharacters(in: .whitespaces)
        return word.isEmpty ? lines : lines.filter { $0.text.localizedCaseInsensitiveContains(word) }
    }

    private var cols: [Column] {
        if let columns { return columns }
        let longest = lines.lazy.compactMap { $0.source?.count }.max()
        return longest.map { [Column(id: "source", letters: min($0, 20))] } ?? []
    }

    private var look: LogLayout.Look {
        LogLayout.Look(columns: cols, wrap: wraps, most: brief ? 6 : .max, fields: showsFields,
                       words: search.isEmpty ? words : [search.trimmingCharacters(in: .whitespaces)], stacks: !wide, inset: inset ?? (wide ? 32 : 20), size: LogView.size(typeSize))
    }

    var body: some View {
        VStack(spacing: 0) {
            if searches, !lines.isEmpty {
                LogFilter(text: $search).padding(.horizontal, inset ?? (wide ? 32 : 20)).padding(.vertical, 12)
            }
            if shown.isEmpty {
                Text(search.isEmpty ? empty : "Nothing matches").type(.body).foregroundStyle(.fgMuted).padding(.vertical, 24)
                    .frame(maxWidth: .infinity, maxHeight: searches ? .infinity : nil)
            } else {
                surface
            }
        }
    }

    private var surface: some View {
        GeometryReader { box in
            let foot = max(box.safeAreaInsets.bottom, covered ? (box.frame(in: .global).maxY + box.safeAreaInsets.bottom) / 2 : 0)
            LogSurface(props: LogProps(lines: columns == nil ? shown.map(sourced) : shown, look: look, follows: grows, start: start, selected: selected, foot: foot + 12,
                                       further: onNewer != nil, onSelect: onSelect, onOlder: onOlder, onNewer: onNewer, onReading: onReading,
                                       onAway: { far in withAnimation(.surface) { away = far } }), driver: driver)
                .ignoresSafeArea(.container, edges: .bottom)
                // Lines go under the top edge as if they faded out there.
                .overlay(alignment: .top) {
                    let ink = (ground == .pane || ground == .overPane ? Ink.pane : ground == .over ? Ink.surface : Ink.bg).color(on: ground)
                    LinearGradient(colors: [ink, ink.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 12).allowsHitTesting(false)
                }
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 8) {
                if let note {
                    HStack(spacing: 8) { Dot(.warning); Text(note).foregroundStyle(.fgMuted) }
                        .type(.caption, .medium).padding(.horizontal, 16).frame(height: 36).modifier(FloatingPill())
                        .transition(.opacity)
                }
                if away, grows {
                    Button { if onNewer != nil { onNewest?() }; driver.newest() } label: {
                        HStack(spacing: 8) { Icon(.arrowDown, size: 16); Text("Newest") }
                            .type(.caption, .medium).foregroundStyle(.fg).padding(.leading, 12).padding(.trailing, 16).frame(height: 36)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(PressedPill())
                    .accessibilityIdentifier("logs-newest")
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
            .animation(.surface, value: note)
            .padding(.trailing, inset ?? (wide ? 32 : 20))
            .padding(.bottom, wide ? 24 : 12)
        }
    }

    private func sourced(_ line: Line) -> Line {
        guard let source = line.source else { return line }
        var line = line
        line.cells = ["source": source]
        return line
    }

    /// The size of the letters: the scale's caption, which on an iPhone the reader sets.
    static func size(_ size: DynamicTypeSize) -> CGFloat {
        #if os(macOS)
        TypeStep.caption.points
        #else
        UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))).pointSize
        #endif
    }
}

/// What floats at the foot of the lines.
private struct FloatingPill: ViewModifier {
    func body(content: Content) -> some View { content.glass(in: Capsule()) }
}

private struct PressedPill: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(FloatingPill()).scaleEffect(configuration.isPressed ? 0.98 : 1).animation(.press, value: configuration.isPressed)
    }
}

/// The search over lines that are all here.
struct LogFilter: View {
    @Binding var text: String
    var prompt = "Search"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Icon(.search, size: 16).foregroundStyle(.fgSubtle)
            TextField("", text: $text, prompt: Text(prompt).font(.step(.body)).foregroundStyle(.fgSubtle))
                .textFieldStyle(.plain).type(.caption, mono: true).foregroundStyle(.fg).autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .focused($focused)
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button { text = "" } label: { Icon(.x, size: 16).foregroundStyle(.fgMuted).frame(width: 28, height: 28).contentShape(.circle) }
                    .buttonStyle(.plain).accessibilityLabel("Clear Search")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(height: Size.button)
        .background { Capsule().fill(.field) }
        .overlay { Capsule().strokeBorder(.fg, lineWidth: focused ? 1.5 : 0) }
        .frame(maxWidth: 560, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The clock of a line, "17:21:54": thousands of them are written while a list scrolls.
enum LogClock {
    static func text(_ date: Date) -> String {
        let second = Int(date.timeIntervalSince1970.rounded(.down)) + TimeZone.current.secondsFromGMT(for: date)
        let day = ((second % 86400) + 86400) % 86400
        let digits: [UInt8] = [UInt8(day / 36000), UInt8(day / 3600 % 10), 10, UInt8(day % 3600 / 600), UInt8(day % 3600 / 60 % 10), 10, UInt8(day % 60 / 10), UInt8(day % 10)]
        return String(decoding: digits.map { $0 + 48 }, as: UTF8.self)
    }
}

extension LogView.Line {
    /// Whether it reads as going on from the line before it: a frame of a stack, or the end of something printed.
    var continues: Bool {
        let u = text.utf8
        guard let first = u.first else { return false }
        if first == 0x09 || text.hasPrefix("  ") || text.hasPrefix("at ") || text.hasPrefix("Caused by") { return true }
        if first == UInt8(ascii: "."), text.hasPrefix("... "), text.hasSuffix(" more") { return true }
        guard first == UInt8(ascii: "}") || first == UInt8(ascii: "]") || first == UInt8(ascii: ")") else { return false }
        return u.count < 12 && u.allSatisfy { [0x7D, 0x5D, 0x29, 0x3B, 0x2C].contains($0) }
    }
}
