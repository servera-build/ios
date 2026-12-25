import Combine
import SwiftUI

// What floats: a dialog, a toast. A menu is the system's own, but the person's on a Mac.

/// A dialog's content: its title, what it asks for, and its actions at the end, the main one on the
/// right. On a phone it is a sheet as tall as what is in it, its main action under the thumb.
struct DialogFrame<Content: View, Footer: View>: View {
    /// It went well: a check is drawn beside its title.
    private var isDone = false
    let title: String
    /// Which one it is about, over the question.
    var about: String?
    var text: String?
    /// Something went wrong, and the question is about going on anyway.
    var warning = false
    /// Off for what is shown once: it ends with its own button only.
    var closes = true
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    /// One of the buttons at the end closes it: then there is no X, which would be the same twice.
    @State private var hasWayOut = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.interactiveDismissOff) private var locked

    init(_ title: String, about: String? = nil, text: String? = nil, warning: Bool = false, closes: Bool = true, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.about = about
        self.text = text
        self.warning = warning
        self.closes = closes
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if warning { Icon(.triangleAlert).foregroundStyle(.danger) }
                        if isDone { DrawnCheck(size: 20).foregroundStyle(.success) }
                        Text(title).type(.title, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
                    }
                    if let about { Text(about.breaking).type(.body, .medium).foregroundStyle(.fg).unhyphenated().fixedSize(horizontal: false, vertical: true) }
                    if let text { Text(text).type(.body).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
                if closes, !hasWayOut {
                    IconButton(.x, "Close", size: 20) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(locked)
                        .padding(.top, -6)
                        .padding(.trailing, -8)
                }
            }
            // Some have nothing to show between the question and its buttons, or not yet.
            Group(subviews: content) { parts in
                if !parts.isEmpty { VStack(alignment: .leading, spacing: 0) { parts }.padding(.top, 20) }
            }
            DialogNotes().padding(.top, 16)
            if Footer.self != EmptyView.self {
                DialogActions { footer }.padding(.top, 24)
            }
        }
        .modifier(GathersWants())
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onPreferenceChange(WayOut.self) { hasWayOut = $0 }
        // Escape closes it all the same.
        .background {
            if closes, hasWayOut { Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).disabled(locked).opacity(0).accessibilityHidden(true) }
        }
        .preference(key: SaysNotes.self, value: true)
    }
}

/// A button at the end of a dialog closes it.
struct WayOut: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The dialog says in itself what a toast would say.
private struct SaysNotes: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension DialogFrame {
    func done() -> Self {
        var frame = self
        frame.isDone = true
        return frame
    }
}

extension DialogFrame where Footer == EmptyView {
    init(_ title: String, text: String? = nil, warning: Bool = false, @ViewBuilder content: () -> Content) {
        self.init(title, text: text, warning: warning, content: content, footer: { EmptyView() })
    }
}

/// The buttons at the end of a dialog: in a row at the right, or on a phone one under the other with
/// the main one first.
struct DialogActions<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.isWide) private var wide

    var body: some View {
        #if os(macOS)
        row
        #else
        if wide { row } else {
            Group(subviews: content) { buttons in
                VStack(spacing: 10) {
                    ForEach(buttons.reversed()) { $0.frame(maxWidth: .infinity) }
                }
            }
            .environment(\.fillsActions, true)
        }
        #endif
    }

    private var row: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            content
        }
    }
}

extension EnvironmentValues {
    /// Buttons at the foot of a sheet on a phone take its whole width.
    @Entry var fillsActions = false
    @Entry var interactiveDismissOff = false
}

enum DialogSize: CGFloat {
    case small = 440, medium = 480, large = 600, extra = 720
}

private struct DialogSurface: ViewModifier {
    let size: DialogSize
    let locked: Bool
    @State private var height: CGFloat = 0
    @State private var place = Toasts.Place()
    @State private var says = false
    @Environment(\.isWide) private var wide
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var tall
    #endif
    @Environment(Toasts.self) private var toasts: Toasts?

    func body(content: Content) -> some View {
        surface(VStack(alignment: .leading, spacing: 0) {
            content
            if !says { DialogNotes().padding(.horizontal, 24).padding(.bottom, 24) }
        })
        .environment(\.notePlace, place)
        .onPreferenceChange(SaysNotes.self) { says = $0 }
        .onAppear { toasts?.show(in: place) }
        .onDisappear { toasts?.leave(place) }
    }

    private func surface(_ content: some View) -> some View {
        #if os(macOS)
        content
            .modifier(ReturnPresses())
            .frame(width: size.rawValue)
            .modifier(FitsWindow())
            .modifier(OverGround())
            .interactiveDismissDisabled(locked)
            .environment(\.interactiveDismissOff, locked)
        #else
        ScrollView {
            content
                .modifier(ReturnPresses())
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .modifier(FieldOverKeyboard())
        // The room under its last button is its own, not the system's on top of it.
        .ignoresSafeArea(.container, edges: .bottom)
        .modifier(OverGround())
        .presentationDetents(height > 0 ? [.height(max(1, height - (wide && tall == .regular ? 0 : Self.homeBar)))] : [.medium])
        .presentationCornerRadius(Corner.dialog)
        .presentationSizing(.form.fitted(horizontal: false, vertical: true))
        // On a phone on its side too it is as high as what it says.
        .presentationCompactAdaptation(horizontal: .sheet, vertical: .sheet)
        .interactiveDismissDisabled(locked)
        .environment(\.interactiveDismissOff, locked)
        #endif
    }

    #if os(iOS)
    /// What a sheet adds under the height it is given.
    private static var homeBar: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.bottom ?? 0
    }
    #endif
}

#if os(macOS)
/// A dialog is as high as what it says, and no higher than its window: then the part of it that scrolls gives way
/// (DialogScroll), never its title or its buttons.
private struct FitsWindow: ViewModifier {
    @State private var most: CGFloat = 760

    func body(content: Content) -> some View {
        Fit(most: most) { content }.onAppear {
            guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && !$0.isSheet }) else { return }
            most = min(760, (window.sheetParent ?? window).frame.height - 40)
        }
    }

    private struct Fit: Layout {
        let most: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let content = subviews.first else { return .zero }
            let whole = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            return whole.height <= most ? whole : content.sizeThatFits(ProposedViewSize(width: proposal.width, height: most))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}
#endif

/// The keyboard on the screen. A Mac has none.
enum ScreenKeyboard {
    /// Whether it takes a part of the page. With real keys an iPad shows only a low bar of shortcuts, or nothing.
    static func covers(_ frame: CGRect, of screen: CGRect) -> Bool { frame.intersection(screen).height > 120 }
}

extension View {
    /// Says when the keyboard on the screen comes and goes.
    func onKeyboard(_ perform: @escaping (Bool) -> Void) -> some View {
        #if os(iOS)
        onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, let screen = note.object as? UIScreen else { return }
            perform(ScreenKeyboard.covers(frame, of: screen.bounds))
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in perform(false) }
        #else
        self
        #endif
    }
}

#if os(iOS)
/// The system keeps the words that are typed over the keyboard, but not the field round them.
private struct FieldOverKeyboard: ViewModifier {
    @State private var top: CGFloat?
    /// From the words to the edge of their field, and what stays free under it.
    private static let under: CGFloat = 14 + 16

    func body(content: Content) -> some View {
        content
            .onReceive(Self.named(UIResponder.keyboardDidShowNotification)) { note in
                top = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.minY
                show()
            }
            .onReceive(Self.named(UIResponder.keyboardDidHideNotification)) { _ in top = nil }
            // From one field to the next the keyboard stays, and the system scrolls first.
            .onReceive(Self.named(UITextField.textDidBeginEditingNotification).merge(with: Self.named(UITextView.textDidBeginEditingNotification))) { _ in
                guard top != nil else { return }
                Task { try? await Task.sleep(for: .seconds(0.3)); show() }
            }
    }

    private static func named(_ name: Notification.Name) -> NotificationCenter.Publisher { NotificationCenter.default.publisher(for: name) }

    private func show() {
        guard let top, let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              let field = window.firstResponder, field.bounds.height < 80,
              let scroll = sequence(first: field.superview, next: { $0?.superview }).compactMap({ $0 as? UIScrollView }).last else { return }
        let hidden = field.convert(field.bounds, to: window.screen.coordinateSpace).maxY + Self.under - top
        if hidden > 1 { scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: scroll.contentOffset.y + hidden), animated: true) }
    }
}

private extension UIView {
    var firstResponder: UIView? {
        isFirstResponder ? self : subviews.lazy.compactMap(\.firstResponder).first
    }
}
#endif

/// What was read in a dialog is not said again on the page it closes over. Its sheet does not hear of it on a
/// Mac until it is gone, so whoever opened it says so.
private struct SaidOnce: ViewModifier {
    let open: Bool
    @Environment(Toasts.self) private var toasts: Toasts?

    func body(content: Content) -> some View {
        content.onChange(of: open) { if !open { toasts?.closed() } }
    }
}

private struct OverGround: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.ground, .over)
            .presentationBackground { Rectangle().fill(.surface).environment(\.ground, .over) }
    }
}

extension View {
    /// Asks for something over the page. `locked` keeps it open while it works.
    func dialog(isPresented: Binding<Bool>, size: DialogSize = .medium, locked: Bool = false, @ViewBuilder content: @escaping () -> some View) -> some View {
        sheet(isPresented: isPresented) { content().modifier(DialogSurface(size: size, locked: locked)) }
            .modifier(SaidOnce(open: isPresented.wrappedValue))
    }

    /// `closed` is called once it is gone from the screen.
    func dialog<Item: Identifiable>(item: Binding<Item?>, size: DialogSize = .medium, locked: Bool = false, closed: (() -> Void)? = nil,
                                    @ViewBuilder content: @escaping (Item) -> some View) -> some View {
        sheet(item: item, onDismiss: closed) { content($0).modifier(DialogSurface(size: size, locked: locked)) }
            .modifier(SaidOnce(open: item.wrappedValue != nil))
    }

    /// The last question before something that matters: what will happen, then Cancel and the action.
    /// With `typing`, the name must be typed first.
    func confirm(_ title: String, isPresented: Binding<Bool>, text: String? = nil, action: String, danger: Bool = true, typing: String? = nil,
                 perform: @escaping () async throws -> Void) -> some View {
        dialog(isPresented: isPresented, size: .small) {
            Confirm(title: title, text: text, action: action, danger: danger, typing: typing, perform: perform)
        }
    }
}

private struct Confirm: View {
    let title: String
    let text: String?
    let action: String
    let danger: Bool
    let typing: String?
    let perform: () async throws -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        QuestionFrame(title, text: text, action: action, danger: danger, typing: typing) {
            try await perform()
            dismiss()
        }
    }
}

/// A question as a dialog's content, for one that turns into another. `perform` closes it.
struct QuestionFrame<Content: View>: View {
    let title: String
    var warning = false
    var text: String?
    /// The words of whatever went wrong, as they came.
    var details: String?
    let action: String
    var danger = true
    /// What must be typed first.
    var typing: String?
    /// What it does is known; until then it cannot be done.
    var ready = true
    let perform: () async throws -> Void
    /// What else has to be read or filled in first.
    let content: Content
    @State private var typed = ""
    /// Why it could not be done, said where it was asked.
    @State private var failure: String?
    @State private var here = Here()
    @Environment(\.dismiss) private var dismiss

    init(_ title: String, warning: Bool = false, text: String? = nil, details: String? = nil, action: String, danger: Bool = true, typing: String? = nil,
         ready: Bool = true, perform: @escaping () async throws -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.warning = warning
        self.text = text
        self.details = details
        self.action = action
        self.danger = danger
        self.typing = typing
        self.ready = ready
        self.perform = perform
        self.content = content()
    }

    var body: some View {
        DialogFrame(title, text: text, warning: warning) {
            if let details { CodeBlock(details, .text, copies: details) }
            if let typing {
                FormField("Type \(typing) to confirm", wants: typed == typing ? nil : typed.isEmpty ? "Type the name" : "That is another name") { Field("Name", text: $typed, mono: true, focusesFirst: true) }.padding(.top, details == nil ? 0 : 16)
            }
            Group(subviews: content) { parts in
                if !parts.isEmpty { VStack(alignment: .leading, spacing: 16) { parts }.padding(.top, details == nil && typing == nil ? 0 : 16) }
                if let failure {
                    Text(failure).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .padding(.top, details == nil && typing == nil && parts.isEmpty ? 0 : 16)
                }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton(action, danger ? .danger : .primary, action: work)
                .dialogButton()
                .disabled(!ready)
                // Return answers, except where something would be gone.
                .keyboardShortcut(danger ? nil : .defaultAction)
        }
        .known(to: here)
    }
}

/// Whether what asks is still there: work goes on without it, and what became of it is then said elsewhere.
@MainActor
final class Here {
    /// Counted: where one question makes way for another, the first may leave after the second has come.
    fileprivate var shown = 0
    var on: Bool { shown > 0 }
}

extension View {
    func known(to here: Here) -> some View { onAppear { here.shown += 1 }.onDisappear { here.shown -= 1 } }
}

extension QuestionFrame where Content == EmptyView {
    init(_ title: String, warning: Bool = false, text: String? = nil, details: String? = nil, action: String, danger: Bool = true, typing: String? = nil,
         ready: Bool = true, perform: @escaping () async throws -> Void) {
        self.init(title, warning: warning, text: text, details: details, action: action, danger: danger, typing: typing, ready: ready, perform: perform) { EmptyView() }
    }
}

private extension QuestionFrame {
    func work() async throws {
        withAnimation(.panel) { failure = nil }
        do { try await perform() } catch {
            guard !(error is CancellationError), here.on else { throw error }
            withAnimation(.panel) { failure = error.said }
            throw CancellationError()
        }
    }
}

private struct DialogButton: ViewModifier {
    @Environment(\.fillsActions) private var fills
    func body(content: Content) -> some View {
        if fills { content.buttonStyle(.pill(.secondary, .tall, fill: true)) } else { content.buttonStyle(.pill()) }
    }
}

extension View {
    /// A plain button at the end of a dialog, as its width asks. One that `leaves` closes it.
    func dialogButton(leaves: Bool = false) -> some View { modifier(DialogButton()).preference(key: WayOut.self, value: leaves) }
}

// MARK: - Over a laptop's page

/// What floats over a laptop's page without a window of its own: Search, the list of what needs
/// someone. A click beside it, or Esc, closes it.
struct FloatLayer<Content: View>: View {
    var alignment: Alignment = .top
    /// How far from the edges it floats.
    var inset = EdgeInsets()
    /// The page behind it steps back, for what is all one does until it is gone.
    var dims = false
    let close: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var still
    /// Only what floats grows into its place; the page behind it darkens where it stands.
    @State private var there = false

    var body: some View {
        ZStack(alignment: alignment) {
            Rectangle().fill(dims ? AnyShapeStyle(.overlay) : AnyShapeStyle(.black.opacity(0.001))).ignoresSafeArea()
                .contentShape(.rect).onTapGesture(perform: close).accessibilityHidden(true)
            content
                .clipShape(.rect(cornerRadius: Corner.panel, style: .continuous))
                .background { RoundedRectangle(cornerRadius: Corner.panel, style: .continuous).fill(.surface).depth(.float, radius: Corner.panel) }
                .onOver()
                // Leaving, it fades as one: its shadow does not show through it.
                .compositingGroup()
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .scaleEffect(there || still ? 1 : 0.97, anchor: UnitPoint(alignment))
                .padding(inset)
        }
        .onAppear { withAnimation(.surface) { there = true } }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        #if os(macOS)
        .onExitCommand(perform: close)
        #endif
        .transition(.opacity)
    }
}

private extension UnitPoint {
    init(_ alignment: Alignment) {
        self = alignment == .topTrailing ? .topTrailing : .top
    }
}

// MARK: - Toasts

/// Short notes that come and go by themselves: only for what is said nowhere else on the screen.
@MainActor
@Observable
final class Toasts {
    struct Note: Identifiable, Equatable {
        let id = UUID()
        let text: String
        var tone: Tone = .success
        var actionTitle: String?
        var action: (() -> Void)?
        /// Nobody waits for it: it shows on the page, never over what a dialog asks.
        var news = false
        static func == (a: Note, b: Note) -> Bool { a.id == b.id }
    }

    private(set) var notes: [Note] = []
    /// Where they can show: the page, and a dialog over it. Only the one in front does, so that a note is
    /// not there twice.
    final class Place { weak var below: Place? }
    private weak var front: Place?

    func show(in place: Place) { if front !== place { place.below = front; front = place } }
    func leave(_ place: Place) { if front === place { front = place.below } }
    /// The dialog in front starts to leave: what comes now belongs to what is under it.
    func closed() {
        forgetFailures()
        front = front?.below
    }
    func notes(in place: Place, page: Bool) -> [Note] {
        let front = front == nil || front === place
        return notes.filter { $0.news ? page : front }
    }

    /// Pills that float at the foot of a page: toasts show above them where they would cover one.
    /// By their height: a phone's is taller than a Mac's, and grows with the text.
    private var pills: [UUID: CGFloat] = [:]
    var above: CGFloat { pills.values.max().map { $0 + 16 } ?? 0 }

    func pill(_ id: UUID, shows height: CGFloat?) { if pills[id] != height { pills[id] = height } }

    @discardableResult
    func show(_ text: String, tone: Tone = .success, stays: Bool = false, lasts: Double? = nil, news: Bool = false, action: String? = nil, perform: (() -> Void)? = nil) -> UUID {
        let note = Note(text: text, tone: tone, actionTitle: action, action: perform, news: news)
        // In an update of its own: with one that closes a dialog and turns the page, it would never appear.
        Task { withAnimation(.panel) { notes = Array((notes + [note]).suffix(3)) } }
        // An error stays until it is read, and so does what `stays`. `lasts`: as many seconds as it takes to think it over.
        guard tone != .danger, !stays else { return note.id }
        Task {
            try? await Task.sleep(for: .seconds(lasts ?? (action == nil ? 3.5 : 10)))
            remove(note.id)
        }
        return note.id
    }

    func fail(_ error: Error) { show(error.said, tone: .danger) }
    func fail(_ text: String) { show(text, tone: .danger) }

    /// Its button was pressed. While it leaves it can still be pressed, and is not heard.
    func act(on note: Note) {
        guard notes.contains(where: { $0.id == note.id }) else { return }
        note.action?()
        remove(note.id)
    }

    func remove(_ id: UUID) { withAnimation(.leave) { notes.removeAll { $0.id == id } } }

    /// They were read, or what they are about is tried again.
    func forgetFailures() {
        guard notes.contains(where: { $0.tone == .danger && !$0.news }) else { return }
        withAnimation(.leave) { notes.removeAll { $0.tone == .danger && !$0.news } }
    }
}

extension EnvironmentValues {
    /// Where the notes of the dialog this is in go.
    @Entry var notePlace: Toasts.Place?
}

/// The notes of a dialog, as lines over its buttons: a toast would lie on them, or on the field one types in.
private struct DialogNotes: View {
    @Environment(\.notePlace) private var place
    @Environment(Toasts.self) private var toasts: Toasts?

    var body: some View {
        let notes = place.flatMap { toasts?.notes(in: $0, page: false) } ?? []
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(notes) { note in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(note.text).foregroundStyle(note.tone == .danger ? .danger : .fg).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if let title = note.actionTitle {
                            Button(title) { toasts?.act(on: note) }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(.fg)
                        }
                    }
                    .type(.body)
                    .transition(.opacity)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Where toasts show: at the foot, on a wide window in its right corner, as the dashboard has them.
struct ToastLayer: ViewModifier {
    var corner = false
    /// The page's own, not that of a dialog over it.
    var page = false
    @State private var width: CGFloat = 0
    @State private var place = Toasts.Place()
    @Environment(Toasts.self) private var toasts: Toasts?
    @Environment(\.foot) private var foot

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }.overlay(alignment: corner ? .bottomTrailing : .bottom) {
            if let toasts {
                VStack(alignment: corner ? .trailing : .center, spacing: 8) {
                    ForEach(toasts.notes(in: place, page: page)) { note in
                        HStack(spacing: 10) {
                            switch note.tone {
                            case .success: DrawnCheck(size: 16).foregroundStyle(.success)
                            case .danger: Icon(.circleAlert, size: 16).foregroundStyle(.danger)
                            default: Dot(note.tone)
                            }
                            Text(note.text).type(.body, .medium).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true)
                            if let title = note.actionTitle {
                                Button(title) { toasts.act(on: note) }
                                    .buttonStyle(.plain).type(.body, .semibold).foregroundStyle(.fg).padding(.leading, 6)
                            }
                            if note.tone == .danger { IconButton(.x, "Dismiss", size: 16) { toasts.remove(note.id) }.padding(.vertical, -10) }
                        }
                        .padding(.leading, 18)
                        .padding(.trailing, note.tone == .danger ? 8 : 18)
                        .padding(.vertical, 12)
                        .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.surface).depth(.float, radius: 22) }
                        .onOver()
                        .onTapGesture { toasts.remove(note.id) }
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.updatesFrequently)
                    }
                }
                .padding(.horizontal, corner ? 24 : 16)
                .padding(.bottom, max(corner ? 24 : 20, foot + 12) + (corner && width > 1024 ? 0 : toasts.above))
                .frame(maxWidth: 520, alignment: corner ? .trailing : .center)
                .animation(.panel, value: toasts.above)
            }
        }
        .onAppear { toasts?.show(in: place) }
        .onDisappear { toasts?.leave(place) }
    }
}
