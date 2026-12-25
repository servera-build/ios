import Foundation

/// Why something of a folder stays on this device (the server's words, internal/plan/leave.go).
enum FolderWhy: String, Decodable, Sendable { case secret, installed, built, history, ignored, link, name, junk }

/// What of a folder never travels. The list is the server's (leave.json, copied by scripts/sync-plan.py),
/// which applies it once more; vectors.json holds both to the same answers.
struct FolderRules: Sendable {
    static let shared = FolderRules()

    private let folders: [String: FolderWhy]
    private let beside: [String: (why: FolderWhy, has: Globs)]
    private let holds: [String: FolderWhy]
    private let junk, open, secret, mayHoldKey: Globs
    private let keyStart: NSRegularExpression
    private let keyMarks: [NSRegularExpression]

    private init() {
        struct File: Decodable {
            struct Beside: Decodable { let why: FolderWhy; let files: [String] }
            struct Private: Decodable { let start: String; let files, marks: [String] }
            let folders, holds: [String: FolderWhy]
            let beside: [String: Beside]
            let junk, secret, open: [String]
            let `private`: Private
        }
        guard let url = Bundle.main.url(forResource: "leave", withExtension: "json"), let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { fatalError("leave.json is not in the app") }
        folders = file.folders
        holds = file.holds
        beside = file.beside.mapValues { ($0.why, Globs($0.files)) }
        (junk, open, secret, mayHoldKey) = (Globs(file.junk), Globs(file.open), Globs(file.secret), Globs(file.private.files))
        keyStart = .made(file.private.start)
        keyMarks = file.private.marks.map { .made($0) }
    }

    /// Why a folder never travels, by its name.
    func folder(_ path: String) -> FolderWhy? {
        let parts = path.split(separator: "/")
        guard let last = parts.last else { return nil }
        return folders[String(last)] ?? (parts.count > 1 ? folders[parts.suffix(2).joined(separator: "/")] : nil)
    }

    /// Why a folder stays next to these files: `target` beside a Cargo.toml.
    func folder(_ path: String, beside files: [String]) -> FolderWhy? {
        guard let rule = beside[Self.base(path)], files.contains(where: rule.has.fit) else { return nil }
        return rule.why
    }

    /// Why a folder stays that has this file in it.
    func holds(_ file: String) -> FolderWhy? { holds[file] }

    /// Why a file stays, by its name. ".env " and ".env." are .env on some computers.
    func file(_ path: String) -> FolderWhy? {
        var name = path
        while let last = name.last, last == "." || last == " " { name.removeLast() }
        if junk.fit(name) { return .junk }
        return !open.fit(name) && secret.fit(name) ? .secret : nil
    }

    /// A .env file with values in it.
    func isEnv(_ path: String) -> Bool {
        let name = Self.base(path).lowercased()
        return (name == ".env" || name.hasPrefix(".env.")) && !open.fit(name)
    }

    /// Whether a file is a private key, by how it begins, whatever it is called.
    func startsAsKey(_ text: String) -> Bool { keyStart.finds(text) }

    /// Whether a file of this name may hold a key in the middle of other things.
    func mayHoldKey(_ path: String) -> Bool { mayHoldKey.fit(path) }

    /// Whether what is in such a file is a private key or an access token.
    func holdsKey(_ text: String) -> Bool { keyMarks.contains { $0.finds(text) } }

    static func base(_ path: String) -> String { path.lastIndex(of: "/").map { String(path[path.index(after: $0)...]) } ?? path }

    /// File names with "*" and "?" in them; one with a slash names its folder too. A folder may have a
    /// hundred thousand files, so these are compared by hand.
    private struct Globs: Sendable {
        private var names: Set<String> = []
        private var patterns: [(text: [UInt8], parts: Int)] = []

        init(_ list: [String]) {
            for pattern in list.map({ $0.lowercased() }) {
                if pattern.contains(where: { "*?/".contains($0) }) {
                    patterns.append((Array(pattern.utf8), pattern.split(separator: "/", omittingEmptySubsequences: false).count))
                } else { names.insert(pattern) }
            }
        }

        func fit(_ path: String) -> Bool {
            let parts = path.lowercased().split(separator: "/", omittingEmptySubsequences: false)
            guard let last = parts.last else { return false }
            if names.contains(String(last)) { return true }
            let name = Array(last.utf8)
            return patterns.contains { Self.fits($0.parts == 1 ? name : Array(parts.suffix($0.parts).joined(separator: "/").utf8), $0.text) }
        }

        /// "*" is any text within a folder, "?" one letter.
        private static func fits(_ text: [UInt8], _ pattern: [UInt8]) -> Bool {
            var t = 0, p = 0, star = -1, from = 0
            while t < text.count {
                if p < pattern.count, pattern[p] == UInt8(ascii: "*") {
                    (star, from, p) = (p, t, p + 1)
                } else if p < pattern.count, pattern[p] == text[t] || pattern[p] == UInt8(ascii: "?") && text[t] != UInt8(ascii: "/") {
                    (t, p) = (t + 1, p + 1)
                } else if star >= 0, text[from] != UInt8(ascii: "/") {
                    from += 1
                    (t, p) = (from, star + 1)
                } else { return false }
            }
            return pattern[p...].allSatisfy { $0 == UInt8(ascii: "*") }
        }
    }
}

extension NSRegularExpression {
    /// A pattern of our own, or of a file in the app.
    static func made(_ pattern: String, _ options: Options = []) -> NSRegularExpression {
        do { return try NSRegularExpression(pattern: pattern, options: options) } catch { fatalError("\(pattern): \(error)") }
    }

    func finds(_ text: String) -> Bool { firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }
}

/// The .gitignore files of a folder (and .serveraignore, which is written the same), read as git reads
/// them: the last line that fits decides, "!" takes a path back, and a pattern with a slash in it counts
/// from its own folder. Git on a Mac takes upper and lower case for the same, so a line keeps a file back in
/// either; the server tells them apart, so "!" takes back only what is written the same.
struct FolderIgnore: Sendable {
    private struct Rule: Sendable {
        /// Most lines are a name or an ending, which are compared a hundred times faster than a pattern.
        enum What: Sendable { case name(String), path(String), ending(String), pattern(Pattern) }
        /// Both are asked: "[!a]" fits "A" only where case counts.
        struct Pattern: Sendable { let asWritten, inAnyCase: NSRegularExpression }
        let what: What
        let base: String
        let back, dirOnly: Bool

        func fits(_ path: String) -> Bool { asWritten(path) || !back && inAnyCase(path) }

        private func inAnyCase(_ path: String) -> Bool {
            switch what {
            case .name(let name): Self.end(name, of: path).map { $0 == path.startIndex || path[path.index(before: $0)] == "/" } ?? false
            case .path(let whole): Self.end(whole, of: path) == path.startIndex
            case .ending(let end): end.isEmpty || Self.end(end, of: path) != nil
            case .pattern(let pattern): pattern.inAnyCase.finds(path)
            }
        }

        /// Where the end of a path begins that is this one but for its case.
        private static func end(_ end: String, of path: String) -> String.Index? {
            path.range(of: end, options: [.caseInsensitive, .anchored, .backwards])?.lowerBound
        }

        private func asWritten(_ path: String) -> Bool {
            switch what {
            case .name(let name): path == name || path.hasSuffix("/" + name)
            case .path(let whole): path == whole
            case .ending(let end): path.hasSuffix(end)
            case .pattern(let pattern): pattern.asWritten.finds(path)
            }
        }
    }

    private var rules: [Rule] = []

    /// Adds one file; `at` is its folder. The outer ones come first.
    mutating func add(at: String, _ content: String) {
        let text = content.hasPrefix("\u{FEFF}") ? String(content.unicodeScalars.dropFirst()) : content
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            var line = raw
            // Spaces at the end do not count, unless the last one is written "\ ".
            while line.hasSuffix(" "), !line.hasSuffix("\\ ") { line.removeLast() }
            if line.isEmpty || line.hasPrefix("#") { continue }
            let back = line.hasPrefix("!")
            if back || line.hasPrefix("\\#") || line.hasPrefix("\\!") { line.removeFirst() }
            let dirOnly = line.hasSuffix("/")
            while line.hasSuffix("/") { line.removeLast() }
            if !line.isEmpty, let what = Self.read(line) { rules.append(Rule(what: what, base: at, back: back, dirOnly: dirOnly)) }
        }
    }

    /// Whether the path itself is ignored; what lies above it is the caller's to ask first.
    func has(_ path: String, dir: Bool) -> Bool {
        for rule in rules.reversed() where !rule.dirOnly || dir {
            if rule.base.isEmpty {
                if rule.fits(path) { return !rule.back }
            } else if path.hasPrefix(rule.base + "/"), rule.fits(String(path.dropFirst(rule.base.count + 1))) { return !rule.back }
        }
        return false
    }

    private static func read(_ line: String) -> Rule.What? {
        let anchored = line.contains("/"), special = { (text: Substring) in text.contains { "*?[\\".contains($0) } }
        let line = line.hasPrefix("/") ? line.dropFirst() : line[...]
        if !special(line) { return anchored ? .path(String(line)) : .name(String(line)) }
        if !anchored, line.hasPrefix("*"), !special(line.dropFirst()) { return .ending(String(line.dropFirst())) }
        return pattern(Array(line), anchored: anchored).map { .pattern($0) }
    }

    /// None for a class git would not read either.
    private static func pattern(_ line: [Character], anchored: Bool) -> Rule.Pattern? {
        var out = anchored ? "^" : "^(?:.*/)?"
        var i = 0
        while i < line.count {
            let c = line[i], next = i + 1 < line.count ? line[i + 1] : nil
            if c == "*", next != "*" {
                out += "[^/]*"
            } else if c == "*" {
                let before = i == 0 || line[i - 1] == "/"
                i += 1
                if before, i + 1 < line.count, line[i + 1] == "/" { // "**/x" and "a/**/b"
                    out += "(?:.*/)?"
                    i += 1
                } else { out += before && i + 1 == line.count ? ".+" : "[^/]*" }
            } else if c == "?" {
                out += "[^/]"
            } else if c == "[", let end = line.indices.dropFirst(i + 2).first(where: { line[$0] == "]" }) {
                var set = String(line[(i + 1)..<end])
                if set.hasPrefix("!") { set = "^" + set.dropFirst() }
                out += "[" + set.map { "\\[&".contains($0) ? "\\\($0)" : String($0) }.joined() + "]"
                i = end
            } else {
                if c == "\\", next != nil { i += 1 }
                out += NSRegularExpression.escapedPattern(for: String(line[i]))
            }
            i += 1
        }
        guard let asWritten = try? NSRegularExpression(pattern: out + "\\z"),
              let inAnyCase = try? NSRegularExpression(pattern: out + "\\z", options: .caseInsensitive) else { return nil }
        return .init(asWritten: asWritten, inAnyCase: inAnyCase)
    }
}
