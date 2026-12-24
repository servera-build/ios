import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct RowEditing {
    let can: (Int) -> Bool
    let set: (Int, String?) -> Void
    /// Puts back what the database holds, or leaves a new row's value to it.
    let reset: (Int) -> Void
    let nullable: (Int) -> Bool
    let choices: (Int) -> [String]?
}

/// A row, read whole: every value in full, one under the other, and changed where it stands. Over the
/// place on a laptop, a sheet on a phone.
struct RowPage: View {
    /// The full values of a row whose long ones were shortened.
    enum Whole { case none, reading, failed, cells([String?]) }

    let context: String
    let title: String
    let columns: [GridColumn]
    /// Nil while it is on its way.
    let row: DataRow?
    var whole = Whole.none
    /// To the row before (-1) or after (1), where there is one.
    let step: (Int) -> (() -> Void)?
    var menu: [MenuEntry] = []
    var edit: RowEditing?
    /// The row a value stands for in another table, and how to go there.
    var refers: ((Int, String) -> (label: String, open: () -> Void)?)?
    let close: () -> Void
    @Environment(\.isWide) private var wide
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if wide {
                OverLine(context: context, title: title, back: close) { controls }
            } else {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).type(.subtitle, .semibold).foregroundStyle(.fg).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                        Text(context).type(.caption).foregroundStyle(.fgMuted).lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    controls
                    IconButton(.x, "Close", size: 20, action: close)
                }
                .padding(.leading, 20)
                .padding(.trailing, 8)
                .padding(.top, 20)
                .padding(.bottom, 8)
            }
            ScrollView {
                Group {
                    if let row, !reading {
                        Pane {
                            ForEach(columns.indices, id: \.self) { col in field(row, col) }
                        }
                    } else {
                        SkeletonRows(min(columns.count, 12))
                    }
                }
                .frame(maxWidth: 880)
                .padding(.horizontal, wide ? 32 : 20)
                .padding(.top, wide ? 8 : 4)
                .padding(.bottom, 96)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .id(title)
        }
        #if os(macOS)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.upArrow) { go(-1) }
        .onKeyPress(.downArrow) { go(1) }
        .onKeyPress(.escape) { close(); return .handled }
        #endif
    }

    private func go(_ by: Int) -> KeyPress.Result {
        guard let go = step(by) else { return .ignored }
        go()
        return .handled
    }

    private var reading: Bool { if case .reading = whole { true } else { false } }

    private var controls: some View {
        HStack(spacing: 0) {
            IconButton(.chevronUp, "Previous Row") { step(-1)?() }.disabled(step(-1) == nil)
            IconButton(.chevronDown, "Next Row") { step(1)?() }.disabled(step(1) == nil)
            if !menu.isEmpty { RowMenu { MenuEntries(entries: menu) }.padding(.trailing, wide ? 0 : 8) }
        }
    }

    private func field(_ row: DataRow, _ col: Int) -> some View {
        let changed = row.changed.contains(col) || (row.state == .new && row.cells[col] != .none)
        var value = row.cells[col], cut = row.cut.contains(col)
        if cut, case .cells(let cells) = whole { value = GridValue(cells[col]); cut = false }
        // A new row on a phone is there to be written.
        let first = !wide && row.state == .new && row.cells.allSatisfy { $0 == .none } ? row.blank.firstIndex(of: "required") ?? columns.indices.first { edit?.can($0) == true } : nil
        return RowField(column: columns[col], value: value, blank: row.blank.indices.contains(col) ? row.blank[col] : nil, cut: cut, changed: changed, gone: row.state == .removed,
                        edit: row.state != .removed && !cut && edit?.can(col) == true ? edit : nil, col: col, starts: first == col, refers: value.written.flatMap { $0.isEmpty ? nil : refers?(col, $0) })
            .id("\(row.id) \(col)")
    }
}

private struct RowField: View {
    let column: GridColumn
    let value: GridValue
    let blank: String?
    let cut: Bool
    let changed: Bool
    let gone: Bool
    let edit: RowEditing?
    let col: Int
    let starts: Bool
    let refers: (label: String, open: () -> Void)?
    @State private var editing = false
    @State private var draft = ""
    @State private var start = ""
    @State private var hovered = false
    @State private var saving: SavedFile?
    @Environment(\.isWide) private var wide

    private var binary: BinaryValue? { column.kind == .binary ? value.written.flatMap { BinaryValue($0, cut: cut) } : nil }
    private var choices: [String]? { edit?.choices(col) }
    /// A value of several lines keeps ↩ for its lines.
    private var lines: Bool { column.kind == .json || start.contains("\n") }
    /// Beside its name, the first line of a value stands on the name's.
    private var above: CGFloat { wide ? (Size.target - 16) / 2 + (Size.target > 40 ? 1 : 0) : 6 }

    var body: some View {
        Group {
            if wide {
                HStack(alignment: .top, spacing: 24) {
                    name.frame(width: 240, height: Size.target, alignment: .leading)
                    HStack(alignment: .top, spacing: 4) {
                        content
                        actions.opacity(hovered || Size.target > 40 ? 1 : 0)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) { name; Spacer(minLength: 8); actions }.frame(minHeight: 36)
                    content
                }
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .padding(.vertical, wide ? (Size.row - Size.target) / 2 : 10)
        .frame(minHeight: Size.row)
        .contentShape(.rect)
        .onHover { hovered = $0 }
        .onAppear { if starts, choices == nil { begin() } }
        // The page closed, or went to the next row, in the middle of it.
        .onDisappear { end(keep: true) }
        .fileExporter(isPresented: Binding { saving != nil } set: { if !$0 { saving = nil } }, document: saving, contentType: .data, defaultFilename: saving?.name) { _ in }
    }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(column.name).type(.body, .medium).foregroundStyle(.fg).truncationMode(.middle)
            if let type = column.type { Text(type).type(.caption).foregroundStyle(.fgSubtle) }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private var content: some View {
        if editing {
            CodeField(text: $draft, kind: column.kind == .json ? .code(.json) : .plain, label: column.name, small: true, heights: 20...420, focusesFirst: true, onLeave: { end(keep: true) }, onKey: { key in
                switch key {
                case .leave: end(keep: false)
                case .run: end(keep: true)
                case .enter: if lines { return false }; end(keep: true)
                case .tab: return false
                }
                return true
            })
            .padding(.horizontal, 12)
            .padding(.top, above)
            .padding(.bottom, wide ? above - 4 : 6)
            .background(.bg, in: .rect(cornerRadius: Corner.xs, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Corner.xs, style: .continuous).strokeBorder(.change, lineWidth: 1.5) }
            .padding(.leading, -12)
        } else if let choices, let edit {
            Menu {
                ForEach(choices, id: \.self) { choice in
                    Button { edit.set(col, choice) } label: { if value == .text(choice) { Label(choice, systemImage: "checkmark") } else { Text(choice.isEmpty ? "empty" : choice) } }
                }
                if edit.nullable(col) { Divider(); Button("NULL") { edit.set(col, nil) } }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    shown
                    Icon(.chevronDown, size: 14).foregroundStyle(.fgSubtle).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                }
                .contentShape(.rect)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(column.name)
        } else if edit != nil, binary == nil {
            shown
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture(perform: begin)
                #if os(macOS)
                .onHover { if $0 { NSCursor.iBeam.push() } else { NSCursor.pop() } }
                #endif
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Changes the value")
                .accessibilityAction { begin() }
        } else {
            shown.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The value whole: JSON as a tree, a picture as one, other bytes in words.
    @ViewBuilder
    private var shown: some View {
        Group {
            if let binary {
                VStack(alignment: .leading, spacing: 8) {
                    if binary.image, !cut, let text = value.written { ValuePicture(value: text) }
                    word(binary.text)
                }
            } else {
                switch value {
                case .none: word(blank ?? "")
                case .null: word("NULL")
                case .text(""): word("empty")
                case .text(let text):
                    if !changed, !gone, !cut, let json = JSONText.parse(text) {
                        JSONTree(json, expand: text.count < 1500 ? .all : .auto).padding(.leading, json.entries?.isEmpty == false ? -18 : 0)
                    } else {
                        (Text(verbatim: text) + Text(verbatim: cut ? " …" : "").foregroundStyle(.fgSubtle))
                            .type(.caption, mono: true).lineSpacing(4).foregroundStyle(changed || gone ? .change : .fg).strikethrough(gone)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.top, above)
        .padding(.bottom, 6)
        .frame(minHeight: 32, alignment: .topLeading)
    }

    private func word(_ text: String) -> some View { Text(text).type(.caption).italic().foregroundStyle(changed || gone ? .change : .fgSubtle).strikethrough(gone) }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 0) {
            if let edit, value != .null, !changed, edit.nullable(col) {
                Button("Set NULL") { finish(nil) }.buttonStyle(.pill(.ghost, .small))
            }
            if changed, let edit { small(.undo2, "Put Back") { end(keep: false); edit.reset(col) } }
            if let binary, !cut, let text = value.written {
                small(.download, "Download") { saving = SavedFile(data: BinaryValue.bytes(text), name: "\(column.name).\(binary.ending)") }
            }
            if let text = value.written, !text.isEmpty, !cut, binary == nil { CopyButton(text) }
            if let refers { small(.arrowUpRight, refers.label, action: refers.open) }
        }
        .frame(minHeight: 32)
    }

    private func small(_ icon: Icons, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(icon, size: 16).foregroundStyle(.fgMuted).frame(width: Size.target, height: Size.target) }
            .buttonStyle(QuietRound()).accessibilityLabel(label).help(label)
    }

    // MARK: Changing

    private func begin() {
        let text = value.written ?? ""
        start = column.kind == .json ? JSONText.pretty(text) ?? text : text
        draft = start
        editing = true
    }

    private func end(keep: Bool) {
        guard editing else { return }
        editing = false
        guard keep, draft != start else { return }
        let was = value.written ?? ""
        if column.kind == .json, !was.isEmpty, JSONText.same(was, draft) { return }
        finish(draft.isEmpty && column.kind != .text && edit?.nullable(col) == true ? nil : JSONText.rewrite(was: was, typed: draft))
    }

    private func finish(_ next: String?) {
        editing = false
        edit?.set(col, next)
    }
}

/// A picture that a column holds.
private struct ValuePicture: View {
    let value: String
    @State private var data: Data?

    var body: some View {
        ZStack { if let data { PictureOf(data: data) } }
            .task(id: value) {
                let text = value
                data = await Task.detached { BinaryValue.bytes(text) }.value
            }
    }
}

/// A picture as large as it is, up to a limit.
struct PictureOf: View {
    let data: Data

    var body: some View {
        #if os(macOS)
        if let image = NSImage(data: data) { shown(Image(nsImage: image), image.size) }
        #else
        if let image = UIImage(data: data) { shown(Image(uiImage: image), image.size) }
        #endif
    }

    private func shown(_ image: Image, _ size: CGSize) -> some View {
        image.resizable().scaledToFit().frame(maxWidth: min(size.width, 480), maxHeight: min(size.height, 320), alignment: .leading)
            .clipShape(.rect(cornerRadius: Corner.control, style: .continuous))
    }
}

/// A file made here, for the system's own way to save it.
struct SavedFile: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let data: Data
    let name: String

    init(data: Data, name: String) {
        self.data = data
        self.name = name
    }
    init(configuration: ReadConfiguration) throws { self.init(data: configuration.file.regularFileContents ?? Data(), name: "") }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
