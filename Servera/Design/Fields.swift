import SwiftUI

/// The ground of anything typed in: a step from what it stands on, a black line around it while it
/// has the keyboard, a red one while what it holds cannot be taken.
struct FieldGround: ViewModifier {
    let focused: Bool
    var wrong = false
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .background(focused ? .bg : .field, in: .rect(cornerRadius: Corner.control, style: .continuous))
            .overlay {
                if focused || wrong {
                    RoundedRectangle(cornerRadius: Corner.control, style: .continuous)
                        .strokeBorder(wrong ? .danger : .fg, lineWidth: 1.5)
                }
            }
            .opacity(enabled ? 1 : 0.6)
            .animation(.press, value: focused)
    }
}

/// One line to type in.
struct Field: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    var mono = false
    var secure = false
    var wrong = false
    /// It takes the keyboard when it appears.
    var focusesFirst = false
    var submit: (() -> Void)?
    @FocusState private var focused: Bool
    @Environment(\.asked) private var asked

    /// `label` says what it is to a screen reader; what is shown above it is a `FormField`'s.
    init(_ label: String, text: Binding<String>, prompt: String = "", mono: Bool = false, secure: Bool = false, wrong: Bool = false,
         focusesFirst: Bool = false, submit: (() -> Void)? = nil) {
        self.label = label
        _text = text
        self.prompt = prompt
        self.mono = mono
        self.secure = secure
        self.wrong = wrong
        self.focusesFirst = focusesFirst
        self.submit = submit
    }

    var body: some View {
        Group {
            if secure {
                SecureField(label, text: $text, prompt: Text(prompt).foregroundStyle(.fgSubtle))
            } else {
                TextField(label, text: $text, prompt: Text(prompt).foregroundStyle(.fgSubtle))
            }
        }
        .textFieldStyle(.plain)
        .type(.body, mono: mono)
        .foregroundStyle(.fg)
        .focused($focused)
        .modifier(Submits(submit: submit))
        .padding(.horizontal, 14)
        .frame(minHeight: Size.field)
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .modifier(FieldGround(focused: focused, wrong: wrong || asked > 0))
        .modifier(TakesAsked(text: text, focused: $focused))
        .onAppear { if focusesFirst { focused = true } }
    }
}

/// Return in a field: its own to use, or else the dialog's main button's.
private struct Submits: ViewModifier {
    let submit: (() -> Void)?
    func body(content: Content) -> some View {
        if let submit { content.onSubmit(submit).submitScope() } else { content }
    }
}

/// Several lines to type in.
struct TextArea: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    var mono = false
    var lines: ClosedRange<Int> = 3...12
    /// The language it is coloured in as it is typed.
    var lang: Syntax.Lang?
    @FocusState private var focused: Bool
    @State private var coding = false
    @Environment(\.asked) private var asked

    init(_ label: String, text: Binding<String>, prompt: String = "", mono: Bool = false, lines: ClosedRange<Int> = 3...12, lang: Syntax.Lang? = nil) {
        self.label = label
        _text = text
        self.prompt = prompt
        self.mono = mono
        self.lines = lines
        self.lang = lang
    }

    var body: some View {
        if let lang {
            CodeInput(label: label, text: $text, lang: lang, prompt: prompt, example: true, step: .body, lines: lines, breaks: true, focused: $coding)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .contentShape(.rect)
                .onTapGesture { coding = true }
                .modifier(FieldGround(focused: coding, wrong: asked > 0))
        } else { plain }
    }

    private var plain: some View {
        TextField(label, text: $text, prompt: Text(prompt).foregroundStyle(.fgSubtle), axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(lines)
            .type(.body, mono: mono)
            .foregroundStyle(.fg)
            .focused($focused)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .modifier(FieldGround(focused: focused, wrong: asked > 0))
            #if os(macOS)
            .modifier(ReturnBeginsLine(on: focused, leave: nil))
            #endif
            .modifier(TakesAsked(text: text, focused: $focused))
    }
}

/// A field of several lines that saves when it is left: Return begins a line, and with ⌘ or Control it leaves the field.
struct SeveralLines: ViewModifier {
    let on: Bool
    let leave: () -> Void

    func body(content: Content) -> some View {
        #if os(macOS)
        content.modifier(ReturnBeginsLine(on: on, leave: leave))
        #else
        content.onKeyPress(keys: [.return], phases: .down) { press in
            guard on, !press.modifiers.isDisjoint(with: [.command, .control]) else { return .ignored }
            leave()
            return .handled
        }
        #endif
    }
}

#if os(macOS)
/// Return begins a line, as in every field of several; the Mac would send the form.
private struct ReturnBeginsLine: ViewModifier {
    let on: Bool
    /// What Return does with ⌘ or Control, where that is something.
    let leave: (() -> Void)?
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content.onChange(of: on, initial: true) { listen(on) }.onDisappear { listen(false) }
    }

    private func listen(_ on: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = !on ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { press in
            // What is being composed takes its own Return.
            guard press.keyCode == 36, let text = (press.window?.attachedSheet ?? press.window)?.firstResponder as? NSTextView, !text.hasMarkedText() else { return press }
            if let leave, !press.modifierFlags.isDisjoint(with: [.command, .control]) {
                leave()
                return nil
            }
            guard press.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return press }
            text.insertNewlineIgnoringFieldEditor(nil)
            return nil
        }
    }
}
#endif

/// Short fields side by side, or under each other where the largest text leaves them no room.
struct FieldRow<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 20)) : AnyLayout(HStackLayout(alignment: .top, spacing: spacing))
        layout { content }
    }
}

private struct FieldWidth: ViewModifier {
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var size
    func body(content: Content) -> some View { content.frame(width: size.isAccessibilitySize ? nil : width) }
}

extension View {
    /// How wide a field of a `FieldRow` is as long as it stands beside another.
    func fieldWidth(_ width: CGFloat) -> some View { modifier(FieldWidth(width: width)) }
}

/// A field with its name over it, and under it what is wrong or, rarely, a word of help, which may hold a link.
struct FormField<Content: View>: View {
    let label: String
    var hint: String?
    var error: String?
    /// What it still wants, said when the dialog's button is pressed.
    var wants: String?
    @ViewBuilder var content: Content

    init(_ label: String, hint: String? = nil, error: String? = nil, wants: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.hint = hint
        self.error = error
        self.wants = wants
        self.content = content()
    }

    var body: some View {
        Wanting(field: label, words: wants) { said in
            VStack(alignment: .leading, spacing: 8) {
                Text(label).type(.body, .medium).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true)
                content
                if let error = error ?? said {
                    Text(error).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
                } else if let hint {
                    if hint.contains("](") { LinkedText(hint).type(.caption).foregroundStyle(.fgSubtle) } else {
                        Text(hint).type(.caption).foregroundStyle(.fgSubtle).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// On or off, in black and white: green says that something is alive, not that it is switched on.
struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Switch(configuration: configuration) }

    private struct Switch: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.labelsVisibility) private var labels

        var body: some View {
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: 12) {
                    if labels != .hidden { configuration.label }
                    Capsule()
                        .fill(configuration.isOn ? .accent : .surface3)
                        .frame(width: 44, height: 26)
                        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                            Circle()
                                .fill(configuration.isOn ? AnyShapeStyle(.accentFg) : AnyShapeStyle(.white))
                                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                                .frame(width: 22, height: 22)
                                .padding(2)
                        }
                        .animation(.surface, value: configuration.isOn)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .opacity(enabled ? 1 : 0.5)
            .accessibilityLabel { _ in configuration.label }
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(configuration.isOn ? "On" : "Off")
            .sensoryFeedback(.selection, trigger: configuration.isOn)
        }
    }
}

extension ToggleStyle where Self == SwitchStyle {
    static var design: SwitchStyle { SwitchStyle() }
}

/// A row that is a switch.
struct SwitchRow: View {
    let title: String
    var note: String?
    @Binding var isOn: Bool

    init(_ title: String, note: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.note = note
        _isOn = isOn
    }

    var body: some View {
        Row(title, note: note) {
            Toggle(isOn: $isOn) { EmptyView() }.toggleStyle(.design).accessibilityLabel(title)
        }
    }
}

/// Views of the same thing, or a value with two to four choices: a raised piece travels to the
/// chosen one.
struct Segmented<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    @Namespace private var space

    init(_ label: String, selection: Binding<Value>, options: [(value: Value, label: String)]) {
        self.label = label
        _selection = selection
        self.options = options
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button {
                    withAnimation(.surface) { selection = option.value }
                } label: {
                    Text(option.label)
                        .type(.caption, .medium)
                        .lineLimit(1)
                        .foregroundStyle(on ? .fg : .fgMuted)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background {
                            if on {
                                Capsule().fill(.segment).depth(.raised, radius: 16).matchedGeometryEffect(id: "thumb", in: space)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.surface2, in: .capsule)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// One of a few answers that need a line to tell them apart; the chosen one is outlined.
struct Choice: View {
    let title: String
    var text: String?
    var badge: String?
    let on: Bool
    let select: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    init(_ title: String, text: String? = nil, badge: String? = nil, on: Bool, select: @escaping () -> Void) {
        self.title = title
        self.text = text
        self.badge = badge
        self.on = on
        self.select = select
    }

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 4) {
                // The largest text leaves no room for both in a line.
                let line = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                line {
                    Text(title).type(.body, .semibold).foregroundStyle(.fg)
                    if !size.isAccessibilitySize { Spacer(minLength: 0) }
                    if let badge { Text(badge).type(.caption).foregroundStyle(.fgMuted) }
                }
                if let text { Text(text).type(.caption).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true) }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.surface2, in: .rect(cornerRadius: Corner.card, style: .continuous))
            .overlay {
                if on { RoundedRectangle(cornerRadius: Corner.card, style: .continuous).strokeBorder(.fg, lineWidth: 1.5) }
            }
            .contentShape(.rect(cornerRadius: Corner.card))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A value picked from a list, in a row or a form: what is chosen and the system's menu.
struct PickerButton<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    /// As a field of a form: its ground, and the width it is given.
    var asField = false
    @Environment(\.dynamicTypeSize) private var size

    init(_ label: String, selection: Binding<Value>, options: [(value: Value, label: String)], asField: Bool = false) {
        self.label = label
        _selection = selection
        self.options = options
        self.asField = asField
    }

    var body: some View {
        Menu {
            Picker(label, selection: $selection) {
                ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            // The largest text takes as many lines as what is chosen needs.
            HStack(spacing: 6) {
                Text(options.first { $0.value == selection }?.label ?? "Choose").type(.body).foregroundStyle(asField ? .fg : .fgMuted)
                    .multilineTextAlignment(.leading).lineLimit(size.isAccessibilitySize ? nil : 1)
                if asField { Spacer(minLength: 0) }
                Icon(.chevronDown, size: 14).foregroundStyle(.fgSubtle)
            }
            .padding(.horizontal, asField ? 14 : 0)
            .padding(.vertical, size.isAccessibilitySize ? 8 : 0)
            .frame(minHeight: asField ? Size.field : Size.smallButton, maxHeight: size.isAccessibilitySize ? nil : asField ? Size.field : Size.smallButton)
            .contentShape(.rect)
            .background { if asField { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(.field) } }
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .toggleStyle(.automatic)
        .buttonStyle(.plain)
        .fixedSize(horizontal: !asField && !size.isAccessibilitySize, vertical: true)
        .accessibilityLabel(label)
    }
}
