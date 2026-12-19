import SwiftUI

/// The repository's folders (GET /git/tree) for Root directory and Watch paths, as
/// pathSuggestions.ts turns them into choices: folders under the root first, then the rest.
struct MacRepoTree: Decodable, Sendable {
    struct Folder: Decodable, Sendable {
        let path: String
        let extensions: [String]?
    }
    let folders: [Folder]
    let truncated: Bool?

    /// Said under the choices when the server listed only part of a large repository.
    var note: String? { truncated == true ? "Only part of this repository was listed." : nil }

    static func clean(_ root: String) -> String {
        var r = root.trimmingCharacters(in: .whitespaces)
        if r.hasPrefix("./") { r.removeFirst(2) }
        return r.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func rootFirst(_ rootDir: String) -> [Folder] {
        let root = Self.clean(rootDir)
        let named = folders.filter { !$0.path.isEmpty }
        guard !root.isEmpty, root != "." else { return named }
        let inRoot: (String) -> Bool = { $0 == root || $0.hasPrefix(root + "/") }
        return named.filter { inRoot($0.path) } + named.filter { !inRoot($0.path) }
    }

    /// Root directory choices: each folder of the repository.
    func folderSuggestions(rootDir: String) -> [String] {
        rootFirst(rootDir).map { "/\($0.path)" }
    }

    /// Watch path choices: each folder, and each kind of file in it.
    func watchSuggestions(rootDir: String) -> [String] {
        rootFirst(rootDir).flatMap { f in ["/\(f.path)/**"] + (f.extensions ?? []).map { "/\(f.path)/**/*.\($0)" } }
    }

    /// The choices that contain what was typed, ignoring case and a leading slash; those where a
    /// folder name starts with it first ("we" puts /web before /templates/open-webui).
    static func filter(_ all: [String], typed: String, exclude: [String] = []) -> [String] {
        let q = typed.trimmingCharacters(in: .whitespaces).lowercased().trimmingPrefix(while: { $0 == "/" })
        let skip = Set(exclude)
        let hits = all.filter { !skip.contains($0) && (q.isEmpty || $0.lowercased().contains(q)) }
        guard !q.isEmpty else { return hits }
        let atSegment: (String) -> Bool = { ("/" + $0.lowercased().trimmingPrefix(while: { $0 == "/" })).contains("/" + q) }
        return hits.filter(atSegment) + hits.filter { !atSegment($0) }
    }
}

private extension String {
    func trimmingPrefix(while drop: (Character) -> Bool) -> String { String(self.drop(while: drop)) }
}

extension View {
    /// Reads the repository's folders once `want` is true (a field was focused), as the dashboard
    /// asks for the tree only when it is about to be offered.
    func macRepoTree(repo: String, branch: String, want: Bool, into tree: Binding<MacRepoTree?>) -> some View {
        modifier(MacRepoTreeLoad(repo: repo, branch: branch, want: want, tree: tree))
    }
}

private struct MacRepoTreeLoad: ViewModifier {
    let repo: String
    let branch: String
    let want: Bool
    @Binding var tree: MacRepoTree?
    @Environment(Session.self) private var session: Session?

    func body(content: Content) -> some View {
        content.task(id: want ? "\(repo)@\(branch)" : "") {
            guard want, let session, let workspace = session.workspace, !repo.isEmpty else { return }
            tree = try? await session.client.get("/git/tree", query: ["repo": repo, "branch": branch, "workspace": workspace.id.uuidString])
        }
    }
}

/// SuggestPopover: the choices under a field that keeps the keyboard; the highlighted one in the
/// text colour on a raised row, the rest muted.
struct MacSuggestList: View {
    let items: [String]
    let active: Int
    var note: String?
    let width: CGFloat
    let hover: (Int) -> Void
    let pick: (String) -> Void

    /// SHOWN in useSuggest.ts.
    nonisolated static let shown = 200

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(items.prefix(Self.shown).enumerated()), id: \.element) { i, item in
                        Text(item)
                            .ds(DS.Text.body, design: .mono, leading: .none)
                            .foregroundStyle(i == active ? DS.fg : DS.fgMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                            .background(i == active ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                            .contentShape(.rect)
                            .id(i)
                            .onHover { if $0 { hover(i) } }
                            .onTapGesture { pick(item) }
                            .accessibilityAddTraits(i == active ? [.isButton, .isSelected] : .isButton)
                    }
                    if let note {
                        Text(note).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.never)
            .onChange(of: active) { reader.scrollTo(active) }
        }
        .frame(width: max(width, 280))
        .frame(maxHeight: 360)
        .fixedSize(horizontal: false, vertical: true)
        .dsMaterial(radius: DS.Radius.card)
    }
}

/// What a field with choices under it shares (useSuggest.ts): arrows move, Return picks, Escape
/// closes, and a pick keeps the list closed until the field is typed in again.
struct MacSuggestModel {
    var dismissed = false
    var active = 0
    var picking = false

    func open(focused: Bool, count: Int) -> Bool { focused && !dismissed && count > 0 }

    mutating func move(_ by: Int, focused: Bool, count: Int) -> KeyPress.Result {
        guard count > 0, focused else { return .ignored }
        if dismissed {
            guard by > 0 else { return .ignored }
            dismissed = false
            return .handled
        }
        let n = min(count, MacSuggestList.shown)
        active = (min(active, n - 1) + by + n) % n
        return .handled
    }

    /// `changes`: whether the pick changes the field's text, so its own change is not taken as typing.
    mutating func picked(changes: Bool) {
        picking = changes
        dismissed = true
        active = 0
    }

    /// The field's text changed: typing opens the list again; a pick's own change does not.
    mutating func typed() {
        if picking { picking = false; return }
        dismissed = false
        active = 0
    }
}

/// RootDirField: one mono field, the repository's folders under it as it is typed.
struct MacPathField: View {
    let placeholder: String
    @Binding var text: String
    let suggestions: [String]?
    var note: String?
    let onFocus: () -> Void
    @FocusState private var focused: Bool
    @State private var suggest = MacSuggestModel()
    @State private var width: CGFloat = 0

    private var matches: [String] {
        let typed = "/" + MacRepoTree.clean(text)
        return MacRepoTree.filter(suggestions ?? [], typed: text).filter { $0 != typed }
    }

    private var open: Bool { suggest.open(focused: focused, count: matches.count) }

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(DS.fgSubtle))
            .textFieldStyle(.plain)
            .ds(DS.Text.body, design: .mono, leading: .none)
            .foregroundStyle(DS.fg)
            .focused($focused)
            .onSubmit { if open { pick(matches[min(suggest.active, matches.count - 1)]) } }
            .onKeyPress(.downArrow) { suggest.move(1, focused: focused, count: matches.count) }
            .onKeyPress(.upArrow) { open ? suggest.move(-1, focused: focused, count: matches.count) : .ignored }
            .onKeyPress(.escape) {
                guard open else { return .ignored }
                suggest.dismissed = true
                return .handled
            }
            .padding(.horizontal, 12)
            .frame(height: DS.Control.field)
            .contentShape(.rect)
            .onTapGesture { focused = true }
            .dsFieldChrome(focused: focused)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .anchorPreference(key: DSOverlayKey.self, value: .bounds) { anchor in
                guard open else { return [] }
                return [DSOverlayEntry(id: "path-folders", kind: .floating(side: .bottom, align: .start, offset: 6), anchor: anchor,
                                       content: AnyView(list), dismiss: {})]
            }
            .onChange(of: text) { suggest.typed() }
            .onChange(of: focused) { _, now in if now { onFocus() } }
            .task {
                // Added just now (empty): ready to type, as the dashboard focuses it.
                guard text.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(60))
                focused = true
            }
    }

    private var list: some View {
        MacSuggestList(items: matches, active: min(suggest.active, max(0, matches.count - 1)), note: note, width: width,
                       hover: { suggest.active = $0 }, pick: pick)
    }

    private func pick(_ item: String) {
        suggest.picked(changes: text != item)
        text = item
    }
}

/// TagList: the patterns as rows of one field, a hairline between them and Remove on the row the
/// pointer is over; the last row is where a new one is typed, with the repository's choices under
/// the whole list.
struct MacPatternList: View {
    @Binding var values: [String]
    let placeholder: String
    let suggestions: [String]?
    var note: String?
    var autofocus = false
    let onFocus: () -> Void
    @FocusState private var focused: Bool
    @State private var draft = ""
    @State private var suggest = MacSuggestModel()
    @State private var width: CGFloat = 0

    private var matches: [String] { MacRepoTree.filter(suggestions ?? [], typed: draft, exclude: values) }
    private var open: Bool { suggest.open(focused: focused, count: matches.count) }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                MacPatternRow(value: value) { values.removeAll { $0 == value } }
                DS.border.frame(height: 1)
            }
            TextField("", text: $draft, prompt: Text(placeholder).font(.system(size: DS.Text.body)).foregroundStyle(DS.fgSubtle))
                .textFieldStyle(.plain)
                .ds(DS.Text.body, design: .mono, leading: .none)
                .foregroundStyle(DS.fg)
                .focused($focused)
                .onSubmit {
                    if open { add(matches[min(suggest.active, matches.count - 1)]) } else { add(draft, picked: false) }
                }
                .onKeyPress(.downArrow) { suggest.move(1, focused: focused, count: matches.count) }
                .onKeyPress(.upArrow) { open ? suggest.move(-1, focused: focused, count: matches.count) : .ignored }
                .onKeyPress(.escape) {
                    guard open else { return .ignored }
                    suggest.dismissed = true
                    return .handled
                }
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .frame(height: 40)
                .contentShape(.rect)
                .onTapGesture { focused = true }
        }
        .dsFieldChrome(focused: focused, radius: DS.Radius.card)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .anchorPreference(key: DSOverlayKey.self, value: .bounds) { anchor in
            guard open else { return [] }
            return [DSOverlayEntry(id: "path-patterns", kind: .floating(side: .bottom, align: .start, offset: 6), anchor: anchor,
                                   content: AnyView(list), dismiss: {})]
        }
        .onChange(of: draft) { suggest.typed() }
        .onChange(of: focused) { _, now in if now { onFocus() } }
        .task {
            // Once the list is in the window: focus asked for as it appears does not take.
            guard autofocus else { return }
            try? await Task.sleep(for: .milliseconds(60))
            focused = true
        }
    }

    private var list: some View {
        MacSuggestList(items: matches, active: min(suggest.active, max(0, matches.count - 1)), note: note, width: width,
                       hover: { suggest.active = $0 }, pick: { add($0) })
    }

    /// A choice from the list closes it until the next keystroke; a pattern typed and entered
    /// leaves the choices open for the next one.
    private func add(_ raw: String, picked: Bool = true) {
        let v = raw.trimmingCharacters(in: .whitespaces)
        if picked { suggest.picked(changes: !draft.isEmpty) }
        if !v.isEmpty, !values.contains(v) { values.append(v) }
        draft = ""
    }
}

private struct MacPatternRow: View {
    let value: String
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Text(value).ds(DS.Text.body, design: .mono, leading: .none).foregroundStyle(DS.fg)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            DSIconButton(.x, label: "Remove \(value)", size: .sm, iconSize: 14, action: remove)
                .opacity(hovering ? 1 : 0)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(height: 40)
        .contentShape(.rect)
        .onContinuousHover { phase in
            if case .active = phase { hovering = true } else { hovering = false }
        }
    }
}
