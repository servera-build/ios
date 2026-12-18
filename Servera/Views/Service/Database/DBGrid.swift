import SwiftUI

struct DBGridColumn: Hashable {
    let name: String
    var type: String?
    var pk = false
}

/// A row's mark from staged changes: a row to update or delete shows it.
enum DBRowMark { case update, delete }

/// A result as a table (DataGrid.tsx), for a phone as much as a wide window: every column a fixed
/// width, the first one kept in place while the others scroll sideways under it. A header names each
/// column with its type; values are mono, NULL told apart from an empty string, numbers to the right.
/// A row opens with a tap; a column sorts with a tap on its name.
struct DBGrid: View {
    let columns: [DBGridColumn]
    let rows: [[String?]]
    var cut: Set<String> = []
    var selected: Int?
    var sort: (column: String, desc: Bool)?
    var onSort: ((String) -> Void)?
    var marks: [Int: DBRowMark] = [:]
    var changed: Set<String> = []
    var onRow: ((Int) -> Void)?
    @Environment(\.horizontalSizeClass) private var sizeClass

    private let rowHeight: CGFloat = 36
    private let headerHeight: CGFloat = 46

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    #if os(macOS)
    @State private var hoveredRow: Int?

    /// DataGrid.tsx: a table as wide as its values (each column up to 320), the header held at the
    /// top while the rows scroll under it, both ways, inside a hairline on surface-2.
    private var macBody: some View {
        let widths = columns.indices.map { macWidth($0) }
        return ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(rows.indices, id: \.self) { r in
                        HStack(spacing: 0) {
                            ForEach(columns.indices, id: \.self) { c in macCell(r, c, width: widths[c]) }
                        }
                        .background(macTint(r))
                        .contentShape(.rect)
                        .onHover { inside in hoveredRow = inside ? r : (hoveredRow == r ? nil : hoveredRow) }
                        .onTapGesture { onRow?(r) }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(onRow == nil ? [] : .isButton)
                    }
                } header: {
                    HStack(spacing: 0) {
                        ForEach(columns.indices, id: \.self) { c in macHeader(columns[c], width: widths[c]) }
                    }
                    .background(DS.surface.opacity(0.95))
                    .background(.ultraThinMaterial)
                    .overlay(alignment: .bottom) { DS.border.frame(height: 1) }
                }
            }
        }
        .scrollIndicators(.automatic)
        .background(DS.surface2.opacity(0.4))
        .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
    }

    private func macTint(_ r: Int) -> Color {
        if selected == r { return DS.accentSoft }
        switch marks[r] {
        case .update: return DS.change.opacity(0.1)
        case .delete: return DS.dangerSoft
        case nil: return hoveredRow == r && onRow != nil ? DS.surface2 : .clear
        }
    }

    /// As wide as its longest value or its header, in the mono caption's advance, 320 at most.
    private func macWidth(_ c: Int) -> CGFloat {
        let column = columns[c]
        let advance = DS.Text.caption * 0.62
        let longest = rows.prefix(50).map { row -> Int in
            guard c < row.count, let v = row[c] else { return 4 }
            return v.isEmpty ? 5 : min(v.prefix(80).count, 60)
        }.max() ?? 4
        let header = max(CGFloat(column.name.count) * DS.Text.caption * 0.56 + (column.pk ? 16 : 0) + (sort?.column == column.name ? 16 : 0),
                         CGFloat((column.type ?? "").count) * DS.Text.micro * 0.55)
        return min(320, max(CGFloat(longest) * advance, header) + 26).rounded(.up)
    }

    private func macHeader(_ column: DBGridColumn, width: CGFloat) -> some View {
        let sorted = sort?.column == column.name
        return Button { onSort?(column.name) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if column.pk { DSIcon(.keyRound, size: 12).foregroundStyle(DS.fgSubtle).accessibilityLabel("Primary key") }
                    Text(column.name).ds(DS.Text.caption, .semibold, leading: .none).foregroundStyle(DS.fg).lineLimit(1)
                    if sorted { DSIcon(sort?.desc == true ? .arrowDown : .arrowUp, size: 12).foregroundStyle(DS.fg) }
                }
                if let type = column.type {
                    Text(type).ds(DS.Text.micro, leading: .none).foregroundStyle(DS.fgSubtle).lineLimit(1)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(width: width, alignment: .bottomLeading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(onSort == nil)
        .accessibilityLabel(column.name)
        .accessibilityValue(sorted ? (sort?.desc == true ? "descending" : "ascending") : "")
    }

    private func macCell(_ r: Int, _ c: Int, width: CGFloat) -> some View {
        let value = c < rows[r].count ? rows[r][c] : nil
        let numeric = DBFormat.isNumeric(columns[c].type)
        let changedCell = changed.contains("\(r):\(c)")
        return DBCellText(value: value, cut: cut.contains("\(r):\(c)"))
            .strikethrough(marks[r] == .delete, color: DS.danger.opacity(0.5))
            .foregroundStyle(changedCell ? DS.change : DS.fg)
            .fontWeight(changedCell ? .medium : .regular)
            .padding(.horizontal, 12)
            .frame(width: width, height: 30, alignment: numeric ? .trailing : .leading)
            .overlay(alignment: .bottom) { DS.border.opacity(0.6).frame(height: 1) }
            .help(value ?? "")
    }
    #endif

    private var iosBody: some View {
        HStack(alignment: .top, spacing: 0) {
            if let first = columns.first {
                VStack(alignment: .leading, spacing: 0) {
                    header(first)
                    ForEach(rows.indices, id: \.self) { r in cell(r, 0) }
                }
                .frame(width: width(first))
                .background(Theme.surface)
                .overlay(alignment: .trailing) {
                    if columns.count > 1 { Rectangle().fill(Theme.borderStrong).frame(width: 1) }
                }
                .zIndex(1)
            }
            if columns.count > 1 {
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) {
                            ForEach(1..<columns.count, id: \.self) { header(columns[$0]) }
                        }
                        ForEach(rows.indices, id: \.self) { r in
                            HStack(spacing: 0) {
                                ForEach(1..<columns.count, id: \.self) { c in cell(r, c) }
                            }
                        }
                    }
                }
                .scrollIndicators(.visible)
            }
        }
        .background(Theme.surface2.opacity(0.4))
        .clipShape(.rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
    }

    /// A column's width from what it holds: a number is narrow, a timestamp or JSON wide. A wide
    /// window gives every column more, so more of each value shows.
    private func width(_ column: DBGridColumn) -> CGFloat {
        let type = (column.type ?? "").lowercased()
        var base: CGFloat
        if DBFormat.isNumeric(type) { base = 96 }
        else if type.hasPrefix("bool") || type == "tinyint(1)" { base = 76 }
        else if type.contains("timestamp") || type.contains("datetime") { base = 200 }
        else if type == "date" || type == "time" { base = 110 }
        else if type == "uuid" { base = 170 }
        else if type.contains("json") { base = 230 }
        else if column.type == nil { base = 150 }
        else { base = 170 }
        let name = CGFloat(column.name.count) * 7.5 + (column.pk ? 46 : 32)
        let scale: CGFloat = sizeClass == .regular ? 1.2 : 1
        return min(max(base, name), 300) * scale
    }

    private func header(_ column: DBGridColumn) -> some View {
        let sorted = sort?.column == column.name
        return Button {
            onSort?(column.name)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if column.pk {
                        Image(systemName: "key.horizontal").font(.ui.caption2).foregroundStyle(Theme.fgSubtle).accessibilityLabel("Primary key")
                    }
                    Text(column.name).font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fg).lineLimit(1)
                    if sorted {
                        Image(systemName: sort?.desc == true ? "arrow.down" : "arrow.up").font(.ui.caption2.weight(.bold)).foregroundStyle(Theme.fg)
                    }
                }
                if let type = column.type {
                    Text(type).font(.ui.caption2).foregroundStyle(Theme.fgSubtle).lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: width(column), height: headerHeight, alignment: .leading)
            .background(Theme.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(onSort == nil)
        .accessibilityLabel(column.name)
        .accessibilityValue(sorted ? (sort?.desc == true ? "descending" : "ascending") : "")
    }

    private func cell(_ r: Int, _ c: Int) -> some View {
        let column = columns[c]
        let value = c < rows[r].count ? rows[r][c] : nil
        let numeric = DBFormat.isNumeric(column.type)
        let mark = marks[r]
        let tint: Color = selected == r ? Theme.accent.opacity(0.09)
            : mark == .update ? Theme.change.opacity(0.1)
            : mark == .delete ? Theme.danger.opacity(0.12) : .clear
        return DBCellText(value: value, cut: cut.contains("\(r):\(c)"))
            .strikethrough(mark == .delete, color: Theme.danger.opacity(0.6))
            .foregroundStyle(changed.contains("\(r):\(c)") ? Theme.change : Theme.fg)
            .fontWeight(changed.contains("\(r):\(c)") ? .medium : .regular)
            .padding(.horizontal, 10)
            .frame(width: width(column), height: rowHeight, alignment: numeric ? .trailing : .leading)
            .background(c == 0 && tint == .clear ? Theme.surface.opacity(0.001) : tint)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border.opacity(0.6)).frame(height: 1) }
            .contentShape(.rect)
            .onTapGesture { onRow?(r) }
            .accessibilityAddTraits(onRow == nil ? [] : .isButton)
    }
}

/// A value as a cell shows it: NULL and an empty string in words, a shortened one with "…".
struct DBCellText: View {
    let value: String?
    var cut = false

    var body: some View {
        #if os(macOS)
        if let value {
            if value.isEmpty {
                Text("empty").ds(DS.Text.micro, leading: .none).italic().foregroundStyle(DS.fgSubtle)
            } else {
                Text("\(firstLine(value))\(cut ? Text("…").foregroundStyle(DS.fgSubtle) : Text(""))")
                    .ds(DS.Text.caption, design: .mono, leading: .none)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        } else {
            Text("NULL").ds(DS.Text.micro, .medium, leading: .none).italic().foregroundStyle(DS.fgSubtle)
        }
        #else
        if let value {
            if value.isEmpty {
                Text("empty").font(.ui.caption2).italic().foregroundStyle(Theme.fgSubtle)
            } else {
                Text("\(firstLine(value))\(cut ? Text("…").foregroundStyle(Theme.fgSubtle) : Text(""))")
                    .font(.ui.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        } else {
            Text("NULL").font(.ui.caption2.weight(.medium)).italic().foregroundStyle(Theme.fgSubtle)
        }
        #endif
    }

    private func firstLine(_ s: String) -> String {
        String(s.prefix(400)).replacingOccurrences(of: "\n", with: " ")
    }
}
