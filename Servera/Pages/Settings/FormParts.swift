import SwiftUI

// What the dialogs of Domains, Sources, Updates and Notifications are made of, beyond the kit.

/// Running text whose links lead out of the app: "[Create one](https://…) with read access."
struct LinkedText: View {
    let markdown: String
    init(_ markdown: String) { self.markdown = markdown }

    var body: some View {
        Text(Self.parse(markdown)).tint(Ink.fg.color(on: .over)).fixedSize(horizontal: false, vertical: true)
    }

    static func parse(_ markdown: String) -> AttributedString {
        var text = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(markdown)
        for run in text.runs where run.link != nil { text[run.range].underlineStyle = .init(color: Ink.borderStrong.color(on: .over)) }
        return text
    }
}

/// A form's field with a hint that may hold a link.
struct HintField<Content: View>: View {
    let label: String
    var hint: String?
    var error: String?
    /// As a `FormField`'s.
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
                    LinkedText(hint).type(.caption).foregroundStyle(.fgSubtle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A row's name in full, and at its end what goes with it; that goes under the name when both do not fit.
struct NameLine<Value: View>: View {
    let name: String
    @ViewBuilder var value: Value

    init(_ name: String, @ViewBuilder value: () -> Value) {
        self.name = name
        self.value = value()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                title.lineLimit(1)
                Spacer(minLength: 0)
                end.lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                end
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var title: some View { Text(name.breaking).type(.body, .medium).foregroundStyle(.fg) }
    private var end: some View { value.type(.body).foregroundStyle(.fgMuted) }
}

/// What a check found, in words, what to do about it, and the other side's own answer folded away.
struct TroubleNote: View {
    let summary: String
    var fix: String?
    var answer: String?
    @State private var open = false

    init(_ summary: String, fix: String? = nil, answer: String? = nil) {
        self.summary = summary
        self.fix = fix
        self.answer = answer
    }

    init(_ problem: SetProblem?, error: String) {
        self.init(problem?.summary ?? error, fix: problem?.fix, answer: problem == nil ? nil : error)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(summary).type(.body, .medium).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
            if let fix { LinkedText(fix.replacing(/https:\/\/[^\s()<>]*[^\s()<>.,;:]/) { "[\($0.output)](\($0.output))" }).type(.body).foregroundStyle(.fg) }
            if let answer, !answer.isEmpty {
                Button { withAnimation(.surface) { open.toggle() } } label: {
                    HStack(spacing: 4) {
                        Text("What it answered").type(.caption)
                        Icon(.chevronRight, size: 14).rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .foregroundStyle(.fgMuted)
                    .frame(minHeight: Size.smallButton)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(open ? "Open" : "Closed")
                if open {
                    Text(answer).type(.caption, mono: true).foregroundStyle(.fgMuted).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// Lines to choose from on a dialog's own surface; a name over them where a dialog has two such lists.
struct PickList<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title { Text(title).type(.caption, .medium).foregroundStyle(.fgSubtle).accessibilityAddTraits(.isHeader) }
            VStack(spacing: 0) { content }.padding(.horizontal, -12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A line that leads on.
struct PickLine<Mark: View>: View {
    let title: String
    var note: String?
    var working = false
    let press: () -> Void
    @ViewBuilder var mark: Mark

    init(_ title: String, note: String? = nil, working: Bool = false, press: @escaping () -> Void, @ViewBuilder mark: () -> Mark) {
        self.title = title
        self.note = note
        self.working = working
        self.press = press
        self.mark = mark()
    }

    var body: some View {
        Button(action: press) {
            HStack(spacing: 14) {
                mark.frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).type(.body, .medium).foregroundStyle(.fg)
                    if let note { Text(note).type(.caption).foregroundStyle(.fgMuted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if working { Spinner().foregroundStyle(.fgMuted) } else { Icon(.chevronRight, size: 16).foregroundStyle(.fgSubtle) }
            }
            .modifier(ListLine())
        }
        .buttonStyle(RowPressStyle())
        .clipShape(.rect(cornerRadius: Corner.control, style: .continuous))
        .disabled(working)
    }
}

/// A line that is ticked, or chosen as the one of several.
struct TickLine: View {
    let title: String
    var note: String?
    var value: String?
    let on: Bool
    /// One of several, instead of any of them.
    var one = false
    let press: () -> Void

    init(_ title: String, note: String? = nil, value: String? = nil, on: Bool, one: Bool = false, press: @escaping () -> Void) {
        self.title = title
        self.note = note
        self.value = value
        self.on = on
        self.one = one
        self.press = press
    }

    var body: some View {
        Button(action: press) {
            HStack(spacing: 14) {
                mark
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).type(.body, .medium).foregroundStyle(.fg).lineLimit(2)
                    if let note { Text(note).type(.caption).foregroundStyle(.fgMuted) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let value { Text(value).type(.body).foregroundStyle(.fgMuted) }
            }
            .modifier(ListLine())
        }
        .buttonStyle(RowPressStyle())
        .clipShape(.rect(cornerRadius: Corner.control, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .sensoryFeedback(.selection, trigger: on)
    }

    private var mark: some View {
        let shape = RoundedRectangle(cornerRadius: one ? 9 : 5, style: .continuous)
        return shape.fill(on ? AnyShapeStyle(.accent) : AnyShapeStyle(.clear))
            .overlay { if !on { shape.strokeBorder(.borderStrong, lineWidth: 1.5) } }
            .overlay {
                if on, one { Circle().fill(.accentFg).frame(width: 6, height: 6) }
                if on, !one { DrawnCheck(size: 13).foregroundStyle(.accentFg) }
            }
            .frame(width: 18, height: 18)
            .animation(.press, value: on)
    }
}

private struct ListLine: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 44).contentShape(.rect)
    }
}

/// A line that opens under itself.
struct FoldRow<Lead: View, Content: View>: View {
    let title: String
    var value: String?
    var quiet = false
    @ViewBuilder var lead: Lead
    @ViewBuilder var content: Content
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.surface) { open.toggle() } } label: {
                HStack(spacing: 16) {
                    if Lead.self != EmptyView.self { lead }
                    Text(title).type(.body, .medium).foregroundStyle(quiet ? .fgMuted : .fg).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    if let value { Text(value).type(.body).foregroundStyle(.fgMuted).monospacedDigit().lineLimit(1) }
                    Icon(.chevronDown, size: 16).foregroundStyle(.fgSubtle).rotationEffect(.degrees(open ? 180 : 0)).padding(.trailing, -4)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(minHeight: Size.row)
                .contentShape(.rect)
            }
            .buttonStyle(RowPressStyle())
            .accessibilityValue(open ? "Open" : "Closed")
            if open {
                content.padding(.horizontal, 20).padding(.top, 2).padding(.bottom, 18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }
        .clipped()
    }
}

extension FoldRow where Lead == EmptyView {
    init(title: String, value: String? = nil, quiet: Bool = false, @ViewBuilder content: () -> Content) {
        self.init(title: title, value: value, quiet: quiet, lead: { EmptyView() }, content: content)
    }
}

/// The owner at hand: the password, and a current code when two-step sign-in is on.
struct OwnerProof: Encodable, Sendable, Equatable {
    var password = ""
    var code = ""
}

struct OwnerFields: View {
    @Binding var proof: OwnerProof
    var focuses = true
    @Environment(Session.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            FormField("Password", wants: proof.password.isEmpty ? "Enter your password" : nil) {
                Field("Password", text: $proof.password, secure: true, focusesFirst: focuses)
                    #if os(iOS)
                    .textContentType(.password)
                    #endif
            }
            if session.user?.twoStep == true {
                FormField("Code from your app, or a recovery code", wants: proof.code.trimmingCharacters(in: .whitespaces).isEmpty ? "Enter a code" : nil) {
                    Field("Code", text: $proof.code, mono: true).plainWords()
                        #if os(iOS)
                        .textContentType(.oneTimeCode)
                        #endif
                }
            }
        }
    }
}

extension View {
    /// An address, a token, a name: nothing a keyboard should correct or capitalize.
    func plainWords() -> some View {
        #if os(iOS)
        autocorrectionDisabled().textInputAutocapitalization(.never)
        #else
        autocorrectionDisabled()
        #endif
    }

    /// The same for an address.
    func addressWords() -> some View {
        #if os(iOS)
        plainWords().keyboardType(.URL)
        #else
        plainWords()
        #endif
    }
}

/// What went wrong with the whole form, over its buttons.
struct RedLine: View {
    let text: String?
    init(_ text: String?) { self.text = text }

    var body: some View {
        if let text { Text(text).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true) }
    }
}

extension String {
    /// The server's words as a sentence. One that begins with an address keeps it as it is written.
    var asSentence: String { firstMatch(of: /^[a-z]+(?=[\s,:]|$)/) == nil ? self : prefix(1).uppercased() + dropFirst() }

    /// Long addresses in it break after their own marks. Without this, a line may end in a hyphen that is not in the address.
    var breaking: String { replacing(/[.@\/:_+-](?=[^\s.])/) { "\($0.output)\u{200B}" } }
}

/// A long list inside a dialog scrolls by itself, so that what follows it stays near.
struct CappedList<Content: View>: View {
    var cap: CGFloat = 284
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0

    init(cap: CGFloat = 284, @ViewBuilder content: () -> Content) {
        self.cap = cap
        self.content = content()
    }

    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, cap))
    }
}

/// A quiet action at the other end of a dialog's foot, away from the button that closes it; on a
/// phone it comes last.
struct AsideButton: ViewModifier {
    @Environment(\.fillsActions) private var fills
    func body(content: Content) -> some View {
        if fills { content } else { content.padding(.leading, -24).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1) }
    }
}

/// The button that takes something away stands apart from the others, at the start of their row: over
/// the gap the row leaves before its first button.
struct RemoveAside: ViewModifier {
    @Environment(\.fillsActions) private var fills
    func body(content: Content) -> some View {
        if fills { content.buttonStyle(.pill(.destructive, .tall, fill: true)) } else {
            content.buttonStyle(.pill(.destructive)).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, -8).layoutPriority(1)
        }
    }
}

/// A dialog's long list: on the Mac it scrolls inside the dialog, on an iPhone the whole sheet does.
struct DialogList<Content: View>: View {
    var cap: CGFloat = 460
    @ViewBuilder var content: Content

    init(cap: CGFloat = 460, @ViewBuilder content: () -> Content) {
        self.cap = cap
        self.content = content()
    }

    var body: some View {
        #if os(macOS)
        // What stands over and under it has to fit in a small window too.
        CappedList(cap: min(cap, (NSApp.windows.filter { $0.isVisible && $0.sheetParent == nil }.map(\.frame.height).max() ?? 900) - 250)) { content }
        #else
        content
        #endif
    }
}

/// Saving that tries it first: a test goes out with the settings as typed, and they are kept once it
/// arrived. Why it did not is told in the form, where it can be overruled ("Save Anyway").
@MainActor
@Observable
final class Tried {
    private(set) var problem: SetProblem?
    /// The other side's own words. Without them nothing was tried, and there is nothing to overrule.
    private(set) var answer = ""

    func clear() { withAnimation(.surface) { problem = nil } }

    /// Runs the test, then keeps the settings; throws CancellationError when a problem is shown.
    func run(_ test: (() async throws -> SetCheckResult)?, save: () async throws -> Void) async throws {
        clear()
        do {
            if let test {
                let result = try await test()
                if !result.error.isEmpty { return try stop(result.problem ?? SetProblem(summary: result.error, fix: nil), result.error) }
            }
            try await save()
        } catch let error as APIError { try stop(SetProblem(summary: error.localizedDescription, fix: nil), "") }
        catch let error as URLError { try stop(SetProblem(summary: error.localizedDescription, fix: nil), "") }
    }

    private func stop(_ problem: SetProblem, _ answer: String) throws {
        withAnimation(.surface) {
            self.problem = problem
            self.answer = answer
        }
        throw CancellationError()
    }

    /// How long a button says that the test arrived, before the dialog goes.
    static let seen = Duration.seconds(1.1)
}

extension Tried {
    @ViewBuilder var note: some View {
        if let problem { TroubleNote(problem.summary.asSentence, fix: problem.fix, answer: answer == problem.summary ? nil : .some(answer)) }
    }
}

/// One step of a dialog that walks through something: the second half of a double click answers
/// nothing in the step that has just taken its place.
private struct TakesOnePress<Step: Equatable>: ViewModifier {
    let step: Step
    @State private var settled = true

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(settled)
            .onChange(of: step) {
                settled = false
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    settled = true
                }
            }
    }
}

extension View {
    func takesOnePress(_ step: some Equatable) -> some View { modifier(TakesOnePress(step: step)) }
}
