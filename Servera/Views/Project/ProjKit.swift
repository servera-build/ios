import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// The small pieces the project's screens share: tones, the chart series colours, chips, a
// checkbox, a sheet with its one primary action at the bottom, and a field for monospaced input.

/// A state's colour, as the dashboard's tones (lib/status.ts).
enum ProjTone {
    case success, warning, danger, info, neutral

    var color: Color {
        switch self {
        case .success: Theme.success
        case .warning: Theme.warning
        case .danger: Theme.danger
        case .info: ProjPalette.info
        case .neutral: Theme.fgSubtle
        }
    }

    /// The text colour of a line said in this tone: muted unless it warns.
    var text: Color {
        switch self {
        case .warning: Theme.warning
        case .danger: Theme.danger
        case .success: Theme.success
        default: Theme.fgMuted
        }
    }
}

/// The dashboard's colours the shared theme leaves out: every chart series (--series-1…8) and --info.
enum ProjPalette {
    static let info = dynamic(dark: 0xA1A1A6, light: 0x6E6E73)

    private static let series: [Color] = [
        dynamic(dark: 0x338CED, light: 0x257DE0), dynamic(dark: 0xE76624, light: 0xF47230),
        dynamic(dark: 0x00A888, light: 0x00B894), dynamic(dark: 0xD28E05, light: 0xF2A600),
        dynamic(dark: 0xE24D8B, light: 0xEE7FAC), dynamic(dark: 0x0AAC23, light: 0x008A17),
        dynamic(dark: 0x9887EF, light: 0x6A4CE2), dynamic(dark: 0xEB6263, light: 0xEC4647),
    ]

    /// A series colour by its fixed slot: colour follows the item, whatever the chart shows.
    static func series(_ slot: Int) -> Color { series[((slot % 8) + 8) % 8] }

    private static func dynamic(dark: UInt32, light: UInt32) -> Color {
        func color(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return Color(UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) })
    }
}

/// A choice among a few, as the dashboard's pills: the chosen one filled with the accent.
struct ProjChip: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(on ? Theme.accentFg : Theme.fgMuted)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(on ? Theme.accent : Theme.fg.opacity(0.06), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A row of chips that wraps.
struct ProjChips<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ProjFlow(spacing: 6) { content }
    }
}

/// Lays its children out left to right, wrapping to a new line when the width runs out.
struct ProjFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { y += line + spacing; x = 0; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { y += line + spacing; x = bounds.minX; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

/// A checkbox's mark: filled with a tick when on, a dash when some are.
struct ProjCheck: View {
    let on: Bool
    var mixed = false

    var body: some View {
        Image(systemName: on ? "checkmark.square.fill" : mixed ? "minus.square.fill" : "square")
            .font(.ui.title3)
            .foregroundStyle(on || mixed ? Theme.fg : Theme.fgSubtle)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }
}

/// A small word on a quiet ground: a format, a state, "In view".
struct ProjTag: View {
    let text: String
    var tone: ProjTone?

    var body: some View {
        Text(text)
            .font(.ui.caption2.weight(.semibold))
            .foregroundStyle(tone?.color ?? Theme.fgMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((tone?.color ?? Theme.fg).opacity(tone == nil ? 0.08 : 0.14), in: .rect(cornerRadius: 5))
    }
}

/// A dot in a tone, pulsing while work goes on.
struct ProjDot: View {
    let tone: ProjTone
    var busy = false
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(tone.color)
            .frame(width: 8, height: 8)
            .opacity(busy && dim ? 0.35 : 1)
            .onAppear {
                guard busy else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever()) { dim = true }
            }
            .accessibilityHidden(true)
    }
}

/// A dialog of the dashboard as a sheet: its title in the bar with Cancel, its content, and its one
/// primary action at the bottom.
struct ProjFormSheet<Content: View>: View {
    let title: String
    var detail: String?
    let action: String
    var enabled = true
    var busy = false
    var failure: String?
    var detents: Set<PresentationDetent> = [.large]
    let run: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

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
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let detail {
                        Text(detail).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                    content
                }
                .padding(20)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let failure {
                        Text(failure).font(.ui.footnote).foregroundStyle(Theme.danger).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button(action: run) {
                        HStack(spacing: 8) {
                            if busy { ProgressView().tint(Theme.accentFg) }
                            Text(action)
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!enabled || busy)
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .background(Theme.bg)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents(detents)
    }
}

/// A labelled field as the dashboard's forms have it, without a row around it: for sheets.
struct ProjField: View {
    let label: String
    var hint: String?
    @Binding var text: String
    var placeholder = ""
    var mono = false
    var secure = false
    var keyboard: UIKeyboardType = .default
    var axis: Axis = .horizontal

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
            if !label.isEmpty {
                Text(label).font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            }
            ProjInput(text: $text, placeholder: placeholder, mono: mono, secure: secure, keyboard: keyboard, axis: axis)
            if let hint { Text(hint).font(.ui.caption).foregroundStyle(Theme.fgSubtle).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// The text box itself: the dashboard's field ground and hairline, no capitals or corrections.
struct ProjInput: View {
    @Binding var text: String
    var placeholder = ""
    var mono = false
    var secure = false
    var keyboard: UIKeyboardType = .default
    var axis: Axis = .horizontal

    var body: some View {
        Group {
            if secure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text, axis: axis)
            }
        }
        .font(mono ? .body.monospaced() : .body)
        .keyboardType(keyboard)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .foregroundStyle(Theme.fg)
        .padding(.horizontal, 12)
        .padding(.vertical, axis == .vertical ? 10 : 0)
        .frame(minHeight: 44)
        .background(Theme.field, in: .rect(cornerRadius: Theme.control))
        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
    }
}

/// A picker that looks like a field: the chosen value and a chevron, opening the system's menu.
struct ProjMenuField<Value: Hashable>: View {
    let label: String
    var hint: String?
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
        VStack(alignment: .leading, spacing: 6) {
            if !label.isEmpty {
                Text(label).font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            }
            Menu {
                Picker(label, selection: $selection) {
                    ForEach(options, id: \.0) { value, title in Text(title).tag(value) }
                }
            } label: {
                HStack {
                    Text(options.first { $0.0 == selection }?.1 ?? "").foregroundStyle(Theme.fg).lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                .contentShape(.rect)
            }
            .accessibilityLabel(label)
            if let hint { Text(hint).font(.ui.caption).foregroundStyle(Theme.fgSubtle).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// A segmented choice with its label above, as the dashboard's small radio groups.
struct ProjSegments<Value: Hashable>: View {
    let label: String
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
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            Picker(label, selection: $selection) {
                ForEach(options, id: \.0) { value, title in Text(title).tag(value) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }
}

/// A quiet line that says nothing is there yet, centred in its container.
struct ProjEmpty: View {
    let text: String
    var systemImage: String?

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        VStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage).font(.ui.title2).foregroundStyle(Theme.fgSubtle)
            }
            Text(text).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 16)
    }
}

extension Binding where Value == Bool {
    /// True while an optional holds something; setting false empties it, as sheets and dialogs need.
    init<T: Sendable>(present item: Binding<T?>) {
        self.init(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}

#if os(macOS)
// MARK: - The Mac's look (docs/mac-design.md): forms are the dashboard's dialogs as window sheets.

extension ProjFormSheet {
    var macBody: some View {
        DSDialog(title: title, description: detail, size: .lg) {
            VStack(alignment: .leading, spacing: 20) {
                content
                if let failure { DSErrorState(message: failure) }
            }
        } footer: {
            DSButton("Cancel", variant: .ghost) { dismiss() }.keyboardShortcut(.cancelAction)
            DSButton(action, variant: .primary, loading: busy, action: run)
                .disabled(!enabled || busy)
                .keyboardShortcut(.defaultAction)
        }
    }
}

extension ProjField {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !label.isEmpty { Text(label).ds(DS.Text.body, .medium).foregroundStyle(DS.fg) }
            if axis == .vertical {
                DSTextArea(placeholder: placeholder, text: $text, minHeight: 80, mono: mono)
            } else {
                DSTextField(placeholder, text: $text, secure: secure, mono: mono)
            }
            if let hint { Text(hint).ds(DS.Text.xs).foregroundStyle(DS.fgSubtle).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

extension ProjMenuField {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !label.isEmpty { Text(label).ds(DS.Text.body, .medium).foregroundStyle(DS.fg) }
            DSSelect(selection: $selection, options: options.map { (value: $0.0, title: $0.1) })
            if let hint { Text(hint).ds(DS.Text.xs).foregroundStyle(DS.fgSubtle).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

extension ProjSegments {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
            DSSegmented(selection: $selection, options: options.map { (value: $0.0, title: $0.1) })
        }
    }
}

extension ProjEmpty {
    var macBody: some View {
        Text(text).ds(DS.Text.body, leading: .relaxed).foregroundStyle(DS.fgMuted).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32).padding(.horizontal, 16)
    }
}
#endif
