import SwiftUI

// What the grid shows, for every database (web/src/features/database/grid.ts).

/// A cell: a value, NULL, or none at all (a field a document leaves out, a value the database fills in).
enum GridValue: Hashable, Sendable {
    case none, null, text(String)

    init(_ value: String?) { self = value.map(GridValue.text) ?? .null }
    /// The value as it is written into a row; nil is NULL.
    var written: String? { if case .text(let text) = self { text } else { nil } }
}

struct GridColumn: Hashable, Sendable {
    let name: String
    var type: String?
    var kind = ValueKind.other
    /// The characters of its longest value in the first rows, for the width it opens with.
    var longest = 4
    /// Numbers stand at the end of their column.
    var end: Bool { kind == .number }
}

struct DataRow: Equatable, Sendable {
    enum State: Sendable { case new, removed }
    let id: String
    var cells: [GridValue]
    /// Columns whose value the server shortened.
    var cut: Set<Int> = []
    /// Columns that hold a change which is not applied yet.
    var changed: Set<Int> = []
    var state: State?
    /// What stands where there is no value: "default", "required".
    var blank: [String] = []
}

/// A cell; with `to`, the whole rows from `row` to there.
struct GridSpot: Equatable, Sendable {
    var row: Int
    var col: Int
    var to: Int?
    var span: ClosedRange<Int> { min(row, to ?? row)...max(row, to ?? row) }
}

@MainActor
struct GridEditing {
    let can: (Int, Int) -> Bool
    let set: (Int, Int, String?) -> Void
    let nullable: (Int) -> Bool
    /// The values there are to choose from: an enum's, or true and false.
    let choices: (Int) -> [String]?
    /// Takes rows out, or puts them back when all of them were to go.
    let remove: (ClosedRange<Int>) -> Void
    /// Takes the cells of a sheet, from the spot on.
    let paste: (GridSpot?, [[String]]) -> Void
}

/// A menu said once, for a click on the Mac, a long press on a phone and the ⋯ of a page.
@MainActor
enum MenuEntry {
    case item(String, danger: Bool = false, run: () -> Void)
    case line
}

/// The same menu in SwiftUI's own words.
struct MenuEntries: View {
    let entries: [MenuEntry]

    var body: some View {
        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
            switch entry {
            case .item(let title, let danger, let run): Button(title, role: danger ? .destructive : nil, action: run)
            case .line: Divider()
            }
        }
    }
}

/// Where the grid was, kept by whoever shows it, and the way to send it somewhere.
@MainActor
final class GridHandle {
    weak var stage: GridStage?
    var offset = CGPoint.zero
    var spot: GridSpot?
    var top: AnyHashable?

    func select(_ spot: GridSpot, edit: Bool = false) {
        self.spot = spot
        stage?.go(to: spot, edit: edit)
    }

    /// The new rows at the top went to their places: what was chosen stays chosen.
    func lost(_ rows: Int) {
        guard rows > 0, let spot else { return }
        let next = Self.after(rows, spot.row).map { GridSpot(row: $0, col: spot.col) }
        self.spot = next
        stage?.set(next)
    }

    /// Where a row stands once so many above it are gone; nil when it is one of them.
    static func after(_ gone: Int, _ row: Int) -> Int? { row < gone ? nil : row - gone }

    /// A value still being typed counts too: whoever writes it takes it first.
    static func letGo() {
        #if os(macOS)
        guard let window = NSApp.keyWindow, let text = window.firstResponder as? NSTextView else { return }
        if let editor = text.delegate as? GridFieldEditor { editor.end(keep: true, .stay) } else if text is CodeView { window.makeFirstResponder(nil) }
        #else
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    func focus() { stage?.takeFocus() }
}

@MainActor
struct GridContent {
    var label: String
    var columns: [GridColumn]
    var count: Int
    /// A row, or nil while it is on its way.
    var row: (Int) -> DataRow?
    var sort: (col: Int, desc: Bool)?
    /// The rows shown are the ones from before; the new ones are on their way.
    var dim = false
    /// What the rows were asked by: another order or filter starts at the top again.
    var top: AnyHashable = 0
    /// Where the widths a person set are kept.
    var widthsKey: String?
    var editing: GridEditing?
    var menu: ((GridSpot) -> [MenuEntry])?
    var onRange: ((Range<Int>) -> Void)?
    var onOpen: ((Int) -> Void)?
    var onCopy: ((GridSpot) -> Void)?
    var onUndo: (() -> Void)?
}

/// Rows and columns with nothing around them: the one table of the Data place, for every database.
/// Only the rows in view exist, so a million of them scroll like ten.
struct DataGrid<Head: View>: View {
    let content: GridContent
    let handle: GridHandle
    /// What must stay clear at the foot: the pill of changes, the places on a phone.
    var foot: CGFloat = 0
    /// What a column's name opens.
    let head: ((Int, @escaping () -> Void) -> Head)?
    @State private var asked: AskedHead?
    @Environment(\.isWide) private var wide

    init(_ content: GridContent, handle: GridHandle, foot: CGFloat = 0, @ViewBuilder head: @escaping (Int, @escaping () -> Void) -> Head) {
        self.content = content
        self.handle = handle
        self.foot = foot
        self.head = head
    }

    fileprivate struct AskedHead: Identifiable, Equatable {
        let col: Int
        let rect: CGRect
        var id: Int { col }
    }

    var body: some View {
        let grid = GridHost(content: content, handle: handle, foot: foot, openHead: asked?.col, onHead: head == nil ? nil : { asked = AskedHead(col: $0, rect: $1) })
        #if os(macOS)
        grid.popover(item: $asked, attachmentAnchor: .rect(.rect(asked?.rect ?? .zero)), arrowEdge: .bottom) { at in card(at) }
        #else
        if wide {
            grid.popover(item: $asked, attachmentAnchor: .rect(.rect(asked?.rect ?? .zero)), arrowEdge: .top) { at in card(at) }
        } else {
            grid.dialog(item: $asked) { at in
                DialogFrame(content.columns.indices.contains(at.col) ? content.columns[at.col].name : "") { head?(at.col) { asked = nil } }
            }
        }
        #endif
    }

    private func card(_ at: AskedHead) -> some View {
        head?(at.col) { asked = nil }
            .padding(8)
            .frame(width: 272)
            .environment(\.ground, .over)
            .presentationBackground { Rectangle().fill(.surface).environment(\.ground, .over) }
    }
}

extension DataGrid where Head == EmptyView {
    /// A grid whose columns open nothing.
    init(_ content: GridContent, handle: GridHandle, foot: CGFloat = 0) {
        self.content = content
        self.handle = handle
        self.foot = foot
        head = nil
    }
}

// MARK: - Sizes

/// The fonts and measures of the grid, at the size the reader asked for.
@MainActor
struct GridLook {
    let value, name, type, word: CTFont
    let row, head: CGFloat
    /// What stands before the first column: on the Mac the button that opens a row.
    let gutter: CGFloat
    /// The advance of one character of a value.
    let mono: CGFloat

    static let pad: CGFloat = 12
    static let narrowest: CGFloat = 72
    /// Where a column stops by itself; a longer value is cut there, and read whole in its row.
    static let widest: CGFloat = 320
    /// What a drag can make of it.
    static let drag: ClosedRange<CGFloat> = 56...1200

    init(opens: Bool) {
        #if os(macOS)
        value = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        name = NSFont.systemFont(ofSize: 13, weight: .medium)
        type = NSFont.systemFont(ofSize: 12)
        word = NSFontManager.shared.convert(NSFont.systemFont(ofSize: 12), toHaveTrait: .italicFontMask)
        row = 36
        head = 40
        gutter = opens ? 36 : 8
        #else
        let text = UIFont.preferredFont(forTextStyle: .footnote), small = UIFont.preferredFont(forTextStyle: .caption1)
        value = UIFont.monospacedSystemFont(ofSize: text.pointSize, weight: .regular) as CTFont
        name = UIFont.systemFont(ofSize: text.pointSize, weight: .medium) as CTFont
        type = small as CTFont
        word = UIFont.italicSystemFont(ofSize: small.pointSize) as CTFont
        row = max(44, ceil(text.lineHeight) + 24)
        head = max(44, ceil(text.lineHeight) + 24)
        gutter = 8
        #endif
        mono = GridLook.width("0", value)
    }

    static func line(_ text: String, _ font: CTFont) -> CTLine {
        CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font, kCTForegroundColorFromContextAttributeName: true] as CFDictionary))
    }

    static func width(_ text: String, _ font: CTFont) -> CGFloat { CTLineGetTypographicBounds(line(text, font), nil, nil, nil) }

    /// The width that shows the name, the type and the longest value whole.
    func natural(_ column: GridColumn) -> CGFloat {
        let head = Self.width(column.name, name) + (column.type.map { Self.width($0, type) + 6 } ?? 0) + 20
        return max(Self.narrowest, ceil(max(head, CGFloat(column.longest) * mono) + 2 * Self.pad))
    }

    /// The widths a table opens with: every column as wide as it needs up to a limit, and what is
    /// left of the window goes to the columns that were cut.
    static func fit(_ natural: [CGFloat], room: CGFloat) -> [CGFloat] {
        var widths = natural.map { min($0, widest) }
        var left = room - widths.reduce(0, +)
        var cut = natural.indices.filter { natural[$0] > widths[$0] }
        while !cut.isEmpty, left >= CGFloat(cut.count) {
            let share = floor(left / CGFloat(cut.count))
            for i in cut {
                let more = min(share, natural[i] - widths[i])
                widths[i] += more
                left -= more
            }
            cut = cut.filter { natural[$0] > widths[$0] }
        }
        return widths
    }
}

/// The widths a person gave a table's columns, by name, kept on this device.
enum GridWidths {
    static func read(_ key: String?) -> [String: CGFloat] {
        guard let key, let kept = UserDefaults.standard.dictionary(forKey: "servera.grid." + key) else { return [:] }
        return kept.compactMapValues { ($0 as? Double).map { CGFloat($0) } }
    }

    static func write(_ key: String?, _ widths: [String: CGFloat]) {
        guard let key else { return }
        UserDefaults.standard.set(widths.mapValues(Double.init), forKey: "servera.grid." + key)
    }
}
