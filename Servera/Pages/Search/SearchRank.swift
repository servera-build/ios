import Foundation

// How well something fits what is typed, the same as the dashboard's (web/src/features/search/rank.ts).
// The order is the one people expect: the exact name, then names that start with it, then a word
// inside a name, then what else it is called, then its letters.

protocol Findable {
    var name: String { get }
    /// What else people call it.
    var words: String { get }
    /// Where it is, as it stands beside the name: "storefront api" finds the api of Storefront.
    var place: String? { get }
    /// What it is in beyond that, which is not shown.
    var within: String { get }
    /// The names of what it belongs to, the nearest first. The one typed in full is meant: "api logs" is
    /// not about api-gateway.
    var of: [String] { get }
    /// What it is or does, as good as its name: "volume" finds the volumes, "restart" what restarts.
    var kind: String? { get }
    /// A place or a setting of something: its own name has to be typed, not only that of what it belongs to.
    var part: Bool { get }
    /// It belongs to something that is neither open nor named, so whatever fits by itself comes first.
    var far: Bool { get }
    /// Nearness, 0 to 99: decides between what fits equally well, never against what fits better.
    var near: Double { get }
}

@MainActor
enum SearchRank {
    private static let exact = 900.0, starts = 800.0, word = 750.0
    /// A whole other word for it: "2fa" for two-step sign-in. What can be seen to fit comes before it.
    static let called = 700.0
    private static let related = 600.0, inside = 500.0, inPlace = 400.0, belongs = 100.0, far = 200.0

    private nonisolated static let folded: [Unicode.Scalar: String] = ["ı": "i", "ß": "ss", "ø": "o", "æ": "ae", "œ": "oe", "ð": "d", "þ": "th", "ł": "l"]

    /// Small letters without accents, words apart: "Storefront-API" and "storefront api" are one name.
    nonisolated static func fold(_ text: String) -> String {
        var out = String.UnicodeScalarView(), gap = false
        for scalar in text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: continue
            case .lowercaseLetter, .uppercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber:
                if gap, !out.isEmpty { out.append(" ") }
                gap = false
                if let plain = folded[scalar] { out.append(contentsOf: plain.unicodeScalars) } else { out.append(scalar) }
            default: gap = true
            }
        }
        return String(out)
    }

    /// The words typed, folded; none when nothing that can be found was typed.
    static func typed(_ query: String) -> [String] { fold(query).split(separator: " ").map(String.init) }

    /// A word of `text` begins with `q`, which may be several words. Both are folded.
    static func hasWord(_ text: String, _ q: String) -> Bool { Letters(text).hasWord(Letters(q)) }

    // MARK: Letters

    /// A folded text as bytes: the same few hundred names are looked at with every letter typed, and
    /// text of Swift's own is too slow for that.
    fileprivate struct Letters {
        let bytes: [UInt8]
        /// With a space before it, where its first word begins too, and one after it.
        let spaced: [UInt8]
        var isEmpty: Bool { bytes.isEmpty }
        var count: Int { bytes.count }

        init(_ folded: String) { self.init(bytes: Array(folded.utf8)) }
        init(bytes: [UInt8]) {
            self.bytes = bytes
            spaced = [32] + bytes + [32]
        }

        func starts(with q: Letters) -> Bool { bytes.starts(with: q.bytes) }
        func contains(_ q: Letters) -> Bool { Self.found(q.bytes[...], in: bytes) }
        /// A word begins with it.
        func hasWord(_ q: Letters) -> Bool { q.isEmpty || Self.found(q.spaced.dropLast(), in: spaced) }
        /// It is there as whole words.
        func hasWhole(_ q: Letters) -> Bool { Self.found(q.spaced[...], in: spaced) }
        var close: Letters { Letters(bytes: bytes.filter { $0 != 32 }) }
        var words: [ArraySlice<UInt8>] { bytes.split(separator: 32) }

        private static func found(_ q: ArraySlice<UInt8>, in text: [UInt8]) -> Bool {
            guard q.count <= text.count else { return false }
            return text.withUnsafeBufferPointer { text in
                q.withUnsafeBufferPointer { q in memmem(text.baseAddress!, text.count, q.baseAddress!, q.count) != nil }
            }
        }
    }

    private static var kept: [String: Letters] = [:]
    private static func letters(_ text: String) -> Letters {
        if let known = kept[text] { return known }
        if kept.count > 20_000 { kept.removeAll() }
        let new = Letters(fold(text))
        kept[text] = new
        return new
    }

    // MARK: Fit

    /// One phrase against what a thing is called: 0 when it is not called that.
    private static func score(_ q: Letters, name: Letters, words: Letters, kind: String?) -> Double {
        if name.bytes == q.bytes || kind.map({ $0.utf8.elementsEqual(q.bytes) }) == true { return exact }
        if name.starts(with: q) { return starts }
        if name.hasWord(q) { return word }
        // "apitoken", "two step": spaces and dashes are no reason not to find it.
        if q.count > 3, name.close.starts(with: q.close) { return word }
        if words.hasWhole(q) { return name.contains(q) ? word : called }
        if words.hasWord(q) { return related }
        if q.count > 1, name.contains(q) { return inside }
        return 0
    }

    /// Nearer first; of two just as near, the one that is typed more completely.
    private static func nearness(_ q: Letters, _ item: some Findable) -> Double {
        item.near * 0.9 + 9 * min(1, Double(q.count) / Double(max(1, letters(item.name).count)))
    }

    /// For the names it belongs to that are typed in full, as long as something is left that means the
    /// item itself.
    private static func named(_ typed: [Letters], _ of: [String]) -> Double {
        var left = typed.map { $0.bytes[...] }, sum = 0.0
        for (i, name) in of.enumerated() {
            let words = letters(name).words
            guard words.allSatisfy({ left.contains($0) }) else { continue }
            left.removeAll { words.contains($0) }
            sum += i > 0 ? belongs / 2 : belongs
        }
        return left.isEmpty ? 0 : sum
    }

    /// How well an item fits; 0 when it does not. Every word typed has to be somewhere in it.
    static func fit(_ query: String, _ item: some Findable, near: Bool = true) -> Double {
        let q = Letters(fold(query))
        guard !q.isEmpty else { return 0 }
        let fit = fit(q, q.words.map { Letters(bytes: Array($0)) }, item)
        return near || fit == 0 ? fit : fit - item.near * 0.9
    }

    private static func fit(_ q: Letters, _ typed: [Letters], _ item: some Findable) -> Double {
        let name = letters(item.name), words = letters(item.words)
        let place = item.place.map(letters), within = letters(item.within)
        let near = nearness(q, item) - (item.far ? far : 0)
        let whole = score(q, name: name, words: words, kind: item.kind)
        var sum = 0.0, own = false
        for w in typed {
            var at = typed.count == 1 ? whole : score(w, name: name, words: words, kind: item.kind)
            if at > 0 { own = true } else if place?.hasWhole(w) == true || within.hasWhole(w) { at = inPlace + 50 } else if place?.hasWord(w) == true || within.hasWord(w) { at = inPlace }
            guard at > 0 else { return whole > 0 ? whole + near : 0 }
            sum += at
        }
        if item.part, !own { return 0 }
        return max(whole, sum / Double(typed.count) + (typed.count > 1 ? named(typed, item.of) : 0)) + near
    }

    // MARK: Guesses

    /// Its letters in order, from the beginning of a word and close together: "pg" for postgres, "sa"
    /// for storefront-api.
    private static func byLetters(_ q: [UInt8], _ name: Letters) -> Bool {
        guard q.count >= 2 else { return false }
        if Letters(bytes: name.words.compactMap(\.first)).contains(Letters(bytes: q)) { return true }
        let text = name.bytes
        for start in text.indices where text[start] == q[0] && (start == 0 || text[start - 1] == 32) {
            var at = start, i = 1
            while i < q.count, let next = text[(at + 1)...].firstIndex(of: q[i]) { at = next; i += 1 }
            if i == q.count, at - start < q.count * 3 { return true }
        }
        return false
    }

    /// The same but for one wrong, missing, doubled or swapped letter.
    static func oneSlip(_ a: String, _ b: String) -> Bool { oneSlip(Array(a.utf8)[...], Array(b.utf8)[...]) }

    private static func oneSlip(_ a: ArraySlice<UInt8>, _ b: ArraySlice<UInt8>) -> Bool {
        guard abs(a.count - b.count) <= 1 else { return false }
        let same = zip(a, b).prefix { $0 == $1 }.count
        let a = a.dropFirst(same), b = b.dropFirst(same)
        if a.dropFirst() == b.dropFirst() || a.dropFirst() == b || a == b.dropFirst() { return true }
        return a.count > 1 && b.count > 1 && a.first == b.dropFirst().first && a.dropFirst().first == b.first && a.dropFirst(2) == b.dropFirst(2)
    }

    /// Every word typed is there, or begins like a word that is but for one slip: "postgers", "memroy".
    private static func bySlip(_ typed: [Letters], _ item: some Findable) -> Bool {
        let all = [letters(item.name), letters(item.words), letters(item.place ?? "")]
        func slips(_ w: Letters, _ word: ArraySlice<UInt8>) -> Bool {
            (w.count - 1...w.count + 1).contains { length in length <= word.count && oneSlip(w.bytes[...], word.prefix(length)) }
        }
        return typed.allSatisfy { w in
            all.contains { $0.hasWord(w) } || (w.count > 3 && all.contains { text in text.words.contains { slips(w, $0) } })
        }
    }

    /// The items that fit, best first; equal ones keep the order they came in. Only when none does is
    /// there a guess.
    static func rank<Item: Findable>(_ query: String, _ items: [Item], most: Int = 50) -> [Item] {
        let q = Letters(fold(query)), typed = q.words.map { Letters(bytes: Array($0)) }
        guard !q.isEmpty else { return [] }
        func best(_ score: (Item) -> Double) -> [Item] {
            var fits: [(at: Int, score: Double)] = []
            for (at, item) in items.enumerated() {
                let score = score(item)
                if score > 0 { fits.append((at, score)) }
            }
            fits.sort { $0.score != $1.score ? $0.score > $1.score : $0.at < $1.at }
            return fits.prefix(most).map { items[$0.at] }
        }
        func guess(_ does: (Item) -> Bool) -> [Item] { best { does($0) ? 1 + nearness(q, $0) : 0 } }
        let found = best { fit(q, typed, $0) }
        if !found.isEmpty { return found }
        let close = q.close.bytes
        let letters = guess { byLetters(close, Self.letters($0.name)) }
        return letters.isEmpty ? guess { bySlip(typed, $0) } : letters
    }
}
