import SwiftUI

// The pieces the Variables and Settings tabs are made of (settings/primitives.tsx), in the
// dashboard's look with the system's controls: a setting with its title and one line, an on/off
// setting that opens what it enables, an optional one that stays folded until used, a list of
// choices, a list of strings, a field, and the filter that hides what does not match.

extension EnvironmentValues {
    /// The settings filter's text: a setting that does not match it hides itself.
    @Entry var svcFilter: String = ""
    /// The page's toast: what a setting says about an action it took, at the bottom of the page.
    @Entry var svcToast: Binding<Toast?> = .constant(nil)
}

/// How many settings under a view still show for the filter: a section with none hides its title.
struct SvcVisibleSettings: PreferenceKey {
    static let defaultValue = 0
    static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() }
}

private struct SvcMatches: ViewModifier {
    let texts: [String?]
    @Environment(\.svcFilter) private var filter

    func body(content: Content) -> some View {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let visible = q.isEmpty || texts.contains { $0?.lowercased().contains(q) == true }
        VStack(alignment: .leading, spacing: 0) {
            if visible { content }
        }
        .preference(key: SvcVisibleSettings.self, value: visible ? 1 : 0)
    }
}

extension View {
    /// Shows the view only while the settings filter matches one of the texts.
    func svcFiltered(_ texts: String?...) -> some View { modifier(SvcMatches(texts: texts)) }
}

/// One setting: a title, at most one line saying what it does, an action on its right, then its control.
struct SvcSetting<Content: View, Action: View>: View {
    let title: String
    var detail: String?
    var keywords: String?
    @ViewBuilder var action: Action
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.ui.headline).foregroundStyle(Theme.fg)
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.ui.footnote).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                action
            }
            content
        }
        .svcFiltered(title, detail, keywords)
    }
}

extension SvcSetting where Action == EmptyView {
    init(_ title: String, detail: String? = nil, keywords: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.keywords = keywords
        self.action = EmptyView()
        self.content = content()
    }
}

/// An on/off setting as one card: the switch on the right, what it enables opening below it.
struct SvcToggleSetting<Content: View>: View {
    let title: String
    var detail: String?
    var keywords: String?
    @Binding var isOn: Bool
    var disabled = false
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        CardList {
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.ui.headline).foregroundStyle(Theme.fg)
                    if let detail {
                        Text(detail).font(.ui.footnote).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .tint(Theme.success)
            .disabled(disabled)
            .padding(.horizontal, KitInset.row)
            .padding(.vertical, 12)
            if isOn, Content.self != EmptyView.self {
                VStack(alignment: .leading, spacing: 14) { content }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(.snappy(duration: 0.25), value: isOn)
        .svcFiltered(title, detail, keywords)
    }
}

extension SvcToggleSetting where Content == EmptyView {
    init(_ title: String, detail: String? = nil, keywords: String? = nil, isOn: Binding<Bool>, disabled: Bool = false) {
        self.init(title: title, detail: detail, keywords: keywords, isOn: isOn, disabled: disabled) { EmptyView() }
    }
}

/// A setting most services leave empty: only its Add button shows until it is used, and Remove
/// clears it again.
struct SvcOptionalSetting<Content: View>: View {
    let title: String
    var detail: String?
    var keywords: String?
    let addLabel: String
    let hasValue: Bool
    let onClear: () -> Void
    @ViewBuilder var content: Content
    @State private var open = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        let shown = open || hasValue
        SvcSetting(title: title, detail: detail, keywords: keywords) {
            if shown {
                Button("Remove") {
                    onClear()
                    open = false
                }
                .font(.ui.footnote.weight(.medium))
                .foregroundStyle(Theme.fgMuted)
            }
        } content: {
            if shown {
                content
            } else {
                SmallButton(title: addLabel, systemImage: "plus") { open = true }
            }
        }
    }
}

/// Mutually exclusive options, each with a line saying what it means.
struct SvcChoiceList<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, label: String, detail: String)]

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        CardList {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: on ? "largecircle.fill.circle" : "circle")
                            .font(.ui.title3)
                            .foregroundStyle(on ? Theme.accent : Theme.fgSubtle)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.label).font(.ui.subheadline.weight(.medium)).foregroundStyle(on ? Theme.fg : Theme.fgMuted)
                            Text(option.detail).font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, KitInset.row)
                    .padding(.vertical, 12)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// A short list of strings edited in place: each removable, a field at the end to add one.
struct SvcTagList: View {
    @Binding var values: [String]
    let placeholder: String
    @State private var draft = ""

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        CardList {
            ForEach(values, id: \.self) { value in
                HStack {
                    Text(value).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg).lineLimit(1)
                    Spacer()
                    Button {
                        values.removeAll { $0 == value }
                    } label: {
                        Image(systemName: "xmark").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(value)")
                }
                .padding(.horizontal, KitInset.row)
                .frame(minHeight: 44)
            }
            HStack {
                TextField(placeholder, text: $draft)
                    .font(.ui.subheadline.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(add)
                if !draft.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Add", systemImage: "checkmark", action: add)
                        .labelStyle(.iconOnly)
                        .foregroundStyle(Theme.fg)
                }
            }
            .padding(.horizontal, KitInset.row)
            .frame(minHeight: 44)
        }
    }

    private func add() {
        let v = draft.trimmingCharacters(in: .whitespaces)
        if !v.isEmpty, !values.contains(v) { values.append(v) }
        draft = ""
    }
}

/// A text field in the dashboard's look: the field's ground, a hairline, monospaced for code.
struct SvcTextField: View {
    let placeholder: String
    @Binding var text: String
    var mono = false
    var keyboard: UIKeyboardType = .default
    var trailing: String?

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        HStack(spacing: 6) {
            TextField(placeholder, text: $text)
                .font(mono ? .body.monospaced() : .body)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(Theme.fg)
            if let trailing { Text(trailing).font(.ui.footnote).foregroundStyle(Theme.fgSubtle) }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Theme.field, in: .rect(cornerRadius: Theme.control))
        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
    }
}

/// A small field with its label above it, for a grid of numbers.
struct SvcLabeledField: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var keyboard: UIKeyboardType = .numberPad

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
            SvcTextField(placeholder: placeholder, text: $text, keyboard: keyboard)
        }
    }
}

/// A card's ground: one grouped surface with a hairline, as CardList draws it, for a single block.
extension View {
    @ViewBuilder
    func svcCard(padding: CGFloat = 16) -> some View {
        #if os(macOS)
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        #else
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface2.opacity(0.5), in: .rect(cornerRadius: Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
        #endif
    }
}

/// An (i) that opens a short note, where the dashboard has a tooltip.
struct SvcInfoButton: View {
    let text: String
    @State private var shown = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        Button {
            shown = true
        } label: {
            Image(systemName: "info.circle").font(.ui.footnote).foregroundStyle(Theme.fgSubtle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About")
        .popover(isPresented: $shown) {
            Text(text)
                .font(.ui.footnote)
                .foregroundStyle(Theme.fg)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300)
                .padding(16)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// A pill to pick a preset, filled when it is the one in use.
struct SvcPill: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        Button(action: action) {
            Text(title)
                .font(.ui.footnote.weight(.medium))
                .foregroundStyle(on ? Theme.accentFg : Theme.fgMuted)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(on ? Theme.accent : Theme.fg.opacity(0.06), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A short note that something failed, in the danger colour.
struct SvcFailure: View {
    let text: String

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.ui.footnote)
            .foregroundStyle(Theme.danger)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension Binding where Value == JSONValue {
    /// A string setting; empty is no value.
    func text(_ path: String) -> Binding<String> {
        Binding<String>(get: { wrappedValue[path].string ?? "" }, set: { wrappedValue[path] = .text($0) })
    }

    /// A whole number setting typed as text; empty or not a number is no value.
    func integer(_ path: String) -> Binding<String> {
        Binding<String>(
            get: { wrappedValue[path].int.map(String.init) ?? "" },
            set: { wrappedValue[path] = Int($0.trimmingCharacters(in: .whitespaces)).map { .number(Double($0)) } ?? .null }
        )
    }

    /// A switch; off is false, as the dashboard writes it.
    func flag(_ path: String) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue[path] == .bool(true) }, set: { wrappedValue[path] = .bool($0) })
    }
}

/// The JSON array of strings at a path, as a Swift array.
func svcStrings(_ value: JSONValue) -> [String] { (value.array ?? []).compactMap(\.string) }

/// Runs an action and says how it went in a toast.
@MainActor
func svcRun(_ toast: Binding<Toast?>, success: String? = nil, _ action: () async throws -> Void) async -> Bool {
    do {
        try await action()
        if let success { toast.wrappedValue = Toast(text: success) }
        return true
    } catch {
        toast.wrappedValue = Toast(text: error.localizedDescription, failed: true)
        return false
    }
}

/// A column that puts its spacing only between the children that show: a setting the filter
/// hides takes no room and leaves no gap.
struct SvcColumn: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        let shown = sizes.filter { $0.height > 0 }
        let height = shown.map(\.height).reduce(0, +) + spacing * CGFloat(max(shown.count - 1, 0))
        return CGSize(width: proposal.width ?? sizes.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        var first = true
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if size.height > 0, !first { y += spacing }
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: size.height))
            if size.height > 0 {
                y += size.height
                first = false
            }
        }
    }
}

#if os(macOS)
// MARK: - The Mac's look: the dashboard's service settings (settings/primitives.tsx).

extension SvcSetting {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg)
                    if let detail, !detail.isEmpty {
                        Text(detail).ds(DS.Text.body, leading: .relaxed).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                action
            }
            content
        }
        .svcFiltered(title, detail, keywords)
    }
}

extension SvcToggleSetting {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg)
                    if let detail {
                        Text(detail).ds(DS.Text.body, leading: .relaxed).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Toggle(title, isOn: $isOn).toggleStyle(.ds).labelsHidden().disabled(disabled)
            }
            .padding(.horizontal, KitInset.row).padding(.vertical, 14)
            if isOn, Content.self != EmptyView.self {
                VStack(alignment: .leading, spacing: 14) { content }
                    .padding(.horizontal, KitInset.row).padding(.top, 14).padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .dsHairline(.top)
            }
        }
        .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        .animation(.dsSoft(DS.Motion.expand), value: isOn)
        .svcFiltered(title, detail, keywords)
    }
}

extension SvcOptionalSetting {
    var macBody: some View {
        let shown = open || hasValue
        return SvcSetting(title: title, detail: detail, keywords: keywords) {
            if shown {
                MacQuietLink(title: "Remove") {
                    onClear()
                    open = false
                }
            }
        } content: {
            if shown {
                content
            } else {
                Button(addLabel) { open = true }.buttonStyle(.ds(.outline, size: .sm, icon: .plus))
            }
        }
    }
}

extension SvcChoiceList {
    var macBody: some View {
        VStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.element.value) { index, option in
                let on = option.value == selection
                Button { selection = option.value } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Circle()
                            .fill(on ? DS.accent : .clear)
                            .overlay { if !on { Circle().strokeBorder(DS.fgSubtle, lineWidth: 1.5) } }
                            .overlay { if on { Circle().fill(DS.accentFg).frame(width: 7, height: 7) } }
                            .frame(width: 18, height: 18)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.label).ds(DS.Text.body, .semibold).foregroundStyle(DS.fg)
                            Text(option.detail).ds(DS.Text.caption, leading: .snug).foregroundStyle(DS.fgMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, KitInset.row).padding(.vertical, 12)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) { if index > 0 { DS.border.frame(height: 1) } }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
    }
}

extension SvcTagList {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !values.isEmpty {
                ProjFlow(spacing: 6) {
                    ForEach(values, id: \.self) { value in
                        HStack(spacing: 4) {
                            Text(value).ds(DS.Text.caption, design: .mono).foregroundStyle(DS.fg).lineLimit(1)
                            Button { values.removeAll { $0 == value } } label: {
                                DSIcon(.x, size: 12).foregroundStyle(DS.fgSubtle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(value)")
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
                    }
                }
            }
            DSTextField(placeholder, text: $draft, mono: true, onSubmit: add)
        }
    }
}

extension SvcTextField {
    var macBody: some View {
        // The unit sits inside the field at its right, in caption, as the dashboard draws it.
        DSTextField(placeholder, text: $text, mono: mono)
            .overlay(alignment: .trailing) {
                if let trailing {
                    Text(trailing).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).padding(.trailing, 12).allowsHitTesting(false)
                }
            }
    }
}

extension SvcLabeledField {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted).lineLimit(1)
            DSTextField(placeholder, text: $text)
        }
    }
}

extension SvcInfoButton {
    var macBody: some View { DSInfoTip(text) }
}

extension SvcPill {
    var macBody: some View {
        Button(action: action) {
            Text(title).ds(DS.Text.caption, .medium, leading: .none)
                .foregroundStyle(on ? DS.accentFg : DS.fgMuted)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(on ? DS.accent : DS.surface2, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension SvcFailure {
    var macBody: some View {
        HStack(alignment: .top, spacing: 6) {
            DSIcon(.circleExclamationPoint, size: 14).padding(.top, 2)
            Text(text).ds(DS.Text.body).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(DS.danger)
    }
}
#endif
