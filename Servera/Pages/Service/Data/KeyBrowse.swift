import SwiftUI

// Browse, for Redis and Valkey: the keys, found by a part of their name, and what the open one holds.

extension DataScene {
    /// The key that shows: the one asked for, or on a laptop the last one, or the first.
    func key(wide: Bool) -> String? { open ?? (wide ? desk.last ?? desk.keys.first : nil) }
}

struct KeyControls: View {
    let scene: DataScene
    @State private var adding = false
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        let keys = scene.desk.keys
        if wide || !scene.pushed {
            Spacer(minLength: 0)
            if wide, let words = keys.words { Text(words).type(.caption).foregroundStyle(.fgMuted).monospacedDigit().fixedSize().padding(.horizontal, 8) }
            if wide { ReloadButton(busy: keys.busy) { Task { await keys.reload() } } }
            if scene.admin {
                Button("Add Key") { adding = true }.buttonStyle(.pill()).padding(.leading, 4)
                    .dialog(isPresented: $adding) {
                        AddKey(keys: keys) { name in
                            route.go { $0.section = DataPlace.browse.rawValue; $0.open = name }
                        }
                    }
            }
        }
    }
}

struct KeyBrowse: View {
    let scene: DataScene
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        @Bindable var keys = scene.desk.keys
        Group {
            if keys.keys == nil, let failure = keys.failure {
                PageError(failure, title: "The keys could not be read") { await keys.reload() }.frame(maxHeight: .infinity)
            } else if keys.keys != nil, keys.total == 0, !scene.pushed {
                EmptyState("No keys yet").frame(maxHeight: .infinity)
            } else {
                let open = scene.key(wide: wide)
                DataSplit(pushed: scene.pushed, width: 360) {
                    VStack(spacing: 0) {
                        FindField("Search keys", prompt: "Search, or user:*", text: $keys.typed) { Task { if let first = await keys.find() { show(first) } } }
                            .padding(.leading, 20).padding(.trailing, wide ? 12 : 20).padding(.bottom, 8)
                        KeyList(keys: keys, open: wide ? open : nil, edited: Set(scene.desk.edits.keys.map { String($0.split(separator: " ").last ?? "") }), choose: show)
                    }
                } content: {
                    if let open { KeyView(scene: scene, key: keys.key(open)).id(open) } else { Color.clear }
                }
            }
        }
        .task { if keys.keys == nil { await keys.reload() } }
    }

    private func show(_ key: String) {
        if wide { route.settle { $0.section = DataPlace.browse.rawValue; $0.open = key } } else { route.go { $0.section = DataPlace.browse.rawValue; $0.open = key } }
    }
}

/// The keys that were found, by name: what each is, and how long it stays. More are read near the end.
private struct KeyList: View {
    let keys: KeysDesk
    let open: String?
    /// The keys with changes that are not applied yet, by their bytes.
    let edited: Set<String>
    let choose: (String) -> Void
    @FocusState private var focused: Bool
    @Environment(\.isWide) private var wide

    var body: some View {
        if let all = keys.keys {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(all) { key in
                            let address = key.address
                            Button { choose(address); focused = true } label: { line(key) }
                                .buttonStyle(NameStyle(on: address == open))
                                .help(address)
                                .accessibilityAddTraits(address == open ? .isSelected : [])
                                .onAppear { if key.hex == all.last?.hex { Task { await keys.readOn() } } }
                        }
                        if keys.more { waiting(3).task { await keys.readOn() } } else if all.isEmpty {
                            Text("No key matches").type(.body).foregroundStyle(.fgMuted).padding(.horizontal, 14).padding(.vertical, 8)
                        }
                    }
                    .padding(.leading, wide ? 20 : 6)
                    .padding(.trailing, wide ? 12 : 6)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.immediately)
                #if os(iOS)
                .refreshable { await keys.reload() }
                #endif
                #if os(macOS)
                // The value follows the arrows.
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .onChange(of: open.map { keys.key($0).draft != nil } ?? false) { if $1 { focused = false } }
                .onMoveCommand { way in
                    guard way == .up || way == .down, let at = all.firstIndex(where: { $0.address == open }) else { return }
                    let next = at + (way == .up ? -1 : 1)
                    guard all.indices.contains(next) else { return }
                    choose(all[next].address)
                    reader.scrollTo(all[next].id)
                }
                #endif
            }
            .accessibilityLabel("Keys")
        } else {
            waiting(6).padding(.leading, wide ? 20 : 6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityElement().accessibilityLabel("Loading")
        }
    }

    private func waiting(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach([160, 112, 144, 176, 128, 160].prefix(n).indices, id: \.self) { i in
                Skeleton(width: [160, 112, 144, 176, 128, 160][i]).frame(height: wide ? 36 : 44).padding(.horizontal, 14)
            }
        }
    }

    private func line(_ key: DBRedisKey) -> some View {
        HStack(spacing: 12) {
            name(key).frame(maxWidth: .infinity, alignment: .leading)
            if edited.contains(key.hex) { Dot(.change, label: "Changed") }
            if let left = DBRedisKey.left(key.ttl) { Text(left).type(.micro).foregroundStyle(.fgSubtle).monospacedDigit().fixedSize() }
            Text(DBRedisKey.word(key.type)).type(.micro).foregroundStyle(.fgSubtle).fixedSize().frame(minWidth: 62, alignment: .trailing)
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(minHeight: wide ? 36 : 44)
    }

    /// A long name keeps its end when that is short: it is where user:1 and user:2 differ.
    @ViewBuilder
    private func name(_ key: DBRedisKey) -> some View {
        if let text = key.key.text {
            let cut = text.dropLast().lastIndex(of: ":").map(text.index(after:)) ?? text.startIndex
            let start = Text(verbatim: String(text[..<cut])).foregroundStyle(.fgMuted), end = Text(verbatim: String(text[cut...])).foregroundStyle(.fg)
            if text[cut...].count <= 14 {
                HStack(spacing: 0) { start.truncationMode(.tail); end.fixedSize() }.type(.caption, mono: true)
            } else { (start + end).type(.caption, mono: true).truncationMode(.tail) }
        } else { Text(key.key.words).type(.caption).italic().foregroundStyle(.fgSubtle) }
    }
}

/// One key: what it is in a line, and all it holds, each type in the shape it has.
private struct KeyView: View {
    let scene: DataScene
    let key: KeyDesk
    @State private var expiring = false
    @State private var deleting = false
    @State private var discarding = false
    @State private var saved = 0
    @State private var wrong: Refusal?
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.isWide) private var wide
    @Environment(\.foot) private var foot

    var body: some View {
        VStack(spacing: 0) {
            if key.detail == nil, key.gone {
                EmptyState("This key is gone").frame(maxHeight: .infinity)
            } else if key.detail == nil, let failure = key.failure {
                PageError(failure, title: "The key could not be read") { await key.load() }.frame(maxHeight: .infinity)
            } else {
                line
                if let wrong {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(wrong.text).foregroundStyle(.danger)
                        if let more = wrong.more { Text(more).foregroundStyle(.fgMuted) }
                    }
                    .type(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, wide ? 48 : 20).padding(.bottom, 8)
                }
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .task {
            scene.desk.last = key.address
            if key.draft == nil { await key.load() }
        }
        .dialog(isPresented: $expiring) { SetExpiry(keys: scene.desk.keys, key: key) }
        .confirm("Discard What You Wrote?", isPresented: $discarding, action: "Discard") { stop() }
        .confirm("Delete \(key.address)?", isPresented: $deleting, text: "Only a backup brings it back.", action: "Delete") {
            // The one after it opens, so that several can be deleted one after the other.
            let next = wide ? scene.desk.keys.beside(key.address) : nil
            try await scene.desk.keys.write("delete", key.hex)
            key.forget()
            toasts.show("\(key.address) deleted")
            route.settle { $0.open = next }
        }
    }

    private var name: some View {
        Text(verbatim: key.address).type(.body, .medium, mono: true).foregroundStyle(.fg).truncationMode(.middle).textSelection(.enabled)
    }

    @ViewBuilder
    private var facts: some View {
        if let detail = key.detail { Text(detail.facts).type(.caption).foregroundStyle(.fgMuted).lineLimit(size.isAccessibilitySize ? 4 : 1).fixedSize(horizontal: false, vertical: true).help(key.goes.map { "Expires \(Format.dateTime($0))" } ?? "") }
    }

    private var line: some View {
        HStack(spacing: 8) {
            if wide {
                // What it is goes under a name that needs the line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { name; facts }
                    VStack(alignment: .leading, spacing: 1) { name; facts }
                }
            } else { facts }
            Spacer(minLength: 0)
            if let detail = key.detail {
                if key.draft != nil {
                    Button("Cancel", action: stop).buttonStyle(.pill(.secondary, .small))
                    WorkButton("Save", .primary, .small) { await save() }.keyboardShortcut("s")
                } else {
                    Answered(text: "Saved", count: saved)
                    if let text = key.text, !detail.partial {
                        CopyButton(text, label: "Copy Value")
                        if scene.admin { Button("Edit") { key.draft = key.written }.buttonStyle(.pill(.secondary, .small)) }
                    }
                    if scene.admin, let part = key.shape?.part { Button("Add \(part)") { work.add() }.buttonStyle(.pill(.secondary, .small)) }
                    RowMenu {
                        Button("Copy Key") { Clipboard.copy(key.address); toasts.show("Key copied") }
                        if scene.admin {
                            Button("Set Expiry…") { expiring = true }
                            Divider()
                            Button("Delete…", role: .destructive) { deleting = true }
                        }
                    }
                    .padding(.trailing, 10)
                }
            }
        }
        .lineLimit(1)
        .padding(.leading, wide ? 48 : 20)
        .padding(.trailing, wide ? 20 : 12)
        .frame(minHeight: wide ? 40 : 60)
        .padding(.bottom, wide ? 4 : 0)
    }

    private func stop() {
        wrong = nil
        key.draft = nil
    }

    private func save() async {
        let changed = key.changed
        do {
            try await key.save()
            wrong = nil
            if changed { saved += 1 }
        } catch where dbCancelled(error) {} catch { wrong = Refusal(error.localizedDescription) }
    }

    @ViewBuilder
    private var content: some View {
        if let detail = key.detail {
            if key.draft != nil {
                CodeField(text: Binding { key.draft ?? "" } set: { key.draft = $0; wrong = nil }, kind: JSONText.parse(key.draft ?? "") == nil ? .plain : .shell, label: "Value", fills: true, focusesFirst: true, onKey: { press in
                    switch press {
                    case .run: Task { await save() }
                    case .leave: if key.changed { discarding = true } else { stop() }
                    case .enter: return false
                    }
                    return true
                })
                .padding(.leading, wide ? 48 : 20)
                .padding(.trailing, wide ? 20 : 12)
                .padding(.top, 8)
            } else if detail.type == "string" { string(detail) } else { collection }
        } else { SkeletonRows(5).padding(.horizontal, wide ? 48 : 20).padding(.top, 8) }
    }

    private func string(_ detail: DBRedisKeyDetail) -> some View {
        ScrollView {
            Group {
                if let value = detail.value, value.kind == "image", let data = value.base64.flatMap({ Data(base64Encoded: $0) }) {
                    VStack(alignment: .leading, spacing: 8) { PictureOf(data: data); word(value.words) }
                } else if let text = detail.value?.text {
                    if let json = JSONText.parse(text) { JSONTree(json).padding(.leading, json.entries?.isEmpty == false ? -18 : 0) }
                    else if text.isEmpty { word("empty") }
                    else { Text(verbatim: text).type(.body, mono: true).lineSpacing(5).foregroundStyle(.fg).textSelection(.enabled) }
                } else if let value = detail.value { word(value.words) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, wide ? 48 : 20)
            .padding(.trailing, 20)
            .padding(.vertical, 8)
            .padding(.bottom, 24)
        }
    }

    private func word(_ text: String) -> some View { Text(text).type(.caption).italic().foregroundStyle(.fgSubtle) }

    private var collection: some View {
        let _ = scene.desk.revision
        return DataGrid(work.content, handle: key.handle, foot: wide ? 88 : foot + 88)
            .overlay { if key.count == 0 { EmptyState("Nothing in it") } }
            .ignoresSafeArea(edges: .bottom)
            #if os(iOS)
            .sheet(item: wide ? .constant(nil) : Binding { key.reading.map(Reading.init) } set: { key.reading = $0?.index }) { _ in KeyDetail(key: key, admin: scene.admin).modifier(TallSheet(desk: scene.desk)) }
            #endif
    }

    private var work: KeyWork { KeyWork(key: key, admin: scene.admin, wide: wide, toasts: toasts) }
}

struct KeyOver: View {
    let scene: DataScene

    var body: some View {
        if let open = scene.key(wide: true) {
            let key = scene.desk.keys.key(open)
            ZStack { if key.reading != nil { KeyDetail(key: key, admin: scene.admin).background(.bg).transition(.opacity) } }.animation(.surface, value: key.reading == nil)
        }
    }
}

// MARK: - Dialogs

/// How long a key stays: a number and its unit, or for good.
private struct Expiry: View {
    @Binding var amount: String
    @Binding var unit: Int64
    var wrong = false
    static let units: [(value: Int64, label: String)] = [(0, "Never"), (1000, "Seconds"), (60_000, "Minutes"), (3_600_000, "Hours"), (86_400_000, "Days")]

    var body: some View {
        HStack(spacing: 8) {
            if unit > 0 {
                Field("Amount", text: Binding { amount } set: { amount = $0.filter(\.isNumber) }, wrong: wrong)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
            }
            PickerButton("Unit", selection: $unit, options: Self.units, asField: true)
        }
    }

    static func ms(_ amount: String, _ unit: Int64) -> Int64 { (Int64(amount) ?? 0) * unit }
    /// What it still wants, before it can be kept.
    static func wants(_ amount: String, _ unit: Int64) -> String? { unit > 0 && ms(amount, unit) == 0 ? "Enter a number" : nil }
}

private struct AddKey: View {
    let keys: KeysDesk
    let added: (String) -> Void
    @State private var name = ""
    @State private var type = "string"
    /// The value, field, member or score, by the names the parts of a collection have.
    @State private var first: [String: String] = [:]
    @State private var amount = "1"
    @State private var unit: Int64 = 0
    @State private var failure: String?
    /// Add was pressed: what is still missing says so at its place, the first of it only.
    @State private var asked = false
    @Environment(\.dismiss) private var dismiss

    private static let types = [("string", "String"), ("hash", "Hash"), ("list", "List"), ("set", "Set"), ("zset", "Sorted Set")]

    /// What a key of this type starts with, by the names of its columns.
    private var parts: [(name: String, label: String)] {
        switch type {
        case "hash": [("field", "Field"), ("value", "Value")]
        case "list": [("value", "Item")]
        case "set": [("member", "Member")]
        case "zset": [("member", "Member"), ("score", "Score")]
        default: [("value", "Value")]
        }
    }

    private var wants: (at: String, words: String)? {
        if name.isEmpty { return ("key", "Enter a key") }
        if let p = parts.first(where: { $0.name != "value" && first[$0.name, default: ""].isEmpty }) { return (p.name, "Enter a \(p.label.lowercased())") }
        return Expiry.wants(amount, unit).map { ("expiry", $0) }
    }

    var body: some View {
        let missing = asked ? wants : nil
        let says = { (at: String) in missing?.at == at ? missing?.words : nil }
        DialogFrame("Add Key") {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    FormField("Key", error: says("key")) { Field("Key", text: $name, mono: true, wrong: says("key") != nil, focusesFirst: true) }
                    FormField("Type") { PickerButton("Type", selection: $type, options: Self.types.map { ($0.0, $0.1) }, asField: true) }.frame(width: 132)
                }
                ForEach(parts, id: \.name) { part in
                    let text = Binding { first[part.name] ?? "" } set: { first[part.name] = $0 }
                    FormField(part.label, error: says(part.name)) {
                        if part.name == "value" { TextArea(part.label, text: text, mono: true, lines: (parts.count > 1 ? 3 : 4)...10) } else {
                            Field(part.label, text: text, mono: true, wrong: says(part.name) != nil)
                                #if os(iOS)
                                .keyboardType(part.name == "score" ? .numbersAndPunctuation : .default)
                                #endif
                        }
                    }
                }
                FormField("Expires after", error: says("expiry")) { Expiry(amount: $amount, unit: $unit, wrong: says("expiry") != nil) }
                if let failure { Trouble(failure) }
            }
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton()
            WorkButton("Add", .primary) {
                failure = nil
                asked = true
                guard wants == nil else { return }
                do { try await keys.create(name, type, first, ttl: Expiry.ms(amount, unit)) } catch { return failure = Refusal(error.localizedDescription).text }
                dismiss()
                added(name)
            }
            .keyboardShortcut(.defaultAction)
        }
    }
}

private struct SetExpiry: View {
    let keys: KeysDesk
    let key: KeyDesk
    @State private var amount: String
    @State private var unit: Int64
    @State private var failure: String?
    @State private var asked = false
    @Environment(\.dismiss) private var dismiss

    init(keys: KeysDesk, key: KeyDesk) {
        self.keys = keys
        self.key = key
        let ttl = key.detail?.ttl ?? -1
        let unit = ttl < 0 ? 3_600_000 : Expiry.units.reversed().first { $0.value > 0 && ttl >= $0.value }?.value ?? 1000
        _unit = State(initialValue: unit)
        _amount = State(initialValue: ttl < 0 ? "1" : "\(max(1, Int((Double(ttl) / Double(unit)).rounded())))")
    }

    var body: some View {
        DialogFrame("Set Expiry") {
            let wants = asked ? Expiry.wants(amount, unit) : nil
            VStack(alignment: .leading, spacing: 8) {
                Expiry(amount: $amount, unit: $unit, wrong: wants != nil)
                if let wants { Text(wants).type(.caption).foregroundStyle(.danger) }
            }
            if let failure { Trouble(failure).padding(.top, 16) }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton()
            WorkButton("Set", .primary) {
                failure = nil
                asked = true
                guard Expiry.wants(amount, unit) == nil else { return }
                do { try await keys.write("expire", key.hex, ttl: Expiry.ms(amount, unit)) } catch { return failure = Refusal(error.localizedDescription).text }
                await key.load()
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
    }
}
