import SwiftUI

/// What a column's name opens: what it is, its order, and the rows to look for in it. In a popover on
/// a laptop, in a sheet on a phone.
struct ColumnMenu: View {
    let name: String
    var facts = ""
    let kind: ValueKind
    var choices: [String]?
    let sort: DataSort?
    let order: (DataSort?) -> Void
    let filter: (DBFilter) -> Void
    @Environment(\.isWide) private var wide

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !facts.isEmpty {
                Text(facts).type(.caption).foregroundStyle(.fgSubtle).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .padding(.horizontal, wide ? 10 : 0).padding(.top, wide ? 6 : -12).padding(.bottom, wide ? 6 : 10)
            }
            SortItems(name: name, sort: sort, order: order).padding(.horizontal, wide ? 0 : -10)
            Hairline().padding(.vertical, 8).padding(.horizontal, wide ? 10 : 0)
            FilterForm(column: name, kind: kind, choices: choices, done: filter).padding(wide ? 6 : 0).padding(.top, wide ? 0 : 8)
        }
    }
}

/// A column's two orders. The one in use, pressed again, gives the first order back.
struct SortItems: View {
    let name: String
    let sort: DataSort?
    let order: (DataSort?) -> Void

    var body: some View {
        ForEach([false, true], id: \.self) { desc in
            let on = sort?.column == name && sort?.desc == desc
            Button { order(on ? nil : DataSort(column: name, desc: desc)) } label: {
                HStack(spacing: 10) {
                    Icon(desc ? .arrowDown : .arrowUp, size: 16).foregroundStyle(.fgMuted)
                    Text(desc ? "Sort Descending" : "Sort Ascending").type(.body).foregroundStyle(.fg)
                    Spacer(minLength: 0)
                    if on { Icon(.check, size: 16).foregroundStyle(.fgMuted) }
                }
                .padding(.horizontal, 10)
                .frame(minHeight: max(36, Size.target))
                .contentShape(.rect)
            }
            .buttonStyle(SortStyle())
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    private struct SortStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Item(configuration: configuration) }
        private struct Item: View {
            let configuration: Configuration
            @State private var hovered = false
            var body: some View {
                configuration.label.background { if hovered || configuration.isPressed { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(.surface2) } }.onHover { hovered = $0 }
            }
        }
    }
}

/// One condition: what to compare, and with what.
struct FilterForm: View {
    let column: String
    let kind: ValueKind
    var choices: [String]?
    let done: (DBFilter) -> Void
    @State private var op: String
    @State private var value: String

    init(column: String, kind: ValueKind, choices: [String]? = nil, start: DBFilter? = nil, done: @escaping (DBFilter) -> Void) {
        self.column = column
        self.kind = kind
        self.choices = choices
        self.done = done
        _op = State(initialValue: start?.op ?? DBFilter.conditions(choices == nil ? kind : .choice)[0])
        _value = State(initialValue: start?.v ?? choices?.first ?? "")
    }

    var body: some View {
        VStack(spacing: 8) {
            PickerButton("Condition", selection: $op, options: DBFilter.conditions(choices == nil ? kind : .choice).map { ($0, DBFilter.word($0, kind)) }, asField: true)
            if DBFilter.needsValue(op) {
                if let choices {
                    PickerButton("Value", selection: $value, options: choices.map { ($0, $0.isEmpty ? "empty" : $0) }, asField: true)
                } else {
                    Field("Value", text: $value, prompt: kind == .time ? "2026-12-01" : "", submit: send)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(kind == .number ? .numbersAndPunctuation : .default)
                        #endif
                }
            }
            Button("Filter", action: send).buttonStyle(.pill(.secondary, Size.target > 40 ? .tall : .regular, fill: true))
        }
    }

    private func send() { done(DBFilter(c: column, op: op, v: DBFilter.needsValue(op) ? value : nil)) }
}

/// The conditions the rows were chosen by: each one can be changed, or taken away.
struct FilterTokens: View {
    let rows: TableRows

    var body: some View {
        if !rows.filters.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(rows.filters.enumerated()), id: \.element) { index, filter in
                        let col = rows.look.firstIndex { $0.name == filter.c }, kind = col.map { rows.look[$0].kind } ?? .other
                        DataToken(name: filter.c, condition: DBFilter.word(filter.op, kind), value: DBFilter.needsValue(filter.op) ? filter.v ?? "" : nil) {
                            rows.filter(rows.filters.enumerated().filter { $0.offset != index }.map(\.element))
                        } form: { close in
                            FilterForm(column: filter.c, kind: kind, choices: col.flatMap(rows.choices), start: filter) { next in
                                close()
                                var all = rows.filters
                                all[index] = next
                                rows.filter(all)
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// One thing the rows were narrowed or ordered by, in words: "status is paid".
struct DataToken<Form: View>: View {
    let name: String
    let condition: String
    var value: String?
    let remove: () -> Void
    @ViewBuilder var form: (@escaping () -> Void) -> Form
    @State private var open = false
    @Environment(\.isWide) private var wide

    var body: some View {
        HStack(spacing: 0) {
            Button { open = true } label: {
                HStack(spacing: 6) {
                    Text(name).fontWeight(.medium).foregroundStyle(.fg)
                    Text(condition).foregroundStyle(.fgMuted)
                    if let value { Text(value.isEmpty ? "\"\"" : value).type(.caption, mono: true).foregroundStyle(.fg).frame(maxWidth: 160, alignment: .leading).fixedSize() }
                }
                .type(.caption)
                .lineLimit(1)
                .padding(.leading, 14)
                .padding(.trailing, 4)
                .frame(height: Size.button)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .modifier(TokenForm(title: name, open: $open, wide: wide, form: form))
            Button(action: remove) { Icon(.x, size: 14).foregroundStyle(.fgMuted).frame(width: 28, height: 28).padding(.horizontal, (Size.button - 28) / 2 - 1) }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(name) \(condition) \(value ?? "")")
        }
        .background(.surface2, in: .capsule)
        .fixedSize()
    }

    private struct TokenForm: ViewModifier {
        let title: String
        @Binding var open: Bool
        let wide: Bool
        let form: (@escaping () -> Void) -> Form

        func body(content: Content) -> some View {
            if wide {
                content.popover(isPresented: $open, arrowEdge: .bottom) {
                    form { open = false }.padding(14).frame(width: 272).environment(\.ground, .over)
                        .presentationBackground { Rectangle().fill(.surface).environment(\.ground, .over) }
                }
            } else {
                content.dialog(isPresented: $open) { DialogFrame(title) { form { open = false } } }
            }
        }
    }
}
