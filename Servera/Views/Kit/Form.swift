import SwiftUI

/// How far a list's rows keep their text from its edges: 16 on the iPhone; on the Mac 12, as the
/// dashboard's px-3 rows in a -mx-3 list, so the text lines up with the section's title.
enum KitInset {
    #if os(macOS)
    static let row: CGFloat = 12
    /// A setting's row (SettingRow): py-6 on the dashboard.
    static let settingRow: CGFloat = 24
    /// The dashboard's avatar in a list row (Initials, size-9).
    static let avatar: CGFloat = 36
    static let centered = true
    #else
    static let row: CGFloat = 16
    static let settingRow: CGFloat = 14
    static let avatar: CGFloat = 28
    static let centered = false
    #endif
}

/// A page's opening line and what goes beside it: one row over a hairline on the Mac (PageHeader),
/// stacked on the iPhone.
struct KitHeaderStack<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        HStack(alignment: .bottom, spacing: 24) { content }
            .padding(.bottom, 28)
            .dsHairline(.bottom)
            .padding(.bottom, 4)
        #else
        VStack(alignment: .leading, spacing: 14) { content }
        #endif
    }
}

/// What a row says and its buttons: side by side on the Mac (SettingRow), the buttons under the
/// words on the iPhone.
struct KitStack<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        HStack(alignment: .center, spacing: 24) { content }
        #else
        VStack(alignment: .leading, spacing: 12) { content }
        #endif
    }
}

/// A row that says what something is and holds its buttons: on the iPhone the buttons go under the
/// words (indented past the mark); on the Mac they sit on the right, as the dashboard's SettingRow.
struct KitActionRow<Info: View, Actions: View>: View {
    @ViewBuilder var info: Info
    @ViewBuilder var actions: Actions

    var body: some View {
        #if os(macOS)
        HStack(spacing: 24) {
            info.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) { actions }.fixedSize()
        }
        #else
        VStack(alignment: .leading, spacing: 12) {
            info
            HStack(spacing: 8) { actions }.padding(.leading, 32)
        }
        #endif
    }
}

// The pieces every settings-like screen is made of, in the dashboard's look and with the system's
// controls: a titled section, one grouped container per list with hairlines between its rows (never
// a box in a box), rows that hold a label and a native control, and the confirmations.

/// A part of a screen: its title, a line under it when it needs one, and its content.
struct PaneSection<Content: View, Aside: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var aside: Aside
    @ViewBuilder var content: Content
    #if os(macOS)
    @Environment(\.kitInSettingsPage) var inSettingsPage
    #endif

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
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.ui.headline).foregroundStyle(Theme.fg)
                    if let detail {
                        Text(detail).font(.ui.footnote).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                aside
            }
            content
        }
    }
}

extension PaneSection where Aside == EmptyView {
    init(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.aside = EmptyView()
        self.content = content()
    }
}

/// One grouped container for a list: its rows with hairlines between them.
struct CardList<Content: View>: View {
    @ViewBuilder var content: Content
    #if os(macOS)
    @Environment(\.kitGroupedLists) private var grouped
    @Environment(\.kitInSettingsPage) private var inSettingsPage
    #endif

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(Array(subviews.enumerated()), id: \.offset) { index, subview in
                    if index > 0 {
                        Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 16)
                    }
                    subview
                }
            }
        }
        .background(Theme.surface2.opacity(0.5), in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
    }
}

/// A row: a label (and a line under it) on the left, whatever it holds on the right.
struct FormRow<Trailing: View>: View {
    let label: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.ui.subheadline).foregroundStyle(Theme.fg)
                if let detail {
                    Text(detail).font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 48)
    }
}

extension FormRow where Trailing == EmptyView {
    init(_ label: String, detail: String? = nil) {
        self.label = label
        self.detail = detail
        self.trailing = EmptyView()
    }
}

/// A row that reads a value, with a copy button when it is worth copying.
struct ValueRow: View {
    let label: String
    let value: String
    var mono = false
    var copyable = false
    @State private var copied = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).frame(minWidth: 90, alignment: .leading)
            Text(value)
                .font(mono ? .footnote.monospaced() : .subheadline)
                .foregroundStyle(Theme.fg)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if copyable {
                Button {
                    UIPasteboard.general.string = value
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.ui.footnote)
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? Theme.success : Theme.fgSubtle)
                .sensoryFeedback(.success, trigger: copied) { _, new in new }
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
                .accessibilityLabel("Copy \(label)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// A switch row.
struct ToggleRow: View {
    let label: String
    var detail: String?
    @Binding var isOn: Bool
    var disabled = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.ui.subheadline).foregroundStyle(Theme.fg)
                if let detail { Text(detail).font(.ui.caption).foregroundStyle(Theme.fgMuted) }
            }
        }
        .tint(Theme.success)
        .disabled(disabled)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

/// A text field row, label above, as the dashboard's form fields.
struct FieldRow: View {
    let label: String
    var detail: String?
    @Binding var text: String
    var placeholder = ""
    var mono = false
    var keyboard: UIKeyboardType = .default
    var secure = false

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
            Text(label).font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .font(mono ? .body.monospaced() : .body)
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .foregroundStyle(Theme.fg)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Theme.field, in: .rect(cornerRadius: Theme.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
            if let detail { Text(detail).font(.ui.caption).foregroundStyle(Theme.fgSubtle) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// A row that chooses one of a few values from the system's menu.
struct PickerRow<Value: Hashable>: View {
    let label: String
    var detail: String?
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        FormRow(label: label, detail: detail) {
            Picker(label, selection: $selection) {
                ForEach(options, id: \.0) { value, title in Text(title).tag(value) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .tint(Theme.fgMuted)
        }
    }
}

/// A row that opens something: a chevron on the right.
struct LinkRow: View {
    let label: String
    var detail: String?
    var value: String?
    var systemImage: String?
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
            HStack(spacing: 12) {
                if let systemImage {
                    Image(systemName: systemImage).font(.ui.body).foregroundStyle(Theme.fgMuted).frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.ui.subheadline).foregroundStyle(Theme.fg)
                    if let detail { Text(detail).font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(2) }
                }
                Spacer(minLength: 8)
                if let value { Text(value).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).lineLimit(1) }
                Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// A line that says how something is doing: a dot in its tone, a title, and a line under it.
struct StatusLine: View {
    let tone: Color
    let title: String
    var detail: String?

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(tone).frame(width: 9, height: 9).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.ui.title3.weight(.semibold)).foregroundStyle(Theme.fg)
                if let detail { Text(detail).font(.ui.subheadline).foregroundStyle(Theme.fgMuted) }
            }
        }
    }
}

/// A quiet line for an empty list, inside its container.
struct EmptyRow: View {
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
        Text(text)
            .font(.ui.subheadline)
            .foregroundStyle(Theme.fgSubtle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
    }
}

/// Grey rows standing in for a list that is on its way.
struct SkeletonRows: View {
    var rows = 4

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
            ForEach(0..<rows, id: \.self) { _ in
                HStack(spacing: 12) {
                    SkeletonBlock().frame(width: 140, height: 12)
                    Spacer()
                    SkeletonBlock().frame(width: 60, height: 12)
                }
                .padding(16)
            }
        }
    }
}

/// What a screen loads: on its way, there, or not loaded with the reason.
enum Loadable<Value> {
    case loading
    case loaded(Value)
    case failed(String)

    var value: Value? { if case .loaded(let v) = self { v } else { nil } }
}

/// Shows a Loadable: skeleton rows while it loads, the reason and Try Again when it failed.
struct LoadableView<Value, Content: View>: View {
    let state: Loadable<Value>
    var skeletonRows = 4
    let retry: () async -> Void
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        switch state {
        case .loading:
            SkeletonRows(rows: skeletonRows)
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 12) {
                Text("Not loaded").font(.ui.headline).foregroundStyle(Theme.fg)
                Text(reason).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                SmallButton(title: "Try Again", systemImage: "arrow.clockwise") { Task { await retry() } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Theme.surface2.opacity(0.5), in: .rect(cornerRadius: Theme.card))
        case .loaded(let value):
            content(value)
        }
    }
}

/// The confirmation for what cannot be undone: the name typed out, as the dashboard asks for it.
struct TypeToConfirmSheet: View {
    let title: String
    let message: String
    let name: String
    let action: String
    let run: () async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(message).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Type \(name) to confirm").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                    TextField(name, text: $typed)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.ui.body.monospaced())
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                }
                if let failure { Text(failure).font(.ui.footnote).foregroundStyle(Theme.danger) }
                Spacer()
                Button(role: .destructive) {
                    Task {
                        busy = true
                        defer { busy = false }
                        do {
                            try await run()
                            dismiss()
                        } catch {
                            failure = error.localizedDescription
                        }
                    }
                } label: {
                    Text(busy ? "Working…" : action)
                        .font(.ui.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.danger.opacity(typed == name ? 1 : 0.4), in: .rect(cornerRadius: Theme.card))
                }
                .disabled(typed != name || busy)
            }
            .padding(20)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
    }
}

/// A one-time secret (a token, a webhook secret): shown once, to copy now.
struct SecretOnceView: View {
    let title: String
    let secret: String
    @State private var copied = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            HStack {
                Text(secret).font(.ui.footnote.monospaced()).foregroundStyle(Theme.fg).textSelection(.enabled).lineLimit(3)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    UIPasteboard.general.string = secret
                    copied = true
                }
                .font(.ui.subheadline.weight(.medium))
            }
            .padding(12)
            .background(Theme.field, in: .rect(cornerRadius: Theme.control))
            Text("It is shown once. Keep it somewhere safe.").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
        }
    }
}

/// A screen's scrolling body, at a readable width on a wide window.
struct PaneScroll<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) { content }
                .padding(.horizontal, sizeClass == .regular ? 32 : 16)
                .padding(.vertical, 20)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.bg)
    }
}

extension View {
    /// A colour the Mac needs where iOS draws it already, such as a destructive plain button's red.
    @ViewBuilder
    func macForeground(_ color: Color) -> some View {
        #if os(macOS)
        foregroundStyle(color)
        #else
        self
        #endif
    }
}

#if os(macOS)
// MARK: - The Mac's look (docs/mac-design.md): the dashboard's panes. A section is a title over a
// hairline, a list is rows divided by hairlines without a box, text is 13–14 points, details live in
// an (i) rather than a paragraph, controls are the dashboard's.


extension PaneSection {
    @ViewBuilder
    var macBody: some View {
        if inSettingsPage {
            // In a service's settings it is one Setting (primitives.tsx): the title in subtitle
            // semibold with its line under it, what it does beside it, its content 12 below.
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg).accessibilityAddTraits(.isHeader)
                        if let detail {
                            Text(detail).ds(DS.Text.body, leading: .relaxed).foregroundStyle(DS.fgMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    aside
                }
                content
            }
        } else {
            pageBody
        }
    }

    private var pageBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(title).ds(DS.Text.title, .semibold, design: .display, tracking: -0.01).foregroundStyle(DS.fg)
                    .accessibilityAddTraits(.isHeader)
                if let detail { DSInfoTip(detail) }
                Spacer(minLength: 8)
                aside
            }
            // min-h-9 is border-box on the dashboard: 36 including the 12 under it.
            .frame(minHeight: 24)
            .padding(.bottom, 12)
            .dsHairline(.bottom)
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(.top, 12)
        }
    }
}

extension CardList {
    @ViewBuilder
    var macBody: some View {
        let rows = VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(Array(subviews.enumerated()), id: \.offset) { index, subview in
                    subview
                        // The project settings' lists set their rows 20 in (px-5).
                        .padding(.horizontal, grouped ? 20 - KitInset.row : 0)
                        // A flat list's rows reach past the text for their hover; its lines do not.
                        .overlay(alignment: .top) {
                            if index > 0 { DS.border.frame(height: 1).padding(.horizontal, grouped ? 0 : KitInset.row) }
                        }
                }
            }
        }
        if inSettingsPage {
            // A service's settings: one card on surface-2 at 60%, its rows' own padding.
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: content) { subviews in
                    ForEach(Array(subviews.enumerated()), id: \.offset) { index, subview in
                        subview.overlay(alignment: .top) { if index > 0 { DS.border.frame(height: 1) } }
                    }
                }
            }
            .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
            .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
        } else if grouped {
            // The project settings' lists: one container on surface-2 at 60%, panel corners.
            rows
                .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.panel, style: .continuous))
                .clipShape(.rect(cornerRadius: DS.Radius.panel, style: .continuous))
        } else {
            rows.padding(.horizontal, -KitInset.row)
        }
    }
}

extension FormRow {
    var macBody: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg)
                if let detail {
                    Text(detail).ds(DS.Text.body).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, KitInset.settingRow)
    }
}

extension ValueRow {
    var macBody: some View {
        HStack(spacing: 16) {
            Text(label).ds(DS.Text.body).foregroundStyle(DS.fgMuted).frame(width: 112, alignment: .leading)
            Text(value)
                .ds(mono ? DS.Text.caption : DS.Text.body, design: mono ? .mono : .sans)
                .foregroundStyle(DS.fg)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if copyable { DSCopyButton(value: value, label: "Copy \(label)") }
        }
        .padding(.horizontal, KitInset.row)
        .frame(minHeight: 40)
    }
}

extension ToggleRow {
    var macBody: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg)
                if let detail {
                    Text(detail).ds(DS.Text.body).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Toggle(label, isOn: $isOn).toggleStyle(.ds).labelsHidden().disabled(disabled)
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, KitInset.settingRow)
    }
}

extension FieldRow {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
            DSTextField(placeholder, text: $text, secure: secure, mono: mono)
            if let detail { Text(detail).ds(DS.Text.xs).foregroundStyle(DS.fgSubtle) }
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, 12)
    }
}

extension PickerRow {
    var macBody: some View {
        FormRow(label: label, detail: detail) {
            DSSelect(selection: $selection, options: options.map { (value: $0.0, title: $0.1) })
                .frame(width: 240)
        }
    }
}

extension LinkRow {
    var macBody: some View {
        DSRow(action: action) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 14)).foregroundStyle(DS.fgMuted).frame(width: 16, height: 16)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label).ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
                if let detail { Text(detail).ds(DS.Text.caption).foregroundStyle(DS.fgMuted).lineLimit(2) }
            }
            Spacer(minLength: 8)
            if let value { Text(value).ds(DS.Text.body).foregroundStyle(DS.fgMuted).lineLimit(1) }
            DSIcon(.chevronRight, size: 16).foregroundStyle(DS.fgSubtle)
        }
    }
}

extension StatusLine {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The dashboard sets what follows a " · " in lead type, muted and regular weight.
            let parts = title.split(separator: " · ", maxSplits: 1).map(String.init)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(tone).frame(width: 10, height: 10).padding(.trailing, 4).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                Text(parts.first ?? title).ds(DS.Text.title, .semibold, tracking: -0.01).foregroundStyle(DS.fg)
                if parts.count > 1 {
                    Text("· \(parts[1])").ds(DS.Text.lead).foregroundStyle(DS.fgMuted)
                }
            }
            if let detail {
                Text(detail).ds(DS.Text.body).foregroundStyle(DS.fgMuted).padding(.leading, 20)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension EmptyRow {
    var macBody: some View {
        Text(text)
            .ds(DS.Text.body)
            .foregroundStyle(DS.fgMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, KitInset.row)
            .padding(.vertical, 14)
    }
}

extension SkeletonRows {
    var macBody: some View { DSSkeletonRows(rows: rows) }
}

extension LoadableView {
    @ViewBuilder
    var macBody: some View {
        switch state {
        case .loading: DSSkeletonRows(rows: skeletonRows)
        case .failed(let reason): DSErrorState(message: reason, retry: { Task { await retry() } })
        case .loaded(let value): content(value)
        }
    }
}

extension TypeToConfirmSheet {
    var macBody: some View {
        DSDialog(title: title, description: message) {
            VStack(alignment: .leading, spacing: 6) {
                (Text("Type ") + Text(name).font(.system(size: DS.Text.caption, weight: .medium, design: .monospaced)).foregroundStyle(DS.fg)
                    + Text(" to confirm"))
                    .ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                DSTextField("", text: $typed)
                if let failure { DSErrorState(message: failure).padding(.top, 8) }
            }
        } footer: {
            DSButton("Cancel", variant: .ghost) { dismiss() }.keyboardShortcut(.cancelAction)
            DSButton(action, variant: .danger, loading: busy) {
                Task {
                    busy = true
                    defer { busy = false }
                    do {
                        try await run()
                        dismiss()
                    } catch {
                        failure = error.localizedDescription
                    }
                }
            }
            .disabled(typed != name)
            .keyboardShortcut(.defaultAction)
        }
    }
}

extension SecretOnceView {
    var macBody: some View {
        DSField(label: title, hint: "It is shown once. Keep it somewhere safe.") {
            DSCopyField(secret)
        }
    }
}

extension PaneScroll {
    var macBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) { content }
                .padding(.horizontal, 32)
                .padding(.top, 24).padding(.bottom, 64)
                .frame(maxWidth: 844, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DS.bg)
    }
}
#endif

#if os(macOS)
extension EnvironmentValues {
    /// Lists drawn as one grouped container rather than flat rows: the project settings' sections
    /// (rounded-panel bg-surface-2/60 in project/settings/*.tsx).
    @Entry var kitGroupedLists = false
    /// Inside a service's settings page: sections are Settings and lists are cards (primitives.tsx).
    @Entry var kitInSettingsPage = false
}
#endif

extension View {
    /// A setting row's title: lead semibold on the Mac (SettingRow in the dashboard), the iPhone's
    /// subheadline there.
    @ViewBuilder
    func kitRowTitle() -> some View {
        #if os(macOS)
        self.ds(DS.Text.lead, .semibold)
        #else
        self.font(.ui.subheadline)
        #endif
    }

    /// The line under a setting row's title: body on the Mac, caption on the iPhone.
    @ViewBuilder
    func kitRowDetail(mono: Bool = false) -> some View {
        #if os(macOS)
        self.ds(DS.Text.body, design: mono ? .mono : .sans)
        #else
        self.font(mono ? .ui.caption.monospaced() : .ui.caption)
        #endif
    }
}
