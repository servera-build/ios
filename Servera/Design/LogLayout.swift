import CoreText
import SwiftUI

/// Where every line of a log stands: which rows its message takes, how high it is, and what it shares
/// with the line before it. The letters are all of one width, so thousands of lines are measured by
/// counting, and the place of each is known exactly before it is drawn.
@MainActor
final class LogLayout {
    /// How lines are drawn: what is the same for all of them.
    struct Look: Equatable {
        var columns: [LogView.Column] = []
        /// Off, a line is one row, cut at the end of its place.
        var wrap = true
        /// The most rows of one message; the whole of it is a press away.
        var most = Int.max
        var fields = true
        /// What was searched for, marked where it stands.
        var words: [String] = []
        /// The words before the message stand above it, for a page as narrow as a phone.
        var stacks = false
        var inset: CGFloat = 20
        var width: CGFloat = 0
        var size: CGFloat = 13
        /// Lines that are all of one day that is not today say which.
        var dated = true
    }

    struct Mark: OptionSet {
        let rawValue: Int
        /// It goes on from the line before it: a stack trace, a printed object.
        static let goesOn = Mark(rawValue: 1)
        /// It is an error, or part of one.
        static let fails = Mark(rawValue: 2)
        /// It was written in the same second, which a line a little above it says.
        static let sameTime = Mark(rawValue: 4)
        /// It was written by the same service.
        static let sameService = Mark(rawValue: 8)
        /// It was written at the same place, which is one replica of a service.
        static let samePlace = Mark(rawValue: 16)
        /// A second that goes on for longer is said again every so many lines, so that the time is always in sight.
        fileprivate static let again = 8
        /// How many lines above it its second was said.
        fileprivate var ago: Int { rawValue >> 5 }
        fileprivate static func said(_ ago: Int) -> Mark { Mark(rawValue: ago << 5) }
    }

    /// The part of a line that is a field's name or its value.
    struct Span {
        let range: Range<Int>
        let value: Bool
    }

    /// A message as rows of letters.
    final class Shape {
        let text: NSString
        let rows: [Range<Int>]
        let spans: [Span]
        /// More was written than the rows hold.
        let cut: Bool

        init(text: NSString, rows: [Range<Int>], spans: [Span], cut: Bool) {
            self.text = text
            self.rows = rows
            self.spans = spans
            self.cut = cut
        }
    }

    struct Item {
        let line: LogView.Line
        let shape: Shape
        let mark: Mark
        /// The day that begins with this line, said above it.
        let day: Date?
        let y: CGFloat
        let height: CGFloat
        var bottom: CGFloat { y + height }
    }

    /// Lines that are drawn together. One that has not changed keeps its picture.
    struct Block {
        let items: Range<Int>
        let y: CGFloat
        let height: CGFloat
        let print: Int
    }

    private(set) var look = Look()
    private(set) var font = CTFontCreateUIFontForLanguage(.userFixedPitch, 13, nil)!
    private(set) var letter: CGFloat = 8
    private(set) var row: CGFloat = 20
    private(set) var items: [Item] = []
    private(set) var blocks: [Block] = []
    private(set) var height: CGFloat = 0
    /// The first line's day is said only when it is not today's, or when there are several.
    private var shapes: [Int: Shape] = [:]
    private var index: [Int: Int] = [:]

    static let gap: CGFloat = 16
    static let top: CGFloat = 8
    static let dayHeight: CGFloat = 40

    /// Where the message begins, and each column before it.
    private(set) var columnX: [CGFloat] = []
    private(set) var textX: CGFloat = 0
    private var letters: Int { max(8, Int((look.width - look.inset - textX) / letter)) }

    func place(_ line: Int) -> Int? { index[line] }

    private var messages: LogMessages { LogMessages(count: items.count) { self.items[$0].line } }

    /// Every line of the message that a line is part of, the first one first.
    func message(_ place: Int) -> [Int] { messages.message(at: place) }
    func message(of line: Int?) -> [Int]? { line.flatMap(place).map(message) }
    func begins(_ place: Int) -> Bool { messages.begins(place) }

    /// What a message says, all of its lines.
    func text(_ lines: [Int]) -> String { lines.map { items[$0].shape.text as String }.joined(separator: "\n") }

    /// Where a message stands, from its first line to its last, without the day above it.
    func span(_ lines: [Int]) -> ClosedRange<CGFloat> {
        let first = items[lines[0]]
        return (first.y + (first.day == nil ? 0 : Self.dayHeight))...items[lines[lines.count - 1]].bottom
    }

    /// The part of a message around one of its lines that nobody else wrote into.
    func whole(_ lines: [Int], around place: Int) -> [Int] {
        lines.filter { line in (min(line, place)...max(line, place)).allSatisfy(lines.contains) }
    }

    func item(at y: CGFloat) -> Int? {
        guard !items.isEmpty else { return nil }
        var low = 0, high = items.count - 1
        while low < high {
            let mid = (low + high) / 2
            if items[mid].bottom <= y { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func blocks(in range: ClosedRange<CGFloat>) -> ArraySlice<Block> {
        let first = blocks.partitioned { $0.y + $0.height > range.lowerBound }
        let last = blocks.partitioned { $0.y > range.upperBound }
        return first < last ? blocks[first..<last] : []
    }

    /// Above the message of a line that stacks: its time and its short words.
    func head(_ item: Item) -> CGFloat { head(item.mark) }
    private func head(_ mark: Mark) -> CGFloat { hasHead(mark) ? CGFloat(headRows) * row : 0 }
    /// With large text a short word has no room beside the time and stands under it.
    private(set) var headRows = 1
    /// What stands before the message stands above it: on a phone where there are short words, or the time alone where large text leaves no room beside it.
    private(set) var stacks = false
    private func hasHead(_ mark: Mark) -> Bool {
        stacks && !mark.contains(.goesOn) && !(mark.contains(.sameTime) && (look.columns.isEmpty || mark.contains(look.columns.contains { $0.id == "replica" } ? .samePlace : .sameService)))
    }

    /// Where the rows of a line's message begin.
    func rowsY(_ item: Item) -> CGFloat { item.y + (item.day == nil ? 0 : Self.dayHeight) + above(item.mark) + head(item) }
    private func above(_ mark: Mark) -> CGFloat {
        guard stacks else { return mark.contains(.goesOn) ? 0 : 2 }
        return hasHead(mark) ? 4 : 0
    }

    func lay(_ lines: [LogView.Line], _ look: Look) {
        if look != self.look || columnX.isEmpty {
            var before = self.look
            before.words = look.words
            if look != before || columnX.isEmpty { shapes.removeAll(keepingCapacity: true) }
            self.look = look
            measure()
        }
        if shapes.count > lines.count * 2 + 1000 { shapes.removeAll(keepingCapacity: true) }
        items.removeAll(keepingCapacity: true)
        items.reserveCapacity(lines.count)
        index.removeAll(keepingCapacity: true)
        index.reserveCapacity(lines.count)

        let calendar = Calendar.current
        let days = Days(calendar)
        let several = (lines.first.map { days.of($0.at) } != lines.last.map { days.of($0.at) }) || look.dated && lines.first.map { !calendar.isDateInToday($0.at) } ?? false
        var y = Self.top
        var lastDay: Int?
        var chunk = 0, chunkY = y, print = Hasher()
        func close(_ end: Int) {
            guard end > chunk else { return }
            blocks.append(Block(items: chunk..<end, y: chunkY, height: y - chunkY, print: print.finalize()))
            chunk = end; chunkY = y; print = Hasher()
        }
        blocks.removeAll(keepingCapacity: true)
        var next = lines.first.map { Self.mark($0, after: nil, []) } ?? []
        // The last line of every place so far.
        var lasts: [String: (LogView.Line, Mark)] = [:]
        for (i, line) in lines.enumerated() {
            let mark = next
            if let place = line.place { lasts[place] = (line, mark) }
            next = i + 1 < lines.count ? Self.mark(lines[i + 1], after: line, mark, own: lines[i + 1].place.flatMap { lasts[$0] }) : []
            let shape = shapes[line.id] ?? form(line)
            let day = days.of(line.at)
            let heading = several && day != lastDay
            // The blocks are cut at the same lines however many stand before them.
            if heading || i - chunk >= 48 || (i - chunk >= 8 && UInt64(bitPattern: Int64(line.id)) &* 0x9E37_79B9_7F4A_7C15 >> 60 == 0) { close(i) }
            // The lines of a message stand as close as one that is wrapped.
            let below: CGFloat = next.contains(.goesOn) ? 0 : stacks ? 4 : 2
            let height = CGFloat(max(1, shape.rows.count)) * row + above(mark) + head(mark) + below + (heading ? Self.dayHeight : 0)
            index[line.id] = i
            items.append(Item(line: line, shape: shape, mark: mark, day: heading ? line.at : nil, y: y, height: height))
            print.combine(line.id)
            print.combine(mark.rawValue)
            print.combine(heading)
            print.combine(below)
            y += height
            lastDay = day
        }
        close(lines.count)
        height = y
    }

    private func measure() {
        #if os(macOS)
        font = NSFont.monospacedSystemFont(ofSize: look.size, weight: .regular)
        #else
        font = UIFont.monospacedSystemFont(ofSize: look.size, weight: .regular)
        #endif
        var glyph = CTFontGetGlyphWithName(font, "a" as CFString)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
        letter = advance.width
        row = (look.size * 20 / 13).rounded()
        let time = look.inset + 8 * letter + Self.gap, narrow = time + 12 * letter > look.width - look.inset
        stacks = look.stacks && (!look.columns.isEmpty || narrow)
        headRows = narrow && !look.columns.isEmpty ? 2 : 1
        columnX = [look.inset]
        var x = time
        for column in look.columns {
            columnX.append(x)
            x += CGFloat(column.letters) * letter + Self.gap
        }
        textX = stacks ? look.inset : x
    }

    /// What a program writes in one breath over several lines arrives as lines of their own: the ones
    /// that go on from the first share its red, also where another program wrote in between. `own` is the
    /// last line of the same place, where that is not the one right before.
    static func mark(_ line: LogView.Line, after last: LogView.Line?, _ lastMark: Mark, own: (line: LogView.Line, mark: Mark)? = nil) -> Mark {
        guard let last else { return line.fails ? .fails : [] }
        let placed = line.place != nil && last.place != nil
        let own = own ?? (last, lastMark), part = line.goesOn(from: own.line), goesOn = part && own.line.id == last.id
        var mark: Mark = goesOn ? .goesOn : []
        if line.fails || (part && own.mark.contains(.fails)) { mark.insert(.fails) }
        if line.at.timeIntervalSince1970.rounded(.down) == last.at.timeIntervalSince1970.rounded(.down) {
            let ago = lastMark.ago + 1
            if ago < Mark.again || goesOn { mark.formUnion([.sameTime, .said(ago)]) }
        }
        if placed, line.cells["service"] == last.cells["service"] { mark.insert(.sameService) }
        if placed, line.place == last.place { mark.insert(.samePlace) }
        return mark
    }

    // MARK: Rows

    private func form(_ line: LogView.Line) -> Shape {
        var text = line.text
        var spans: [Span] = []
        let fields = look.fields || text.isEmpty ? line.fields : []
        if !fields.isEmpty {
            var at = text.utf16.count
            for field in fields {
                if at > 0 { text += "  "; at += 2 }
                let name = field.name + "="
                text += name
                let named = at + name.utf16.count
                text += field.value
                let end = named + field.value.utf16.count
                spans.append(Span(range: at..<named, value: false))
                spans.append(Span(range: named..<end, value: true))
                at = end
            }
        }
        let most = look.wrap ? look.most : 1
        var found: (rows: [Range<Int>], cut: Bool)?
        found = text.utf8.withContiguousStorageIfAvailable { bytes in
            bytes.contains { $0 >= 0x80 } ? nil : Self.wrapped(bytes, letters: letters, most: most, words: look.wrap)
        } ?? nil
        let string = text as NSString
        var result = found ?? wrapped(string, most: most)
        // The mark of a cut row stands in its last letter's place: with large text there is no room after it.
        if result.cut, let last = result.rows.last, last.count >= letters, last.count > 1 {
            result.rows[result.rows.count - 1] = last.lowerBound..<string.rangeOfComposedCharacterSequence(at: last.upperBound - 1).location
        }
        let shape = Shape(text: string, rows: result.rows, spans: spans, cut: result.cut)
        shapes[line.id] = shape
        return shape
    }

    /// Rows of a text whose letters are all one wide: broken at a space, or anywhere in a word that is
    /// longer than a row.
    nonisolated static func wrapped(_ b: UnsafeBufferPointer<UInt8>, letters: Int, most: Int, words: Bool = true) -> (rows: [Range<Int>], cut: Bool) {
        var rows: [Range<Int>] = []
        let n = b.count
        var start = 0
        while true {
            var end = start
            while end < n, b[end] != 0x0A { end += 1 }
            var s = start
            while true {
                if end - s <= letters { rows.append(s..<end); break }
                var brk = s + letters, next = brk
                if words {
                    var k = brk
                    while k > s, b[k] != 0x20 { k -= 1 }
                    if k > s, b[s..<k].contains(where: { $0 != 0x20 }) {
                        var e = k + 1
                        while e < end, b[e] != 0x20, e - k <= letters { e += 1 }
                        if e - k <= letters {
                            brk = k
                            next = k + 1
                            while next < end, b[next] == 0x20 { next += 1 }
                        }
                    }
                }
                rows.append(s..<brk)
                s = next
                if s >= end { break }
                if rows.count == most { return (rows, true) }
            }
            if end >= n { return (rows, false) }
            if rows.count == most { return (rows, true) }
            start = end + 1
        }
    }

    /// The same for letters of any width.
    private func wrapped(_ text: NSString, most: Int) -> (rows: [Range<Int>], cut: Bool) {
        let setter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: text as String, attributes: [.font: font]))
        let width = Double(CGFloat(letters) * letter)
        var rows: [Range<Int>] = []
        var at = 0
        while at < text.length {
            let count = look.wrap ? max(1, CTTypesetterSuggestLineBreak(setter, at, width)) : max(1, CTTypesetterSuggestClusterBreak(setter, at, width))
            var end = at + count
            if end > at, text.character(at: end - 1) == 0x0A { end -= 1 }
            rows.append(at..<end)
            at += count
            if rows.count == most, at < text.length { return (rows, true) }
        }
        return (rows.isEmpty ? [0..<0] : rows, false)
    }
}

/// The day of many moments, asked in order: the calendar is asked once for each day.
@MainActor
private final class Days {
    private let calendar: Calendar
    private var from = Date.distantFuture
    private var until = Date.distantPast
    private var day = 0

    init(_ calendar: Calendar) { self.calendar = calendar }

    func of(_ date: Date) -> Int {
        if date >= from, date < until { return day }
        from = calendar.startOfDay(for: date)
        until = calendar.date(byAdding: .day, value: 1, to: from) ?? from.addingTimeInterval(86400)
        day = Int(from.timeIntervalSince1970)
        return day
    }
}

private extension Array {
    /// The first place where `test` holds, when it holds from there on.
    func partitioned(_ test: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if test(self[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}
