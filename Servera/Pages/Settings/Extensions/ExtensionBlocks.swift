import SwiftUI

/// The blocks of an extension's page, in the shapes every page of Servera has.
struct ExtensionBlocks: View {
    let screen: ExtensionScreen
    let blocks: [ExtUI.Block]
    let now: Date
    let follow: (ExtUI.Open.Way) -> Void

    var body: some View {
        ForEach(blocks) { block in
            switch block.part {
            case .rows(let rows, let empty, let add): ExtensionRows(screen: screen, block: block, rows: rows, empty: empty, add: add, now: now, follow: follow)
            case .figures(let figures): Pane(block.title) { ExtensionFigures(figures: figures, now: now) }
            case .chart(let series): Pane(block.title) { ExtensionChart(block: block, series: series) }
            case .log(let lines): Pane(block.title) { ExtensionLog(lines: lines) } action: { CopyButton(lines.joined(separator: "\n"), label: "Copy \(block.title ?? "Log")") }
            case .unknown: Pane(block.title) { EmptyRow("This needs a newer version of the app") }
            }
        }
    }
}

// MARK: - Rows

private struct ExtensionRows: View {
    let screen: ExtensionScreen
    let block: ExtUI.Block
    let rows: [ExtUI.Row]
    let empty: String?
    let add: ExtUI.Button?
    let now: Date
    let follow: (ExtUI.Open.Way) -> Void
    @State private var all = false

    static let first = 10

    var body: some View {
        // Words stand in one line under each other, whether or not a dot is before them.
        let marked = rows.contains { $0.state != nil }
        let shown = all ? rows : Array(rows.prefix(Self.first))
        Pane(block.title) {
            ForEach(shown) { row in ExtensionRow(screen: screen, block: block.id, row: row, marked: marked, now: now, follow: follow) }
            if rows.isEmpty, let empty { EmptyRow(empty) }
            if shown.count < rows.count {
                ActionRow("Show \(rows.count - shown.count) More", icon: .chevronDown, mark: marked ? 8 : 20) { withAnimation(.panel) { all = true } }
            }
            if let add {
                ExtensionAdd(screen: screen, button: add, mark: marked ? 8 : 20, follow: follow)
            }
        }
    }
}

private struct ExtensionRow: View {
    let screen: ExtensionScreen
    let block: String
    let row: ExtUI.Row
    let marked: Bool
    let now: Date
    let follow: (ExtUI.Open.Way) -> Void
    @Environment(\.isWide) private var wide

    /// What a name and its value may take together of a phone's line.
    private static let line = 30

    var body: some View {
        let said = screen.asking == nil ? screen.said["\(block)/\(row.id)"] : nil
        let value = row.value?.says(now: now)
        // A phone has one quiet line for what it is and when, or over a button, and a long value goes under its name.
        let under = !wide && value.map { row.note != nil && (row.value?.at != nil || row.press != nil) || $0.count > 12 && $0.count + row.title.count > Self.line } == true
        let note = said?.text ?? (under ? [row.note, value].compactMap { $0 }.joined(separator: " · ") : row.note)
        if marked { line(lead: mark, note: note, tone: said?.tone, value: under ? nil : value) } else { line(lead: EmptyView(), note: note, tone: said?.tone, value: under ? nil : value) }
    }

    @ViewBuilder private var mark: some View {
        if let state = row.state { Dot(state.color, busy: state.busy, label: state.color.words) } else { Color.clear.frame(width: 8, height: 8) }
    }

    @ViewBuilder
    private func line(lead: some View, note: String?, tone: Tone?, value: String?) -> some View {
        let way = row.open?.way
        let open = way.map { way in { follow(way) } }
        if row.press != nil || !row.menu.isEmpty {
            Row(row.title, lead: lead, note: note, tone: tone, value: value, whole: row.press != nil, action: open) {
                if let press = row.press { ExtensionButton(screen: screen, button: press, kind: .secondary, scale: .small, follow: follow) }
                if !row.menu.isEmpty { ExtensionMenu(screen: screen, menu: row.menu, of: row.title, follow: follow) }
            }
        } else if case .link? = way {
            Row(row.title, lead: lead, note: note, tone: tone, value: value, action: open) { Leaves() }
        } else {
            Row(row.title, lead: lead, note: note, tone: tone, value: value, action: open)
        }
    }
}

private extension Tone {
    /// What the dot says to who cannot see it.
    var words: String {
        switch self {
        case .success: "Fine"
        case .warning: "Needs a look"
        case .danger: "Broken"
        case .change: "New"
        case .neutral: ""
        }
    }
}

/// What a list ends with: "Add Service…".
private struct ExtensionAdd: View {
    let screen: ExtensionScreen
    let button: ExtUI.Button
    let mark: CGFloat
    let follow: (ExtUI.Open.Way) -> Void
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let said = screen.asking == nil ? screen.said[button.spot] : nil
        VStack(alignment: .leading, spacing: 0) {
            ActionRow(button.label, icon: .plus, danger: button.danger, mark: mark) { screen.begin(button, toasts, follow) } end: { if screen.isWorking(button) { Spinner(size: 14) } }
                .modifier(Pressable(screen: screen, button: button))
            if let said { Text(said.text).type(.caption).foregroundStyle(said.tone?.ink ?? .fgMuted).padding(.leading, 36 + mark).padding(.trailing, 20).padding(.bottom, 14) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Figures, chart and log

private struct ExtensionFigures: View {
    let figures: [ExtUI.Figure]
    let now: Date
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let columns = size.isAccessibilitySize ? 1 : wide ? min(4, max(1, figures.count)) : 2
        VStack(alignment: .leading, spacing: 20) {
            ForEach(Array(stride(from: 0, to: figures.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: 16) {
                    ForEach(start..<start + columns, id: \.self) { i in
                        Group { if figures.indices.contains(i) { figure(figures[i]) } else { Color.clear.frame(height: 1) } }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(20)
    }

    private func figure(_ figure: ExtUI.Figure) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(figure.label).type(.caption).foregroundStyle(.fgMuted)
            Text(figure.value.says(now: now)).type(.heading, .semibold).monospacedDigit().foregroundStyle(.fg).lineLimit(size.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ExtensionChart: View {
    let block: ExtUI.Block
    let series: [ExtUI.Series]

    var body: some View {
        let step = max(1, block.step ?? 60), from = block.from ?? .now
        let long = series.map(\.values.count).max() ?? 0
        TimeChart(block.title ?? "Chart", times: (0..<long).map { from.addingTimeInterval(Double($0) * step) },
                  series: series.enumerated().map { i, line in
                      .init(id: line.name, name: line.name, slot: series.count == 1 ? nil : i, values: line.values.map { $0.map(scaled) } + Array(repeating: nil, count: long - line.values.count))
                  },
                  unit: unit, step: step, empty: "Nothing measured yet")
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(20)
    }

    private var unit: ChartUnit {
        switch block.unit {
        case "bytes": .bytes
        case "percent": .percent
        case "seconds": .milliseconds
        default: .count
        }
    }

    private func scaled(_ value: Double) -> Double { block.unit == "seconds" ? value * 1000 : value }
}

/// Lines as they were written: none is broken, so a trace keeps its shape and is moved sideways.
private struct ExtensionLog: View {
    let lines: [String]

    var body: some View {
        ScrollView(.horizontal) {
            Text(lines.joined(separator: "\n"))
                .type(.caption, mono: true)
                .lineSpacing(5)
                .foregroundStyle(.fg)
                .textSelection(.enabled)
                .fixedSize()
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
