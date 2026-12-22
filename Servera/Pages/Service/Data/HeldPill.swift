import SwiftUI

/// The changes that wait, where the map says the same of its own: how many, and to apply or drop
/// them. Each table's are one transaction: all of them, or none. It answers where Apply was pressed.
struct HeldPill: View {
    let desk: DataDesk
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let count = desk.changes, tables = desk.edits.count
        VStack(spacing: 8) {
            if count > 0 {
                if let met = desk.met?.rows { over { Meanwhile(met: met, desk: desk).padding(16) } } else if let refused = desk.refused {
                    over { VStack(alignment: .leading, spacing: 2) {
                        Text(refused.text).foregroundStyle(.danger)
                        if let more = refused.more { Text(more).foregroundStyle(.fgMuted) }
                    }
                    .type(.caption)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12) }
                }
                HStack(spacing: 2) {
                    (Text(Format.plural(count, "change")).foregroundStyle(.fg).fontWeight(.semibold)
                        + Text(tables > 1 ? " in \(tables) \(desk.sql ? "tables" : "keys")" : "").foregroundStyle(.fgMuted))
                        .type(.body).monospacedDigit().contentTransition(.numericText()).fixedSize().padding(.trailing, 8)
                    Button("Discard") {
                        desk.discard()
                        toasts.show("Changes discarded", tone: .neutral, action: "Put Back") { desk.undo() }
                    }
                    .buttonStyle(.pill(.ghost, .small))
                    .disabled(desk.applying)
                    Button { Task { await desk.apply() } } label: {
                        HStack(spacing: 6) {
                            if desk.applying { Spinner(size: 14) }
                            Text("Apply")
                        }
                        .type(.caption, .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: Size.smallButton)
                        .background(.change, in: .capsule)
                        .frame(minHeight: Size.target)
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("s")
                    .disabled(desk.applying)
                    .help("Apply (⌘S)")
                }
                .padding(.leading, 20)
                .padding(.trailing, 6)
                .padding(.vertical, Size.target > 40 ? 0 : 6)
                .glass()
                // It has one height, as its buttons, and all of it stays on the screen.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let applied = desk.applied {
                HStack(spacing: 10) {
                    DrawnCheck(size: 16).foregroundStyle(.success)
                    Text("\(Format.plural(applied, "change")) applied").type(.body, .semibold).foregroundStyle(.fg).monospacedDigit().fixedSize()
                }
                .padding(.horizontal, 20)
                .frame(height: Size.target > 40 ? Size.target : Size.target + 12)
                .glass()
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            }
        }
        .animation(.panel, value: count)
        .animation(.surface, value: desk.refused)
        .animation(.surface, value: desk.applied)
        .sensoryFeedback(.success, trigger: desk.applied) { $1 != nil }
    }

    private func over(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .background { RoundedRectangle(cornerRadius: Corner.card, style: .continuous).fill(.surface).depth(.float, radius: Corner.card) }
            .onOver()
            .frame(maxWidth: 560)
            .padding(.horizontal, 16)
            .transition(.opacity)
    }
}

/// Changes that would go over somebody else's: what stands there now, what would, and which it is to be.
private struct Meanwhile: View {
    let met: [TableEdits.Met]
    let desk: DataDesk
    @Environment(\.isWide) private var wide

    /// As many values as are read at a glance; the rest is counted.
    private static let shown = 4

    var body: some View {
        let gone = met.count(where: \.gone)
        let values = met.flatMap { m in m.values.map { (met.count > 1 ? "\(m.key.values.joined(separator: ", ")) · \($0.column)" : $0.column, $0) } }
        VStack(alignment: .leading, spacing: 12) {
            Text(!values.isEmpty ? "Changed meanwhile" : gone == 1 ? "This row was deleted meanwhile" : "\(Format.plural(gone, "row")) were deleted meanwhile")
                .type(.body, .semibold).foregroundStyle(.fg)
            if !values.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(values.prefix(Self.shown).enumerated()), id: \.offset) { _, v in
                        // Where one line does not hold them, the values have a line of their own under the name.
                        Group {
                            if wide {
                                HStack(spacing: 8) { name(v.0); both(v.1) }
                            } else {
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 8) { name(v.0); both(v.1) }
                                    VStack(alignment: .leading, spacing: 2) { name(v.0); both(v.1) }
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if values.count > Self.shown { Text("and \(values.count - Self.shown) more").foregroundStyle(.fgMuted) }
                    if gone > 0 { Text("\(Format.plural(gone, "row")) deleted meanwhile").foregroundStyle(.fgMuted) }
                }
                .type(.body)
            }
            HStack(spacing: 8) {
                if !values.isEmpty { Button("Use Mine") { Task { await desk.settle(mine: true) } }.buttonStyle(.pill(.secondary, .small)) }
                Button(values.isEmpty ? "Discard My Change" : "Keep Theirs") { Task { await desk.settle(mine: false) } }.buttonStyle(.pill(.secondary, .small))
            }
        }
    }

    private func name(_ text: String) -> some View { Text(text).foregroundStyle(.fgMuted).lineLimit(1).truncationMode(.middle) }

    private func both(_ values: TableEdits.Met.Value) -> some View {
        HStack(spacing: 8) {
            value(values.theirs, mine: false)
            Icon(.arrowRight, size: 14).foregroundStyle(.fgSubtle).accessibilityLabel("to")
            value(values.mine, mine: true)
        }
    }

    private func value(_ text: String?, mine: Bool) -> some View {
        Text(verbatim: text.map { $0.isEmpty ? "empty" : $0 } ?? "NULL").foregroundStyle((text ?? "").isEmpty ? .fgSubtle : mine ? .change : .fg).lineLimit(1)
    }
}
