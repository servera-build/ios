import SwiftUI

/// The keys of a Redis or Valkey that were found, and the ones that were opened.
@MainActor
@Observable
final class KeysDesk {
    @ObservationIgnored let desk: DataDesk
    /// What was typed into the field.
    var typed = "" { didSet { if typed != oldValue { ask() } } }
    private(set) var keys: [DBRedisKey]?
    private(set) var total: Int64 = 0
    private(set) var failure: String?
    private(set) var busy = false
    /// The key that is open while the address names none.
    private(set) var first: String?
    @ObservationIgnored private var pattern = "*"
    @ObservationIgnored private var cursor = "0"
    @ObservationIgnored private var question = 0
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var opened: [String: KeyDesk] = [:]

    private static let page = 300

    init(_ desk: DataDesk) { self.desk = desk }

    var more: Bool { cursor != "0" }

    /// "954 keys", or while there is more to look through "more than 300 keys".
    var words: String? {
        guard let keys, total > 0 else { return nil }
        let n = pattern == "*" ? Int(total) : keys.count
        return (pattern != "*" && more ? "more than " : "") + Format.plural(n, "key")
    }

    /// A part of a name is looked for anywhere in it; a pattern is one already.
    private static func pattern(_ typed: String) -> String {
        let text = typed.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "*" : text.has(#"[*?\[\]\\]"#) ? text : "*\(text)*"
    }

    private func ask() {
        asking?.cancel()
        asking = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, Self.pattern(typed) != pattern else { return }
            pattern = Self.pattern(typed)
            await reload()
        }
    }

    func reload() async {
        guard desk.engine == "redis" else { return }
        question += 1
        await read(from: "0")
        await withTaskGroup(of: Void.self) { group in
            for key in opened.values where key.detail != nil && key.draft == nil { group.addTask { await key.load() } }
        }
    }

    func readOn() async {
        guard more, !busy else { return }
        await read(from: cursor)
    }

    /// SCAN, never KEYS, which would hold up everyone else; it answers in no order.
    private func read(from start: String) async {
        let mine = question
        busy = true
        defer { if mine == question { busy = false } }
        do {
            let page: DBRedisKeys = try await desk.get("database/keys", ["pattern": pattern, "cursor": start, "limit": "\(Self.page)"])
            guard mine == question else { return }
            var known = Set<String>()
            keys = ((start == "0" ? [] : keys ?? []) + page.keys).filter { known.insert($0.hex).inserted }
                .sorted { ($0.key.text ?? $0.hex).localizedStandardCompare($1.key.text ?? $1.hex) == .orderedAscending }
            total = page.total
            cursor = page.cursor
            failure = nil
            if first == nil { first = keys?.first?.address }
        } catch where dbCancelled(error) {} catch { if mine == question { failure = error.localizedDescription } }
    }

    func key(_ address: String) -> KeyDesk {
        let hex = KeyName.hex(address)
        if let known = opened[hex] { return known }
        let made = KeyDesk(desk, address, hex)
        opened[hex] = made
        return made
    }

    func write(_ op: String, _ hex: String, value: String? = nil, ttl: Int64? = nil) async throws {
        struct Body: Encodable { let op: String; let key: String; let value: String?; let ttl: Int64? }
        _ = try await desk.raw("POST", "database/key", body: JSONEncoder().encode(Body(op: op, key: hex, value: value, ttl: ttl)))
        if op == "delete" {
            keys?.removeAll { $0.hex == hex }
            total = max(0, total - 1)
            opened[hex] = nil
            if first.map(KeyName.hex) == hex { first = keys?.first?.address }
            if desk.last.map(KeyName.hex) == hex { desk.last = nil }
        } else { await reload() }
    }
}

/// One key: what it holds, and what is being written over it. What was begun is still there after a
/// look at another key.
@MainActor
@Observable
final class KeyDesk {
    @ObservationIgnored let desk: DataDesk
    let address: String
    let hex: String
    private(set) var detail: DBRedisKeyDetail?
    private(set) var gone = false
    private(set) var failure: String?
    var draft: String?
    var reading: Int?
    private(set) var look: [GridColumn] = []
    private(set) var rows: [DataRow] = []
    @ObservationIgnored let handle = GridHandle()

    init(_ desk: DataDesk, _ address: String, _ hex: String) {
        self.desk = desk
        self.address = address
        self.hex = hex
    }

    /// The whole text of a value that is one.
    var text: String? { detail?.type == "string" && detail?.value?.kind == "text" ? detail?.value?.text ?? "" : nil }
    var written: String? { text.map { JSONText.pretty($0) ?? $0 } }

    /// Of JSON only the space may have changed: that is no change.
    var changed: Bool {
        guard let draft, let text else { return false }
        return draft != written && !(JSONText.parse(text) != nil && JSONText.same(draft, text))
    }

    func load() async {
        do {
            let next: DBRedisKeyDetail = try await desk.get("database/key", ["key": hex])
            detail = next
            (look, rows) = next.table
            gone = false
            failure = nil
        } catch where dbCancelled(error) {} catch {
            gone = (error as? APIError)?.status == 404
            failure = error.localizedDescription
        }
    }

    func save() async throws {
        guard let draft, let text else { return }
        if changed { try await desk.keys.write("set", hex, value: JSONText.rewrite(was: text, typed: draft)) }
        self.draft = nil
        await load()
    }
}

/// A key as the address names it: its text, or 0x and its bytes when it is no text.
enum KeyName {
    static func isHex(_ name: String) -> Bool { name.has("^0x(?:[0-9a-f]{2})+$") }
    static func hex(_ address: String) -> String { isHex(address) ? String(address.dropFirst(2)) : address.utf8.map { String(format: "%02x", $0) }.joined() }
}

extension DBRedisKey {
    var address: String { key.text.flatMap { KeyName.isHex($0) ? nil : $0 } ?? "0x\(hex)" }

    /// How long it stays, in its largest unit; nothing when it stays.
    static func left(_ ms: Int64) -> String? {
        guard ms >= 0 else { return nil }
        let unit = [86_400_000, 3_600_000, 60_000, 1000].first { ms >= $0 }
        return Format.duration(unit.map { Double(ms - ms % $0) / 1000 } ?? 0)
    }

    static func word(_ type: String) -> String { type == "zset" ? "sorted set" : type }
}

extension DBRedisValue {
    /// Bytes that are no text, in words: "PNG image, 24 KB".
    var words: String {
        let names = ["image/png": "PNG image", "image/jpeg": "JPEG image", "image/gif": "GIF image", "image/webp": "WebP image", "application/gzip": "gzip archive", "application/pdf": "PDF"]
        return "\(mime.flatMap { names[$0] } ?? "Binary"), \(Format.bytes(Double(bytes)))"
    }
}

extension DBRedisKeyDetail {
    /// What it is, in one line: "hash, 12 fields, 1.2 KB, expires in 3 hr".
    var facts: String {
        let words = ["hash": ("field", "fields"), "list": ("item", "items"), "set": ("member", "members"), "zset": ("member", "members"), "stream": ("entry", "entries")][type]
        var parts = [DBRedisKey.word(type)]
        if let words { parts.append("\(Format.count(Int(size))) \(size == 1 ? words.0 : words.1)") }
        if type == "string" { parts.append(Format.bytes(Double(size))) } else if memory >= 0 { parts.append(Format.bytes(Double(memory))) }
        if partial {
            let shown = fields?.count ?? items?.count ?? entries?.count ?? 0
            parts.append(words == nil ? "first \(Format.bytes(Double(value?.bytes ?? 0))) shown" : "\(type == "stream" ? "newest" : "first") \(Format.count(shown)) shown")
        }
        if let left = DBRedisKey.left(ttl) { parts.append("expires in \(left)") }
        return parts.joined(separator: ", ")
    }

    /// Fields, items, members or entries as the grid shows them.
    var table: ([GridColumn], [DataRow]) {
        func made(_ names: [String], _ rows: [[DBRedisValue?]], end: Bool = false) -> ([GridColumn], [DataRow]) {
            let shown = rows.enumerated().map { i, values in
                DataRow(id: "\(i)", cells: values.map { $0?.text.map(GridValue.text) ?? .none }, blank: values.map { $0.map { $0.text == nil ? $0.words : "" } ?? "" })
            }
            let columns = names.enumerated().map { i, name in
                GridColumn(name: name, kind: end && i == 0 ? .number : .text, longest: rows.prefix(200).reduce(4) { max($0, ($1[i]?.text ?? $1[i]?.words)?.count ?? 4) })
            }
            return (columns, shown)
        }
        func plain(_ text: String) -> DBRedisValue { DBRedisValue(kind: "text", bytes: text.utf8.count, text: text, mime: nil, base64: nil) }
        let pairs = (fields ?? []).filter { $0.count == 2 }
        switch type {
        case "hash": return made(["field", "value"], pairs.map { [$0[0], $0[1]] })
        case "zset": return made(["score", "member"], pairs.map { [$0[1], $0[0]] }, end: true)
        case "list": return made(["index", "value"], (items ?? []).enumerated().map { [plain("\($0.offset)"), $0.element] }, end: true)
        case "stream":
            var names: [String] = []
            let entries = (entries ?? []).map { entry in
                let held = (entry.fields ?? []).filter { $0.count == 2 }.reduce(into: [String: DBRedisValue]()) { $0[$1[0].text ?? $1[0].words] = $1[1] }
                for pair in entry.fields ?? [] where pair.count == 2 { let name = pair[0].text ?? pair[0].words; if !names.contains(name) { names.append(name) } }
                return (entry.id, held)
            }
            return made(["id"] + names, entries.map { entry in [plain(entry.0)] + names.map { entry.1[$0] } })
        default: return made(["member"], (items ?? []).map { [$0] })
        }
    }
}
