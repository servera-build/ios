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

// MARK: - Tabs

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

// MARK: - Tooltip and info

// MARK: - Copying

// MARK: - Stepper
