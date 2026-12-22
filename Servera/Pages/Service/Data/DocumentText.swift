import Foundation

/// A MongoDB document as a person writes it, in the shell's notation or as Extended JSON, read into
/// the Extended JSON the server takes. Numbers keep the digits they were typed with.
struct DocumentText {
    struct Stop: Error { let text: String; let at: NSRange }

    private let source: [Character]
    private var i = 0

    static func read(_ text: String) -> Result<String, Stop> {
        var reader = DocumentText(source: Array(text))
        do {
            reader.space()
            if reader.now != "{" { throw reader.stop("A document begins with {") }
            let json = try reader.value()
            reader.space()
            if reader.i < reader.source.count { throw reader.stop("There is more after the end of the document", reader.i, reader.source.count) }
            return .success(json)
        } catch let stop as Stop { return .failure(stop) } catch { return .failure(Stop(text: error.localizedDescription, at: NSRange(location: 0, length: 1))) }
    }

    private init(source: [Character]) { self.source = source }

    private var now: Character? { i < source.count ? source[i] : nil }

    private func stop(_ words: String, _ from: Int? = nil, _ to: Int? = nil) -> Stop {
        // At the end there is nothing to underline but the last letter.
        let end = (source.lastIndex { !$0.isWhitespace } ?? -1) + 1
        let from = min(from ?? i, max(0, end - 1)), to = min(max(to ?? from + 1, from + 1), max(1, end))
        let before = String(source.prefix(from)).utf16.count
        return Stop(text: words, at: NSRange(location: before, length: max(1, String(source[min(from, source.count)..<min(max(from, to), source.count)]).utf16.count)))
    }

    private mutating func space() {
        while let c = now {
            if c.isWhitespace { i += 1 }
            else if c == "/", i + 1 < source.count, source[i + 1] == "/" { while let c = now, c != "\n" { i += 1 } }
            else if c == "/", i + 1 < source.count, source[i + 1] == "*" {
                i += 2
                while i < source.count, !(source[i] == "*" && i + 1 < source.count && source[i + 1] == "/") { i += 1 }
                i = min(source.count, i + 2)
            } else { return }
        }
    }

    private mutating func string() throws -> String {
        let from = i, quote = source[i]
        i += 1
        var out = ""
        while now != quote {
            guard let c = now, c != "\n" else { throw stop("The quote is not closed", from, i) }
            i += 1
            if c != "\\" { out.append(c); continue }
            guard let e = now else { throw stop("The quote is not closed", from, i) }
            i += 1
            if e == "u" || e == "x" {
                var units: [UInt16] = []
                func unit(_ digits: Int, _ at: Int) -> UInt16? { at + digits <= source.count ? UInt16(String(source[at..<at + digits]), radix: 16) : nil }
                guard let one = unit(e == "u" ? 4 : 2, i) else { out.append(e); continue }
                units.append(one)
                i += e == "u" ? 4 : 2
                // Two halves of one letter.
                if one >= 0xD800, one < 0xDC00, i + 1 < source.count, source[i] == "\\", source[i + 1] == "u", let two = unit(4, i + 2) { units.append(two); i += 6 }
                out += String(decoding: units, as: UTF16.self)
            } else {
                out += ["n": "\n", "t": "\t", "r": "\r", "b": "\u{8}", "f": "\u{C}", "v": "\u{B}", "0": "\0", "\n": ""][e] ?? String(e)
            }
        }
        i += 1
        return out
    }

    /// What stands between two brackets, separated by commas; one too many at the end is fine.
    private mutating func list(_ end: Character, _ item: (inout Self) throws -> String) throws -> [String] {
        let from = i
        i += 1
        var out: [String] = []
        while true {
            space()
            if now == end { i += 1; return out }
            if now == nil { throw stop("\(source[from]) is not closed", from) }
            out.append(try item(&self))
            space()
            if now == "," { i += 1 } else if now != end {
                guard now != nil else { throw stop("\(source[from]) is not closed", from) }
                throw stop("A comma is missing before this", i, i + max(1, word(from: i).count))
            }
        }
    }

    private func word(from: Int) -> String { String(source[from...].prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }) }

    private mutating func pair() throws -> String {
        let from = i, name: String
        if now == "\"" || now == "'" { name = try string() } else {
            name = word(from: i)
            if name.isEmpty || name.first?.isNumber == true { throw stop("A name is missing here") }
            i += name.count
        }
        space()
        if now != ":" { throw stop("A colon is missing after this name", from, i) }
        i += 1
        return "\(DBJSON.quote(name)):\(try value())"
    }

    private mutating func value() throws -> String {
        space()
        let from = i
        guard let c = now else { throw stop("A value is missing here") }
        if c == "{" { return "{\(try list("}") { try $0.pair() }.joined(separator: ","))}" }
        if c == "[" { return "[\(try list("]") { try $0.value() }.joined(separator: ","))]" }
        if c == "\"" || c == "'" { return DBJSON.quote(try string()) }
        let rest = String(source[i...].prefix(400))
        if let number = rest.groups(#"^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?"#)?[0] {
            i += number.count
            let plain = number.swapping(#"^\+"#, "").swapping(#"^(-?)\."#, "$10.").swapping(#"\.(?=[eE]|$)"#, "").swapping(#"^(-?)0+(?=\d)"#, "$1")
            // More digits than a double holds are a 64-bit number.
            if plain.has(#"^-?\d+$"#), Int64(plain).map({ $0.magnitude > 9_007_199_254_740_991 }) ?? true { return "{\"$numberLong\":\(DBJSON.quote(plain))}" }
            return plain
        }
        guard let found = rest.groups(#"^(?:new\s+)?([A-Za-z_$][\w$]*)"#), let whole = found[0], let name = found[1] else { throw stop("A value is missing here") }
        i += whole.count
        if ["true", "false", "null"].contains(whole) { return whole }
        space()
        let known = Self.names.contains(name)
        if now != "(" { throw stop(known ? "\(name) takes its value in brackets" : "A text stands in quotes: \"\(whole)\"", from, from + whole.count) }
        let args = try list(")") { try $0.value() }
        guard let made = Self.make(name, args) else { throw stop(known ? "\(name) does not take this" : "There is no \(name) here", from, i) }
        return made
    }

    private static let names: Set<String> = ["ObjectId", "ISODate", "Date", "NumberLong", "Long", "NumberDecimal", "Decimal128", "NumberInt", "Int32", "UUID", "BinData", "RegExp", "Timestamp", "MinKey", "MaxKey"]

    /// What the shell's constructors stand for in Extended JSON; arguments come as JSON.
    private static func make(_ name: String, _ args: [String]) -> String? {
        let v = args.first
        func quoted(_ v: String) -> String { v.hasPrefix("\"") ? v : DBJSON.quote(v) }
        switch name {
        case "ObjectId": return v?.has(#"^"[0-9a-fA-F]{24}"$"#) == true ? "{\"$oid\":\(v!)}" : nil
        case "ISODate", "Date": return date(v)
        case "NumberLong", "Long": return v?.has(#"^"?-?\d+"?$"#) == true ? "{\"$numberLong\":\(quoted(v!))}" : v?.hasPrefix("{\"$numberLong\"") == true ? v : nil
        case "NumberDecimal", "Decimal128": return v.map { "{\"$numberDecimal\":\(quoted($0))}" }
        case "NumberInt", "Int32": return v?.has(#"^"?-?\d+"?$"#) == true ? v!.replacing("\"", with: "") : nil
        case "UUID": return v?.has(#"^"[0-9a-fA-F-]{32,36}"$"#) == true ? "{\"$uuid\":\(v!)}" : nil
        case "BinData":
            guard args.count == 2, let kind = Int(args[0]), args[1].hasPrefix("\"") else { return nil }
            return "{\"$binary\":{\"base64\":\(args[1]),\"subType\":\"\(String(format: "%02x", kind))\"}}"
        case "RegExp": return v?.hasPrefix("\"") == true ? "{\"$regularExpression\":{\"pattern\":\(v!),\"options\":\(args.count > 1 ? args[1] : "\"\"")}}" : nil
        case "Timestamp": return v?.hasPrefix("{") == true ? "{\"$timestamp\":\(v!)}" : nil
        case "MinKey": return "{\"$minKey\":1}"
        case "MaxKey": return "{\"$maxKey\":1}"
        default: return nil
        }
    }

    private static func date(_ v: String?) -> String? {
        guard let v else { return "{\"$date\":\(DBJSON.quote(DocumentTable.iso(Date())))}" }
        if v.has(#"^-?\d+$"#) { return "{\"$date\":{\"$numberLong\":\(DBJSON.quote(v))}}" }
        if v.hasPrefix("{\"$numberLong\"") { return "{\"$date\":\(v)}" }
        guard v.hasPrefix("\""), let text = (try? DBJSON.parse(v))?.string, let at = DocumentTable.date(text) else { return nil }
        return "{\"$date\":\(DBJSON.quote(DocumentTable.iso(at)))}"
    }
}
