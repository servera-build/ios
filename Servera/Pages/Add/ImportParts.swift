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

/// The foot of an import, as the pill of changes on the map: the project's name and the one thing to do.
struct ImportPill: View {
    /// The name, to change it: only a project that is not there yet.
    var name: Binding<String>?
    /// What it is called when nothing else is typed, or the project the services join.
    let project: String
    let action: String
    let ready: Bool
    let allowed: Bool
    let press: () async throws -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: name == nil ? 10 : 2) {
                if typeSize <= .xLarge { Text("Project").type(.body).foregroundStyle(.fgMuted).fixedSize() }
                if let name { NameField(text: name, prompt: project, submit: press) } else {
                    Text(project).type(.body, .medium).foregroundStyle(.fg).lineLimit(1)
                }
            }
            if allowed {
                WorkButton(action, .primary, .small, action: press)
                    .disabled(!ready)
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityIdentifier("import")
            } else {
                Text("Viewers cannot import").type(.caption).foregroundStyle(.fgMuted).padding(.trailing, 14).frame(height: Size.smallButton)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 20)
        .padding([.trailing, .vertical], 6)
        .glass()
        // It floats, as the system's bars do, and grows as little as they do.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// As wide as the name in it; its ground shows when it is meant.
    private struct NameField: View {
        @Binding var text: String
        let prompt: String
        let submit: () async throws -> Void
        @State private var hovered = false
        @FocusState private var focused: Bool
        @Environment(Toasts.self) private var toasts

        var body: some View {
            Text(text.isEmpty ? prompt : text).type(.body, .medium).lineLimit(1).opacity(0).accessibilityHidden(true)
                .padding(.trailing, 3)
                .frame(minWidth: 28, alignment: .leading)
                .frame(maxWidth: 180, alignment: .leading)
                .fixedSize()
                .frame(maxWidth: 180, alignment: .leading)
                .overlay {
                    TextField("Project", text: $text, prompt: Text(prompt).foregroundStyle(.fgSubtle))
                        .textFieldStyle(.plain)
                        .type(.body, .medium)
                        .foregroundStyle(.fg)
                        .focused($focused)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .submitLabel(.go)
                        #endif
                        .onSubmit { Task { do { try await submit() } catch { toasts.fail(error) } } }
                }
                .padding(.horizontal, 8)
                .frame(height: Size.smallButton)
                .background { if hovered || focused { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(.surface2) } }
                .contentShape(.rect)
                .onTapGesture { focused = true }
                .onHover { hovered = $0 }
                .animation(.press, value: hovered || focused)
        }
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

/// The token that reads a Railway account, with the place to make one, and what becomes of it.
struct RailwayTokenField: View {
    @Binding var token: String
    let note: String
    var error: String?
    var focusesFirst = false
    var submit: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Railway token").type(.body, .medium).foregroundStyle(.fg)
                Spacer(minLength: 0)
                Link(destination: URL(string: "https://railway.com/account/tokens")!) {
                    Text("Create One").type(.body, .medium).underline(color: Ink.borderStrong.color()).foregroundStyle(.fg)
                }
            }
            Field("Railway token", text: $token, secure: true, wrong: error != nil, focusesFirst: focusesFirst, submit: submit)
            Text(error ?? note).type(.caption).foregroundStyle(error == nil ? .fgMuted : .danger).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        case "local": "Local"
        case "ready": "Waiting for certificate"
        case "proxied": "Behind Cloudflare proxy"
        case "elsewhere": (provider ?? "").isEmpty ? "Points elsewhere" : "Points to \(provider!)"
        case "missing": "No DNS record"
        case "error": "Check failed"
        default: "Checking…"
        }
    }
}

/// What of a dialog may be longer than a window: it scrolls between the title and the buttons. A sheet
/// of a phone scrolls as a whole.
struct DialogScroll<Content: View>: View {
    @ViewBuilder var content: Content
    #if os(macOS)
    @State private var height: CGFloat = 0
    #endif

    var body: some View {
        #if os(macOS)
        ScrollView { content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 } }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(height > 560 ? .automatic : .hidden)
            .frame(height: min(height, 560))
        #else
        content
        #endif
    }
}
