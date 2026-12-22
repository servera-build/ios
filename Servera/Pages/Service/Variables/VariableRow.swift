import SwiftUI

/// Where a row's parts stand: a name, its value beside it, and at the end what can be done. On a phone
/// the value stands under the name.
private struct VariableColumns: Layout {
    let wide: Bool
    private let gap: CGFloat = 20

    private func frames(_ width: CGFloat, _ parts: Subviews) -> (rects: [CGRect], height: CGFloat) {
        let end = parts[2].sizeThatFits(.unspecified)
        let ends = end.width > 0 ? end.width + (wide ? gap : 12) : 0
        if wide {
            let first = (width * 0.4).rounded(.down)
            let rest = max(0, width - first - gap - ends)
            let name = parts[0].sizeThatFits(.init(width: first, height: nil)), value = parts[1].sizeThatFits(.init(width: rest, height: nil))
            return ([CGRect(x: 0, y: 0, width: first, height: name.height), CGRect(x: first + gap, y: 0, width: rest, height: value.height),
                     CGRect(x: width - end.width, y: (36 - end.height) / 2, width: end.width, height: end.height)], max(36, name.height, value.height))
        }
        let short = max(0, width - ends), long = full(parts) ? width : short
        let name = parts[0].sizeThatFits(.init(width: short, height: nil)), value = parts[1].sizeThatFits(.init(width: long, height: nil))
        let height = name.height + value.height
        return ([CGRect(x: 0, y: 0, width: short, height: name.height), CGRect(x: 0, y: name.height, width: long, height: value.height),
                 CGRect(x: width - end.width, y: full(parts) ? 0 : (height - end.height) / 2, width: end.width, height: end.height)], max(height, 36))
    }

    /// A field takes the whole width under the name.
    private func full(_ parts: Subviews) -> Bool { parts[1][FillsWidth.self] }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 480, height: 0)).width
        return CGSize(width: width, height: frames(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (part, frame) in zip(subviews, frames(bounds.width, subviews).rects) {
            part.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(width: frame.width, height: part == subviews[2] ? frame.height : nil))
        }
    }
}

private struct FillsWidth: LayoutValueKey { static let defaultValue = false }

/// A line of the list: every kind stands on the same two columns, a field exactly where its text was.
private struct VariableLine<Name: View, Value: View, End: View, Under: View>: View {
    var fresh = false
    var label = ""
    var action: (() -> Void)?
    @ViewBuilder let name: Name
    @ViewBuilder let value: Value
    @ViewBuilder let end: End
    @ViewBuilder let under: Under
    @Environment(\.isWide) private var wide

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VariableColumns(wide: wide) {
                name.allowsHitTesting(action == nil).accessibilityHidden(action != nil)
                value.allowsHitTesting(action == nil).accessibilityHidden(action != nil)
                HStack(spacing: 4) { end }
            }
            under
        }
        .padding(.horizontal, 20)
        .padding(.vertical, wide ? 8 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // The whole line is pressed, except what stands at its end.
            if let action {
                Button(action: action) { Color.clear.contentShape(.rect) }.buttonStyle(RowPressStyle()).accessibilityLabel(label)
            }
        }
        .background { if fresh { Rectangle().fill(.successSoft).transition(.opacity) } }
    }
}

/// A line of text in a column, as high as the field that opens in its place.
private struct InColumn: ViewModifier {
    @Environment(\.isWide) private var wide
    func body(content: Content) -> some View {
        content.lineSpacing(TypedMetrics.spacing).padding(.vertical, wide ? (36 - TypedMetrics.line) / 2 : 3).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct VariableName: View {
    let name: String
    var quiet = false
    var gone = false

    var body: some View {
        // It may break after an underscore.
        Text(name.replacingOccurrences(of: "_", with: "_\u{200B}")).type(.caption, quiet || gone ? .regular : .medium, mono: true)
            .strikethrough(gone)
            .foregroundStyle(gone ? .fgSubtle : quiet ? .fgMuted : .fg)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(InColumn())
            .accessibilityLabel(name)
    }
}

// MARK: - A variable

struct VariableRow: View {
    let store: VariableStore
    let list: VariableList
    let v: ListedVariable
    /// On a phone: its sheet.
    let open: () -> Void
    @State private var hovered = false
    @State private var seen = true
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size

    private var cell: OpenCell? { store.cell?.key == v.key ? store.cell : nil }
    /// In very large text a phone has no room for a word beside the name.
    private var stacks: Bool { !wide && size.isAccessibilitySize }

    var body: some View {
        let cell = cell
        VariableLine(fresh: store.fresh.contains(v.key), label: "\(v.key): \(VariableList.spoken(v, shown: store.shown))",
                     action: cell == nil ? { if wide { store.open(v.key) } else { open() } } : nil) {
            if let cell, cell.part == .name {
                TypedField(label: "Name of \(v.key)", typed: cell.typed, wrong: cell.error != nil, weight: .medium)
                    .padding(.leading, -12).padding(.trailing, wide ? 0 : -12).leavesOnPressOutside([cell.typed])
            } else {
                VariableName(name: v.key)
            }
        } value: {
            if let cell, cell.part == .value { field(cell).layoutValue(key: FillsWidth.self, value: true) } else { VariableValue(store: store, list: list, v: v).modifier(InColumn()) }
        } end: {
            end(cell)
        } under: {
            if stacks, cell == nil, let change = list.changes[v.key] { ChangeWord(change: change).padding(.vertical, 3) }
            if let cell, cell.part == .name, let error = cell.error {
                Text(error).type(.caption).foregroundStyle(.danger).padding(.bottom, 6)
            } else if cell == nil, let problem = store.problems[v.key] {
                note(problem)
            }
        }
        .onHover { hovered = $0 }
        .contextMenu { VariableActions(store: store, list: list, v: v, open: wide ? nil : open) }
        .onScrollVisibilityChange(threshold: 0.5) { seen = $0 }
        .task(id: store.fresh.contains(v.key)) {
            guard store.fresh.contains(v.key) else { return }
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled, !seen { store.unseen(v.key) }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func field(_ cell: OpenCell) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TypedField(label: "Value of \(v.key)", typed: cell.typed, prompt: v.isSealed ? "New value" : "Value, or $ for a reference", wrong: cell.error != nil)
                .padding(.horizontal, -12)
                .leavesOnPressOutside([cell.typed])
            if let error = cell.error {
                Text(error).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
            } else {
                // Its place stays while something else is typed, so nothing moves.
                LeadsTo(list: list, v: v, problem: store.problems[v.key]).opacity(VariableList.same(cell.typed.text, v.value) ? 1 : 0).padding(.bottom, 6)
            }
        }
        .padding(.top, wide ? 0 : 6)
    }

    @ViewBuilder
    private func end(_ cell: OpenCell?) -> some View {
        let value = list.copy(v)
        if cell == nil, wide, let value {
            CopyButton(value, label: "Copy Value").opacity(hovered ? 1 : 0).animation(.press, value: hovered)
        }
        if store.busy.contains(v.key) {
            Spinner(size: 14).foregroundStyle(.fgSubtle).padding(.horizontal, 4).transition(.opacity)
        } else if store.saved.contains(v.key) {
            HStack(spacing: 4) { DrawnCheck(size: 14); if wide { Text("Saved").type(.caption) } }.foregroundStyle(.success).transition(.opacity)
        } else if cell == nil, !stacks, let change = list.changes[v.key] {
            ChangeWord(change: change)
        }
        if wide {
            RowMenu("More for \(v.key)") { VariableActions(store: store, list: list, v: v) }
        } else if let value {
            CopyButton(value, label: "Copy \(v.key)").padding(.trailing, -12)
        }
    }

    private func note(_ problem: VariableProblem) -> some View {
        Wrap(gap: 12, line: 4) {
            Text(problem.text).type(.caption).foregroundStyle(.warning).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
            if let fix = problem.fix {
                Button("Use \(fix.path)") { store.mend(v.key, fix.value) }.buttonStyle(.pill(.secondary, .small))
            } else {
                Button("Choose Another") { if wide { store.open(v.key, replacing: problem.at) } else { open() } }.buttonStyle(.pill(.secondary, .small))
            }
        }
        .padding(.bottom, 4)
    }
}

/// What can be done with one, in its menu.
struct VariableActions: View {
    let store: VariableStore
    let list: VariableList
    let v: ListedVariable
    /// On a phone its value and its name are changed in its sheet.
    var open: (() -> Void)?

    var body: some View {
        Button(v.isSealed ? "Replace Value" : "Edit Value") { if let open { open() } else { store.open(v.key) } }
        if list.copy(v) != nil { Button("Copy Value") { store.copy(v) } }
        if !v.isSealed, open == nil { Button("Rename") { store.open(v.key, .name) } }
        VariableFates(store: store, v: v, ask: { store.question = $0 })
    }
}

/// What nobody does every day: seal it, give it back what it had, delete it.
struct VariableFates: View {
    let store: VariableStore
    let v: ListedVariable
    let ask: (Question) -> Void
    var done: () -> Void = {}

    var body: some View {
        if !v.isSealed, !v.value.isEmpty, Reference.whole(v.value) == nil { Button("Seal…") { ask(store.sealing(v)) } }
        if store.canPutBack(v.key) {
            Button("Put Back") {
                Task { do { try await store.putBack(v.key) } catch { store.toasts?.fail(error) } }
                done()
            }
        }
        Divider()
        if store.irreplaceable(v) {
            Button("Delete…", role: .destructive) { ask(store.deleting(v)) }
        } else {
            Button("Delete", role: .destructive) { store.delete(v); done() }
        }
    }
}

/// One that the next deploy takes away; until then it can be put back.
struct DeletedVariableRow: View {
    let store: VariableStore
    let change: VariableChange
    @Environment(\.isWide) private var wide

    var body: some View {
        VariableLine {
            VariableName(name: change.key, gone: true)
        } value: {
            // On a phone the word stands where the value did.
            if wide { Color.clear.frame(height: 1) } else { ChangeWord(change: change).modifier(InColumn()) }
        } end: {
            if wide { ChangeWord(change: change).padding(.trailing, 8) }
            WorkButton("Put Back", .secondary, .small) { try await store.putBack(change.key) }
        } under: {}
    }
}

/// What was done to it since the last deploy; who and when, on resting there.
private struct ChangeWord: View {
    let change: VariableChange

    private var word: String {
        switch change.change {
        case .added: "Added"
        case .edited: "Edited"
        case .removed: "Deleted"
        }
    }

    var body: some View {
        let by = [change.by, change.at.map { Format.ago($0) }].compactMap(\.self).joined(separator: ", ")
        Text(word).type(.caption).foregroundStyle(.change).fixedSize().help(by.isEmpty ? "Not deployed yet" : "\(by), not deployed yet")
    }
}

// MARK: - A new one

struct AddingRow: View {
    let store: VariableStore
    let adding: Adding
    @Environment(\.isWide) private var wide

    var body: some View {
        let why = store.refusal(adding)
        let name = adding.name.text
        VariableLine {
            TypedField(label: "Name", typed: adding.name, prompt: "NAME", wrong: adding.asked && why != nil, weight: .medium)
                .accessibilityIdentifier("variable-key").padding(.leading, -12).padding(.trailing, wide ? 0 : -12)
        } value: {
            TypedField(label: "Value", typed: adding.value, prompt: "Value, or $ for a reference")
                .accessibilityIdentifier("variable-value").padding(.horizontal, -12).padding(.top, wide ? 0 : 8)
                .layoutValue(key: FillsWidth.self, value: true)
        } end: {
            Button("Add") { store.addTyped() }.buttonStyle(.pill(.primary)).disabled(name.isEmpty || why != nil).accessibilityIdentifier("variable-add")
        } under: {
            if let error = (adding.asked ? why : nil) ?? adding.error {
                HStack(spacing: 12) {
                    Text(error).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
                    if store.list?[name] != nil {
                        Button("Edit It") {
                            let value = adding.value.text
                            store.stopAdding()
                            store.find = ""
                            store.open(name, draft: value.isEmpty ? nil : value)
                        }
                        .buttonStyle(.pill(.secondary, .small))
                    }
                }
                .frame(minHeight: Size.smallButton)
                .padding(.top, 4)
            }
        }
        .leavesOnPressOutside([adding.name, adding.value])
    }
}

// MARK: - From Servera

/// The variables Servera provides a service: one folded row, since nobody has to do anything with them.
struct ProvidedVariables: View {
    let names: [String]
    let values: [String: String]
    /// Looked for by name, the ones that match show without a press.
    let open: Bool
    let shown: Bool
    @State private var unfolded = false
    @State private var seen: Set<String> = []
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ActionRow("\(names.count) from Servera", icon: unfolded || open ? .chevronDown : .chevronRight) { withAnimation(.panel) { unfolded.toggle() } }
            .accessibilityHint(unfolded || open ? "Hides them" : "Shows them")
            .onChange(of: phase) { _, now in if now == .background { seen = [] } }
        if unfolded || open { ForEach(names, id: \.self, content: row) }
    }

    private func row(_ name: String) -> some View {
        let value = values[name] ?? ""
        // A name or an address stands in the open; what lets someone in is behind dots.
        let secret = !VariableList.isFact(name) && !shown && !value.isEmpty
        return VariableLine(label: "\(seen.contains(name) ? "Hide" : "Show") \(name)", action: secret ? { seen.formSymmetricDifference([name]) } : nil) {
            VariableName(name: name, quiet: true)
        } value: {
            Group {
                if value.isEmpty { Text("Empty").type(.caption).foregroundStyle(.fgSubtle) } else if secret, !seen.contains(name) { MaskedValue() } else {
                    Text(value).type(.caption, mono: true).foregroundStyle(.fgMuted).lineLimit(4).textSelection(.enabled)
                }
            }
            .modifier(InColumn())
        } end: {
            if !value.isEmpty { CopyButton(value, label: "Copy \(name)").padding(.trailing, -10) }
        } under: {}
    }
}
