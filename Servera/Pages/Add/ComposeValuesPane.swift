import SwiftUI

/// What the file leaves open (its ${VARIABLES}), a field each. Secrets that only the file's own services
/// share are made here; those with a default wait behind one row.
struct ComposeValuesPane: View {
    let variables: [ComposePlan.Variable]
    @Binding var typed: [String: String]
    /// The import was pressed: what is still empty says so.
    let asked: Bool
    var focus: FocusState<String?>.Binding
    /// More than this scrolls.
    let tallest: CGFloat
    @State private var all = false
    @State private var height: CGFloat = 0

    var body: some View {
        let open = variables.filter(\.required), set = variables.filter { !$0.required }
        // What has to be typed stands before what is made here.
        let shown = open.filter { !ComposeValues.madeHere($0) } + open.filter(ComposeValues.madeHere) + (all ? set : [])
        ScrollView {
            VStack(spacing: 0) {
                ForEach(shown) { variable in
                    if variable.id != shown.first?.id { Hairline() }
                    row(variable)
                }
                if !set.isEmpty, !all {
                    if !shown.isEmpty { Hairline() }
                    ActionRow(set.count == 1 ? "Change 1 Default" : "Change \(set.count) Defaults") { withAnimation(.panel) { all = true } }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(max(height, Size.row), tallest))
        .onPane()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Values")
    }

    private func row(_ v: ComposePlan.Variable) -> some View {
        let made = ComposeValues.madeHere(v), value = typed[v.name] ?? ""
        let text = Binding(get: { typed[v.name] ?? "" }, set: { typed[v.name] = $0 })
        return HStack(spacing: 16) {
            // A long name breaks after an underscore.
            Text(v.name.replacingOccurrences(of: "_", with: "_\u{200B}")).type(.caption, .medium, mono: true).foregroundStyle(.fg)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help((v.usedBy ?? []).isEmpty ? "" : "Used by \((v.usedBy ?? []).joined(separator: ", "))")
                .accessibilityHidden(true)
            ValueField(name: v.name, text: text, prompt: made ? "Generated" : v.required ? "Required" : (v.default ?? "").isEmpty ? "Empty" : v.default!,
                       wrong: asked && v.required && !made && value.isBlank, offers: v.secret == true && v.required && !made && value.isEmpty, focus: focus)
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .frame(minHeight: Size.row)
    }

    private struct ValueField: View {
        let name: String
        @Binding var text: String
        let prompt: String
        let wrong: Bool
        /// A secret that may be somebody else's: one made here is offered, not assumed.
        let offers: Bool
        var focus: FocusState<String?>.Binding

        var body: some View {
            HStack(spacing: 0) {
                TextField(name, text: $text, prompt: Text(prompt).font(.step(.body)).foregroundStyle(.fgSubtle))
                    .textFieldStyle(.plain)
                    .type(text.isEmpty ? .body : .caption, mono: !text.isEmpty)
                    .foregroundStyle(.fg)
                    .focused(focus, equals: name)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .padding(.leading, 14)
                if offers {
                    Button("Generate") { text = ComposeValues.randomSecret() }
                        .buttonStyle(.plain).type(.caption, .medium).foregroundStyle(.fg)
                        .padding(.horizontal, 12).frame(height: 40).contentShape(.rect)
                        .fixedSize()
                        .accessibilityLabel("Generate \(name)")
                }
            }
            .padding(.trailing, offers ? 0 : 14)
            .frame(height: 40)
            .frame(maxWidth: 224)
            .contentShape(.rect)
            .onTapGesture { focus.wrappedValue = name }
            .modifier(FieldGround(focused: focus.wrappedValue == name, wrong: wrong))
        }
    }
}
