import SwiftUI

/// The search over the lines. It searches as one types, once the last word can be read; with a
/// vocabulary it suggests tags, fields and their values. `/` leads to it from anywhere in the window.
struct LogSearchField: View {
    let value: String
    var vocabulary: LogQuery.Vocabulary?
    /// The answer is taking a moment.
    var busy = false
    let search: (String) -> Void

    struct Writing: PreferenceKey {
        static let defaultValue = false
        static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
    }

    @State private var text = ""
    @State private var open = false
    @State private var active: Int?
    @State private var slow = false
    @FocusState private var focused: Bool
    #if os(macOS)
    @State private var shown = Date.now
    @State private var asked = false
    #endif

    /// How long after the last key a search runs by itself.
    private static let pause = Duration.milliseconds(350)

    private var offers: [LogQuery.Suggestion] { open && focused ? vocabulary.map { LogQuery.suggestions(text, $0) } ?? [] : [] }

    /// The offer that Return takes: while a tag is written the first is meant; a plain word means itself.
    private func meant(_ offers: [LogQuery.Suggestion]) -> Int? {
        guard !offers.isEmpty else { return nil }
        if let active { return min(active, offers.count - 1) }
        let word = LogQuery.lastWord(text)
        return word.hasPrefix("@") || word.hasPrefix("-@") ? 0 : nil
    }

    var body: some View {
        let offers = offers
        let meant = meant(offers)
        HStack(spacing: 10) {
            ZStack {
                if busy && slow { Spinner(size: 14) } else { Icon(.search, size: 16) }
            }
            .foregroundStyle(.fgSubtle)
            .frame(width: 16, height: 16)
            TextField("", text: $text, prompt: Text("Search").font(.step(.body)).foregroundStyle(.fgSubtle))
                .textFieldStyle(.plain)
                .type(.caption, mono: true)
                .foregroundStyle(.fg)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                #endif
                .focused($focused)
                .onSubmit { if let meant { take(offers[meant]) } else { open = false; run(text) } }
                .onKeyPress(.downArrow) { move(1, offers, meant) }
                .onKeyPress(.upArrow) { move(-1, offers, meant) }
                .onKeyPress(.tab) {
                    guard let meant else { return .ignored }
                    take(offers[meant])
                    return .handled
                }
                .onKeyPress(.escape) { leave(offers) }
                #if os(macOS)
                .onExitCommand { _ = leave(self.offers) }
                #endif
                .accessibilityLabel("Search")
                .accessibilityIdentifier("logs-search")
            if !text.isEmpty {
                Button { text = ""; run("") } label: {
                    Icon(.x, size: 16).foregroundStyle(.fgMuted).frame(width: 28, height: 28)
                }
                .buttonStyle(QuietRound())
                .accessibilityLabel("Clear Search")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(height: 36)
        .background { Capsule().fill(focused ? .bg : .field) }
        .overlay { if focused { Capsule().strokeBorder(.fg, lineWidth: 1.5) } }
        .animation(.press, value: focused)
        .contentShape(.capsule)
        .onTapGesture { focused = true; open = true }
        .overlay(alignment: .topLeading) {
            if !offers.isEmpty {
                list(offers, meant).offset(y: 44).transition(.opacity)
            }
        }
        .frame(maxWidth: 560)
        .preference(key: Writing.self, value: focused)
        #if os(macOS)
        .macKey(character: "/") { asked = true; focused = true }
        #endif
        .onChange(of: focused) {
            #if os(macOS)
            // A window that opens gives its first field the keys. Nobody asked to search yet.
            if focused, !asked, shown.timeIntervalSinceNow > -5, ![.leftMouseDown, .leftMouseUp, .keyDown].contains(NSApp.currentEvent?.type) { focused = false; return }
            asked = false
            #endif
            open = focused
            active = nil
        }
        // A search set elsewhere, by a line's field or a link, is written here.
        .onChange(of: value, initial: true) { if text.trimmingCharacters(in: .whitespaces) != value { text = value } }
        .onChange(of: text) { before, now in
            // What a phone's keyboard makes of a quote.
            let plain = now.replacing("“", with: "\"").replacing("”", with: "\"")
            if plain != now { text = plain; return }
            guard focused, before != now else { return }
            open = true
            active = nil
        }
        .task(id: text) {
            guard text.trimmingCharacters(in: .whitespaces) != value, LogQuery.readable(text, vocabulary) else { return }
            try? await Task.sleep(for: Self.pause)
            if !Task.isCancelled { run(text) }
        }
        .task(id: busy) {
            slow = false
            guard busy else { return }
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { slow = true }
        }
    }

    private func list(_ offers: [LogQuery.Suggestion], _ meant: Int?) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(offers.enumerated()), id: \.element.id) { i, offer in
                        Button { take(offer) } label: {
                            Text(offer.text).type(.caption, mono: true).foregroundStyle(.fg).lineLimit(1).truncationMode(.middle)
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: Size.target > 40 ? 40 : 34)
                                .background { if i == meant { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.surface3) } }
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .onHover { if $0 { active = i } }
                        .accessibilityAddTraits(i == meant ? .isSelected : [])
                        .id(offer.id)
                    }
                }
                .padding(6)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: active) { if let active, offers.indices.contains(active) { reader.scrollTo(offers[active].id) } }
        }
        .frame(width: 288)
        .frame(height: min(320, CGFloat(offers.count) * (Size.target > 40 ? 40 : 34) + 12))
        // On a phone what scrolls goes on under the keyboard, past its own frame.
        .clipShape(.rect(cornerRadius: Corner.menu, style: .continuous))
        .background { RoundedRectangle(cornerRadius: Corner.menu, style: .continuous).fill(.surface).depth(.float, radius: Corner.menu) }
        .onOver()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestions")
    }

    private func move(_ by: Int, _ offers: [LogQuery.Suggestion], _ meant: Int?) -> KeyPress.Result {
        guard !offers.isEmpty else { return .ignored }
        active = meant.map { ($0 + by + offers.count) % offers.count } ?? (by > 0 ? 0 : offers.count - 1)
        return .handled
    }

    /// One step at a time: the offers, the search, the field.
    private func leave(_ offers: [LogQuery.Suggestion]) -> KeyPress.Result {
        if !offers.isEmpty { open = false } else if !text.isEmpty { text = ""; run("") } else { focused = false }
        return .handled
    }

    private func take(_ s: LogQuery.Suggestion) {
        text = LogQuery.taken(text, s)
        active = nil
        focused = true
        guard s.whole else { return }
        run(text)
        // After the change of the text, which opens them.
        Task { open = false }
    }

    private func run(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespaces)
        if q != value { search(q) }
    }
}
