import SwiftUI

/// Where one value is given: a line, dots for a secret, and room for many lines once it has them.
struct ValueField: View {
    let label: String
    @Binding var text: String
    let secret: Bool
    var prompt = ""
    /// It takes the keyboard whenever this changes, but for none.
    var asked = 0
    /// Several lines were pasted, which a line cannot hold.
    let paste: (String) -> Void
    let enter: () -> Void

    var body: some View {
        if text.contains(where: \.isNewline) {
            TextArea(label, text: $text, mono: true, lines: 5...5, lang: .value)
        } else if secret {
            SecretLine(label: label, text: $text, prompt: prompt, asked: asked, paste: paste, enter: enter)
        } else {
            CodeLine(label: label, text: $text, lang: .value, prompt: prompt, onSubmit: enter) { pasted in
                guard pasted.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline) else { return false }
                paste(pasted)
                return true
            }
            .environment(\.asked, asked)
        }
    }
}

/// The field of a secret.
private struct SecretLine: View {
    let label: String
    @Binding var text: String
    let prompt: String
    let asked: Int
    let paste: (String) -> Void
    let enter: () -> Void
    @State private var focused = false

    var body: some View {
        PasteLine(label: label, text: $text, prompt: prompt, secure: true, asked: asked, focus: { focused = $0 }, paste: paste, enter: enter)
            .padding(.horizontal, 14)
            .frame(minHeight: Size.field)
            .modifier(FieldGround(focused: focused))
    }
}
