import SwiftUI
#if os(macOS)
import AppKit
typealias GridBase = NSView
typealias GridColor = NSColor
#else
import UIKit
typealias GridBase = UIView
typealias GridColor = UIColor
#endif

// The grid itself, drawn by hand on both systems. A scroll view carries an empty document as large as
// all rows together; over it lies one stage as large as the window, which holds the few rows in view,
// the names above them, and the first column in its place while the others pass under it.

@MainActor
enum GridInk {
    static let bg = GridColor(Ink.bg.color()), subtle = GridColor(Ink.bgSubtle.color()), selected = GridColor(Ink.surface2.color())
    static let line = GridColor(Ink.border.color()), strong = GridColor(Ink.borderStrong.color())
    static let fg = GridColor(Ink.fg.color()), muted = GridColor(Ink.fgMuted.color()), faint = GridColor(Ink.fgSubtle.color())
    static let change = GridColor(Ink.change.color()), soft = GridColor(Ink.changeSoft.color())
}

/// Where every column stands.
struct GridLayout: Equatable {
    var widths: [CGFloat] = []
    var lefts: [CGFloat] = []
    var gutter: CGFloat = 0
    var total: CGFloat = 0
    /// Where the first column ends: the others pass under it.
    var frozen: CGFloat { gutter + (widths.first ?? 0) }

    init() {}
    init(_ widths: [CGFloat], gutter: CGFloat) {
        self.widths = widths
        self.gutter = gutter
        var x = gutter
        for width in widths { lefts.append(x); x += width }
        total = x
    }

    /// The columns to be seen in a window that begins at `x`, without the first.
    func seen(_ x: CGFloat, _ width: CGFloat) -> [Int] {
        widths.indices.dropFirst().filter { lefts[$0] + widths[$0] > x + frozen && lefts[$0] < x + width }
    }

    func column(at point: CGFloat, scrolled x: CGFloat) -> Int? {
        if point < frozen { return widths.isEmpty ? nil : 0 }
        return widths.indices.dropFirst().first { point + x >= lefts[$0] && point + x < lefts[$0] + widths[$0] }
    }

    func rect(_ col: Int, scrolled x: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: col == 0 ? 0 : lefts[col] - x, y: 0, width: col == 0 ? frozen : widths[col], height: height)
    }
}

extension CGContext {
    /// A line of text in the current colour, its end cut where the room ends.
    func write(_ line: CTLine, _ rect: CGRect, end: Bool = false) {
        var ascent: CGFloat = 0, descent: CGFloat = 0
        var width = CTLineGetTypographicBounds(line, &ascent, &descent, nil), shown = line
        if width > rect.width + 0.5 {
            let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
            let font = runs.first.flatMap { (CTRunGetAttributes($0) as NSDictionary)[kCTFontAttributeName as String] }
            let dots = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, "…" as CFString, [kCTFontAttributeName: font as CFTypeRef? as Any, kCTForegroundColorFromContextAttributeName: true] as CFDictionary))
            guard let cut = CTLineCreateTruncatedLine(line, rect.width, .end, dots) else { return }
            shown = cut
            width = CTLineGetTypographicBounds(cut, nil, nil, nil)
        }
        textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        textPosition = CGPoint(x: end ? rect.maxX - width : rect.minX, y: round((rect.midY + (ascent - descent) / 2) * 2) / 2)
        CTLineDraw(shown, self)
    }

    func box(_ rect: CGRect, _ color: GridColor) {
        setFillColor(color.cgColor)
        fill(rect)
    }

    func box(_ rect: CGRect, radius: CGFloat, _ color: GridColor) {
        setFillColor(color.cgColor)
        addPath(CGPath(roundedRect: rect, cornerWidth: min(radius, rect.width / 2), cornerHeight: min(radius, rect.height / 2), transform: nil))
        fillPath()
    }

    func ring(_ rect: CGRect, radius: CGFloat, width: CGFloat, _ color: GridColor) {
        setStrokeColor(color.cgColor)
        setLineWidth(width)
        addPath(CGPath(roundedRect: rect.insetBy(dx: width / 2, dy: width / 2), cornerWidth: radius, cornerHeight: radius, transform: nil))
        strokePath()
    }

    func icon(_ icon: Icons, _ rect: CGRect, _ color: GridColor) {
        setStrokeColor(color.cgColor)
        setLineWidth(1.75 * rect.width / 24)
        setLineCap(.round)
        setLineJoin(.round)
        addPath(DSIconShape(icon: icon).path(in: rect).cgPath)
        strokePath()
    }
}

/// A view that draws itself, the same way up on both systems.
class GridCanvas: GridBase {
    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(macOS)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        #else
        isOpaque = true
        contentMode = .redraw
        #endif
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func paint(_ context: CGContext) {}

    #if os(macOS)
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func draw(_ dirty: NSRect) { if let context = NSGraphicsContext.current?.cgContext { paint(context) } }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func redraw() { needsDisplay = true }
    #else
    override func draw(_ rect: CGRect) { if let context = UIGraphicsGetCurrentContext() { paint(context) } }
    func redraw() { setNeedsDisplay() }
    #endif
}

// MARK: - A row

final class GridRowView: GridCanvas {
    struct Look: Equatable {
        var index = -1
        var row: DataRow?
        /// The column the hand is on, or none.
        var active = -1
        var selected = false
        var hovered = false
        var pressed = false
        var opens = false
        var x: CGFloat = 0
        var layout = GridLayout()
        /// The column being changed, whose editor lies over it.
        var editing = -1
    }

    private(set) var look = Look()
    private var columns: [GridColumn] = []
    private var fonts: GridLook?
    private var lines: [Int: CTLine] = [:]
    private var label: String?

    func show(_ next: Look, _ columns: [GridColumn], _ fonts: GridLook) {
        guard next != look || columns != self.columns || self.fonts?.mono != fonts.mono else { return }
        if next.row != look.row || columns != self.columns || self.fonts?.mono != fonts.mono { lines = [:]; label = nil }
        look = next
        self.columns = columns
        self.fonts = fonts
        redraw()
    }

    /// What stands in a cell, in one line, and whether it is a value or a word about one.
    private func words(_ col: Int) -> (text: String, word: Bool)? {
        guard let row = look.row, row.cells.indices.contains(col) else { return nil }
        switch row.cells[col] {
        case .none: return row.blank.indices.contains(col) && !row.blank[col].isEmpty ? (row.blank[col], true) : nil
        case .null: return ("NULL", true)
        case .text(""): return ("empty", true)
        case .text(let value):
            if columns[col].kind == .binary, let binary = BinaryValue(value, cut: row.cut.contains(col)) { return (binary.text, true) }
            // More than this never fits a cell.
            let line = value.count > 200 ? String(value.prefix(200)) : value
            return (line.contains(where: \.isNewline) || line.contains("\t") ? line.swapping(#"\s*\n\s*|\t"#, " ") : line, false)
        }
    }

    private func line(_ col: Int) -> CTLine? {
        if let line = lines[col] { return line }
        guard let fonts, let (text, word) = words(col) else { return nil }
        let line = GridLook.line(text, word ? fonts.word : fonts.value)
        lines[col] = line
        return line
    }

    override func paint(_ context: CGContext) {
        guard fonts != nil else { return }
        let whole = look.row?.state != nil, height = bounds.height - 1
        let ground = look.selected || look.pressed ? GridInk.selected : look.active >= 0 || look.hovered ? GridInk.subtle : GridInk.bg
        context.box(bounds, whole ? GridInk.bg : ground)
        if whole { context.box(bounds, GridInk.soft) }

        for col in look.layout.seen(look.x, bounds.width) {
            context.saveGState()
            let rect = look.layout.rect(col, scrolled: look.x, height: height)
            context.clip(to: CGRect(x: max(rect.minX, look.layout.frozen), y: 0, width: bounds.width, height: bounds.height))
            cell(context, col, rect, whole: whole)
            context.restoreGState()
        }
        if !look.layout.widths.isEmpty {
            let rect = look.layout.rect(0, scrolled: look.x, height: height)
            cell(context, 0, rect, whole: whole)
            if look.opens, look.active >= 0 || look.hovered {
                context.icon(.maximize, CGRect(x: 15, y: rect.midY - 7, width: 14, height: 14), GridInk.faint)
            }
            if look.x > 0 { context.box(CGRect(x: rect.maxX - 1, y: 0, width: 1, height: bounds.height), GridInk.strong) }
        }
        context.box(CGRect(x: 0, y: height, width: bounds.width, height: 1), GridInk.line)
    }

    private func cell(_ context: CGContext, _ col: Int, _ rect: CGRect, whole: Bool) {
        let changed = !whole && look.row?.changed.contains(col) == true
        if changed {
            context.box(CGRect(x: rect.minX, y: 0, width: rect.width, height: bounds.height), GridInk.bg)
            context.box(CGRect(x: rect.minX, y: 0, width: rect.width, height: bounds.height), GridInk.soft)
        }
        var inside = rect.insetBy(dx: GridLook.pad, dy: 0)
        if col == 0 { inside.origin.x += look.layout.gutter; inside.size.width -= look.layout.gutter }
        guard look.row != nil else {
            if col < 8 { context.box(CGRect(x: inside.minX, y: inside.midY - 4, width: inside.width / 2, height: 8), radius: 4, GridInk.selected) }
            return
        }
        if look.editing != col, let line = line(col) {
            let word = words(col)?.word == true
            context.setFillColor((whole || changed ? GridInk.change : word ? GridInk.faint : GridInk.fg).cgColor)
            context.write(line, inside, end: columns[col].end)
            if look.row?.state == .removed {
                let width = min(inside.width, CTLineGetTypographicBounds(line, nil, nil, nil))
                context.box(CGRect(x: columns[col].end ? inside.maxX - width : inside.minX, y: rect.midY, width: width, height: 1), GridInk.change)
            }
        }
        if look.active == col, look.editing < 0 {
            let x = col == 0 ? look.layout.gutter : rect.minX
            context.ring(CGRect(x: x, y: 0, width: rect.maxX - x, height: rect.height), radius: Corner.xs, width: 1.5, GridInk.fg)
        }
    }

    /// The row read out: each name with its value.
    var spoken: String {
        if let label { return label }
        guard look.row != nil else { return "Loading" }
        var parts = columns.indices.prefix(12).compactMap { col in words(col).map { "\(columns[col].name): \($0.text)" } }
        if look.row?.state == .new { parts.insert("New row, not applied", at: 0) }
        if look.row?.state == .removed { parts.insert("Will be deleted", at: 0) }
        if look.row?.changed.isEmpty == false { parts.insert("Changed, not applied", at: 0) }
        label = parts.joined(separator: ", ")
        return label!
    }
}

// MARK: - The names

final class GridHeadView: GridCanvas {
    struct Look: Equatable {
        var columns: [GridColumn] = []
        var layout = GridLayout()
        var x: CGFloat = 0
        var sorted = -1
        var desc = false
        /// The name that is open, and the one under the pointer.
        var open = -1
        var hovered = -1
        /// The name the arrows are on.
        var active = -1
        var presses = false
        /// The column whose end is under the pointer.
        var edge = -1
    }

    private(set) var look = Look()
    private var fonts: GridLook?

    func show(_ next: Look, _ fonts: GridLook) {
        guard next != look || self.fonts?.mono != fonts.mono else { return }
        look = next
        self.fonts = fonts
        redraw()
    }

    /// The name's capsule, from its own column's start.
    func capsule(_ col: Int) -> CGRect {
        guard let fonts else { return .zero }
        let column = look.columns[col]
        var rect = look.layout.rect(col, scrolled: look.x, height: bounds.height - 1)
        if col == 0 { rect.origin.x += look.layout.gutter; rect.size.width -= look.layout.gutter }
        let wanted = GridLook.width(column.name, fonts.name) + (column.type.map { GridLook.width($0, fonts.type) + 6 } ?? 0) + (look.sorted == col ? 20 : 0) + 20
        let width = min(ceil(wanted), rect.width - 4), height = min(bounds.height - 8, 28 * max(1, (bounds.height - 1) / 43))
        return CGRect(x: column.end ? rect.maxX - 2 - width : rect.minX + 2, y: rect.midY - height / 2, width: width, height: height)
    }

    override func paint(_ context: CGContext) {
        context.box(bounds, GridInk.bg)
        for col in look.layout.seen(look.x, bounds.width) {
            context.saveGState()
            context.clip(to: CGRect(x: look.layout.frozen, y: 0, width: bounds.width, height: bounds.height))
            name(context, col)
            context.restoreGState()
        }
        if !look.layout.widths.isEmpty { name(context, 0) }
        if look.x > 0 { context.box(CGRect(x: look.layout.frozen - 1, y: 0, width: 1, height: bounds.height), GridInk.strong) }
        context.box(CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1), GridInk.line)
    }

    private func name(_ context: CGContext, _ col: Int) {
        guard let fonts, look.columns.indices.contains(col) else { return }
        let column = look.columns[col], rect = capsule(col)
        if look.open == col || look.hovered == col || look.active == col, look.presses { context.box(rect, radius: rect.height / 2, GridInk.selected) }
        if look.active == col { context.ring(rect, radius: rect.height / 2 - 1, width: 1.5, GridInk.fg) }
        var room = rect.insetBy(dx: 10, dy: 0)
        if look.sorted == col {
            context.icon(look.desc ? .arrowDown : .arrowUp, CGRect(x: room.maxX - 14, y: room.midY - 7, width: 14, height: 14), GridInk.fg)
            room.size.width -= 20
        }
        let line = GridLook.line(column.name, fonts.name), width = min(room.width, CTLineGetTypographicBounds(line, nil, nil, nil))
        context.setFillColor(GridInk.fg.cgColor)
        context.write(line, CGRect(x: room.minX, y: room.minY, width: width + 1, height: room.height))
        if let type = column.type, room.width - width > 24 {
            context.setFillColor(GridInk.faint.cgColor)
            context.write(GridLook.line(type, fonts.type), CGRect(x: room.minX + width + 6, y: room.minY, width: room.width - width - 5, height: room.height))
        }
        if look.edge == col {
            let end = look.layout.rect(col, scrolled: look.x, height: 0).maxX
            context.box(CGRect(x: end - 2, y: 8, width: 2, height: bounds.height - 17), radius: 1, GridInk.strong)
        }
    }
}

// MARK: - The stage

/// The part of the grid that is seen.
final class GridStage: GridBase {
    private(set) var content: GridContent
    let handle: GridHandle
    private(set) var fonts: GridLook
    private(set) var layout = GridLayout()
    private(set) var spot: GridSpot?
    private(set) var editing: GridSpot?
    private var own: [String: CGFloat] = [:]
    private var ownKey: String?
    private var natural: [CGFloat] = []
    private var measured: [GridColumn] = []

    private let names = GridHeadView(frame: .zero)
    private let rows = GridRowsBase(frame: .zero)
    private var shown: [Int: GridRowView] = [:]
    private var spare: [GridRowView] = []
    private var range = 0..<0

    /// Set by the scroll view that carries it.
    var onSize: () -> Void = {}
    var scroll: (CGPoint) -> Void = { _ in }
    var offset = CGPoint.zero
    var onHead: ((Int, CGRect) -> Void)?
    var openHead: Int? { didSet { if openHead != oldValue { place() } } }
    private var hovered: (row: Int, head: Int, edge: Int) = (-1, -1, -1)
    private var pressed = -1
    /// The name the arrows went up to, over the rows.
    private var onName: Int?

    /// Rows kept ready above and below what is seen.
    private static let ahead = 6
    /// Both systems lose their precision at around 16 million points: this many rows stay well under it.
    static let most = 300_000

    var count: Int { min(content.count, Self.most) }
    var size: CGSize { CGSize(width: layout.total + 20, height: fonts.head + CGFloat(count) * fonts.row) }

    init(_ content: GridContent, handle: GridHandle) {
        self.content = content
        self.handle = handle
        fonts = GridLook(opens: content.onOpen != nil)
        spot = handle.spot
        super.init(frame: .zero)
        #if os(macOS)
        wantsLayer = true
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.table)
        #else
        clipsToBounds = true
        addInteraction(UIContextMenuInteraction(delegate: self))
        #endif
        addSubview(rows)
        addSubview(names)
        handle.stage = self
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ next: GridContent) {
        content = next
        if ownKey != next.widthsKey { ownKey = next.widthsKey; own = GridWidths.read(next.widthsKey) }
        if let spot, spot.row >= count || spot.col >= next.columns.count { self.spot = nil; handle.spot = nil }
        measure()
        let dim: CGFloat = next.dim ? 0.4 : 1
        #if os(macOS)
        setAccessibilityLabel(next.label)
        if rows.alphaValue != dim { NSAnimationContext.runAnimationGroup { $0.duration = Motion.surfaceTime; rows.animator().alphaValue = dim } }
        #else
        accessibilityLabel = next.label
        if rows.alpha != dim { UIView.animate(withDuration: Motion.surfaceTime) { self.rows.alpha = dim } }
        #endif
        place()
    }

    func relook() {
        fonts = GridLook(opens: content.onOpen != nil)
        measured = []
        measure()
        place()
    }

    private func measure() {
        if measured != content.columns {
            measured = content.columns
            natural = measured.map(fonts.natural)
        }
        var fitted = GridLook.fit(natural.indices.map { own[measured[$0].name] ?? natural[$0] }, room: bounds.width - fonts.gutter - 20)
        // On a phone the first column stays in view, and leaves room for the others.
        if bounds.width < Size.wide, let first = fitted.first { fitted[0] = min(first, max(148, fonts.mono * 16)) }
        for i in fitted.indices { fitted[i] = own[measured[i].name] ?? fitted[i] }
        let next = GridLayout(fitted, gutter: fonts.gutter)
        if next != layout { layout = next }
        onSize()
    }

    /// Puts everything where the scroll view stands.
    func place() {
        guard bounds.width > 0 else { return }
        handle.offset = offset
        let x = max(0, min(offset.x, max(0, size.width - bounds.width))), y = offset.y
        names.frame = CGRect(x: 0, y: 0, width: bounds.width, height: fonts.head)
        rows.frame = CGRect(x: 0, y: fonts.head, width: bounds.width, height: max(0, bounds.height - fonts.head))
        names.show(.init(columns: content.columns, layout: layout, x: x, sorted: content.sort?.col ?? -1, desc: content.sort?.desc ?? false,
                         open: openHead ?? -1, hovered: hovered.head, active: onName ?? -1, presses: onHead != nil, edge: hovered.edge), fonts)

        let first = max(0, Int(floor(y / fonts.row)) - Self.ahead), last = min(count, Int(ceil((y + rows.frame.height) / fonts.row)) + Self.ahead)
        let next = first..<max(first, last)
        for (index, view) in shown where !next.contains(index) {
            shown[index] = nil
            view.isHidden = true
            spare.append(view)
        }
        let span = spot.flatMap { $0.to == nil ? nil : $0.span }
        for index in next {
            let view = shown[index] ?? spare.popLast() ?? GridRowView(frame: .zero)
            if view.superview == nil { rows.addSubview(view) }
            if shown[index] == nil { shown[index] = view; view.isHidden = false }
            view.frame = CGRect(x: 0, y: CGFloat(index) * fonts.row - y, width: bounds.width, height: fonts.row)
            view.show(.init(index: index, row: content.row(index), active: span == nil && spot?.row == index ? spot!.col : -1, selected: span?.contains(index) == true,
                            hovered: hovered.row == index, pressed: pressed == index, opens: fonts.gutter > 8, x: x, layout: layout,
                            editing: editing?.row == index ? editing!.col : -1), content.columns, fonts)
        }
        if next != range {
            range = next
            // Not while the view above is being made.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.content.onRange?(self.range)
                self.speak()
            }
        }
        placeEditor(x)
    }

    private func speak() {
        #if os(macOS)
        setAccessibilityChildren(shown.sorted { $0.key < $1.key }.map { index, view in
            view.setAccessibilityElement(true)
            view.setAccessibilityRole(.row)
            view.setAccessibilityLabel(view.spoken)
            view.setAccessibilityIndex(index)
            return view
        })
        #else
        let heads = content.columns.indices.map { col in
            let element = GridPressable(accessibilityContainer: self) { [weak self] in self?.press(head: col) }
            element.accessibilityLabel = content.columns[col].name
            element.accessibilityValue = content.sort?.col == col ? (content.sort!.desc ? "Descending" : "Ascending") : nil
            element.accessibilityTraits = onHead == nil ? .header : .button
            element.accessibilityFrameInContainerSpace = names.capsule(col)
            return element
        }
        let lines = shown.sorted { $0.key < $1.key }.map { index, view in
            let element = GridPressable(accessibilityContainer: self) { [weak self] in self?.content.onOpen?(index) }
            element.accessibilityLabel = view.spoken
            element.accessibilityTraits = content.onOpen == nil ? .staticText : .button
            element.accessibilityFrameInContainerSpace = convert(view.frame, from: rows)
            return element
        }
        accessibilityElements = heads + lines
        #endif
    }

    // MARK: What is under a point

    enum Hit: Equatable { case head(Int), edge(Int), opener(Int), cell(Int, Int), nothing }

    func hit(_ point: CGPoint) -> Hit {
        let x = max(0, min(offset.x, max(0, size.width - bounds.width)))
        if point.y < fonts.head {
            #if os(macOS)
            if let edge = layout.widths.indices.last(where: { abs(layout.rect($0, scrolled: x, height: 0).maxX - point.x) <= 4 && ($0 == 0 || layout.rect($0, scrolled: x, height: 0).maxX > layout.frozen) }) { return .edge(edge) }
            #endif
            guard let col = layout.column(at: point.x, scrolled: x) else { return .nothing }
            return .head(col)
        }
        let row = Int(floor((point.y - fonts.head + offset.y) / fonts.row))
        guard row >= 0, row < count, content.row(row) != nil else { return .nothing }
        if fonts.gutter > 8, point.x < fonts.gutter { return .opener(row) }
        return .cell(row, layout.column(at: point.x, scrolled: x) ?? max(0, layout.widths.count - 1))
    }

    func press(head col: Int) { onHead?(col, names.capsule(col)) }

    func menuEntries(_ row: Int, _ col: Int) -> [MenuEntry] {
        if let spot, spot.to != nil, spot.span.contains(row) { return content.menu?(spot) ?? [] }
        return content.menu?(GridSpot(row: row, col: col)) ?? []
    }

    // MARK: Going somewhere

    func set(_ next: GridSpot?) {
        spot = next
        onName = nil
        handle.spot = next
        place()
    }

    func go(to next: GridSpot, edit: Bool = false) {
        guard next.row < count, next.col < layout.widths.count else { return }
        set(next)
        reveal(next.to ?? next.row, next.col)
        if edit { begin(next.row, next.col) } else { takeFocus() }
    }

    func reveal(_ row: Int, _ col: Int) {
        var to = offset
        let top = CGFloat(row) * fonts.row, room = bounds.height - fonts.head - 56
        if top < to.y { to.y = top } else if top + fonts.row > to.y + room { to.y = top + fonts.row - room }
        if col > 0 {
            let left = layout.lefts[col], right = left + layout.widths[col] + 20
            if left - layout.frozen < to.x { to.x = left - layout.frozen } else if right > to.x + bounds.width { to.x = min(right - bounds.width, left - layout.frozen) }
        } else { to.x = 0 }
        to.y = max(0, min(to.y, max(0, size.height - 1)))
        if to != offset { scroll(to) }
    }

    /// The first row whose top is in view.
    var topRow: Int { max(0, min(count - 1, Int((offset.y / fonts.row).rounded()))) }
    var screen: Int { max(1, Int((bounds.height - fonts.head - 56) / fonts.row) - 1) }

    func resize(_ col: Int, to width: CGFloat) {
        own[content.columns[col].name] = round(min(max(width, GridLook.drag.lowerBound), GridLook.drag.upperBound))
        measure()
        place()
    }

    func keepWidths() { GridWidths.write(ownKey, own) }
    func whole(_ col: Int) { resize(col, to: natural[col]); keepWidths() }

    // MARK: Hands, by system

    #if os(macOS)
    private var editor: GridFieldEditor?
    private var drag: (col: Int, from: CGFloat, width: CGFloat)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func takeFocus() { window?.makeFirstResponder(self) }

    override func setFrameSize(_ size: NSSize) {
        let changed = size != frame.size
        super.setFrameSize(size)
        if changed { measure(); place() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { hover(event) }
    override func mouseEntered(with event: NSEvent) { hover(event) }
    override func mouseExited(with event: NSEvent) { hovered = (-1, -1, -1); NSCursor.arrow.set(); place() }

    private func hover(_ event: NSEvent) {
        var next = (row: -1, head: -1, edge: -1)
        let at = convert(event.locationInWindow, from: nil)
        switch hit(at) {
        case .edge(let col): next.edge = col
        case .head(let col): if names.capsule(col).contains(at) { next.head = col }
        case .opener(let row), .cell(let row, _): next.row = row
        case .nothing: break
        }
        if let drag { next = (-1, -1, drag.col) }
        (next.edge >= 0 ? NSCursor.resizeLeftRight : .arrow).set()
        guard next != hovered else { return }
        hovered = next
        switch hit(at) {
        case .opener: toolTip = "Open Row"
        case .head(let col) where next.head == col: toolTip = [content.columns[col].name, content.columns[col].type].compactMap { $0 }.joined(separator: " ")
        default: toolTip = nil
        }
        place()
    }

    override func mouseDown(with event: NSEvent) {
        let at = convert(event.locationInWindow, from: nil)
        endEditing(keep: true)
        window?.makeFirstResponder(self)
        switch hit(at) {
        case .edge(let col):
            if event.clickCount == 2 { whole(col) } else { drag = (col, at.x, layout.widths[col]) }
        case .head(let col): if names.capsule(col).contains(at) { press(head: col) }
        case .opener(let row): content.onOpen?(row)
        case .cell(let row, let col):
            if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
            if event.modifierFlags.contains(.shift), let spot { set(GridSpot(row: spot.row, col: spot.col, to: row)) }
            else if event.clickCount == 2 { begin(row, col) }
            else { set(GridSpot(row: row, col: col)) }
        case .nothing: set(nil)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let at = convert(event.locationInWindow, from: nil)
        if let drag { resize(drag.col, to: drag.width + at.x - drag.from); return }
        guard let spot, editing == nil else { return }
        autoscroll(with: event)
        let row = max(0, min(count - 1, Int(floor((at.y - fonts.head + offset.y) / fonts.row))))
        let next = GridSpot(row: spot.row, col: spot.col, to: row == spot.row && spot.to == nil ? nil : row)
        if next != spot { set(next); reveal(row, spot.col) }
    }

    override func mouseUp(with event: NSEvent) { if drag != nil { drag = nil; keepWidths() } }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard case .cell(let row, let col) = hit(convert(event.locationInWindow, from: nil)), content.menu != nil else { return nil }
        endEditing(keep: true)
        takeFocus()
        if spot?.to == nil || spot?.span.contains(row) == false { set(GridSpot(row: row, col: col)) }
        return GridMenu.make(menuEntries(row, col))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        MacEscape.add(self)
    }

    override func keyDown(with event: NSEvent) {
        guard act(event) else { return super.keyDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.modifierFlags.contains(.command) else { return false }
        if event.charactersIgnoringModifiers == "z", !event.modifierFlags.contains(.shift), let undo = content.onUndo { undo(); return true }
        return super.performKeyEquivalent(with: event)
    }

    private func act(_ event: NSEvent) -> Bool {
        guard editing == nil, count > 0, !layout.widths.isEmpty else { return false }
        let mod = event.modifierFlags.contains(.command), shift = event.modifierFlags.contains(.shift)
        let at = spot ?? GridSpot(row: topRow, col: 0), reach = at.to ?? at.row
        func down(_ to: Int) {
            let row = max(0, min(count - 1, to))
            let next = shift ? GridSpot(row: at.row, col: at.col, to: row) : GridSpot(row: row, col: at.col)
            set(next)
            reveal(row, at.col)
        }
        func across(_ to: Int) {
            let next = GridSpot(row: at.row, col: max(0, min(layout.widths.count - 1, to)))
            set(next)
            reveal(next.row, next.col)
        }
        if let col = onName, layout.widths.indices.contains(col) {
            func to(_ next: Int) { onName = max(0, min(layout.widths.count - 1, next)); reveal(topRow, onName!); place() }
            switch event.specialKey {
            case .rightArrow: to(mod ? .max : col + 1); return true
            case .leftArrow: to(mod ? 0 : col - 1); return true
            case .downArrow: go(to: GridSpot(row: 0, col: col)); return true
            case .carriageReturn, .enter: press(head: col); return true
            default: break
            }
            if event.characters == " " { press(head: col); return true }
            if event.keyCode == 53 { set(nil); return true }
            return false
        }
        if event.specialKey == .upArrow, spot != nil, reach == 0, !mod, !shift, onHead != nil {
            let col = at.col
            set(nil)
            onName = col
            place()
            return true
        }
        switch event.specialKey {
        case .downArrow: down(spot == nil ? at.row : mod ? count - 1 : reach + 1); return true
        case .upArrow: down(spot == nil ? at.row : mod ? 0 : reach - 1); return true
        case .rightArrow: across(spot == nil ? 0 : mod ? layout.widths.count - 1 : at.col + 1); return true
        case .leftArrow: across(mod ? 0 : at.col - 1); return true
        case .home: if mod { down(0) } else { across(0) }; return true
        case .end: if mod { down(count - 1) } else { across(layout.widths.count - 1) }; return true
        case .pageDown: down(reach + screen); return true
        case .pageUp: down(reach - screen); return true
        default: break
        }
        if event.keyCode == 53 {
            guard let spot else { return false }
            set(spot.to == nil ? nil : GridSpot(row: spot.row, col: spot.col))
            return true
        }
        guard let spot, content.row(spot.row) != nil else { return false }
        switch event.specialKey {
        case .carriageReturn, .enter, .f2: begin(spot.row, spot.col); return true
        case .backspace, .delete, .deleteForward:
            guard let edit = content.editing else { return false }
            if mod { edit.remove(spot.span) } else if edit.can(spot.row, spot.col) { edit.set(spot.row, spot.col, edit.nullable(spot.col) ? nil : "") }
            return true
        default: break
        }
        guard !mod, !event.modifierFlags.contains(.control), let typed = event.characters, typed.count == 1, let scalar = typed.unicodeScalars.first, scalar.value >= 32,
              !(0xF700...0xF8FF).contains(scalar.value) else { return false }
        if typed == " " { content.onOpen?(spot.row); return true }
        // Typing over a cell replaces what is in it, as in a sheet.
        guard content.editing?.can(spot.row, spot.col) == true else { return false }
        begin(spot.row, spot.col, typing: typed)
        return true
    }

    @objc func copy(_ sender: Any?) { if let spot { content.onCopy?(spot) } }
    @objc func paste(_ sender: Any?) {
        guard let edit = content.editing, let text = NSPasteboard.general.string(forType: .string) else { return }
        if let sheet = RowText.cells(text, html: NSPasteboard.general.string(forType: .html) ?? "") { edit.paste(spot, sheet) }
        else if let spot, spot.to == nil, edit.can(spot.row, spot.col) { edit.set(spot.row, spot.col, text) }
    }
    override func selectAll(_ sender: Any?) { if count > 0 { set(GridSpot(row: 0, col: spot?.col ?? 0, to: count - 1)) } }
    @objc func undo(_ sender: Any?) { content.onUndo?() }

    // MARK: Changing a cell in its place

    func begin(_ row: Int, _ col: Int, typing: String? = nil) {
        guard let edit = content.editing, edit.can(row, col), let now = content.row(row), !now.cut.contains(col) else { content.onOpen?(row); return }
        set(GridSpot(row: row, col: col))
        reveal(row, col)
        let value: String? = now.cells[col].written
        if let choices = edit.choices(col) {
            let menu = NSMenu()
            for option in choices.map(Optional.some) + (edit.nullable(col) ? [nil] : []) {
                let item = GridMenu.Item(option.map { $0.isEmpty ? "empty" : $0 } ?? "NULL") { edit.set(row, col, option) }
                item.state = option == value && now.cells[col] != .none ? .on : .off
                menu.addItem(item)
            }
            let rect = layout.rect(col, scrolled: offset.x, height: fonts.row)
            menu.popUp(positioning: nil, at: CGPoint(x: rect.minX, y: fonts.head + CGFloat(row + 1) * fonts.row - offset.y), in: self)
            return
        }
        editing = GridSpot(row: row, col: col)
        let editor = GridFieldEditor(value: value, typing: typing, blank: now.cells[col] == .null ? "NULL" : now.cells[col] == .none && now.blank.indices.contains(col) ? now.blank[col] : "", end: content.columns[col].end, font: fonts.value as NSFont) { [weak self] value, then in
            self?.finish(value, then)
        }
        editor.onResize = { [weak self] in self?.place() }
        self.editor = editor
        addSubview(editor)
        place()
        editor.begin()
    }

    private func placeEditor(_ x: CGFloat) {
        guard let editing, let editor else { return }
        let cell = layout.rect(editing.col, scrolled: x, height: fonts.row)
        let left = editing.col == 0 ? layout.gutter : cell.minX, room = cell.maxX - left
        let width = editor.long ? max(room, 480) : room, height = min(240, max(fonts.row + 1, editor.wantedHeight(width)))
        // Near the end of the window it grows the other way.
        let start = editor.long && left + width > bounds.width ? max(layout.gutter, cell.maxX - width) : left
        editor.frame = CGRect(x: start, y: fonts.head + CGFloat(editing.row) * fonts.row - offset.y - 1, width: width, height: height)
        editor.isHidden = editor.frame.maxY < fonts.head
    }

    enum Then { case stay, next, previous, left }

    private func finish(_ value: String??, _ then: Then) {
        guard let at = editing else { return }
        editing = nil
        editor?.removeFromSuperview()
        editor = nil
        if let value { content.editing?.set(at.row, at.col, value) }
        if then != .left { takeFocus() }
        if then == .next || then == .previous, let edit = content.editing {
            let by = then == .next ? 1 : -1
            var col = at.col + by
            while content.columns.indices.contains(col) {
                if edit.can(at.row, col) { begin(at.row, col); return }
                col += by
            }
        }
        place()
    }

    func endEditing(keep: Bool) { editor?.end(keep: keep, .left) }
    #else
    private var held: UIImpactFeedbackGenerator?

    override func layoutSubviews() {
        super.layoutSubviews()
        place()
    }

    override var frame: CGRect {
        didSet { if frame.width != oldValue.width { measure() } }
    }

    func takeFocus() {}
    func begin(_ row: Int, _ col: Int, typing: String? = nil) { content.onOpen?(row) }
    private func placeEditor(_ x: CGFloat) {}
    func endEditing(keep: Bool) {}

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let at = touches.first?.location(in: self) else { return }
        switch hit(at) {
        case .cell(let row, _), .opener(let row): if content.onOpen != nil { pressed = row; place() }
        case .head(let col): if onHead != nil { hovered.head = col; place() }
        default: break
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release() }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { release() }
        guard let at = touches.first?.location(in: self) else { return }
        switch hit(at) {
        case .cell(let row, _), .opener(let row): if pressed == row { content.onOpen?(row) }
        case .head(let col): if hovered.head == col { press(head: col) }
        default: break
        }
    }

    private func release() {
        guard pressed >= 0 || hovered.head >= 0 else { return }
        pressed = -1
        hovered.head = -1
        UIView.transition(with: self, duration: Motion.pressTime, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.place() }
    }

    fileprivate func rowView(_ row: Int) -> UIView? { shown[row] }
    #endif
}

#if os(macOS)
extension GridStage: MacEscapeKeeper {
    var keepsEscape: Bool { spot != nil && window?.firstResponder === self }
}

/// Holds the rows; the names lie over it.
final class GridRowsBase: NSView {
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; clipsToBounds = true }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
enum GridMenu {
    final class Item: NSMenuItem {
        private let run: () -> Void
        init(_ title: String, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(go), keyEquivalent: "")
            target = self
        }
        @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
        @objc private func go() { run() }
    }

    static func make(_ entries: [MenuEntry]) -> NSMenu? {
        guard !entries.isEmpty else { return nil }
        let menu = NSMenu()
        for entry in entries {
            switch entry {
            case .line: menu.addItem(.separator())
            case .item(let title, _, let run): menu.addItem(Item(title, run: run))
            }
        }
        return menu
    }
}

/// A cell being changed, in its own place. Enter keeps the value, Escape leaves it, Tab goes on to
/// the next one.
final class GridFieldEditor: NSView, NSTextViewDelegate {
    private let text: NSTextView
    private let scroll = NSScrollView()
    private let was: String?
    private let typing: String?
    /// What stands there while nothing is typed: "NULL", "required".
    private let blank: String
    private let end: Bool
    private var done: ((String??, GridStage.Then) -> Void)?
    /// Its own, that ends with it: the window's would go on changing a value nobody sees any more.
    private let undoing = UndoManager()
    var onResize: () -> Void = {}

    init(value: String?, typing: String?, blank: String, end: Bool, font: NSFont, done: @escaping (String??, GridStage.Then) -> Void) {
        was = value
        self.typing = typing
        self.blank = blank
        self.end = end
        self.done = done
        text = NSTextView(frame: .zero)
        super.init(frame: .zero)
        wantsLayer = true
        text.string = typing ?? value ?? ""
        text.font = font
        text.textColor = GridInk.fg
        text.insertionPointColor = GridInk.change
        text.drawsBackground = false
        text.isRichText = false
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.writingToolsBehavior = .none
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.smartInsertDeleteEnabled = false
        text.textContainerInset = NSSize(width: 7, height: 10)
        text.textContainer?.widthTracksTextView = true
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.delegate = self
        text.setAccessibilityLabel("New value")
        scroll.documentView = text
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        addSubview(scroll)
        paint()
        shadow = NSShadow()
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -3)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Long enough to need more room than its column.
    var long: Bool { text.string.count > 24 || text.string.contains("\n") }

    func wantedHeight(_ width: CGFloat) -> CGFloat {
        let size = (text.string as NSString).boundingRect(with: CGSize(width: width - 24, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: text.font!])
        return ceil(size.height) + 21 + (text.string.hasSuffix("\n") ? 16 : 0)
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        scroll.frame = bounds.insetBy(dx: 1.5, dy: 1.5)
        text.frame.size.width = scroll.contentSize.width
        text.alignment = end && !long ? .right : .left
    }

    override func draw(_ dirty: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.box(bounds, radius: Corner.xs, GridInk.bg)
        context.ring(bounds, radius: Corner.xs, width: 1.5, GridInk.change)
        if !blank.isEmpty, text.string.isEmpty {
            context.setFillColor(GridInk.faint.cgColor)
            context.write(GridLook.line(blank, NSFontManager.shared.convert(.systemFont(ofSize: 12), toHaveTrait: .italicFontMask)), bounds.insetBy(dx: 12, dy: 0), end: end)
        }
    }

    func begin() {
        window?.makeFirstResponder(text)
        if typing == nil { text.selectAll(nil) } else { text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0)) }
    }

    func end(keep: Bool, _ then: GridStage.Then) {
        guard let done else { return }
        self.done = nil
        let value = text.string
        // Another newline than the one that came would be a change nobody made.
        done(keep && value != (was ?? "") ? .some(value) : nil, then)
    }

    func textDidChange(_ notification: Notification) { paint(); needsDisplay = true; needsLayout = true; onResize() }

    /// JSON has its colours while it is changed; any other value is text.
    private func paint() {
        guard let storage = text.textStorage, let font = text.font, !text.hasMarkedText() else { return }
        let looks = Syntax.looksJSON(text.string) ? Syntax.looks(text.string, .json) : []
        CodePaint(base: [.font: font, .foregroundColor: GridInk.fg], ground: .page).paint(storage, looks, afresh: false)
    }
    func textDidEndEditing(_ notification: Notification) { end(keep: true, .left) }

    func undoManager(for view: NSTextView) -> UndoManager? { undoing }

    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(cancelOperation(_:)): end(keep: false, .stay)
        case #selector(insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { view.insertNewlineIgnoringFieldEditor(nil) } else { end(keep: true, .stay) }
        case #selector(insertTab(_:)): end(keep: true, .next)
        case #selector(insertBacktab(_:)): end(keep: true, .previous)
        default: return false
        }
        return true
    }
}

/// The document is as large as all rows; the stage in it is always what is seen.
struct GridHost: NSViewRepresentable {
    let content: GridContent
    let handle: GridHandle
    let foot: CGFloat
    let openHead: Int?
    let onHead: ((Int, CGRect) -> Void)?

    func makeNSView(context: Context) -> GridScroll { GridScroll(content, handle) }

    func updateNSView(_ view: GridScroll, context: Context) {
        view.stage.onHead = onHead
        view.stage.openHead = openHead
        view.foot = foot
        view.show(content)
    }
}

final class GridScroll: NSScrollView {
    private final class Sheet: NSView { override var isFlipped: Bool { true } }
    let stage: GridStage
    private let sheet = Sheet(frame: .zero)
    private let handle: GridHandle
    var foot: CGFloat = 0
    private var restored = false

    init(_ content: GridContent, _ handle: GridHandle) {
        stage = GridStage(content, handle: handle)
        self.handle = handle
        super.init(frame: .zero)
        let start = handle.offset
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        automaticallyAdjustsContentInsets = false
        horizontalScrollElasticity = .none
        documentView = sheet
        sheet.addSubview(stage)
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
        stage.onSize = { [weak self] in self?.fit() }
        stage.scroll = { [weak self] to in
            guard let self else { return }
            contentView.scroll(to: contentView.constrainBoundsRect(CGRect(origin: to, size: contentView.bounds.size)).origin)
            reflectScrolledClipView(contentView)
        }
        handle.offset = start
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // Overridden so that the system scrolls on the main thread, and the stage is never a frame behind.
    override func scrollWheel(with event: NSEvent) { super.scrollWheel(with: event) }

    override func tile() {
        super.tile()
        fit()
        moved()
    }

    func show(_ content: GridContent) {
        let start = handle.offset
        stage.show(content)
        if handle.top != content.top {
            let first = handle.top == nil
            handle.top = content.top
            if !first { stage.set(nil); stage.scroll(CGPoint(x: contentView.bounds.minX, y: 0)) }
        }
        if !restored, bounds.height > 0, content.count > 0 {
            restored = true
            if start != .zero { stage.scroll(start) }
        }
    }

    private func fit() {
        let size = stage.size, clip = contentView.bounds.size
        let next = CGSize(width: max(size.width, clip.width), height: max(size.height + foot, clip.height))
        if sheet.frame.size != next { sheet.setFrameSize(next) }
    }

    @objc private func moved() {
        let bounds = contentView.bounds
        guard bounds.width > 0 else { return }
        stage.offset = bounds.origin
        if stage.frame != bounds { stage.frame = bounds }
        stage.place()
    }
}
#else
final class GridRowsBase: UIView {
    override init(frame: CGRect) { super.init(frame: frame); clipsToBounds = true; isUserInteractionEnabled = false }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

/// A row or a name for VoiceOver, which a double tap opens.
final class GridPressable: UIAccessibilityElement {
    private let press: () -> Void
    init(accessibilityContainer: Any, press: @escaping () -> Void) {
        self.press = press
        super.init(accessibilityContainer: accessibilityContainer)
    }
    override func accessibilityActivate() -> Bool { press(); return true }
}

extension GridStage: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard case .cell(let row, let col) = hit(location) else { return nil }
        let entries = menuEntries(row, col)
        guard !entries.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: row as NSNumber, previewProvider: nil) { _ in
            var groups: [[UIAction]] = [[]]
            for entry in entries {
                switch entry {
                case .line: groups.append([])
                case .item(let title, let danger, let run):
                    groups[groups.count - 1].append(UIAction(title: title, attributes: danger ? .destructive : []) { _ in run() })
                }
            }
            return UIMenu(children: groups.map { UIMenu(options: .displayInline, children: $0) })
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        guard let row = (identifier as? NSNumber)?.intValue, let view = rowView(row), view.window != nil else { return nil }
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = GridInk.bg
        parameters.visiblePath = UIBezierPath(roundedRect: view.bounds, cornerRadius: Corner.xs)
        return UITargetedPreview(view: view, parameters: parameters)
    }
}

struct GridHost: UIViewRepresentable {
    let content: GridContent
    let handle: GridHandle
    let foot: CGFloat
    let openHead: Int?
    let onHead: ((Int, CGRect) -> Void)?

    func makeUIView(context: Context) -> GridScroll { GridScroll(content, handle) }

    func updateUIView(_ view: GridScroll, context: Context) {
        view.stage.onHead = onHead
        view.stage.openHead = openHead
        view.foot = foot
        view.show(content)
    }
}

final class GridScroll: UIScrollView {
    let stage: GridStage
    private let handle: GridHandle
    var foot: CGFloat = 0
    private var restored = false

    init(_ content: GridContent, _ handle: GridHandle) {
        stage = GridStage(content, handle: handle)
        self.handle = handle
        super.init(frame: .zero)
        contentInsetAdjustmentBehavior = .never
        isDirectionalLockEnabled = true
        alwaysBounceVertical = true
        showsHorizontalScrollIndicator = false
        delaysContentTouches = true
        backgroundColor = .clear
        addSubview(stage)
        stage.onSize = { [weak self] in self?.fit() }
        stage.scroll = { [weak self] to in self?.setContentOffset(to, animated: false) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: GridScroll, _) in view.stage.relook() }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: GridScroll, _) in view.stage.relook() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // A pan that begins on a row scrolls.
    override func touchesShouldCancel(in view: UIView) -> Bool { true }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        stage.offset = contentOffset
        if stage.frame != bounds { stage.frame = bounds }
        if !restored, stage.count > 0 {
            restored = true
            if start != .zero { contentOffset = start }
        }
        stage.place()
    }

    private lazy var start = handle.offset

    func show(_ content: GridContent) {
        _ = start
        stage.show(content)
        if handle.top != content.top {
            let first = handle.top == nil
            handle.top = content.top
            if !first { setContentOffset(CGPoint(x: contentOffset.x, y: 0), animated: false) }
        }
        setNeedsLayout()
    }

    private func fit() {
        let size = CGSize(width: max(stage.size.width, bounds.width), height: stage.size.height)
        if contentSize != size { contentSize = size }
        if contentInset.bottom != foot { contentInset.bottom = foot }
        verticalScrollIndicatorInsets = UIEdgeInsets(top: stage.fonts.head, left: 0, bottom: foot, right: 0)
    }
}
#endif
