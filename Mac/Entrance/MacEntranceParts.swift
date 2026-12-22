import SwiftUI

/// A field of the entrance: its name, one line, and under it what is wrong with it. A password can be
/// read while it is typed: there is no second field to type it in again.
struct DoorField<Name: Hashable>: View {
    let label: String
    let name: Name
    @Binding var text: String
    var prompt = ""
    var hint: String?
    var error: String?
    var wrong = false
    var secret = false
    var mono = false
    var labelled = true
    var type: NSTextContentType?
    var focus: FocusState<Name?>.Binding
    let submit: () -> Void
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if labelled { Text(label).type(.body, .medium).foregroundStyle(.fg) }
            HStack(spacing: 0) {
                Group {
                    if secret, !shown {
                        SecureField(label, text: $text, prompt: Text(prompt).foregroundStyle(.fgSubtle))
                    } else {
                        TextField(label, text: $text, prompt: Text(prompt).foregroundStyle(.fgSubtle))
                    }
                }
                .textFieldStyle(.plain)
                .type(.body, mono: mono)
                .foregroundStyle(.fg)
                .textContentType(type)
                .autocorrectionDisabled()
                .focused(focus, equals: name)
                .onSubmit(submit)
                if secret, !text.isEmpty {
                    Button(shown ? "Hide" : "Show") {
                        shown.toggle()
                        focus.wrappedValue = name
                    }
                    .buttonStyle(QuietWord())
                    .accessibilityLabel(shown ? "Hide password" : "Show password")
                    .padding(.trailing, -6)
                    .transition(.opacity)
                }
            }
            .animation(.press, value: text.isEmpty)
            .padding(.horizontal, 14)
            .frame(height: Size.field)
            .contentShape(.rect)
            .onTapGesture { focus.wrappedValue = name }
            .modifier(FieldGround(focused: focus.wrappedValue == name, wrong: wrong || error != nil))
            if let line = error ?? hint {
                Text(line).type(.caption).foregroundStyle(error == nil ? .fgSubtle : .danger).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.surface, value: error)
    }
}

/// One step back, also with Escape.
struct BackWord: View {
    let title: String
    let action: () -> Void
    init(_ title: String = "Back", action: @escaping () -> Void) { (self.title, self.action) = (title, action) }

    var body: some View { Button(title, action: action).buttonStyle(QuietWord()).keyboardShortcut(.cancelAction) }
}

/// Six digits in two halves: they go by themselves once the last is typed or all are pasted.
struct CodeSlots: View {
    @Binding var code: String
    let wrong: Bool
    let busy: Bool
    let done: () -> Void
    @FocusState private var focused: Bool
    @State private var shake = 0
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                ForEach(0..<6, id: \.self) { i in
                    slot(i)
                    if i == 2 { Color.clear.frame(width: 8, height: 1) }
                }
            }
            .accessibilityHidden(true)
            // One field takes the keys, the paste and the code the system offers.
            TextField("Code", text: $code)
                .textFieldStyle(.plain)
                .textContentType(.oneTimeCode)
                .foregroundStyle(.clear)
                .tint(.clear)
                .focused($focused)
                .opacity(0.02)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: code) { _, now in
                    let digits = String(now.filter(\.isWholeNumber).prefix(6))
                    if digits != now { code = digits } else if digits.count == 6 { done() }
                }
        }
        .frame(height: 52)
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .onAppear { focused = true }
        .phaseAnimator([0, -7, 6, -4, 2, 0], trigger: shake) { $0.offset(x: reduced ? 0 : $1) } animation: { _ in .linear(duration: 0.06) }
        .onChange(of: wrong) { _, now in if now { shake += 1; focused = true } }
        .opacity(busy ? 0.6 : 1)
        .disabled(busy)
    }

    private func slot(_ i: Int) -> some View {
        let digits = Array(code), here = focused && !busy && i == min(digits.count, 5)
        return RoundedRectangle(cornerRadius: Corner.control, style: .continuous)
            .fill(here ? .bg : .field)
            .overlay { if here || wrong { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).strokeBorder(wrong ? .danger : .fg, lineWidth: 1.5) } }
            .overlay {
                if i < digits.count {
                    Text(String(digits[i])).type(.title, .medium).monospacedDigit().foregroundStyle(.fg)
                } else if here {
                    Caret()
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .animation(.press, value: here)
    }

    private struct Caret: View {
        @State private var on = true
        var body: some View {
            Rectangle().fill(.fg).frame(width: 1.5, height: 20).opacity(on ? 1 : 0)
                .onAppear { withAnimation(.easeInOut(duration: 0.12).delay(0.45).repeatForever(autoreverses: true)) { on = false } }
        }
    }
}

/// Deletes what is on this Mac, after its name was typed; wherever its own page cannot be reached.
struct RemoveThisMac: View {
    let home: MacHome
    @State private var asking = false

    /// Projects can be in it only once it was finished.
    private var finished: Bool { home.status?.installed ?? true }

    var body: some View {
        Button("Remove…") { asking = true }
            .buttonStyle(QuietWord())
            .confirm("Remove Servera from this Mac?", isPresented: $asking,
                     text: finished ? "Every project on it and all their data is deleted. This cannot be undone." : "What was set up so far is deleted.",
                     action: "Remove", typing: finished ? "This Mac" : nil) {
                if let failure = await home.remove() { throw APIError(status: 0, message: failure) }
            }
    }
}
