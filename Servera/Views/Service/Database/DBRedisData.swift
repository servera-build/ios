import SwiftUI

/// A Redis value in one line: its text, or what kind of bytes it holds.
struct DBRedisValueText: View {
    let value: DBRedisValue

    var body: some View {
        if value.kind == "text" {
            Text(value.text ?? "").font(.ui.caption.monospaced())
        } else {
            Text("\(value.mime.map { "\($0.replacingOccurrences(of: "image/", with: "").uppercased()) \(value.kind == "image" ? "image" : "data")" } ?? "Binary") · \(DBFormat.bytes(Int64(value.bytes)))")
                .font(.ui.caption2)
                .italic()
                .foregroundStyle(Theme.fgSubtle)
        }
    }
}

enum DBRedisWords {
    static func items(_ type: String, _ n: Int64) -> String {
        let word = type == "hash" ? "field" : type == "stream" ? "entry" : type == "zset" ? "member" : "item"
        return "\(DBFormat.count(n)) \(n == 1 ? word : word == "entry" ? "entries" : "\(word)s")"
    }

    static func tone(_ type: String) -> Color {
        switch type {
        case "hash": Theme.change
        case "list": Theme.success
        case "set", "zset": Theme.warning
        case "stream": Theme.danger
        default: Theme.fgMuted
        }
    }

    static func hex(_ s: String) -> String { s.utf8.map { String(format: "%02x", $0) }.joined() }
}

/// What the key sheet is open for.
private enum DBKeyTarget: Identifiable {
    case key(DBRedisKey)
    case new
    var id: String { if case .key(let k) = self { k.hex } else { "new" } }
}

/// Redis (RedisData.tsx): keys found with SCAN (never KEYS, which blocks a busy server), each with its
/// type, expiry and size; a key opens with its value shown by type.
struct DBRedisData: View {
    let context: ServiceContext
    let canEdit: Bool
    @State private var input = "*"
    @State private var pattern = "*"
    @State private var keys: [DBRedisKey]?
    @State private var cursor = "0"
    @State private var total: Int64 = 0
    @State private var failure: String?
    @State private var fetching = false
    @State private var more = false
    @State private var nonce = 0
    @State private var open: DBKeyTarget?
    @State private var width: CGFloat = 0
    @State private var toast: Toast?

    private var wide: Bool { width >= 620 }
    private var sorted: [DBRedisKey] { (keys ?? []).sorted { ($0.key.text ?? $0.hex) < ($1.key.text ?? $1.hex) } }

    private struct LoadKey: Hashable { let pattern: String; let nonce: Int }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    DBSearchField(placeholder: "user:*", text: $input, mono: true, label: "Key pattern") { pattern = input.trimmingCharacters(in: .whitespaces).isEmpty ? "*" : input.trimmingCharacters(in: .whitespaces) }
                    SmallButton(title: "Find") { pattern = input.trimmingCharacters(in: .whitespaces).isEmpty ? "*" : input.trimmingCharacters(in: .whitespaces) }
                    if canEdit { SmallButton(title: "Key", systemImage: "plus") { open = .new } }
                    DBIconButton(systemImage: "arrow.clockwise", label: "Reload keys", spinning: fetching) { nonce += 1 }
                }
                Text(summary).font(.ui.caption).foregroundStyle(Theme.fgMuted).padding(.horizontal, 4)
                content
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { nonce += 1 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: LoadKey(pattern: pattern, nonce: nonce)) { await load(reset: true) }
        .sheet(item: $open) { target in
            switch target {
            case .key(let k):
                DBKeySheet(context: context, item: k, canEdit: canEdit) { message, closing in
                    toast = Toast(text: message)
                    nonce += 1
                    if closing { open = nil }
                }
            case .new:
                DBKeySheet(context: context, item: nil, canEdit: canEdit) { message, _ in
                    toast = Toast(text: message)
                    nonce += 1
                    open = nil
                }
            }
        }
        .toast($toast)
    }

    private var summary: String {
        var s = "\(DBFormat.count(total)) \(total == 1 ? "key" : "keys") in the database"
        if pattern != "*", keys != nil { s += " · \(DBFormat.count(sorted.count)) found for \(pattern)\(cursor != "0" ? " so far" : "")" }
        return s + ". Wildcards: * any text, ? one character, [^a] any but a."
    }

    @ViewBuilder
    private var content: some View {
        if let failure, keys == nil {
            DBErrorBox(message: failure) { nonce += 1 }
        } else if let keys {
            if keys.isEmpty, cursor == "0" {
                ScreenMessage(title: pattern == "*" ? "No keys yet" : "No key matches",
                              detail: pattern == "*" ? "Keys your app writes show here." : "Try a broader pattern, like user:*.")
                    .frame(minHeight: 240)
            } else {
                CardList {
                    if wide {
                        HStack(spacing: 12) {
                            ForEach(["Key", "Value", "Type", "Expires", "Size"], id: \.self) { h in
                                Text(h).font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgMuted)
                                    .frame(maxWidth: h == "Key" || h == "Value" ? .infinity : 70, alignment: .leading)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                    ForEach(sorted) { row($0) }
                    if cursor != "0" {
                        Button { Task { await load(reset: false) } } label: {
                            HStack {
                                Spacer()
                                if more { ProgressView().controlSize(.small) } else { Text("Load More").font(.ui.subheadline.weight(.medium)) }
                                Spacer()
                            }
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.fg)
                        .disabled(more)
                    }
                }
            }
        } else {
            OldSkeletonRows(rows: 10)
        }
    }

    private func row(_ k: DBRedisKey) -> some View {
        let size = k.type == "string" ? DBFormat.bytes(k.size) : DBFormat.count(k.size)
        return Button { open = .key(k) } label: {
            Group {
                if wide {
                    HStack(spacing: 12) {
                        DBRedisValueText(value: k.key).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        preview(k).frame(maxWidth: .infinity, alignment: .leading)
                        DBBadge(text: k.type, tone: DBRedisWords.tone(k.type)).frame(width: 70, alignment: .leading)
                        Text(DBFormat.ttl(k.ttl)).font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fgMuted).frame(width: 70, alignment: .leading)
                        Text(size).font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fgMuted).frame(width: 70, alignment: .leading)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            DBRedisValueText(value: k.key).foregroundStyle(Theme.fg).lineLimit(1)
                            Spacer(minLength: 6)
                            DBBadge(text: k.type, tone: DBRedisWords.tone(k.type))
                        }
                        HStack(spacing: 8) {
                            preview(k)
                            Spacer(minLength: 6)
                            Text("\(DBFormat.ttl(k.ttl) == "Never" ? "" : "\(DBFormat.ttl(k.ttl)) · ")\(size)")
                                .font(.ui.caption2.monospacedDigit())
                                .foregroundStyle(Theme.fgSubtle)
                        }
                    }
                }
            }
            .foregroundStyle(Theme.fg)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func preview(_ k: DBRedisKey) -> some View {
        if k.type == "string" {
            DBRedisValueText(value: k.preview).foregroundStyle(Theme.fgMuted).lineLimit(1)
        } else {
            Text(DBRedisWords.items(k.type, k.size)).font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
        }
    }

    private func load(reset: Bool) async {
        if reset { fetching = true } else { more = true }
        defer { fetching = false; more = false }
        do {
            let page: DBRedisKeys = try await context.client.dbGet("\(context.dbPath)/database/keys",
                                                                   query: context.query.merging(["pattern": pattern, "cursor": reset ? "0" : cursor, "limit": "100"]) { $1 })
            keys = (reset ? [] : keys ?? []) + page.keys.filter { k in reset || !(keys ?? []).contains { $0.hex == k.hex } }
            cursor = page.cursor
            if reset { total = page.total }
            failure = nil
        } catch {
            if dbCancelled(error) { return }
            failure = error.localizedDescription
        }
    }
}

/// A key (KeySheet): its value by type, and for an instance admin, Edit for a string, its expiry
/// and Delete. Without a key, the form for a new string key.
private struct DBKeySheet: View {
    let context: ServiceContext
    let item: DBRedisKey?
    let canEdit: Bool
    /// Something was written: what to say, and whether the sheet closes.
    let done: (String, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var detail: DBRedisKeyDetail?
    @State private var failure: String?
    @State private var name = ""
    @State private var value: String?
    @State private var ttl = ""
    @State private var writing = false
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let item {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                DBRedisValueText(value: item.key).font(.ui.subheadline.monospaced().weight(.semibold)).foregroundStyle(Theme.fg)
                                Spacer(minLength: 4)
                                if let text = item.key.text { DBCopyButton(value: text, label: "Copy key") }
                            }
                            if let d = detail {
                                Text("\(d.type) · \(d.type == "string" ? DBFormat.bytes(d.size) : DBRedisWords.items(d.type, d.size))\(d.memory >= 0 ? " · \(DBFormat.bytes(d.memory)) in memory" : "") · expires \(DBFormat.ttl(d.ttl).lowercased())")
                                    .font(.ui.caption)
                                    .foregroundStyle(Theme.fgMuted)
                            }
                        }
                        if let failure, detail == nil {
                            DBErrorBox(message: failure) { Task { await load() } }
                        } else if let d = detail {
                            content(d)
                        } else {
                            OldSkeletonRows(rows: 6)
                        }
                        if let failure, detail != nil { Text(failure).font(.ui.footnote).foregroundStyle(Theme.danger) }
                    } else {
                        newKey
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .navigationTitle(item == nil ? "New key" : "Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if item != nil, detail != nil, canEdit { actions }
            }
        }
        .presentationDetents(item == nil ? [.medium, .large] : [.medium, .large])
        .presentationBackground(Theme.bg)
        .task { await load() }
        .confirmationDialog("Delete this key?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Key", role: .destructive) {
                Task { await write(["op": "delete", "key": item?.hex ?? ""], message: "Deleted", closing: true) }
            }
        } message: {
            Text("\(item?.key.text ?? "The key") and its value are removed now. This cannot be undone, except from a backup.")
        }
    }

    private var newKey: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Key").font(.ui.footnote.weight(.semibold)).foregroundStyle(Theme.fgMuted)
                TextField("", text: $name).dbField(mono: true).accessibilityLabel("Key")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Value").font(.ui.footnote.weight(.semibold)).foregroundStyle(Theme.fgMuted)
                TextField("", text: Binding(get: { value ?? "" }, set: { value = $0 }), axis: .vertical)
                    .lineLimit(5...10)
                    .padding(.vertical, 8)
                    .dbField(mono: true)
                    .accessibilityLabel("Value")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Expires after (seconds)").font(.ui.footnote.weight(.semibold)).foregroundStyle(Theme.fgMuted)
                TextField("Never", text: $ttl).keyboardType(.numberPad).dbField().onChange(of: ttl) { ttl = ttl.filter(\.isNumber) }
            }
            if let failure { Text(failure).font(.ui.footnote).foregroundStyle(Theme.danger) }
            Button(writing ? "Creating…" : "Create String Key") {
                Task {
                    let body: [String: DBJSONValue] = ["op": .s("create"), "key": .s(DBRedisWords.hex(name)), "value": .s(value ?? ""), "ttl": .n((Int64(ttl) ?? 0) * 1000)]
                    await write(body, message: "Created \(name)", closing: true)
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(name.isEmpty || writing)
        }
    }

    @ViewBuilder
    private func content(_ d: DBRedisKeyDetail) -> some View {
        if d.type == "string", let v = d.value {
            if v.kind == "image", let b64 = v.base64, let data = Data(base64Encoded: b64), let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(minWidth: 64, maxWidth: 280, minHeight: 64, maxHeight: 280, alignment: .leading)
                    .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
            } else if v.kind != "text" {
                DBNote(text: "\(v.mime.map { "\($0.replacingOccurrences(of: "image/", with: "").uppercased()) \(v.kind == "image" ? "image" : "data")" } ?? "Binary") · \(DBFormat.bytes(Int64(v.bytes))) — not text, so it is not shown.")
            } else if canEdit, let editing = value {
                TextField("", text: Binding(get: { editing }, set: { value = $0 }), axis: .vertical)
                    .lineLimit(8...16)
                    .padding(.vertical, 8)
                    .dbField(mono: true, highlight: Theme.change)
                    .accessibilityLabel("Value")
            } else {
                let text = v.text ?? ""
                Text(DBFormat.prettyJSON(text) ?? text)
                    .font(.ui.caption.monospaced())
                    .foregroundStyle(Theme.fg)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
            }
            if d.partial { Text("Showing the first megabyte.").font(.ui.caption).foregroundStyle(Theme.fgMuted) }
        }
        if let fields = d.fields {
            pairs(left: d.type == "zset" ? "Member" : "Field", right: d.type == "zset" ? "Score" : "Value", fields)
        }
        if let items = d.items {
            CardList {
                ForEach(Array(items.enumerated()), id: \.offset) { i, v in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        if d.type == "list" {
                            Text("\(i)").font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fgSubtle).frame(width: 28, alignment: .trailing)
                        }
                        DBRedisValueText(value: v).foregroundStyle(Theme.fg).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
        }
        if let entries = d.entries {
            ForEach(entries, id: \.id) { e in
                VStack(alignment: .leading, spacing: 4) {
                    Text(e.id).font(.ui.caption2.monospaced()).foregroundStyle(Theme.fgSubtle)
                    pairs(left: "Field", right: "Value", e.fields ?? [])
                }
            }
        }
        if d.partial, d.type != "string" {
            Text("Showing the first \(DBFormat.count((d.fields?.count ?? d.items?.count ?? d.entries?.count ?? 0))); use Query for the rest.")
                .font(.ui.caption)
                .foregroundStyle(Theme.fgMuted)
        }
    }

    private func pairs(left: String, right: String, _ pairs: [[DBRedisValue]]) -> some View {
        CardList {
            HStack(spacing: 12) {
                Text(left).frame(width: 110, alignment: .leading)
                Text(right).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.ui.caption2.weight(.semibold))
            .foregroundStyle(Theme.fgMuted)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if let a = pair.first { DBRedisValueText(value: a).frame(width: 110, alignment: .leading) }
                    if pair.count > 1 { DBRedisValueText(value: pair[1]).frame(maxWidth: .infinity, alignment: .leading) }
                }
                .foregroundStyle(Theme.fg)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
            }
        }
    }

    private var actions: some View {
        let d = detail!
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField("TTL (s)", text: $ttl)
                    .keyboardType(.numberPad)
                    .dbField()
                    .frame(width: 96)
                    .onChange(of: ttl) { ttl = ttl.filter(\.isNumber) }
                    .accessibilityLabel("Expires after, in seconds; empty never expires")
                SmallButton(title: !ttl.isEmpty || d.ttl < 0 ? "Set Expiry" : "Never Expire") {
                    Task {
                        let seconds = ttl
                        await write(["op": .s("expire"), "key": .s(item?.hex ?? ""), "ttl": .n((Int64(seconds) ?? 0) * 1000)],
                                    message: seconds.isEmpty ? "Never expires" : "Expires in \(seconds) s", closing: false)
                        ttl = ""
                    }
                }
                .disabled(ttl.isEmpty && d.ttl < 0)
                .opacity(ttl.isEmpty && d.ttl < 0 ? 0.4 : 1)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                DBSmallButton(title: "Delete", systemImage: "trash", tone: Theme.danger) { confirmDelete = true }
                Spacer(minLength: 4)
                if d.type == "string", d.value?.kind == "text" {
                    if let editing = value {
                        SmallButton(title: "Save", primary: true, busy: writing) {
                            Task { await write(["op": .s("set"), "key": .s(item?.hex ?? ""), "value": .s(editing)], message: "Saved", closing: false); value = nil }
                        }
                    } else {
                        SmallButton(title: "Edit") { value = d.value?.text ?? "" }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func load() async {
        guard let item else { return }
        do {
            detail = try await context.client.dbGet("\(context.dbPath)/database/key", query: context.query.merging(["key": item.hex]) { $1 })
            failure = nil
        } catch {
            if dbCancelled(error) { return }
            failure = error.localizedDescription
        }
    }

    private func write(_ body: [String: String], message: String, closing: Bool) async {
        await write(body.mapValues { DBJSONValue.s($0) }, message: message, closing: closing)
    }

    private func write(_ body: [String: DBJSONValue], message: String, closing: Bool) async {
        writing = true
        defer { writing = false }
        do {
            try await context.client.send("POST", "\(context.dbPath)/database/key", query: context.query, body: body)
            done(message, closing)
            if !closing { await load() }
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// A request field that is text or a number, for small bodies written by hand.
enum DBJSONValue: Encodable, Sendable {
    case s(String)
    case n(Int64)
    case b(Bool)

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .s(let s): try c.encode(s)
        case .n(let n): try c.encode(n)
        case .b(let b): try c.encode(b)
        }
    }
}
