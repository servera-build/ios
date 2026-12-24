import SwiftUI

// What the pages that bring things in share: a row that is taken or left, the pill with the project's
// name and Import, and a phone sheet's head.

/// A line of a pane that is taken or left: the whole of it is the checkbox. What stays behind is faint.
struct TakeRow<Lead: View>: View {
    let title: String
    let on: Bool
    /// Some of what it stands for is taken.
    var mixed = false
    var mono = false
    /// What a person has to see to, each a line of its own.
    var notes: [String] = []
    var value: String?
    /// The value says what is wrong.
    var warns = false
    /// It cannot be taken.
    var fixed = false
    @ViewBuilder var lead: Lead
    let toggle: () -> Void
    @Environment(\.isWide) private var wide

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 14) {
                TakeMark(on: on, mixed: mixed)
                lead.opacity(faint)
                VStack(alignment: .leading, spacing: 2) {
                    // A long value goes under the title where there is no room for both.
                    if wide || value == nil {
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            name
                            Spacer(minLength: 0)
                            said.lineLimit(1)
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 16) {
                                name.fixedSize()
                                Spacer(minLength: 0)
                                said.lineLimit(1).fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 2) { name; said }
                        }
                    }
                    ForEach(notes, id: \.self) { note in
                        Text(note).type(.caption).foregroundStyle(.warning).fixedSize(horizontal: false, vertical: true).opacity(faint)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: Size.row)
            .contentShape(.rect)
            .animation(.surface, value: on)
        }
        .buttonStyle(TakePress())
        .disabled(fixed)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(mixed ? "Mixed" : on ? "On" : "Off")
        .sensoryFeedback(.selection, trigger: on)
    }

    private var faint: Double { on || mixed ? 1 : 0.5 }

    private var name: some View {
        Text(title).type(mono ? .caption : .body, .medium, mono: mono).foregroundStyle(.fg).lineLimit(mono ? nil : 1).truncationMode(.middle).opacity(faint)
    }

    @ViewBuilder
    private var said: some View {
        if let value { Text(value).type(wide ? .body : .caption).foregroundStyle(warns ? .warning : .fgMuted).opacity(warns ? 1 : faint) }
    }
}

extension TakeRow where Lead == EmptyView {
    init(_ title: String, on: Bool, mixed: Bool = false, mono: Bool = false, notes: [String] = [], value: String? = nil, fixed: Bool = false, toggle: @escaping () -> Void) {
        self.init(title: title, on: on, mixed: mixed, mono: mono, notes: notes, value: value, fixed: fixed, lead: { EmptyView() }, toggle: toggle)
    }
}

/// A row that cannot be taken keeps its look: its value says why.
private struct TakePress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Press(configuration: configuration) }

    private struct Press: View {
        let configuration: Configuration
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .background { if hovered || configuration.isPressed { Rectangle().fill(.surface2).opacity(configuration.isPressed ? 1 : 0.7) } }
                .animation(.press, value: hovered)
                .onHover { hovered = $0 && enabled }
        }
    }
}

/// The round mark of something that is taken, or not.
struct TakeMark: View {
    let on: Bool
    let mixed: Bool

    var body: some View {
        ZStack {
            Circle().strokeBorder(.borderStrong, lineWidth: 1.5).opacity(on || mixed ? 0 : 1)
            Circle().fill(.accent).opacity(on || mixed ? 1 : 0)
            if mixed { Capsule().fill(.accentFg).frame(width: 9, height: 2) } else if on { DrawnCheck(size: 13).foregroundStyle(.accentFg) }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

/// An import that was started: the pill waits with it, and says why it did not work.
@MainActor
@Observable
final class ImportRun {
    private(set) var working = false
    var failure: String?

    func start(_ work: @escaping () async throws -> Void) {
        guard !working else { return }
        working = true
        failure = nil
        Task {
            do { try await work() } catch is CancellationError {} catch { failure = ImportFailure.says(error) }
            working = false
        }
    }
}

/// Why something failed that may have nothing wrong with it.
enum ImportFailure {
    static func isAway(_ error: Error) -> Bool { Unread.isAway(error) }
    /// The project it goes into was deleted meanwhile.
    static func isGone(_ error: Error) -> Bool { (error as? APIError)?.status == 404 }
    static func says(_ error: Error) -> String { isAway(error) ? "Cannot reach Servera." : isGone(error) ? "This project no longer exists." : error.localizedDescription }
}

/// The foot of an import, as the pill of changes on the map: the project's name and the one thing to do.
struct ImportPill: View {
    /// The name, to change it: only a project that is not there yet.
    var name: Binding<String>?
    /// What it is called when nothing else is typed, or the project the services join.
    let project: String
    let action: String
    let ready: Bool
    var allowed = true
    let run: ImportRun
    let press: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if allowed {
                HStack(spacing: 12) {
                    HStack(spacing: name == nil ? 12 : 6) {
                        if typeSize <= .xLarge { Text("Project").type(.body).foregroundStyle(.fgMuted).fixedSize() }
                        if let name { NameField(text: name, called: project, submit: press) } else {
                            Text(project).type(.body, .medium).foregroundStyle(.fg).lineLimit(1)
                        }
                    }
                    button
                }
                .padding(.leading, 20)
                .padding([.trailing, .vertical], 6)
            } else {
                Text("Viewers cannot import").type(.body).foregroundStyle(.fgMuted).padding(.horizontal, 20).frame(minHeight: Size.target)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .glass()
        // It floats, as the system's bars do, and grows as little as they do.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var button: some View {
        Button(action: press) {
            // Its words make room for the wait, so the pill keeps its width.
            Text(action).opacity(run.working ? 0 : 1).overlay { if run.working { Spinner(size: 14) } }
        }
        .buttonStyle(.pill(.primary, .small))
        .fixedSize()
        .disabled(!ready || run.working)
        .environment(\.isWorking, run.working)
        .keyboardShortcut(.return, modifiers: .command)
        .accessibilityIdentifier("import")
        .popover(isPresented: Binding(get: { run.failure != nil }, set: { if !$0 { run.failure = nil } }), arrowEdge: .top) {
            ProblemLines(says: run.failure.map { [$0] } ?? [])
                .padding(.horizontal, 20).padding(.vertical, 16)
                .frame(width: 300)
                .fixedSize(horizontal: false, vertical: true)
                .presentationCompactAdaptation(.popover)
        }
    }

    /// As wide as the name in it; its ground shows when it is meant.
    private struct NameField: View {
        @Binding var text: String
        let called: String
        let submit: () -> Void
        @State private var hovered = false
        @FocusState private var focused: Bool

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Corner.control, style: .continuous)
            AsWide(from: 28, to: 180) { Text(text.isEmpty ? called : text).type(.body, .medium).lineLimit(1).padding(.trailing, 3).opacity(0).accessibilityHidden(true) }
                .overlay {
                    TextField("Project", text: $text, prompt: Text(called).foregroundStyle(focused ? .fgSubtle : .fg))
                        .textFieldStyle(.plain)
                        .type(.body, .medium)
                        .foregroundStyle(.fg)
                        .focused($focused)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .submitLabel(.go)
                        #endif
                        .onSubmit(submit)
                }
                .padding(.horizontal, 8)
                .frame(height: Size.smallButton)
                .background { if hovered || focused { shape.fill(.surface2) } }
                .overlay { if focused { shape.strokeBorder(.fg, lineWidth: 1.5) } }
                .contentShape(.rect)
                .onTapGesture { focused = true }
                .onHover { hovered = $0 }
                .animation(.press, value: hovered || focused)
                // The name it has already is what is changed, not typed again.
                .onChange(of: focused) { if focused, text.isEmpty { text = called } else if !focused, text == called { text = "" } }
        }
    }
}

/// As wide as what is in it, within these.
private struct AsWide: Layout {
    let from: CGFloat, to: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(.unspecified)
        return CGSize(width: min(max(size.width, from), to, max(proposal.width ?? to, from)), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The head of an import on a phone, where the bar lies under the sheet: the way out, and what it is.
struct ImportHead<Middle: View>: View {
    let close: () -> Void
    @ViewBuilder var middle: Middle

    var body: some View {
        ZStack {
            middle
            IconButton(.x, "Close", size: 20, action: close).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .frame(height: 60)
    }
}

/// The token that reads a Railway account, with the place to make one, or the key of a Dokploy, and what becomes of it.
struct MoveTokenField: View {
    var from = MoveSource.railway
    @Binding var token: String
    let note: String
    var error: String?
    var focusesFirst = false
    var submit: (() -> Void)?

    var body: some View {
        let label = from == .dokploy ? "API key" : "Railway token"
        Wanting(field: label, words: from == .dokploy && token.isBlank ? "Paste the key" : nil) { said in
            let error = error ?? said
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(label).type(.body, .medium).foregroundStyle(.fg)
                    Spacer(minLength: 0)
                    if from == .railway {
                        Link(destination: URL(string: "https://railway.com/account/tokens")!) {
                            Text("Create One").type(.body, .medium).underline(color: Ink.borderStrong.color()).foregroundStyle(.fg)
                        }
                    }
                }
                Field(label, text: $token, secure: true, wrong: error != nil, focusesFirst: focusesFirst, submit: submit)
                Text(error ?? note).type(.caption).foregroundStyle(error == nil ? .fgMuted : .danger).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

enum ImportWords {
    /// "api", "api and web", "api, web and 3 more".
    static func names(_ list: [String], max: Int = 3) -> String {
        if list.count > max { return "\(list.prefix(max - 1).joined(separator: ", ")) and \(list.count - max + 1) more" }
        return list.count < 2 ? list.first ?? "" : "\(list.dropLast().joined(separator: ", ")) and \(list.last!)"
    }

    /// Where a domain's name leads now (lib/domainState.ts).
    static func dns(_ state: String?, _ provider: String?) -> String {
        switch state {
        case "live": "Live"
        case "local": "On this computer only"
        case "ready": provider == "Cloudflare" ? "Waiting for Cloudflare" : "Waiting for certificate"
        case "proxied": "Behind Cloudflare proxy"
        case "elsewhere": (provider ?? "").isEmpty ? "Points elsewhere" : "Points to \(provider!)"
        case "missing": "No DNS record"
        case "error": "Check failed"
        default: "Checking…"
        }
    }
}
