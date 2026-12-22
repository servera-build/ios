import SwiftUI

/// What the entrance's words are made of: they rise one after another, and leave together.
struct Rise: ViewModifier {
    let order: Double
    var delay = 0.0
    @State private var up = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    func body(content: Content) -> some View {
        content
            .opacity(up ? 1 : 0)
            .offset(y: up || reduced ? 0 : 12)
            .onAppear { withAnimation(.timingCurve(0.25, 1, 0.5, 1, duration: 0.7).delay(reduced ? 0.2 : delay + order * 0.06)) { up = true } }
    }
}

extension View {
    func rise(_ order: Double, after delay: Double = 0) -> some View { modifier(Rise(order: order, delay: delay)) }
}

/// A line as large as the window gives it room for.
struct StageTitle: View {
    let text: Text
    let size: CGFloat

    init(_ text: String, size: CGFloat) { (self.text, self.size) = (Text(text), size) }
    init(_ text: Text, size: CGFloat) { (self.text, self.size) = (text, size) }

    var body: some View {
        text.font(.system(size: size, weight: .semibold)).tracking(size * -0.032).lineSpacing(size * -0.06).foregroundStyle(.fg)
    }
}

/// A word that can be pressed.
struct QuietWord: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Word(configuration: configuration) }

    private struct Word: View {
        let configuration: Configuration
        @State private var hovered = false
        #if os(iOS)
        private let phone = true
        #else
        private let phone = false
        #endif

        var body: some View {
            configuration.label
                .type(phone ? .lead : .body)
                .foregroundStyle(hovered || configuration.isPressed ? .fg : .fgMuted)
                .padding(.horizontal, 6)
                .frame(minHeight: phone ? 44 : 28)
                .contentShape(.rect)
                .animation(.press, value: hovered)
                .onHover { hovered = $0 }
        }
    }
}
