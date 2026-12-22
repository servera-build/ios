import Foundation

// What a function's Code and Overview read and write (ADR 0067), named as the OpenAPI document names
// them: FunctionCode, File, FunctionAnswer, FunctionActivity, Invocation.

/// GET and PUT /services/{id}/code: a function's files, and where they come from.
struct FnCode: Codable, Sendable, Equatable {
    var runtime: String
    var runtimeVersion: String
    var bundle: String?
    var files: [FnFile]
    /// Set when the files are a folder of a repository: read here, changed there.
    var repo: String?
    var branch: String?
    var rootDir: String?
    var commit: String?
}

/// One file of a function, its path relative to the function's root.
struct FnFile: Codable, Sendable, Equatable, Hashable {
    var path: String
    var content: String
}

/// PUT /services/{id}/code: every file of the function (a file left out is removed).
struct FnPutCode: Encodable, Sendable {
    let files: [FnFile]
    /// The bundle they were made from: when somebody saved another since, the answer is 412.
    let base: String?
}

extension APIClient {
    /// Saves a function's files, made from `base`. An older installation knows no base and refuses to be told one.
    func save(code files: [FnFile], base: String?, of service: UUID, query: [String: String]) async throws -> FnCode {
        let path = "/services/\(service.uuidString)/code", base = base.flatMap { $0.isEmpty ? nil : $0 }
        do { return try await call("PUT", path, query: query, body: FnPutCode(files: files, base: base)) } catch let error as APIError
            where base != nil && error.message?.contains(#"unknown field "base""#) == true {
            return try await call("PUT", path, query: query, body: FnPutCode(files: files, base: nil))
        }
    }
}

/// POST /services/{id}/invoke: one request to the running function.
struct FnInvoke: Encodable, Sendable {
    let method: String
    let path: String
    let body: String?
    let headers: [String: String]?
}

/// The function's answer to a test request.
struct FnAnswer: Decodable, Sendable, Equatable {
    let status: Int
    let headers: [String: String]
    let body: String
    let durationMs: Int
    let truncated: Bool?
}

/// GET /services/{id}/function-activity: what a serverless function's gateway saw.
struct FnActivity: Decodable, Sendable, Equatable {
    let serverless: Bool
    let running: Int
    let paused: Int
    let starting: Int
    let inFlight: Int
    let requests: Int
    let errors: Int
    let coldStarts: Int
    let lastError: String?
    let recent: [FnInvocation]?
}

/// One request a serverless function answered (or did not: status 0).
struct FnInvocation: Decodable, Sendable, Equatable, Hashable {
    /// Unix milliseconds.
    let at: Int64
    let method: String
    let path: String
    let status: Int
    let durationMs: Int
    let cold: Bool?
    let instance: Int

    var date: Date { Date(timeIntervalSince1970: TimeInterval(at) / 1000) }
}

/// GET /services/{id}/variables, the part the editor offers as completions.
struct FnVariables: Decodable, Sendable {
    struct Variable: Decodable, Sendable { let key: String }
    let variables: [Variable]
    let provided: [String]

    /// The function's own names first, then the ones Servera provides, as the dashboard orders them.
    var names: [String] {
        var seen = Set<String>()
        return (variables.map(\.key).sorted() + provided.sorted()).filter { seen.insert($0).inserted }
    }
}

/// The rules of a function's files.
enum FnRules {
    private static let entries: Set = ["index.ts", "index.tsx", "index.js", "index.mjs", "main.ts", "main.js", "main.py", "main.go", "index.php"]

    /// The file a function starts from.
    static func entry(_ files: [FnFile]) -> String? { files.first { entries.contains($0.path) }?.path }

    /// Why a function cannot have a file of this name (internal/codebundle), or nil.
    static func problem(with path: String, taken: [String]) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false), lower = path.lowercased(), others = taken.map { $0.lowercased() }
        if others.contains(lower) { return "There is a file with this name." }
        if others.contains(where: { $0.hasPrefix("\(lower)/") || lower.hasPrefix("\($0)/") }) { return "A file and a folder cannot have the same name." }
        if parts.count > 4 { return "At most three folders deep." }
        return parts.allSatisfy { $0.range(of: "^[A-Za-z0-9_][A-Za-z0-9._-]{0,99}$", options: .regularExpression) != nil } ? nil : "Use letters, digits, dots, dashes and underscores."
    }

    /// A path as typed, without spaces around it or a leading ./ or /.
    static func clean(_ path: String) -> String {
        path.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: #"^\.?/+"#, with: "", options: .regularExpression)
    }

    /// The indent a file's language uses.
    static func indent(_ path: String) -> String {
        path.hasSuffix(".py") || path.hasSuffix(".php") ? "    " : path.hasSuffix(".go") ? "\t" : "  "
    }
}

/// What was done to a file and is not deployed.
enum FnEdit: Equatable {
    case text(String)
    case removed
}

/// A request for the function, as it is written.
struct FnRequest: Equatable {
    var method = "GET"
    var path = "/"
    var body = ""
}

/// A function on someone's desk: what was written and is not deployed, the file that is open, the
/// request to try it with. It stays while the app runs, so that a look at the log costs nothing.
@MainActor
@Observable
final class FnDesk {
    var edits: [String: FnEdit] = [:]
    /// The code the edits belong to: what they began with, or what was saved since and does not touch them.
    /// It outlives a discard, which can be put back.
    var base: FnCode?
    var open: String?
    var testing = false
    var request = FnRequest()

    private static var all: [String: FnDesk] = [:]

    static func of(_ service: UUID, _ environment: UUID?) -> FnDesk {
        let key = "\(service)/\(environment?.uuidString ?? "")"
        if let desk = all[key] { return desk }
        let desk = FnDesk()
        all[key] = desk
        return desk
    }

    /// The files as they will be: the one it starts from first, the others by name.
    func files(_ saved: [FnFile]) -> [FnFile] {
        var all = Dictionary(saved.map { ($0.path, $0.content) }) { a, _ in a }
        for (path, edit) in edits { if case .text(let text) = edit { all[path] = text } else { all[path] = nil } }
        let files = all.map { FnFile(path: $0, content: $1) }, entry = FnRules.entry(files.sorted { $0.path < $1.path })
        return files.sorted { a, b in a.path == entry ? b.path != entry : b.path != entry && a.path.localizedStandardCompare(b.path) == .orderedAscending }
    }

    /// The files whose edits change something: one that was taken back, by hand or by a save, does not.
    func changed(_ saved: [FnFile]) -> Set<String> {
        let before = Dictionary(saved.map { ($0.path, $0.content) }) { a, _ in a }
        return Set(edits.filter { path, edit in
            switch edit {
            case .removed: before[path] != nil
            case .text(let text): before[path] != text
            }
        }.keys)
    }

    /// The edited files somebody else saved too, since the edits began: deployed as they are, theirs would be gone.
    func clashes(_ stored: FnCode) -> [String] {
        guard let base, base.bundle != stored.bundle else { return [] }
        func at(_ files: [FnFile], _ path: String) -> String? { files.first { $0.path == path }?.content }
        return changed(stored.files).filter { at(base.files, $0) != at(stored.files, $0) }.sorted()
    }

    /// The code is another one by now. What was saved is no edit any more; what is typed goes on from it,
    /// unless somebody else changed the same file.
    func follow(_ stored: FnCode) {
        settle(stored.files)
        if base?.bundle != stored.bundle, clashes(stored).isEmpty { base = stored }
    }

    /// Keeps only what still differs from what was saved.
    func settle(_ saved: [FnFile]) {
        let real = changed(saved)
        if real.count != edits.count { edits = edits.filter { real.contains($0.key) } }
    }
}

/// A JSON body indented two spaces, its keys in the order they came (as JSON.stringify does);
/// anything else as it is.
enum FnPretty {
    static func looksJSON(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return (t.hasPrefix("{") && t.hasSuffix("}")) || (t.hasPrefix("[") && t.hasSuffix("]"))
    }

    static func body(_ body: String) -> String {
        guard looksJSON(body), (try? JSONSerialization.jsonObject(with: Data(body.utf8))) != nil else { return body }
        var out = ""
        var depth = 0
        var inString = false
        var escaped = false
        let chars = Array(body)
        var i = 0
        func newline() { out += "\n" + String(repeating: "  ", count: depth) }
        while i < chars.count {
            let c = chars[i]
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                i += 1
                continue
            }
            switch c {
            case "\"":
                inString = true
                out.append(c)
            case "{", "[":
                // An empty object or array stays on its line.
                var j = i + 1
                while j < chars.count, chars[j].isWhitespace { j += 1 }
                if j < chars.count, chars[j] == (c == "{" ? "}" : "]") {
                    out += c == "{" ? "{}" : "[]"
                    i = j
                } else {
                    out.append(c)
                    depth += 1
                    newline()
                }
            case "}", "]":
                depth -= 1
                newline()
                out.append(c)
            case ",":
                out.append(c)
                newline()
            case ":":
                out += ": "
            case _ where c.isWhitespace:
                break
            default:
                out.append(c)
            }
            i += 1
        }
        return out
    }
}
