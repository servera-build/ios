import SwiftUI

/// What the fields of a dialog still want. Its button can always be pressed (experience.md in the main
/// repository): what is missing then says so at its own place and gets the keyboard, the first of it
/// only; until then nothing is sent.
@MainActor
@Observable
final class Wants {
    struct Want: Equatable, Sendable {
        /// The field that wants it, by its label.
        let field: String
        let words: String
    }

    @ObservationIgnored private var list: [Want] = []
    private(set) var asked: Want?
    /// The same field may have to be asked for twice.
    private(set) var times = 0

    /// Whether something is missing, which is then said.
    func isMissing() -> Bool {
        withAnimation(.surface) { asked = list.first }
        guard let asked else { return false }
        times += 1
        AccessibilityNotification.Announcement(asked.words).post()
        return true
    }

    /// Something was typed or chosen: nothing is wrong until the button is pressed again.
    func forget() { if asked != nil { withAnimation(.surface) { asked = nil } } }

    /// In the order they stand in.
    func now(_ list: [Want]) {
        if let asked, !list.contains(asked) { forget() }
        self.list = list
    }
}

private struct AllWants: PreferenceKey {
    static let defaultValue: [Wants.Want] = []
    static func reduce(value: inout [Wants.Want], nextValue: () -> [Wants.Want]) { value += nextValue() }
}

extension EnvironmentValues {
    /// How often this field was asked for what it wants; none when nothing is missing in it.
    @Entry var asked = 0
}

/// Something in a dialog that wants an answer, and the words for that once the button was pressed.
struct Wanting<Content: View>: View {
    let field: String
    let words: String?
    @ViewBuilder let content: (_ said: String?) -> Content
    @Environment(Wants.self) private var wants: Wants?

    var body: some View {
        let said = words == nil || wants?.asked?.field != field ? nil : words
        content(said)
            .environment(\.asked, said == nil ? 0 : wants?.times ?? 0)
            .transformPreference(AllWants.self) { if let words { $0.append(.init(field: field, words: words)) } }
    }
}

/// The same for what is not a field: the words stand under it.
struct WantsLine<Content: View>: View {
    let field: String
    let words: String?
    var alignment = HorizontalAlignment.leading
    @ViewBuilder let content: Content

    init(_ field: String, _ words: String?, alignment: HorizontalAlignment = .leading, @ViewBuilder content: () -> Content) {
        self.field = field
        self.words = words
        self.alignment = alignment
        self.content = content()
    }

    var body: some View {
        Wanting(field: field, words: words) { said in
            VStack(alignment: alignment, spacing: 8) {
                content
                if let said { Text(said).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}

/// Where what is missing is gathered, and said: a dialog.
struct GathersWants: ViewModifier {
    @State private var wants = Wants()

    func body(content: Content) -> some View {
        content.environment(wants).onPreferenceChange(AllWants.self) { [wants] list in MainActor.assumeIsolated { wants.now(list) } }
    }
}

/// A field that is asked for what it wants takes the keyboard.
struct TakesAsked: ViewModifier {
    let text: String
    @FocusState.Binding var focused: Bool
    @Environment(\.asked) private var asked
    @Environment(Wants.self) private var wants: Wants?

    func body(content: Content) -> some View {
        content
            .onChange(of: asked) { _, now in
                guard now > 0 else { return }
                // One that has the keyboard already may be scrolled away: it comes back into view only by taking it anew.
                if focused { focused = false; Task { focused = true } } else { focused = true }
            }
            .onChange(of: text) { wants?.forget() }
    }
}
