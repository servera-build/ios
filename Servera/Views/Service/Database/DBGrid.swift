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
    }

    private func firstLine(_ s: String) -> String {
        String(s.prefix(400)).replacingOccurrences(of: "\n", with: " ")
    }
}
