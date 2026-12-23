import SwiftUI

/// The design's buttons: round, one filled one to a page at most, the rest a step from the ground.
struct PillStyle: ButtonStyle {
    enum Kind { case primary, secondary, ghost, danger, destructive }
    enum Scale { case small, regular, tall }

    var kind: Kind = .secondary
    var scale: Scale = .regular
    /// As wide as it may be: the main button at the foot of a form on a phone.
    var fill = false

    func makeBody(configuration: Configuration) -> some View {
        Pill(kind: kind, scale: scale, fill: fill, pressed: configuration.isPressed) { configuration.label }
    }
}

extension ButtonStyle where Self == PillStyle {
    static func pill(_ kind: PillStyle.Kind = .secondary, _ scale: PillStyle.Scale = .regular, fill: Bool = false) -> PillStyle {
        PillStyle(kind: kind, scale: scale, fill: fill)
    }
}

private struct Pill<Label: View>: View {
    let kind: PillStyle.Kind
    let scale: PillStyle.Scale
    let fill: Bool
    let pressed: Bool
    @ViewBuilder var label: Label
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isWorking) private var working
    @Environment(\.dynamicTypeSize) private var size

    /// The one button under a form or on an empty page has the room to grow with its words.
    private var grows: Bool { scale == .tall && size > .xxLarge }

    private var height: CGFloat {
        switch scale {
        case .small: Size.smallButton
        case .regular: Size.button
        case .tall: Size.tall
        }
    }

    private var ink: Ink {
        // A main button that cannot be pressed goes quiet; while it works it keeps its colour.
        if !enabled, !working, kind == .primary || kind == .danger { return .fgSubtle }
        return switch kind {
        case .primary: .accentFg
        case .secondary: .fg
        case .ghost: hovered ? .fg : .fgMuted
        case .danger: Ink(Pair(Shade(0xFFFFFF), Shade(0xFFFFFF)))
        case .destructive: .danger
        }
    }

    private var ground: Ink? {
        if !enabled, !working, kind == .primary || kind == .danger { return .surface3 }
        return switch kind {
        case .primary: hovered ? .accentHover : .accent
        case .secondary: hovered ? .surface3 : .surface2
        case .ghost: hovered ? .surface2 : nil
        case .danger: .dangerFill
        case .destructive: hovered ? .dangerSoft : .surface2
        }
    }

    var body: some View {
        label
            .labelStyle(PillLabelStyle(gap: scale == .small ? 6 : 8))
            .type(scale == .small ? .caption : scale == .tall ? .lead : .body, .medium)
            .lineLimit(grows ? 3 : 1)
            .multilineTextAlignment(.center)
            // The others have one height, so their words stop growing where they would leave it.
            .dynamicTypeSize(...(scale == .tall ? DynamicTypeSize.accessibility5 : .xxLarge))
            .foregroundStyle(ink)
            .padding(.vertical, grows ? 10 : 0)
            .padding(.horizontal, scale == .small ? 14 : scale == .tall ? 20 : 16)
            .frame(maxWidth: fill ? .infinity : nil)
            .frame(minHeight: height, maxHeight: grows ? nil : height)
            .background { if let ground { Capsule().fill(ground) } }
            .contentShape(.capsule)
            .opacity(!enabled && !working && kind != .primary && kind != .danger ? 0.5 : 1)
            .scaleEffect(pressed && kind != .ghost ? 0.98 : 1)
            .animation(.press, value: pressed)
            .animation(.press, value: hovered)
            .onHover { hovered = $0 }
            .fixedSize(horizontal: !fill && !grows, vertical: true)
            // A small one still takes a finger.
            .frame(minHeight: scale == .small ? Size.target : nil)
    }
}

private struct PillLabelStyle: LabelStyle {
    let gap: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: gap) {
            configuration.icon
            configuration.title
        }
    }
}

extension EnvironmentValues {
    /// The button this label is in is at work: it cannot be pressed, and keeps its colour.
    @Entry var isWorking = false
}

/// `Icon` by a name that a generic parameter called Icon does not hide (Label's).
typealias DesignIcon = Icon

extension Label where Title == Text, Icon == DesignIcon {
    /// A button's words with a mark before them.
    init(_ title: String, _ icon: Icons, size: CGFloat = 16) {
        self.init { Text(title) } icon: { DesignIcon(icon, size: size) }
    }
}

/// A button that does its work itself: it shows that it is working, answers in place when it is done
/// ("Saved"), and says what went wrong in a toast.
struct WorkButton: View {
    let title: String
    var icon: Icons?
    var kind: PillStyle.Kind = .secondary
    var scale: PillStyle.Scale = .regular
    var fill = false
    var done: String?
    /// What it began goes on at the server.
    var goesOn = false
    let action: () async throws -> Void
    @State private var pressed = false
    private var working: Bool { pressed || goesOn }
    @State private var finished = false
    @State private var latest = Latest()
    @Environment(Toasts.self) private var toasts: Toasts?
    @Environment(\.fillsActions) private var fills
    @Environment(\.returns) private var returns
    @Environment(\.isEnabled) private var enabled
    @Environment(Wants.self) private var wants: Wants?

    init(_ title: String, icon: Icons? = nil, _ kind: PillStyle.Kind = .secondary, _ scale: PillStyle.Scale = .regular, fill: Bool = false,
         done: String? = nil, goesOn: Bool = false, action: @escaping () async throws -> Void) {
        self.title = title
        self.icon = icon
        self.kind = kind
        self.scale = scale
        self.fill = fill
        self.done = done
        self.goesOn = goesOn
        self.action = action
    }

    /// What it does as it is drawn now. A key that stands for it may call the button as it was first
    /// drawn, with the values of then.
    private final class Latest { var action: (() async throws -> Void)? }

    var body: some View {
        let _ = latest.action = action
        Button(action: press) {
            HStack(spacing: scale == .small ? 6 : 8) {
                if finished { DrawnCheck(size: 14) } else if let icon { Icon(icon, size: 16) }
                Text(finished ? done ?? title : title).contentTransition(.opacity)
            }
            // Its words keep their room, so nothing beside it moves, and a quick answer comes before they would have gone.
            .opacity(working ? 0 : 1)
            .overlay { if working { Spinner(size: 14).transition(.opacity) } }
            .animation(working ? .press.delay(0.2) : nil, value: working)
        }
        .buttonStyle(.pill(kind, fills ? .tall : scale, fill: fill || fills))
        .environment(\.isWorking, working)
        .disabled(working)
        .accessibilityLabel(finished ? done ?? title : title)
        .accessibilityValue(working ? "Working" : "")
        .sensoryFeedback(.success, trigger: finished) { _, now in now }
        .onChange(of: returns) { if enabled, kind == .primary || kind == .danger { press() } }
    }

    private func press() {
        if kind == .primary || kind == .danger, wants?.isMissing() == true { return }
        guard !working, !finished else { return }
        pressed = true
        // What went wrong before is being tried again.
        toasts?.forgetFailures()
        let at = Date.now
        Task {
            do {
                try await (latest.action ?? action)()
                // A server beside one answers within a double click, whose second press is not for the next work.
                let rest = Motion.doubleClick - Date.now.timeIntervalSince(at)
                if rest > 0 { try? await Task.sleep(for: .seconds(rest)) }
                pressed = false
                if done != nil {
                    withAnimation(.surface) { finished = true }
                    try? await Task.sleep(for: .seconds(1.6))
                    withAnimation(.surface) { finished = false }
                }
            } catch {
                pressed = false
                if !(error is CancellationError) { toasts?.fail(error) }
            }
        }
    }
}

/// A dialog's main button where there is no work to wait for: "Done".
struct MainDialogButton: ViewModifier {
    /// It closes the dialog and does nothing else.
    var leaves = false
    @Environment(\.fillsActions) private var fills

    func body(content: Content) -> some View {
        content.buttonStyle(.pill(.primary, fills ? .tall : .regular, fill: fills)).keyboardShortcut(.defaultAction).preference(key: WayOut.self, value: leaves)
    }
}

extension EnvironmentValues {
    /// How often Return was pressed in a field of this dialog.
    @Entry var returns = 0
}

/// Return in any of a dialog's fields presses its main button. A field keeps the key to itself, so the
/// button's own shortcut does not hear it.
struct ReturnPresses: ViewModifier {
    @State private var returns = 0
    func body(content: Content) -> some View { content.onSubmit { returns += 1 }.environment(\.pressReturn) { returns += 1 }.environment(\.returns, returns) }
}

/// A round button with one mark.
struct IconButton: View {
    let icon: Icons
    let label: String
    var size: CGFloat = Size.icon
    /// Always on its ground, where it stands beside other buttons.
    var filled = false
    let action: () -> Void

    init(_ icon: Icons, _ label: String, size: CGFloat = Size.icon, filled: Bool = false, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.size = size
        self.filled = filled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Icon(icon, size: size)
                .foregroundStyle(filled ? .fg : .fgMuted)
                .frame(width: max(Size.button, filled ? 0 : Size.target), height: max(Size.button, filled ? 0 : Size.target))
        }
        .buttonStyle(QuietRound(filled: filled))
        .accessibilityLabel(label)
        .help(label)
    }
}

/// The ground a round button takes under the pointer.
struct QuietRound: ButtonStyle {
    var filled = false

    func makeBody(configuration: Configuration) -> some View { Quiet(configuration: configuration, filled: filled) }

    private struct Quiet: View {
        let configuration: Configuration
        let filled: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .background {
                    if filled || hovered || configuration.isPressed {
                        Capsule().fill(filled && (hovered || configuration.isPressed) ? .surface3 : .surface2)
                    }
                }
                .contentShape(.capsule)
                .opacity(enabled ? 1 : 0.5)
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(.press, value: configuration.isPressed)
                .animation(.press, value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

/// Work under way, where a word would be too much.
struct Spinner: View {
    var size: CGFloat = 16
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.72)
            .stroke(style: StrokeStyle(lineWidth: max(1.5, size / 9), lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 0.8).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
            .accessibilityLabel("Working")
    }
}

/// A check that draws itself: it is done.
struct DrawnCheck: View {
    var size: CGFloat = 16
    @State private var drawn = false

    var body: some View {
        CheckShape()
            .trim(from: 0, to: drawn ? 1 : 0)
            .stroke(style: StrokeStyle(lineWidth: size / 8, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .onAppear { withAnimation(Motion.easeOutSoft.over(0.32)) { drawn = true } }
            .accessibilityHidden(true)
    }

    private struct CheckShape: Shape {
        func path(in rect: CGRect) -> Path {
            let s = rect.width / 16
            return Path { p in
                p.move(to: CGPoint(x: 3.5 * s, y: 8.5 * s))
                p.addLine(to: CGPoint(x: 6.5 * s, y: 11.5 * s))
                p.addLine(to: CGPoint(x: 12.5 * s, y: 4.5 * s))
            }
        }
    }
}
