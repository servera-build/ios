import CoreText
import SwiftUI

#if os(macOS)
typealias LogPlatformView = NSView
#else
typealias LogPlatformView = UIView
#endif

/// The colours lines are drawn in, as the page has them.
struct LogInks: Equatable {
    let fg, muted, subtle, danger, lit, found, marked: CGColor

    @MainActor
    init(_ environment: EnvironmentValues) {
        func ink(_ ink: Ink, _ opacity: Double = 1) -> CGColor { ink.resolve(in: environment).opacity(opacity).resolve(in: environment).cgColor }
        fg = ink(.fg)
        muted = ink(.fgMuted)
        subtle = ink(.fgSubtle)
        danger = ink(.danger)
        lit = ink(.surface2)
        found = ink(.fg, 0.15)
        #if os(macOS)
        var marked = NSColor.selectedTextBackgroundColor.cgColor
        NSAppearance(named: environment.colorScheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { marked = NSColor.selectedTextBackgroundColor.cgColor }
        self.marked = marked
        #else
        marked = ink(.fg, 0.15)
        #endif
    }
}

/// What a list of lines is given, and whom it tells.
struct LogProps {
    var lines: [LogView.Line] = []
    var look = LogLayout.Look()
    /// Stays at the newest line until someone reads further up.
    var follows = true
    /// The line to begin at, instead of the newest.
    var start: Int?
    /// A line to bring to the top.
    var jump: LogView.Jump?
    var selected: Int?
    /// What covers the foot of the list, and what stands at its end.
    var foot: CGFloat = 0
    /// There is more after the last line.
    var further = false
    var onSelect: ((Int?) -> Void)?
    var onOlder: (() -> Void)?
    var onNewer: (() -> Void)?
    /// Whether someone reads what is there, or the list follows what comes.
    var onReading: ((Bool) -> Void)?
    /// The newest line is out of sight.
    var onAway: ((Bool) -> Void)?
}

/// What scrolls the lines: the system's own scroll view, on each system.
@MainActor
protocol LogHost: AnyObject {
    var viewport: CGSize { get }
    var offset: CGFloat { get }
    /// Puts the list somewhere else without stopping a scroll that is under way.
    func put(_ offset: CGFloat)
    func glide(to offset: CGFloat)
    func resize(_ content: CGSize)
}

/// The lines of a log as one surface. Its place is known to the point: it stands on its newest line
/// and follows it, and whoever reads further up, or opens a line, stays where they are while lines
/// come at either end.
@MainActor
final class LogDriver {
    let canvas = LogCanvas()
    let layout = LogLayout()
    weak var host: LogHost?
    private(set) var props = LogProps()
    private var inks: LogInks?
    private var follows = true
    /// Closing the line that was opened at the end goes back to following.
    private var resumes = false
    private var began = false
    private var away: Bool?
    private var reading: Bool?
    private var width: CGFloat = 0

    /// How near the first or the last line someone comes before more is read.
    private static let near: CGFloat = 1500
    /// At the newest line, give or take a little.
    private static let atEnd: CGFloat = 24

    init() { canvas.driver = self }

    private var last: CGFloat { max(0, layout.height + props.foot - (host?.viewport.height ?? 0)) }

    func update(_ next: LogProps, inks: LogInks) {
        let before = props
        props = next
        let fresh = inks != self.inks
        self.inks = inks
        canvas.inks = inks
        // An opened line stays where it is, even as something comes over the foot of the list.
        if before.selected == nil, next.selected != nil, began { resumes = follows; follows = false }
        if before.lines != next.lines || before.look != next.look || before.foot != next.foot || !began { lay() }
        if fresh || before.look != next.look { canvas.redraw() }
        if before.selected != next.selected { select(from: before.selected) }
        if let jump = next.jump, before.jump != jump, let at = layout.place(jump.line) { reach(layout.items[at].y) }
        look()
    }

    func resized() {
        guard let host, host.viewport.width > 0 else { return }
        if host.viewport.width != width { lay() } else if follows { host.put(last) }
        show()
        look()
    }

    private func lay() {
        guard let host, host.viewport.width > 0, host.viewport.height > 0 else { return }
        width = host.viewport.width
        // What was read stays where it was.
        var held: (line: Int, y: CGFloat)?
        if began, !follows {
            let selected = props.selected.flatMap(layout.place).map { layout.items[$0] }
            let seen = selected.flatMap { $0.y < host.offset + host.viewport.height && $0.bottom > host.offset ? $0 : nil }
                ?? layout.item(at: host.offset + 24).map { layout.items[$0] }
            if let item = seen { held = (item.line.id, layout.rowsY(item) - host.offset) }
        }
        var look = props.look
        look.width = width
        layout.lay(props.lines, look)
        canvas.inks = inks
        host.resize(CGSize(width: width, height: layout.height + props.foot))
        if !began {
            guard !layout.items.isEmpty else { return show() }
            began = true
            follows = props.follows
            if let start = props.start ?? props.selected, let at = layout.place(start) {
                follows = false
                centre(layout.span(layout.message(at)))
            } else if follows { host.put(last) }
        } else if follows {
            host.put(last)
        } else if let held {
            // A line that was let go leaves its neighbour in its place.
            let at = layout.place(held.line) ?? 0
            if layout.items.indices.contains(at) { host.put(min(last, max(0, layout.rowsY(layout.items[at]) - held.y))) }
        }
        show()
    }

    /// Puts a message in the middle, or its beginning at the top when it is longer than the list.
    private func centre(_ span: ClosedRange<CGFloat>) {
        guard let host else { return }
        let room = host.viewport.height - props.foot - (span.upperBound - span.lowerBound)
        host.put(min(last, max(0, span.lowerBound - max(40, room / 2))))
    }

    private func select(from before: Int?) {
        canvas.mark()
        guard let host else { return }
        guard let selected = props.selected else {
            if resumes, props.follows { follows = true; host.put(last) }
            resumes = false
            return
        }
        guard let at = layout.place(selected) else { return }
        let span = layout.span(layout.message(at))
        let top = host.offset + 40, bottom = host.offset + host.viewport.height - props.foot - 24
        // Where it is out of sight, or longer than the list, it is put in place; where a part is in sight, only that far.
        if span.lowerBound > host.offset + host.viewport.height || span.upperBound < host.offset { centre(span) }
        else if span.upperBound - span.lowerBound > bottom - top { if span.lowerBound > bottom - 60 { host.put(min(last, span.lowerBound - 40)) } }
        else if span.lowerBound < top { host.put(max(0, span.lowerBound - 40)) }
        else if span.upperBound > bottom { host.put(min(last, span.upperBound + 24 + props.foot - host.viewport.height)) }
        show()
    }

    /// Brings a place to the top, and stays there while lines come.
    private func reach(_ y: CGFloat) {
        guard let host else { return }
        follows = false
        host.glide(to: min(last, max(0, y - 12)))
    }

    /// The list was moved by a person.
    func moved() {
        guard let host else { return }
        follows = props.follows && host.offset >= last - Self.atEnd && (props.selected == nil || !resumes)
        if !follows { resumes = false }
        show()
        look()
    }

    /// It came to where it was told to go. Lines that arrived on the way have moved the end.
    func arrived() {
        guard follows else { return moved() }
        host?.put(last)
        drifted()
    }

    /// The list moved by itself: nothing about what is read has changed.
    func drifted() { show(); look() }

    func newest() {
        guard let host else { return }
        follows = props.follows
        resumes = false
        if last - host.offset > host.viewport.height { host.put(last - host.viewport.height) }
        host.glide(to: last)
        look()
    }

    private func look() {
        guard let host, began else { return }
        let below = last - host.offset
        let isAway = below > Self.atEnd || props.further
        if isAway != away { away = isAway; let tell = props.onAway; Task { tell?(isAway) } }
        let isReading = !follows
        if isReading != reading { reading = isReading; let tell = props.onReading; Task { tell?(isReading) } }
        if host.offset < Self.near, let tell = props.onOlder { Task { tell() } }
        if below < Self.near, let tell = props.onNewer { Task { tell() } }
    }

    private func show() {
        guard let host else { return }
        canvas.inks = inks
        canvas.show(host.offset, host.viewport)
    }

    // MARK: Asked of it

    /// Any line of a message opens it, and pressing the open one closes it.
    func press(_ line: Int) {
        guard let message = layout.message(of: line) else { return }
        let isOpen = props.selected.flatMap(layout.place).map(message.contains) ?? false
        props.onSelect?(isOpen ? nil : layout.items[message[0]].line.id)
    }

    func step(_ by: Int) {
        guard let onSelect = props.onSelect, let host, !layout.items.isEmpty else { return }
        let open = layout.message(of: props.selected)
        guard var next = open?.first else {
            // Without an open line the arrows begin at the last one in sight.
            if let at = layout.item(at: host.offset + host.viewport.height - props.foot - 8) { onSelect(layout.items[layout.message(at)[0]].line.id) }
            return
        }
        repeat { next += by } while layout.items.indices.contains(next) && !layout.begins(next)
        if layout.items.indices.contains(next) { onSelect(layout.items[next].line.id) }
    }

    enum Way { case pageUp, pageDown, start, end }
    func scroll(_ way: Way) {
        guard let host else { return }
        let page = host.viewport.height - props.foot - 2 * layout.row
        switch way {
        case .pageUp: host.glide(to: max(0, host.offset - page))
        case .pageDown: host.glide(to: min(last, host.offset + page))
        case .start: host.put(0)
        case .end: return newest()
        }
        follows = false
        moved()
    }

    /// The day the topmost line is of, when it is said nowhere in sight.
    var day: Date? {
        guard let host, let at = layout.item(at: host.offset + 2) else { return nil }
        return layout.items[at].line.at
    }
}

// MARK: - The surface

/// Holds the pictures of the lines in sight. A picture is drawn once and moves with the list, so
/// scrolling draws nothing but what comes into sight.
@MainActor
final class LogCanvas: LogPlatformView {
    weak var driver: LogDriver?
    var inks: LogInks?
    private var tiles: [Int: LogTile] = [:]
    private var spare: [LogTile] = []
    /// The first line of the message the pointer is on.
    private(set) var hovered: Int?
    /// What was marked to be copied: from a letter of a line to one of another.
    private(set) var marked: (from: Spot, to: Spot)?
    #if os(macOS)
    private var began: (spot: Spot, at: CGPoint)?
    private var tracking: NSTrackingArea?
    #endif

    struct Spot: Equatable { let line: Int; let letter: Int }

    private var layout: LogLayout? { driver?.layout }

    func show(_ offset: CGFloat, _ viewport: CGSize) {
        guard let layout else { return }
        // Half a page more at each end, so that a quick scroll finds it drawn.
        let ahead = viewport.height * 0.5
        let wanted = layout.blocks(in: (offset - ahead)...(offset + viewport.height + ahead))
        var keep: [Int: LogTile] = [:]
        var missing: [LogLayout.Block] = []
        for block in wanted {
            if let tile = tiles.removeValue(forKey: block.print) {
                place(tile, block)
                keep[block.print] = tile
            } else { missing.append(block) }
        }
        for tile in tiles.values { tile.removeFromSuperview(); if spare.count < 12 { spare.append(tile) } }
        tiles = keep
        for block in missing {
            let tile = spare.popLast() ?? LogTile()
            tile.canvas = self
            place(tile, block)
            addSubview(tile)
            tile.redraw()
            tiles[block.print] = tile
        }
    }

    private func place(_ tile: LogTile, _ block: LogLayout.Block) {
        tile.items = block.items
        let frame = CGRect(x: 0, y: block.y, width: layout?.look.width ?? 0, height: block.height)
        if tile.frame.size != frame.size { tile.frame = frame; tile.redraw() } else if tile.frame != frame { tile.frame = frame }
    }

    func redraw() { for tile in tiles.values { tile.redraw() } }

    /// Draws again what an open line, a pointer or a mark has changed.
    func mark() { redraw() }

    /// The lines of the open message, and of the one the pointer is on.
    var lit: [[Int]] { [layout?.message(of: hovered), layout?.message(of: driver?.props.selected)].compactMap { $0 } }

    private func redraw(_ line: Int?) {
        guard let message = layout?.message(of: line) else { return }
        for tile in tiles.values where message.contains(where: tile.items.contains) { tile.redraw() }
    }

    // MARK: Letters

    /// The line at a point, and the letter nearest to it.
    func spot(at point: CGPoint) -> Spot? {
        guard let layout, let at = layout.item(at: point.y) else { return nil }
        let item = layout.items[at]
        guard !item.shape.rows.isEmpty else { return Spot(line: item.line.id, letter: 0) }
        let row = Int((point.y - layout.rowsY(item)) / layout.row)
        if point.y < layout.rowsY(item) { return Spot(line: item.line.id, letter: 0) }
        if row >= item.shape.rows.count { return Spot(line: item.line.id, letter: item.shape.rows.last!.upperBound) }
        let range = item.shape.rows[row]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: item.shape.text.substring(with: NSRange(range)), attributes: [.font: layout.font]))
        let i = CTLineGetStringIndexForPosition(line, CGPoint(x: point.x - layout.textX, y: 0))
        return Spot(line: item.line.id, letter: range.lowerBound + max(0, i == kCFNotFound ? 0 : i))
    }

    /// The letters of a line that are marked.
    func marks(in line: Int, at place: Int, length: Int) -> Range<Int>? {
        guard let marked, let layout, var a = layout.place(marked.from.line), var b = layout.place(marked.to.line) else { return nil }
        var (from, to) = (marked.from.letter, marked.to.letter)
        if a > b || (a == b && from > to) { (a, b, from, to) = (b, a, to, from) }
        guard place >= a, place <= b else { return nil }
        let start = place == a ? min(from, length) : 0
        let end = place == b ? min(to, length) : length
        return start < end || (place > a && place < b) ? start..<max(start, end) : nil
    }

    var markedText: String? {
        guard let marked, let layout, let a = layout.place(marked.from.line), let b = layout.place(marked.to.line) else { return nil }
        let texts = (min(a, b)...max(a, b)).compactMap { i -> String? in
            let shape = layout.items[i].shape
            return marks(in: layout.items[i].line.id, at: i, length: shape.text.length).map { shape.text.substring(with: NSRange($0)) }
        }
        let text = texts.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }

    private func unmark() {
        guard marked != nil else { return }
        marked = nil
        redraw()
    }

    /// What Copy takes: what is marked, or the message that is meant.
    func copying(_ line: Int?) -> String? {
        if let markedText { return markedText }
        return layout?.message(of: line).flatMap { layout?.text($0) }
    }

    #if os(macOS)
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var focusRingType: NSFocusRingType { get { .none } set {} }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) { hover(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hover(nil) }

    /// The pointer stands still while the lines move under it.
    func hoverAgain() {
        guard hovered != nil, let window else { return }
        hover(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    private func hover(_ point: CGPoint?) {
        guard driver?.props.onSelect != nil else { return }
        let next = point.flatMap { p in visibleRect.contains(p) && p.y < (layout?.height ?? 0) ? layout?.item(at: p.y).map { layout!.items[layout!.message($0)[0]].line.id } : nil }
        guard next != hovered else { return }
        let before = hovered
        hovered = next
        redraw(before)
        redraw(next)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.shift), let marked, let spot = spot(at: point) {
            self.marked = (marked.from, spot)
            redraw()
            return
        }
        unmark()
        began = spot(at: point).map { ($0, point) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let began else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard marked != nil || hypot(point.x - began.at.x, point.y - began.at.y) > 3 else { return }
        autoscroll(with: event)
        guard let spot = spot(at: convert(event.locationInWindow, from: nil)) else { return }
        marked = (began.spot, spot)
        redraw()
    }

    override func mouseUp(with event: NSEvent) {
        defer { began = nil }
        // Who marks a part of a line to copy it does not want it opened.
        guard marked == nil, let began, event.clickCount == 1, convert(event.locationInWindow, from: nil).y < (layout?.height ?? 0) else { return }
        driver?.press(began.spot.line)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let line = spot(at: convert(event.locationInWindow, from: nil))?.line
        guard let text = copying(line) else { return nil }
        let menu = NSMenu()
        menu.addItem(LogMenuItem("Copy") { Clipboard.copy(text) })
        return menu
    }

    @objc func copy(_ sender: Any?) {
        if let text = copying(driver?.props.selected) { Clipboard.copy(text) }
    }

    override func selectAll(_ sender: Any?) {
        guard let layout, let first = layout.items.first, let last = layout.items.last else { return }
        marked = (Spot(line: first.line.id, letter: 0), Spot(line: last.line.id, letter: last.shape.text.length))
        redraw()
    }

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.isDisjoint(with: [.command, .control, .option])
        switch event.specialKey {
        case .upArrow? where plain && driver?.props.onSelect != nil: driver?.step(-1)
        case .downArrow? where plain && driver?.props.onSelect != nil: driver?.step(1)
        case .pageUp?: driver?.scroll(.pageUp)
        case .pageDown?: driver?.scroll(.pageDown)
        case .home?: driver?.scroll(.start)
        case .end?: driver?.scroll(.end)
        default:
            if event.keyCode == 53, marked != nil { unmark() } else { super.keyDown(with: event) }
        }
    }
    #else
    func menu(at point: CGPoint) -> (text: String, row: CGRect)? {
        guard let layout, let at = layout.item(at: point.y), point.y < layout.height else { return nil }
        let message = layout.message(at), span = layout.span(layout.whole(message, around: at))
        return (layout.text(message), CGRect(x: 8, y: span.lowerBound, width: bounds.width - 16, height: span.upperBound - span.lowerBound))
    }
    #endif
}

#if os(macOS)
extension LogCanvas: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(copy(_:)) ? copying(driver?.props.selected) != nil : true
    }
}

private final class LogMenuItem: NSMenuItem {
    private let act: () -> Void
    init(_ title: String, _ act: @escaping () -> Void) {
        self.act = act
        super.init(title: title, action: #selector(chosen), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not from a file") }
    @objc private func chosen() { act() }
}
#endif

/// The picture of some lines.
final class LogTile: LogPlatformView {
    weak var canvas: LogCanvas?
    var items = 0..<0

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(macOS)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        #else
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isUserInteractionEnabled = false
        #endif
    }

    required init?(coder: NSCoder) { fatalError("not from a file") }

    func redraw() {
        #if os(macOS)
        needsDisplay = true
        #else
        setNeedsDisplay()
        #endif
    }

    #if os(macOS)
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif

    override func draw(_ rect: CGRect) {
        #if os(macOS)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        #else
        guard let context = UIGraphicsGetCurrentContext() else { return }
        #endif
        guard let canvas, let layout = canvas.driver?.layout, let inks = canvas.inks, items.upperBound <= layout.items.count else { return }
        context.translateBy(x: 0, y: -frame.minY)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let pen = LogPen(context: context, layout: layout, inks: inks)
        let lit = canvas.lit
        for i in items {
            let item = layout.items[i]
            pen.draw(item, lit: lit.contains { $0.contains(i) }, marked: canvas.marks(in: item.line.id, at: i, length: item.shape.text.length))
        }
    }

    // MARK: Read aloud

    private func spoken(_ item: LogLayout.Item) -> String {
        ([item.mark.contains(.fails) ? "Error" : nil, LogClock.text(item.line.at)] + item.line.cells.sorted { $0.key < $1.key }.map(\.value) + [item.shape.text as String])
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func frame(of item: LogLayout.Item) -> CGRect { CGRect(x: 0, y: item.y - frame.minY, width: bounds.width, height: item.height) }

    #if os(macOS)
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? {
        guard let canvas, let driver = canvas.driver else { return nil }
        return items.filter { $0 < driver.layout.items.count }.map { i in
            let item = driver.layout.items[i]
            let element = LogElement()
            element.setAccessibilityRole(driver.props.onSelect == nil ? .staticText : .button)
            element.setAccessibilityParent(self)
            element.setAccessibilityIdentifier("log-line")
            element.setAccessibilityLabel(spoken(item))
            var box = frame(of: item)
            box.origin.y = bounds.height - box.maxY
            element.setAccessibilityFrameInParentSpace(box)
            element.press = { [weak driver] in driver?.press(item.line.id) }
            return element
        }
    }
    #else
    override var accessibilityElements: [Any]? {
        get {
            guard let canvas, let driver = canvas.driver else { return nil }
            return items.filter { $0 < driver.layout.items.count }.map { i in
                let item = driver.layout.items[i]
                let element = LogElement(accessibilityContainer: self)
                element.accessibilityTraits = driver.props.onSelect == nil ? .staticText : .button
                element.accessibilityIdentifier = "log-line"
                element.accessibilityLabel = spoken(item)
                element.accessibilityFrameInContainerSpace = frame(of: item)
                element.press = { [weak driver] in driver?.press(item.line.id) }
                return element
            }
        }
        set {}
    }
    #endif
}

#if os(macOS)
private final class LogElement: NSAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityPerformPress() -> Bool { press?(); return press != nil }
}
#else
private final class LogElement: UIAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityActivate() -> Bool { press?(); return press != nil }
}
#endif

/// Draws one line.
@MainActor
private struct LogPen {
    let context: CGContext
    let layout: LogLayout
    let inks: LogInks

    private var baseline: CGFloat {
        let ascent = CTFontGetAscent(layout.font), descent = CTFontGetDescent(layout.font)
        return (layout.row - ascent - descent) / 2 + ascent
    }

    func draw(_ item: LogLayout.Item, lit: Bool, marked: Range<Int>?) {
        let look = layout.look
        var y = item.y
        if let day = item.day {
            write(Format.dayLabel(day), CTFontCreateWithName(LogPen.face, look.size, nil), inks.muted, x: look.inset, y: y + LogLayout.dayHeight - 12)
            y += LogLayout.dayHeight
        }
        let box = CGRect(x: 0, y: y, width: look.width, height: item.bottom - y)
        if lit { context.setFillColor(inks.lit); context.fill(box) }
        if item.mark.contains(.fails) {
            context.setFillColor(inks.danger)
            context.fill(CGRect(x: look.inset / 2 - (look.inset > 24 ? 0 : 2), y: box.minY, width: 3, height: box.height))
        }
        let rowsY = layout.rowsY(item)
        let stacks = layout.stacks
        let headY = stacks ? rowsY - layout.head(item) : rowsY
        if !stacks || layout.head(item) > 0 {
            // Several lines of one second say it once; pointing at one says it again.
            if !item.mark.contains(.goesOn), lit || stacks || !item.mark.contains(.sameTime) {
                write(LogClock.text(item.line.at), layout.font, inks.subtle, x: look.inset, y: headY + baseline)
            }
            if !item.mark.contains(.goesOn) {
                for (i, column) in look.columns.enumerated() {
                    guard var word = item.line.cells[column.id] else { continue }
                    if word.count > column.letters, !stacks { word = word.prefix(column.letters - 1) + "…" }
                    let under = stacks && layout.headRows > 1
                    let x = layout.columnX[i + 1] + (column.end && !stacks ? CGFloat(column.letters - word.count) * layout.letter : 0) - (under ? layout.columnX[1] - look.inset : 0)
                    let room = Int((look.width - look.inset - x) / layout.letter)
                    if stacks, word.count > room {
                        guard room > 1 else { continue }
                        word = word.prefix(room - 1) + "…"
                    }
                    write(word, layout.font, inks.muted, x: x, y: headY + baseline + (under ? layout.row : 0))
                }
            }
        }
        rows(item, y: rowsY, marked: marked)
    }

    private func rows(_ item: LogLayout.Item, y: CGFloat, marked: Range<Int>?) {
        let shape = item.shape
        guard shape.text.length > 0 else { return }
        let end = min(shape.text.length, (shape.rows.last?.upperBound ?? 0) + 1)
        let text = NSMutableAttributedString(string: shape.text.substring(to: end), attributes: [.font: layout.font, LogPen.ink: item.line.aside ? inks.subtle : item.line.under ? inks.muted : inks.fg])
        for span in shape.spans where span.range.lowerBound < end {
            text.addAttribute(LogPen.ink, value: span.value ? inks.muted : inks.subtle, range: NSRange(span.range.clamped(to: 0..<end)))
        }
        var found: [Range<Int>] = []
        for word in layout.look.words {
            var at = NSRange(location: 0, length: end)
            while at.length > 0 {
                let hit = shape.text.range(of: word, options: .caseInsensitive, range: at)
                guard hit.location != NSNotFound, hit.length > 0 else { break }
                found.append(hit.lowerBound..<hit.upperBound)
                at = NSRange(location: hit.upperBound, length: end - hit.upperBound)
            }
        }
        for (i, range) in shape.rows.enumerated() {
            let top = y + CGFloat(i) * layout.row
            guard !range.isEmpty else {
                if marked != nil { fill(0, layout.letter, top, inks.marked) }
                continue
            }
            let isLast = shape.cut && i == shape.rows.count - 1
            let part = NSMutableAttributedString(attributedString: text.attributedSubstring(from: NSRange(range)))
            if isLast {
                part.append(NSAttributedString(string: "…", attributes: [.font: layout.font, LogPen.ink: inks.subtle]))
            }
            let line = CTLineCreateWithAttributedString(part)
            for hit in found where hit.overlaps(range) { fill(hit.clamped(to: range), of: line, from: range.lowerBound, top, inks.found) }
            if let marked, marked.overlaps(range) { fill(marked.clamped(to: range), of: line, from: range.lowerBound, top, inks.marked) }
            context.textPosition = CGPoint(x: layout.textX, y: top + baseline)
            CTLineDraw(line, context)
        }
    }

    private func fill(_ range: Range<Int>, of line: CTLine, from start: Int, _ top: CGFloat, _ color: CGColor) {
        let a = CTLineGetOffsetForStringIndex(line, range.lowerBound - start, nil), b = CTLineGetOffsetForStringIndex(line, range.upperBound - start, nil)
        fill(a, b, top, color)
    }

    private func fill(_ a: CGFloat, _ b: CGFloat, _ top: CGFloat, _ color: CGColor) {
        context.setFillColor(color)
        context.fill(CGRect(x: layout.textX + a, y: top, width: b - a, height: layout.row))
    }

    private func write(_ text: String, _ font: CTFont, _ color: CGColor, x: CGFloat, y: CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, LogPen.ink: color]))
        context.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, context)
    }

    static let ink = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
    #if os(macOS)
    static let face = NSFont.systemFont(ofSize: 13, weight: .medium).fontName as CFString
    #else
    static let face = UIFont.systemFont(ofSize: 13, weight: .medium).fontName as CFString
    #endif
}

// MARK: - The system's scroll views

#if os(macOS)
struct LogSurface: NSViewRepresentable {
    let props: LogProps
    let driver: LogDriver

    func makeNSView(context: Context) -> LogScroll { LogScroll(driver) }
    func updateNSView(_ view: LogScroll, context: Context) { driver.update(props, inks: LogInks(context.environment)) }
}

final class LogScroll: NSScrollView, LogHost {
    private let driver: LogDriver
    private var own = false

    init(_ driver: LogDriver) {
        self.driver = driver
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        automaticallyAdjustsContentInsets = false
        horizontalScrollElasticity = .none
        documentView = driver.canvas
        driver.host = self
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
    }

    required init?(coder: NSCoder) { fatalError("not from a file") }

    @objc private func moved() {
        if own { driver.drifted() } else { driver.moved() }
        driver.canvas.hoverAgain()
    }

    override func setFrameSize(_ size: NSSize) {
        let before = frame.size
        super.setFrameSize(size)
        if before != size { own = true; driver.resized(); own = false }
    }

    var viewport: CGSize { contentView.bounds.size }
    var offset: CGFloat { contentView.bounds.minY }

    func put(_ offset: CGFloat) {
        guard offset != self.offset else { return }
        own = true
        contentView.scroll(to: NSPoint(x: 0, y: offset))
        reflectScrolledClipView(contentView)
        own = false
    }

    func glide(to offset: CGFloat) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return put(offset) }
        own = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
            contentView.animator().setBoundsOrigin(NSPoint(x: 0, y: offset))
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.own = false
                self.reflectScrolledClipView(self.contentView)
                self.driver.arrived()
            }
        }
    }

    func resize(_ content: CGSize) {
        let size = CGSize(width: content.width, height: max(content.height, viewport.height))
        if driver.canvas.frame.size != size { let was = own; own = true; driver.canvas.setFrameSize(size); own = was }
    }
}
#else
struct LogSurface: UIViewRepresentable {
    let props: LogProps
    let driver: LogDriver

    func makeUIView(context: Context) -> LogScroll { LogScroll(driver) }
    func updateUIView(_ view: LogScroll, context: Context) {
        view.verticalScrollIndicatorInsets.bottom = props.foot
        driver.update(props, inks: LogInks(context.environment))
    }
}

final class LogScroll: UIScrollView, LogHost, UIScrollViewDelegate, UIContextMenuInteractionDelegate {
    private let driver: LogDriver
    private var own = false
    /// On its way to where it was told to go: a throw that ends because of it moved nothing.
    private var gliding = false
    private var before = CGSize.zero

    init(_ driver: LogDriver) {
        self.driver = driver
        super.init(frame: .zero)
        contentInsetAdjustmentBehavior = .never
        alwaysBounceVertical = true
        backgroundColor = .clear
        keyboardDismissMode = .interactive
        delegate = self
        driver.canvas.backgroundColor = .clear
        addSubview(driver.canvas)
        driver.host = self
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        driver.canvas.addInteraction(UIContextMenuInteraction(delegate: self))
    }

    required init?(coder: NSCoder) { fatalError("not from a file") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != before else { return }
        before = bounds.size
        own = true
        driver.resized()
        own = false
    }

    func scrollViewDidScroll(_ view: UIScrollView) {
        if own || gliding || !(isTracking || isDragging || isDecelerating) { driver.drifted() } else { driver.moved() }
    }

    func scrollViewWillBeginDragging(_ view: UIScrollView) { gliding = false }
    func scrollViewDidEndDragging(_ view: UIScrollView, willDecelerate: Bool) { if !willDecelerate, !gliding { driver.moved() } }
    func scrollViewDidEndDecelerating(_ view: UIScrollView) { if !gliding { driver.moved() } }
    func scrollViewDidEndScrollingAnimation(_ view: UIScrollView) { if gliding { gliding = false; driver.arrived() } }
    func scrollViewShouldScrollToTop(_ view: UIScrollView) -> Bool { gliding = false; return true }
    func scrollViewDidScrollToTop(_ view: UIScrollView) { driver.moved() }

    var viewport: CGSize { bounds.size }
    var offset: CGFloat { bounds.minY }

    func put(_ offset: CGFloat) {
        guard offset != self.offset else { return }
        own = true
        // The bounds rather than the content offset: a scroll that is under way goes on.
        bounds.origin.y = offset
        own = false
        driver.drifted()
    }

    func glide(to offset: CGFloat) {
        guard !UIAccessibility.isReduceMotionEnabled else { return put(offset) }
        gliding = offset != self.offset
        setContentOffset(CGPoint(x: 0, y: offset), animated: true)
    }

    func resize(_ content: CGSize) {
        own = true
        if driver.canvas.frame.size != content { driver.canvas.frame = CGRect(origin: .zero, size: content) }
        if contentSize != content { contentSize = content }
        own = false
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        // While someone writes in the search, a tap beside it leaves it and opens nothing.
        if let field = window?.fieldInUse { field.resignFirstResponder(); return }
        let point = gesture.location(in: driver.canvas)
        guard point.y < driver.layout.height, driver.props.onSelect != nil, let spot = driver.canvas.spot(at: point) else { return }
        driver.press(spot.line)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let (text, _) = driver.canvas.menu(at: location) else { return nil }
        return UIContextMenuConfiguration(identifier: NSNumber(value: Double(location.y)), previewProvider: nil) { _ in
            UIMenu(children: [UIAction(title: "Copy") { _ in Clipboard.copy(text) }])
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier id: any NSCopying) -> UITargetedPreview? {
        guard let y = (id as? NSNumber)?.doubleValue, let (_, row) = driver.canvas.menu(at: CGPoint(x: 0, y: y)) else { return nil }
        let parameters = UIPreviewParameters()
        parameters.visiblePath = UIBezierPath(roundedRect: row, cornerRadius: Corner.xs)
        parameters.backgroundColor = UIColor(Ink.bg.color())
        return UITargetedPreview(view: driver.canvas, parameters: parameters)
    }
}

private extension UIView {
    /// The field someone writes in.
    var fieldInUse: UIView? { isFirstResponder && self is any UITextInput ? self : subviews.lazy.compactMap(\.fieldInUse).first }
}
#endif
