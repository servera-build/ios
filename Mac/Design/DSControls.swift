import SwiftUI

// The dashboard's controls (web/src/components/ui), rebuilt for the Mac with the same sizes, colours
// and states: default, hover, pressed, focused, disabled, loading, error.

// MARK: - Button

enum DSButtonVariant { case primary, secondary, outline, ghost, danger, destructive }
enum DSButtonSize {
    case xs, sm, md
    var metrics: ButtonMetrics {
        switch self {
        case .xs: DS.Control.buttonXS
        case .sm: DS.Control.buttonSM
        case .md: DS.Control.buttonMD
        }
    }
}

/// Button (Button.tsx): one filled button per view at most; the rest raised or plain.
struct DSButtonStyle: ButtonStyle {
    var variant: DSButtonVariant = .secondary
    var size: DSButtonSize = .md
    var icon: DSIcons?
    var loading = false
    /// Stretches to the width it is given (w-full).
    var fill = false

    func makeBody(configuration: Configuration) -> some View {
        DSButtonBody(configuration: configuration, variant: variant, size: size, icon: icon, loading: loading, fill: fill)
    }
}

extension ButtonStyle where Self == DSButtonStyle {
    static func ds(_ variant: DSButtonVariant = .secondary, size: DSButtonSize = .md, icon: DSIcons? = nil,
                   loading: Bool = false, fill: Bool = false) -> DSButtonStyle {
        DSButtonStyle(variant: variant, size: size, icon: icon, loading: loading, fill: fill)
    }
}

private struct DSButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let variant: DSButtonVariant
    let size: DSButtonSize
    let icon: DSIcons?
    let loading: Bool
    let fill: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @State private var hovering = false

    var body: some View {
        let m = size.metrics
        let pressed = configuration.isPressed
        HStack(spacing: m.gap) {
            if loading {
                DSSpinner(size: 14)
            } else if let icon {
                DSIcon(icon, size: size == .xs ? 14 : 16)
            }
            configuration.label
                .ds(m.text, .medium, leading: .none)
                .lineLimit(1)
                // AppKit greys a disabled control's label on its own; the dashboard only fades the
                // whole button to 50% (below), so the label keeps its colour.
                .environment(\.isEnabled, true)
        }
        .padding(.horizontal, m.padding)
        .frame(maxWidth: fill ? .infinity : nil)
        .frame(height: m.height)
        .foregroundStyle(foreground)
        .background(background, in: .rect(cornerRadius: m.radius, style: .continuous))
        .overlay {
            if let ring {
                RoundedRectangle(cornerRadius: m.radius, style: .continuous).strokeBorder(ring, lineWidth: 1)
            }
        }
        .overlay {
            if variant == .danger && hovering && !pressed {
                // hover:brightness-110
                RoundedRectangle(cornerRadius: m.radius, style: .continuous).fill(.white.opacity(0.1))
            }
        }
        .dsFocusRing(focused, radius: m.radius)
        .contentShape(.rect(cornerRadius: m.radius))
        .scaleEffect(pressed && variant != .ghost ? 0.98 : 1)
        .opacity(enabled && !loading ? 1 : 0.5)
        .animation(.dsHover, value: hovering)
        .animation(.dsHover, value: pressed)
        .onHover { hovering = $0 && enabled }
        .accessibilityAddTraits(loading ? .updatesFrequently : [])
    }

    private var hot: Bool { hovering || configuration.isPressed }

    private var background: Color {
        switch variant {
        case .primary: hot ? DS.accentHover : DS.accent
        case .secondary: hot ? DS.surface3 : DS.surface2
        case .outline: hot ? DS.surface2 : DS.surface
        case .ghost: hot ? DS.surface2 : .clear
        case .danger: DS.dangerStrong
        case .destructive: hot ? DS.dangerSoft : .clear
        }
    }

    private var foreground: Color {
        switch variant {
        case .primary: DS.accentFg
        case .secondary, .outline: DS.fg
        case .ghost: hot ? DS.fg : DS.fgMuted
        case .danger: .white
        case .destructive: DS.danger
        }
    }

    private var ring: Color? {
        switch variant {
        case .outline: DS.borderStrong
        case .destructive: DS.danger.opacity(0.4)
        default: nil
        }
    }
}

extension View {
    /// :focus-visible: a 3-point outline in the text colour at 28%, one point off the control.
    func dsFocusRing(_ focused: Bool, radius: CGFloat) -> some View {
        overlay {
            if focused {
                RoundedRectangle(cornerRadius: radius + 2.5, style: .continuous)
                    .strokeBorder(DS.fg.opacity(0.28), lineWidth: 3)
                    .padding(-4)
                    .allowsHitTesting(false)
            }
        }
        .focusEffectDisabled()
    }
}

/// A button with a word: `DSButton("Save", variant: .primary) { … }`.
struct DSButton: View {
    let title: String
    var variant: DSButtonVariant = .secondary
    var size: DSButtonSize = .md
    var icon: DSIcons?
    var loading = false
    var fill = false
    var role: ButtonRole?
    let action: () -> Void

    init(_ title: String, variant: DSButtonVariant = .secondary, size: DSButtonSize = .md, icon: DSIcons? = nil,
         loading: Bool = false, fill: Bool = false, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = title; self.variant = variant; self.size = size; self.icon = icon
        self.loading = loading; self.fill = fill; self.role = role; self.action = action
    }

    var body: some View {
        Button(title, role: role, action: action)
            .buttonStyle(.ds(variant, size: size, icon: icon, loading: loading, fill: fill))
            .disabled(loading)
    }
}

// MARK: - Icon button

/// IconButton.tsx: a square, muted glyph that lights on hover, with its name as a tooltip.
struct DSIconButton: View {
    let icon: DSIcons
    let label: String
    var size: DSIconButtonSize = .md
    var iconSize: CGFloat?
    var stroke: CGFloat = 2
    var tooltip = true
    var active = false
    let action: () -> Void

    init(_ icon: DSIcons, label: String, size: DSIconButtonSize = .md, iconSize: CGFloat? = nil, stroke: CGFloat = 2,
         tooltip: Bool = true, active: Bool = false, action: @escaping () -> Void) {
        self.icon = icon; self.label = label; self.size = size; self.iconSize = iconSize; self.stroke = stroke
        self.tooltip = tooltip; self.active = active; self.action = action
    }

    var body: some View {
        Button(action: action) {
            DSIcon(icon, size: iconSize ?? (size == .sm ? 14 : 16), stroke: stroke)
        }
        .buttonStyle(DSIconButtonStyle(size: size, active: active))
        .accessibilityLabel(label)
        .dsTooltip(tooltip ? label : nil)
    }
}

enum DSIconButtonSize {
    case sm, md
    var side: CGFloat { self == .sm ? DS.Control.iconButtonSM : DS.Control.iconButtonMD }
}

struct DSIconButtonStyle: ButtonStyle {
    var size: DSIconButtonSize = .md
    var active = false
    var radius: CGFloat = DS.Radius.lg

    func makeBody(configuration: Configuration) -> some View {
        DSIconButtonBody(configuration: configuration, side: size.side, radius: radius, active: active)
    }
}

private struct DSIconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let side: CGFloat
    let radius: CGFloat
    let active: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @State private var hovering = false

    var body: some View {
        let hot = hovering || configuration.isPressed || active
        configuration.label
            .frame(width: side, height: side)
            .foregroundStyle(hot ? DS.fg : DS.fgMuted)
            .background(hot ? DS.surface2 : .clear, in: .rect(cornerRadius: radius, style: .continuous))
            .contentShape(.rect(cornerRadius: radius))
            .dsFocusRing(focused, radius: radius)
            .opacity(enabled ? 1 : 0.5)
            .animation(.dsHover, value: hot)
            .onHover { hovering = $0 && enabled }
    }
}

// MARK: - Spinner

/// Spinner.tsx: a quarter arc turning over a faint ring.
struct DSSpinner: View {
    var size: CGFloat = 16
    @State private var turning = false

    var body: some View {
        let line = 3 * size / 24
        ZStack {
            Circle().inset(by: size * 3 / 24).stroke(lineWidth: line).opacity(0.25)
            Circle().inset(by: size * 3 / 24).trim(from: 0, to: 0.25)
                .stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(turning ? 360 : 0))
        .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turning)
        .onAppear { turning = true }
        .accessibilityLabel("Loading")
    }
}

// MARK: - Fields

/// The look of a field (Input.tsx): the field colour, a hairline ring, and when focused a darker
/// ring with a soft halo; red when invalid.
struct DSFieldChrome: ViewModifier {
    var focused: Bool
    var invalid = false
    var radius: CGFloat = DS.Radius.control
    @Environment(\.isEnabled) private var enabled

    @Environment(\.dsFieldOpacity) private var fieldOpacity

    func body(content: Content) -> some View {
        content
            .background(DS.field.opacity(fieldOpacity), in: .rect(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(invalid ? DS.danger : focused ? DS.fgSubtle : DS.borderStrong, lineWidth: 1)
            }
            .background {
                if focused && !invalid {
                    RoundedRectangle(cornerRadius: radius + 4, style: .continuous)
                        .fill(DS.accentSoft)
                        .padding(-4)
                }
            }
            .opacity(enabled ? 1 : 0.6)
            .animation(.dsHover, value: focused)
    }
}

extension EnvironmentValues {
    /// How opaque fields are: 1, or less where a page shows through them (the entrance).
    @Entry var dsFieldOpacity: Double = 1
}

extension View {
    func dsFieldChrome(focused: Bool, invalid: Bool = false, radius: CGFloat = DS.Radius.control) -> some View {
        modifier(DSFieldChrome(focused: focused, invalid: invalid, radius: radius))
    }
}

/// Input.tsx: a 36-point field.
struct DSTextField: View {
    let placeholder: String
    @Binding var text: String
    var secure = false
    var mono = false
    var invalid = false
    var height: CGFloat = DS.Control.field
    var leadingIcon: DSIcons?
    var onSubmit: (() -> Void)?
    /// Takes the keyboard as it appears, as an inline edit's field does.
    var autofocus = false
    /// Something inside the field's right edge: a tag saying what the value is, a button.
    var trailing: AnyView?
    @FocusState private var focused: Bool

    init(_ placeholder: String, text: Binding<String>, secure: Bool = false, mono: Bool = false, invalid: Bool = false,
         height: CGFloat = DS.Control.field, leadingIcon: DSIcons? = nil, autofocus: Bool = false, trailing: AnyView? = nil,
         onSubmit: (() -> Void)? = nil) {
        self.placeholder = placeholder; self._text = text; self.secure = secure; self.mono = mono
        self.invalid = invalid; self.height = height; self.leadingIcon = leadingIcon; self.autofocus = autofocus
        self.trailing = trailing; self.onSubmit = onSubmit
    }

    var body: some View {
        // Once the field is in the window: focus asked for as it appears does not take.
        field.task {
            guard autofocus else { return }
            try? await Task.sleep(for: .milliseconds(60))
            focused = true
        }
    }

    @ViewBuilder
    private var field: some View {
        HStack(spacing: 8) {
            if let leadingIcon { DSIcon(leadingIcon, size: 14).foregroundStyle(DS.fgSubtle) }
            Group {
                if secure {
                    SecureField("", text: $text, prompt: prompt)
                } else {
                    TextField("", text: $text, prompt: prompt)
                }
            }
            .textFieldStyle(.plain)
            .focused($focused)
            .ds(DS.Text.body, design: mono ? .mono : .sans, leading: .none)
            .foregroundStyle(DS.fg)
            .onSubmit { onSubmit?() }
            if let trailing { trailing.fixedSize() }
        }
        .padding(.leading, 12)
        .padding(.trailing, trailing == nil ? 12 : 6)
        .frame(height: height)
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .dsFieldChrome(focused: focused, invalid: invalid)
    }

    private var prompt: Text {
        Text(placeholder).foregroundStyle(DS.fgSubtle)
    }
}

/// Textarea: several lines, relaxed leading.
struct DSTextArea: View {
    let placeholder: String
    @Binding var text: String
    var minHeight: CGFloat = 80
    var mono = false
    var invalid = false
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .ds(DS.Text.body, design: mono ? .mono : .sans, leading: .relaxed)
                    .foregroundStyle(DS.fgSubtle)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                // The field grows with its text instead of scrolling, so AppKit never shows a
                // scroller knob in it (a hidden indicator still drew one when the last line's
                // spacing overflowed by a point).
                .scrollIndicators(.never)
                .scrollDisabled(true)
                .fixedSize(horizontal: false, vertical: true)
                .focused($focused)
                .font(mono ? .system(size: DS.Text.body, design: .monospaced) : .system(size: DS.Text.body))
                .lineSpacing(DS.Text.body * (DSLeading.relaxed.rawValue - 1.2))
                .foregroundStyle(DS.fg)
                // TextEditor's own inset is 5 points: the field's 12 less that.
                .padding(.horizontal, 7).padding(.vertical, 8)
        }
        .frame(minHeight: minHeight, alignment: .topLeading)
        .dsFieldChrome(focused: focused, invalid: invalid)
    }
}

/// Field: a label over its control, then an error or a hint.
struct DSField<Control: View>: View {
    let label: String
    var hint: String?
    var error: String?
    @ViewBuilder var control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
            control
            if let error {
                Text(error).ds(DS.Text.xs).foregroundStyle(DS.danger).accessibilityAddTraits(.isStaticText)
            } else if let hint {
                Text(hint).ds(DS.Text.xs).foregroundStyle(DS.fgSubtle)
            }
        }
    }
}

/// Select: a field showing the choice and a chevron; the choices in the Mac's own menu, as a
/// <select> shows them in the browser on a Mac.
struct DSSelect<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var placeholder: String?
    var height: CGFloat = DS.Control.field

    var body: some View {
        Menu {
            Picker("", selection: $selection) {
                ForEach(options, id: \.value) { option in
                    Text(option.title).tag(option.value)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 8) {
                Text(options.first { $0.value == selection }?.title ?? placeholder ?? "")
                    .ds(DS.Text.body, leading: .none)
                    .foregroundStyle(options.contains { $0.value == selection } ? DS.fg : DS.fgSubtle)
                    .lineLimit(1)
                Spacer(minLength: 0)
                DSIcon(.chevronDown, size: 16).foregroundStyle(DS.fgSubtle)
            }
            .padding(.leading, 12).padding(.trailing, 8)
            .frame(height: height)
            .contentShape(.rect)
        }
        .menuStyle(.button).toggleStyle(.automatic)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .dsFieldChrome(focused: false)
    }
}

// MARK: - Switch, checkbox, choice

/// Switch: 38 × 22, green when on, an 18-point knob.
struct DSSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        DSSwitchBody(configuration: configuration)
    }
}

extension ToggleStyle where Self == DSSwitchStyle {
    static var ds: DSSwitchStyle { DSSwitchStyle() }
}

/// A switch with its words: the label at the left (a title, a line under it), the switch at the
/// right, as the dashboard's setting rows have them. The plain `.ds` switch shows no label.
struct DSLabeledSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("", isOn: configuration.$isOn).toggleStyle(.ds).labelsHidden()
        }
    }
}

extension ToggleStyle where Self == DSLabeledSwitchStyle {
    static var dsLabeled: DSLabeledSwitchStyle { DSLabeledSwitchStyle() }
}

private struct DSSwitchBody: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused

    var body: some View {
        let on = configuration.isOn
        Button {
            configuration.isOn.toggle()
        } label: {
            Capsule()
                .fill(on ? DS.success : DS.surface3)
                .frame(width: DS.Control.switchWidth, height: DS.Control.switchHeight)
                .overlay(alignment: .leading) {
                    Circle().fill(.white)
                        .frame(width: DS.Control.switchKnob, height: DS.Control.switchKnob)
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 2)
                        .offset(x: on ? DS.Control.switchWidth - DS.Control.switchKnob - 2 : 2)
                }
                .animation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.2), value: on)
                .dsFocusRing(focused, radius: DS.Control.switchHeight / 2)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// CheckboxMark: an 18-point box, filled with a check when on.
struct DSCheckboxMark: View {
    let checked: Bool
    var mixed = false

    var body: some View {
        let on = checked || mixed
        RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
            .fill(on ? DS.accent : .clear)
            .overlay {
                if !on {
                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous).strokeBorder(DS.borderStrong, lineWidth: 1.5)
                }
            }
            .overlay {
                if mixed && !checked { DSIcon(.minus, size: 12, stroke: 3).foregroundStyle(DS.accentFg) }
                else if checked { DSIcon(.check, size: 12, stroke: 3).foregroundStyle(DS.accentFg) }
            }
            .frame(width: 18, height: 18)
            .animation(.dsHover, value: on)
    }
}

/// A row that is a checkbox: the box, then its label.
struct DSCheckbox: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 10) {
                DSCheckboxMark(checked: isOn)
                Text(title).ds(DS.Text.body).foregroundStyle(DS.fg)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// Choice.tsx: one option of a radio group as a card.
struct DSChoice: View {
    let on: Bool
    let title: String
    let text: String
    var badge: String?
    let select: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(on ? DS.accent : .clear)
                        .overlay { if !on { Circle().strokeBorder(DS.fgSubtle, lineWidth: 1.5) } }
                        .overlay { if on { Circle().fill(DS.accentFg).frame(width: 7, height: 7) } }
                        .frame(width: 18, height: 18)
                    Text(title).ds(DS.Text.body, .semibold).foregroundStyle(DS.fg)
                    if let badge { Text(badge).ds(DS.Text.micro, .medium).foregroundStyle(DS.fgMuted) }
                    Spacer(minLength: 0)
                }
                Text(text).ds(DS.Text.caption, leading: .snug)
                    .foregroundStyle(on ? DS.fgMuted : DS.fgSubtle)
                    .padding(.leading, 28)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? DS.accentSoft : DS.surface, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(on ? DS.accent : hovering ? DS.fgSubtle : DS.borderStrong, lineWidth: on ? 1.5 : 1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.5)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

// MARK: - Tabs

/// Tabs.tsx: a segmented control, for views of the same thing.
struct DSSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var icon: ((Value) -> DSIcons?)?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                DSSegment(title: option.title, icon: icon?(option.value), on: selection == option.value) {
                    selection = option.value
                }
            }
        }
        .padding(2)
        .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
    }
}

private struct DSSegment: View {
    let title: String
    let icon: DSIcons?
    let on: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 6) {
                if let icon { DSIcon(icon, size: 14) }
                Text(title).ds(DS.Text.caption, .medium, leading: .none)
            }
            .padding(.horizontal, DS.Control.segmentPadding)
            .frame(height: DS.Control.segmentHeight)
            .foregroundStyle(on || hovering ? DS.fg : DS.fgMuted)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                        .fill(DS.segment)
                        .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
                        .overlay(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous).strokeBorder(DS.border, lineWidth: 0.5))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: on)
        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
    }
}

/// The underlined tabs of the home bar and the inspector: words, the chosen one darker with a
/// 2-point bar under it.
struct DSUnderlineTabs<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var size: CGFloat = DS.Text.lead
    var height: CGFloat = 44
    var spacing: CGFloat = 24
    var dot: ((Value) -> Color?)?
    var aiDot: ((Value) -> Bool)?

    var body: some View {
        HStack(alignment: .bottom, spacing: spacing) {
            ForEach(options, id: \.value) { option in
                DSUnderlineTab(title: option.title, on: selection == option.value, size: size, height: height,
                               dot: dot?(option.value), ai: aiDot?(option.value) ?? false) {
                    selection = option.value
                }
            }
        }
    }
}

private struct DSUnderlineTab: View {
    let title: String
    let on: Bool
    let size: CGFloat
    let height: CGFloat
    let dot: Color?
    let ai: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 0) {
                Text(title).ds(size, .medium, leading: .none)
                if ai { DSAIDot().padding(.leading, 8) }
                if let dot { Circle().fill(dot).frame(width: 6, height: 6).padding(.leading, 6) }
            }
            .frame(height: height)
            .foregroundStyle(on || hovering ? DS.fg : DS.fgMuted)
            .overlay(alignment: .bottom) {
                Capsule().fill(on ? DS.fg : .clear).frame(height: 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: on)
        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("tab-\(title.lowercased())")
    }
}

/// The AI accent's small dot (.ai-dot): the gradient, a soft ring of its first colour.
struct DSAIDot: View {
    var size: CGFloat = 6
    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [DS.ai1, DS.ai2, DS.ai3], startPoint: .leading, endPoint: .trailing))
            .frame(width: size, height: size)
            .background(Circle().fill(DS.ai1.opacity(0.18)).padding(-3))
            .accessibilityHidden(true)
    }
}

// MARK: - Badges, dots, keys

enum DSTone {
    case success, warning, danger, info, neutral, change

    var solid: Color {
        switch self {
        case .success: DS.success
        case .warning: DS.warning
        case .danger: DS.danger
        case .info: DS.info
        case .neutral: DS.fgSubtle
        case .change: DS.change
        }
    }

    var text: Color {
        switch self {
        case .neutral: DS.fgMuted
        default: solid
        }
    }

    var soft: Color {
        switch self {
        case .success: DS.successSoft
        case .warning: DS.warningSoft
        case .danger: DS.dangerSoft
        case .info: DS.infoSoft
        case .neutral: DS.surface3
        case .change: DS.changeSoft
        }
    }
}

/// Badge: a 20-point label on its tone's soft colour.
struct DSBadge: View {
    let text: String
    var tone: DSTone = .neutral
    var icon: DSIcons?

    init(_ text: String, tone: DSTone = .neutral, icon: DSIcons? = nil) {
        self.text = text; self.tone = tone; self.icon = icon
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon { DSIcon(icon, size: 12) }
            Text(text).ds(DS.Text.micro, .medium, leading: .none).lineLimit(1)
        }
        .padding(.horizontal, DS.Control.badgePadding)
        .frame(height: DS.Control.badgeHeight)
        .foregroundStyle(tone.text)
        .background(tone.soft, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
    }
}

/// StatusDot: an 8-point dot, pulsing while something is under way.
struct DSStatusDot: View {
    let tone: DSTone
    var busy = false
    var size: CGFloat = 8
    @State private var pulse = false

    var body: some View {
        ZStack {
            if busy {
                Circle().fill(tone.solid)
                    .opacity(pulse ? 0.35 : 1)
                    .scaleEffect(pulse ? 0.8 : 1)
                    .animation(.easeInOut(duration: DS.Motion.pulseDot / 2).repeatForever(autoreverses: true), value: pulse)
                    .onAppear { pulse = true }
            }
            Circle().fill(tone.solid)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// StatusBadge: a state as a dot and a word; the word carries it, the colour confirms.
struct DSStatusBadge: View {
    let label: String
    let tone: DSTone
    var busy = false

    var body: some View {
        HStack(spacing: 6) {
            DSStatusDot(tone: tone, busy: busy, size: 7)
            Text(label).ds(DS.Text.caption, .medium, leading: .none).foregroundStyle(DS.fgMuted).lineLimit(1)
        }
    }
}

/// Kbd: a key, as a shortcut shows it.
struct DSKbd: View {
    let key: String
    init(_ key: String) { self.key = key }

    var body: some View {
        Text(key)
            .ds(DS.Text.micro, leading: .none)
            .foregroundStyle(DS.fgMuted)
            .padding(.horizontal, 4)
            .frame(minWidth: 20, minHeight: 20)
            .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.sm))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.sm).strokeBorder(DS.borderStrong, lineWidth: 1))
            .fixedSize()
    }
}

// MARK: - Tooltip and info

/// Tooltip.tsx: after 300 ms of hover, a small label in surface-3 beside the view.
struct DSTooltipModifier: ViewModifier {
    let text: String?
    var side: DSSide = .top
    var maxWidth: CGFloat = 320
    /// Shown without hover, as an (i) clicked keeps its explanation open.
    var pinned = false
    @State private var hovering = false
    @State private var shown = false
    @State private var task: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                hovering = inside
                task?.cancel()
                if inside {
                    task = Task {
                        try? await Task.sleep(for: .milliseconds(300))
                        if !Task.isCancelled && hovering { shown = true }
                    }
                } else {
                    shown = false
                }
            }
            .anchorPreference(key: DSOverlayKey.self, value: .bounds) { anchor in
                guard shown || pinned, let text, !text.isEmpty else { return [] }
                return [DSOverlayEntry(id: "tooltip-\(text)", kind: .tooltip(side: side), anchor: anchor,
                                       content: AnyView(DSTooltipLabel(text: text, maxWidth: maxWidth)), dismiss: {})]
            }
            .accessibilityHint(text ?? "")
    }
}

/// Lays its one view out at its own width, or wrapped at the widest when it is longer.
struct DSWrapWidth: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let width = min(view.sizeThatFits(.unspecified).width, maxWidth)
        return view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

struct DSTooltipLabel: View {
    let text: String
    var maxWidth: CGFloat = 320

    var body: some View {
        // Its own width up to the widest, then wrapped: the overlay asks for its ideal size, which
        // for a long line was the whole line in a one-line box.
        DSWrapWidth(maxWidth: maxWidth - 16) {
            Text(text)
                .ds(DS.Text.xs, leading: .relaxed)
                .foregroundStyle(DS.fg)
        }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(DS.surface3, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
            .dsShadow(DS.shadowLg, radius: DS.Radius.md)
            .transition(.opacity)
    }
}

extension View {
    /// A control's tooltip: the Mac's own help tag, which shows after the system's delay. It shows
    /// on controls only; on anything else, `hoverTip` draws the dashboard's.
    @ViewBuilder
    func dsTooltip(_ text: String?, side: DSSide = .top, maxWidth: CGFloat = 320) -> some View {
        if let text { help(text) } else { self }
    }
}

/// InfoTip: an (i) beside a title, its explanation on hover.
/// A click keeps it open until the next click or the pointer leaves.
struct DSInfoTip: View {
    let text: String
    init(_ text: String) { self.text = text }
    @State private var pinned = false
    @State private var hovering = false

    var body: some View {
        Button { pinned.toggle() } label: {
            DSIcon(.info, size: 16)
                .foregroundStyle(hovering || pinned ? DS.fg : DS.fgSubtle)
                .frame(width: 24, height: 24)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovering = inside
            if !inside { pinned = false }
        }
        .modifier(DSTooltipModifier(text: text, side: .bottom, maxWidth: 288, pinned: pinned))
        .accessibilityLabel("More information")
        .accessibilityValue(text)
    }
}

// MARK: - Copying

/// Puts text on the pasteboard and says so with a toast, as the dashboard's copy does.
@MainActor
func dsCopy(_ value: String, what: String = "Copied", toasts: DSToasts? = nil) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value, forType: .string)
    toasts?.show(what.hasSuffix("copied") || what == "Copied" ? what : "\(what) copied", tone: .success)
}

/// CopyButton: a small icon button; a green check for a moment once copied.
struct DSCopyButton: View {
    let value: String
    var label = "Copy"
    @State private var copied = false

    var body: some View {
        Button {
            dsCopy(value)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            DSIcon(copied ? .check : .copy, size: 14)
                .foregroundStyle(copied ? DS.success : .primary)
        }
        .buttonStyle(DSIconButtonStyle(size: .sm))
        .accessibilityLabel(copied ? "Copied" : label)
        .dsTooltip(copied ? "Copied" : label)
    }
}

/// CopyInline: the copy control inside a field or block: an icon and the word.
struct DSCopyInline: View {
    let value: String
    var label = "Copy"
    @State private var copied = false
    @State private var hovering = false

    var body: some View {
        Button {
            dsCopy(value)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            HStack(spacing: 6) {
                DSIcon(copied ? .check : .copy, size: 14)
                Text(copied ? "Copied" : "Copy").ds(DS.Text.caption, .medium, leading: .none)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .foregroundStyle(copied ? DS.success : hovering ? DS.fg : DS.fgMuted)
            .background(!copied && hovering ? DS.surface3 : .clear, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(copied ? "Copied" : label)
    }
}

/// CopyField: a read-only value with its copy control built in: IDs, tokens, addresses.
struct DSCopyField: View {
    let value: String
    var secret = false
    var label = "Copy"
    @State private var shown: Bool

    init(_ value: String, secret: Bool = false, label: String = "Copy") {
        self.value = value; self.secret = secret; self.label = label
        _shown = State(initialValue: !secret)
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(shown ? value : String(repeating: "•", count: min(value.count, 32)))
                .ds(DS.Text.body, design: .mono, leading: .none)
                .foregroundStyle(DS.fg)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if secret {
                DSIconButton(shown ? .eyeOff : .eye, label: shown ? "Hide" : "Show", size: .sm, tooltip: false) { shown.toggle() }
                    .frame(width: 28, height: 28)
            }
            DS.border.frame(width: 1, height: 16)
            DSCopyInline(value: value, label: label)
        }
        .padding(.leading, 14).padding(.trailing, 6)
        .frame(height: 40)
        .dsFieldChrome(focused: false)
    }
}

/// CodeBlock: a snippet under a title bar that names it, with Copy for all of it.
struct DSCodeBlock: View {
    var title: String?
    let code: String
    var copyValue: String?
    var wrap = false
    /// Tabs in the title bar in place of the title, when the snippet comes in several forms.
    var tabs: AnyView?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let tabs { tabs }
                else if let title { Text(title).ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted) }
                Spacer(minLength: 0)
                DSCopyInline(value: copyValue ?? code, label: "Copy \(title ?? "snippet")")
            }
            .padding(.leading, 14).padding(.trailing, 6)
            .frame(height: 40)
            .dsHairline(.bottom)
            ScrollView(wrap ? [] : .horizontal, showsIndicators: false) {
                Text(DSCodeHighlight.highlight(code))
                    .ds(DS.Text.caption, design: .mono, leading: .relaxed)
                    .foregroundStyle(DS.fg)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: !wrap, vertical: true)
                    .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
        .background(DS.logBg, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
        .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
    }
}

/// CodeTabs: the forms of a snippet in its code block's title bar, the chosen one on surface-3.
struct DSCodeTabs<Value: Hashable>: View {
    let tabs: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.0) { value, label in
                Button { selection = value } label: {
                    Text(label)
                        .ds(DS.Text.caption, .medium, leading: .none)
                        .foregroundStyle(selection == value ? DS.fg : DS.fgMuted)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(selection == value ? DS.surface3 : .clear, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == value ? [.isSelected, .isButton] : .isButton)
            }
        }
    }
}

/// The success mark (TokensSection.tsx): a green disc with a check that pops in, and a short
/// burst of confetti around it in the chart colours. Reduce Motion shows the mark, still.
struct DSSuccessBurst: View {
    var size: CGFloat = 44
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // A fixed, hand-spread burst, as the dashboard's: angle, distance, a dot or a bar, its colour.
    private static let pieces: [(angle: Double, distance: CGFloat, bar: Bool, color: Color)] = [
        (-160, 34, true, DS.series1), (-135, 44, false, DS.series2), (-112, 38, true, DS.series3), (-90, 46, false, DS.series4),
        (-68, 36, true, DS.series5), (-45, 44, false, DS.series6), (-20, 34, true, DS.series7), (10, 40, false, DS.series8),
        (35, 30, true, DS.series1), (150, 30, false, DS.series3), (178, 38, true, DS.series5), (-100, 26, false, DS.series7),
    ]

    var body: some View {
        ZStack {
            if !reduceMotion {
                ForEach(Array(Self.pieces.enumerated()), id: \.offset) { i, p in
                    let rad = p.angle * .pi / 180
                    Group {
                        if p.bar {
                            RoundedRectangle(cornerRadius: 1).fill(p.color).frame(width: 8, height: 3)
                        } else {
                            Circle().fill(p.color).frame(width: 5, height: 5)
                        }
                    }
                    .rotationEffect(.degrees(shown ? p.angle * 2 : 0))
                    .scaleEffect(shown ? 1 : 0.4)
                    .offset(x: shown ? cos(rad) * p.distance : 0, y: shown ? sin(rad) * p.distance + 10 : 0)
                    .animation(.timingCurve(0.16, 0.8, 0.3, 1, duration: 0.9).delay(Double(i % 4) * 0.025), value: shown)
                    // Whole for most of the flight, as the dashboard's keyframes hold it to 70 %,
                    // then gone: fading all the way left the burst faint.
                    .opacity(shown ? 0 : 1)
                    .animation(.easeIn(duration: 0.3).delay(0.6 + Double(i % 4) * 0.025), value: shown)
                }
            }
            Circle().fill(DS.success)
                .frame(width: size, height: size)
                .overlay { DSIcon(.check, size: size * 0.45, stroke: 3).foregroundStyle(.white) }
                .scaleEffect(shown || reduceMotion ? 1 : 0.5)
                .opacity(shown || reduceMotion ? 1 : 0)
                .animation(.spring(response: 0.42, dampingFraction: 0.55), value: shown)
        }
        .frame(width: size, height: size)
        .onAppear { shown = true }
        .accessibilityHidden(true)
    }
}

// MARK: - Stepper

/// Stepper (settings/primitives.tsx): − and + either side of the value, on surface-2, 40 high.
struct DSStepper: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let text: (Int) -> String

    var body: some View {
        HStack(spacing: 0) {
            step(.minus, "Fewer", disabled: value <= range.lowerBound) { value = max(range.lowerBound, value - 1) }
            Text(text(value))
                .ds(DS.Text.lead, .medium, leading: .none)
                .monospacedDigit()
                .foregroundStyle(DS.fg)
                .frame(minWidth: 96)
                .contentTransition(.numericText())
            step(.plus, "More", disabled: value >= range.upperBound) { value = min(range.upperBound, value + 1) }
        }
        .padding(4)
        .frame(height: 40)
        .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(range.upperBound, value + 1)
            case .decrement: value = max(range.lowerBound, value - 1)
            @unknown default: break
            }
        }
    }

    private func step(_ icon: DSIcons, _ label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { DSIcon(icon, size: 14) }
            .buttonStyle(DSStepperButtonStyle())
            .disabled(disabled)
            .opacity(disabled ? 0.4 : 1)
            .accessibilityLabel(label)
    }
}

private struct DSStepperButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { StepBody(configuration: configuration) }

    private struct StepBody: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .foregroundStyle(hovering && enabled ? DS.fg : DS.fgMuted)
                .frame(width: 32, height: 32)
                .background(hovering && enabled ? DS.surface3 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                .contentShape(.rect)
                .onHover { hovering = $0 }
                .animation(.dsHover, value: hovering)
        }
    }
}
