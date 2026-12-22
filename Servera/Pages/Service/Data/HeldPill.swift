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
                if let refused = desk.refused {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(refused.text).foregroundStyle(.danger)
                        if let more = refused.more { Text(more).foregroundStyle(.fgMuted) }
                    }
                    .type(.caption)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background { RoundedRectangle(cornerRadius: Corner.card, style: .continuous).fill(.surface).depth(.float, radius: Corner.card) }
                    .onOver()
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 16)
                    .transition(.opacity)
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
}
