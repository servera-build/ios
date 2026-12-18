import SwiftUI

/// What a value can reference, loaded once per tab: the candidates and the paths they know.
struct SvcReferenceSet {
    var refs: SvcReferences?
    var candidates: [SvcCandidate] = []
    var known: Set<String> = []

    init(refs: SvcReferences? = nil, selfID: UUID? = nil) {
        self.refs = refs
        if let refs {
            candidates = SvcRefs.candidates(refs, selfID: selfID)
            known = Set(candidates.map { $0.path.lowercased() })
        }
    }

    func service(_ id: UUID?) -> SvcReferences.Scope? { refs?.services.first { $0.id == id } }

    /// The service a reference's scope names, by name or slug.
    func service(named scope: String) -> SvcReferences.Scope? {
        refs?.services.first { $0.name == scope || $0.slug == scope }
    }
}

/// A value field that knows variable references: typing "$" (or the braces button) lists every
/// variable the value can use, matched as it is typed ("pgs" finds Postgres), and a tap inserts
/// it at the caret. Return saves; a pasted .env file with several lines adds them all.
struct SvcValueField: View {
    let placeholder: String
    @Binding var text: String
    let references: SvcReferenceSet
    var autofocus = false
    var onSubmit: () -> Void = {}
    var onPasteEnv: (([String: String]) -> Void)?
    @State private var selection: TextSelection?
    @State private var dismissed: Int?
    @State private var expanded = false
    @FocusState private var focused: Bool
    #if os(macOS)
    @State private var active = 0
    /// The reference just inserted: its list stays closed until the text is typed in again.
    @State private var pickedAt: Int?
    @State private var picking = false
    @State private var fieldWidth: CGFloat = 320
    #endif

    private static let shown = 15

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    private var iosBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 4) {
                TextField(placeholder, text: $text, selection: $selection, axis: .vertical)
                    .font(.ui.subheadline.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(Theme.fg)
                    .focused($focused)
                    .padding(.vertical, 12)
                    .accessibilityIdentifier("variable-value")
                if references.refs != nil {
                    Button(action: startReference) {
                        Image(systemName: "curlybraces")
                            .font(.ui.footnote.weight(.medium))
                            .foregroundStyle(Theme.fgMuted)
                            .frame(width: 32, height: 40)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reference a variable")
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(minHeight: 44)
            .background(Theme.field, in: .rect(cornerRadius: Theme.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(focused ? Theme.fgSubtle : Theme.border, lineWidth: 1))
            if let typing, !matches.isEmpty, focused, dismissed != offset(typing.start) {
                suggestions(typing)
            }
        }
        .onChange(of: text) { old, new in received(old: old, new: new) }
        .task {
            // Once the field is in the window: focus asked for as it appears does not take.
            guard autofocus else { return }
            try? await Task.sleep(for: .milliseconds(60))
            focused = true
        }
    }

    #if os(macOS)
    /// The dashboard's ReferenceInput: one 36-point line with the braces button inside its right
    /// edge; the matches float under it, arrow keys move, Return or Tab inserts, Escape closes.
    private var macBody: some View {
        HStack(spacing: 4) {
            TextField("", text: $text, selection: $selection, prompt: Text(placeholder).foregroundStyle(DS.fgSubtle))
                .textFieldStyle(.plain)
                .ds(DS.Text.body, design: .mono, leading: .none)
                .foregroundStyle(DS.fg)
                .focused($focused)
                // The references marked behind the text, as the dashboard's field marks them: the
                // same mono text, clear, with a tint behind each ${{…}}.
                .background(alignment: .leading) {
                    Text(highlights).ds(DS.Text.body, design: .mono, leading: .none).lineLimit(1).fixedSize()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .onSubmit { if !insertActive() { onSubmit() } }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.tab) { insertActive() ? .handled : .ignored }
                .onKeyPress(.escape) {
                    guard listOpen, let typing else { return .ignored }
                    dismissed = offset(typing.start)
                    return .handled
                }
                .accessibilityIdentifier("variable-value")
            if references.refs != nil {
                DSIconButton(.braces, label: "Reference a variable", size: .sm, iconSize: 14, action: startReference)
                    .accessibilityIdentifier("reference-variable")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, references.refs != nil ? 4 : 12)
        .frame(height: DS.Control.field)
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .dsFieldChrome(focused: focused)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { fieldWidth = $0 }
        .anchorPreference(key: DSOverlayKey.self, value: .bounds) { anchor in
            guard listOpen, let typing else { return [] }
            return [DSOverlayEntry(id: "references-\(offset(typing.start))", kind: .floating(side: .bottom, align: .start, offset: 6),
                                   anchor: anchor, content: AnyView(macList), dismiss: {})]
        }
        .onChange(of: text) { old, new in
            active = 0
            if picking { picking = false } else { pickedAt = nil }
            received(old: old, new: new)
        }
        .task {
            // Once the field is in the window: focus asked for as it appears does not take.
            guard autofocus else { return }
            try? await Task.sleep(for: .milliseconds(60))
            focused = true
        }
    }

    private var highlights: AttributedString {
        var out = AttributedString()
        for part in SvcRefs.split(text, known: references.refs == nil ? nil : references.known) {
            var piece = AttributedString(part.text)
            piece.foregroundColor = .clear
            if part.ref { piece.backgroundColor = part.known ? DS.fg.opacity(0.12) : DS.warning.opacity(0.22) }
            out += piece
        }
        return out
    }

    private var listOpen: Bool {
        guard focused, let typing, !matches.isEmpty else { return false }
        return dismissed != offset(typing.start) && pickedAt != offset(typing.start)
    }

    private var shownMatches: [SvcMatch] { expanded ? matches : Array(matches.prefix(Self.shown)) }

    private func move(_ by: Int) -> KeyPress.Result {
        guard listOpen else { return .ignored }
        let n = shownMatches.count
        active = (min(active, n - 1) + by + n) % n
        return .handled
    }

    /// Inserts the highlighted match when the list is open; false when there is none.
    private func insertActive() -> Bool {
        guard listOpen else { return false }
        let list = shownMatches
        pick(list[min(active, list.count - 1)].candidate)
        return true
    }

    private var macList: some View {
        let list = shownMatches
        let current = min(active, max(0, list.count - 1))
        return ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.candidate) { i, match in
                        SvcCandidateRow(match: match, references: references, active: i == current)
                            .id(i)
                            .onHover { if $0 { active = i } }
                            .onTapGesture { pick(match.candidate) }
                    }
                    if !expanded, matches.count > Self.shown {
                        Button { expanded = true } label: {
                            HStack(spacing: 10) {
                                DSIcon(.ellipsis, size: 16)
                                Text("Show \(matches.count - Self.shown) More").ds(DS.Text.body, leading: .none)
                            }
                            .foregroundStyle(DS.fgMuted)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.never)
            .onChange(of: current) { reader.scrollTo(current) }
        }
        .frame(width: max(fieldWidth, 320))
        .frame(maxHeight: 420)
        .fixedSize(horizontal: false, vertical: true)
        .dsMaterial(radius: DS.Radius.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Variables to reference")
    }
    #endif

    private var caret: String.Index? {
        guard case .selection(let range)? = selection?.indices else { return nil }
        // A selection from before the text changed may point past its end.
        let at = min(range.upperBound, text.endIndex)
        return String.Index(utf16Offset: at.utf16Offset(in: text), in: text)
    }

    private var typing: (start: String.Index, query: String)? {
        caret.flatMap { SvcRefs.atCaret(text, caret: $0) }
    }

    private var matches: [SvcMatch] {
        guard let typing else { return [] }
        return SvcRefs.rank(typing.query, references.candidates)
    }

    private func offset(_ index: String.Index) -> Int { index.utf16Offset(in: text) }

    private func suggestions(_ typing: (start: String.Index, query: String)) -> some View {
        let list = expanded ? matches : Array(matches.prefix(Self.shown))
        return CardList {
            ForEach(list, id: \.candidate) { match in
                Button { pick(match.candidate) } label: { SvcCandidateRow(match: match, references: references) }
                    .buttonStyle(.plain)
            }
            if !expanded, matches.count > Self.shown {
                Button { expanded = true } label: {
                    Label("Show \(matches.count - Self.shown) More", systemImage: "ellipsis")
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityLabel("Variables to reference")
    }

    /// Starts a reference at the caret ("${{"), as typing "$" does, and opens the list.
    private func startReference() {
        let at = caret ?? text.endIndex
        var start = at
        var end = at
        if case .selection(let range)? = selection?.indices, range.upperBound <= text.endIndex {
            start = String.Index(utf16Offset: range.lowerBound.utf16Offset(in: text), in: text)
            end = at
        }
        let head = String(text[..<start]) + "${{"
        text = head + String(text[end...])
        selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: head.count))
        dismissed = nil
        focused = true
    }

    private func pick(_ candidate: SvcCandidate) {
        guard let typing, let caret else { return }
        let r = SvcRefs.insert(text, start: typing.start, caret: caret, path: candidate.path)
        #if os(macOS)
        picking = r.text != text
        #endif
        text = r.text
        let at = text.index(text.startIndex, offsetBy: min(r.caret, text.count))
        selection = TextSelection(insertionPoint: at)
        expanded = false
        #if os(macOS)
        // The inserted reference is done: its list closes, and the caret goes after it. The field
        // editor keeps its own selection, so it is set there too, once the new text has reached
        // it; the binding alone left the reference's head selected.
        pickedAt = offset(typing.start)
        focused = true
        let caretOffset = at.utf16Offset(in: text)
        DispatchQueue.main.async {
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.string == text {
                editor.setSelectedRange(NSRange(location: caretOffset, length: 0))
            }
        }
        #endif
    }

    /// A Return saves the field; a pasted .env file of several variables adds them all instead.
    private func received(old: String, new: String) {
        guard new.contains("\n") else { return }
        if let onPasteEnv, new.contains("=") {
            let parsed = SvcDotenv.parse(new)
            if parsed.values.count >= 2 {
                text = old
                onPasteEnv(parsed.values)
                return
            }
        }
        text = new.replacingOccurrences(of: "\n", with: "")
        if new.hasSuffix("\n") { onSubmit() }
    }
}

/// One variable to reference: its mark (the service's, shared, provided or own) and its path,
/// with the characters the query matched underlined.
struct SvcCandidateRow: View {
    let match: SvcMatch
    let references: SvcReferenceSet
    var active = false

    var body: some View {
        #if os(macOS)
        HStack(spacing: 10) {
            SvcCandidateIcon(candidate: match.candidate, references: references)
            Text(path)
                .ds(DS.Text.caption, design: .mono, leading: .none)
                .foregroundStyle(active ? DS.fg : DS.fgMuted)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(active ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control))
        .contentShape(.rect)
        #else
        HStack(spacing: 10) {
            SvcCandidateIcon(candidate: match.candidate, references: references)
            Text(path)
                .font(.ui.footnote.monospaced())
                .foregroundStyle(Theme.fgMuted)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 40)
        .contentShape(.rect)
        #endif
    }

    private var path: AttributedString {
        var out = AttributedString("${{")
        let hits = Set(match.hits)
        for (i, ch) in match.candidate.path.enumerated() {
            var piece = AttributedString(String(ch))
            if hits.contains(i) {
                #if os(macOS)
                piece.foregroundColor = DS.fg
                piece.underlineStyle = .single
                piece.underlineColor = NSColor(DS.fgSubtle)
                #else
                piece.foregroundColor = Theme.fg
                piece.underlineStyle = .single
                #endif
            }
            out += piece
        }
        out += AttributedString("}}")
        return out
    }
}

/// A candidate's mark: the service it belongs to, a globe for shared, a spark for Servera's own.
struct SvcCandidateIcon: View {
    let candidate: SvcCandidate
    let references: SvcReferenceSet

    var body: some View {
        Group {
            if let svc = references.service(candidate.serviceID) {
                ServiceIcon(kind: svc.kind, template: svc.template, icon: svc.icon, sourceType: svc.sourceType, repo: svc.repo, image: nil, size: 18)
            } else {
                #if os(macOS)
                DSIcon(candidate.kind == .shared ? .globe : candidate.kind == .provided ? .sparkles : .braces,
                       size: candidate.kind == .provided ? 14 : 16)
                    .foregroundStyle(DS.fgMuted)
                #else
                Image(systemName: candidate.kind == .shared ? "globe" : candidate.kind == .provided ? "sparkles" : "curlybraces")
                    .font(.ui.footnote)
                    .foregroundStyle(Theme.fgMuted)
                #endif
            }
        }
        .frame(width: 20, height: 20)
    }
}

/// Every variable a value can reference, in a sheet: searched, grouped by where it comes from;
/// a tap inserts it.
struct SvcReferencePicker: View {
    let references: SvcReferenceSet
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.items, id: \.candidate) { match in
                            Button {
                                pick(match.candidate.path)
                                dismiss()
                            } label: {
                                SvcCandidateRow(match: match, references: references)
                            }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Theme.surface2.opacity(0.5))
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .overlay {
                if groups.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a variable")
            .textInputAutocapitalization(.never)
            .navigationTitle("Reference a Variable")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var groups: [(title: String, items: [SvcMatch])] {
        let ranked = SvcRefs.rank(query, references.candidates)
        if !query.isEmpty { return ranked.isEmpty ? [] : [("Matches", ranked)] }
        var out: [(String, [SvcMatch])] = []
        let own = ranked.filter { $0.candidate.kind == .own }
        if !own.isEmpty { out.append(("This service", own)) }
        let shared = ranked.filter { $0.candidate.kind == .shared }
        if !shared.isEmpty { out.append(("Shared", shared)) }
        for svc in references.refs?.services ?? [] {
            let items = ranked.filter { $0.candidate.serviceID == svc.id }
            if !items.isEmpty { out.append((svc.name, items)) }
        }
        let provided = ranked.filter { $0.candidate.kind == .provided }
        if !provided.isEmpty { out.append(("Provided by Servera", provided)) }
        return out
    }
}
