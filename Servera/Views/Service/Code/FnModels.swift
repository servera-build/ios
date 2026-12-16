import Foundation

// What a function's Code tab and its Overview section read and write (ADR 0067), named as the
// OpenAPI document names them: FunctionCode, File, FunctionAnswer, FunctionActivity, Invocation.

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

enum FnRules {
    /// The files a function starts from, in the order the dashboard looks for them.
    static let entries = ["index.ts", "index.tsx", "index.js", "index.mjs", "main.ts", "main.js", "main.py", "main.go", "index.php"]

    static let runtimeNames = ["bun": "Bun", "node": "Node", "python": "Python", "deno": "Deno", "go": "Go", "php": "PHP"]

    /// "Bun 1.3.14": the runtime and its version without the image's own revision.
    static func runtimeLabel(_ code: FnCode) -> String {
        let version = code.runtimeVersion.replacingOccurrences(of: #"-\d+$"#, with: "", options: .regularExpression)
        return "\(runtimeNames[code.runtime] ?? code.runtime) \(version)".trimmingCharacters(in: .whitespaces)
    }

    /// Why a new file's path cannot be used, or nil when it can (AddFileForm in CodeTab.tsx).
    static func problem(with path: String, taken: [String]) -> String? {
        if path.isEmpty { return nil }
        if taken.contains(where: { $0.lowercased() == path.lowercased() }) { return "There is a file with this name." }
        let pattern = #"^[A-Za-z0-9_][A-Za-z0-9._-]*(/[A-Za-z0-9_][A-Za-z0-9._-]*){0,3}$"#
        if path.range(of: pattern, options: .regularExpression) == nil { return "Letters, digits, . _ and -, with / between folders." }
        return nil
    }

    /// A path as typed, without spaces around it or a leading ./ or /.
    static func clean(_ path: String) -> String {
        path.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: #"^\.?/+"#, with: "", options: .regularExpression)
    }
}

/// A function's edits not deployed yet, kept while the app runs, so the panel can be rebuilt
/// (another tab, another service and back) without losing them.
struct FnDraft: Equatable {
    var edits: [String: String] = [:]
    var removed: Set<String> = []
    var added: [String] = []
    var open: String?
}

@MainActor
enum FnDrafts {
    static var all: [String: FnDraft] = [:]

    static func key(_ context: ServiceContext) -> String {
        "\(context.service.id.uuidString)/\(context.environmentID.uuidString)"
    }
}
