import Foundation

// Why a backup, a restore or an import failed, in words a person can act on. The server passes on what
// the database's own tools printed; what nobody has put into words yet stays as they wrote it. The same
// words as the dashboard's (web/src/features/backups/reasons.ts).
enum BackupReason {
    private typealias Known = [(is: String, says: @Sendable ([String?]) -> String)]

    /// The database itself, and the server it stands on.
    private static let here: Known = [
        ("no space left on device", { _ in "The server’s disk is full. Make room on it, then try again." }),
        ("password authentication failed|access denied for user|authentication failed|WRONGPASS|NOAUTH", { _ in "The database refuses the password in its variables: it was changed in only one of the two places." }),
        ("system is starting up", { _ in "The database was still starting." }),
        ("system is shutting down", { _ in "The database was stopping." }),
        ("system is in recovery mode", { _ in "The database had crashed and was recovering." }),
        (#"no such container|container \S+ is not running"#, { _ in "It was stopped or deployed again meanwhile." }),
        ("connection refused|can't connect to|could not connect", { _ in "The database did not answer." }),
        (#"extension "([^"]+)" is not available|could not access file "(?:\$libdir/)?([^"]+)""#, { "The extension \($0[1] ?? $0[2] ?? "") is missing in the database’s image." }),
        (#"exit(?:ed with code)? 137\b"#, { _ in "It was stopped from outside, most likely for lack of memory." }),
        ("dump produced no data", { _ in "It came out empty." }),
        ("deadline exceeded", { _ in "It took too long and was stopped." }),
        ("^node is offline$", { _ in "Its server is offline." }),
    ]

    /// The database elsewhere that an import reads from. While it cannot be read, nothing here changes.
    private static let there: Known = [
        (#"translate host name "([^"]+)"|server host '([^']+)'|lookup (\S+?)(?: on \S+)?: no such host| at (\S+):\d+: name (?:does not resolve|or service not known)"#,
         { "There is no server named \($0.dropFirst().compactMap { $0 }.first ?? "")." }),
        ("password authentication failed|access denied for user|authentication failed|WRONGPASS|NOAUTH", { _ in "The other database refuses this user or password." }),
        (#"database "([^"]+)" does not exist"#, { "There is no database named \($0[1] ?? "") there." }),
        (#"server version: (\d+)[^;]*; pg_dump version: (\d+)"#, { "The other database is PostgreSQL \($0[1] ?? ""), this one \($0[2] ?? ""). It can only be copied into one that is as new." }),
        (#"connection refused|can't connect to .*\((?:61|111)\)"#, { _ in "The other database refuses the connection. Check its address and its port." }),
        ("time(?:d )?out|deadline exceeded|no route to host|network is unreachable|can't connect to|could not connect", { _ in "The other database does not answer. Check its address, and that it lets this server in." }),
    ]

    private static func find(_ known: Known, _ text: String) -> String? {
        for (pattern, says) in known {
            if let groups = text.groups(pattern, options: .caseInsensitive) { return says(groups) }
        }
        return nil
    }

    /// What wraps a tool's own words: how it was called, and the number it ended with.
    private static func bare(_ text: String) -> String {
        text.replacing(#/^(?:(?:(?:dump|restore|the archiver) exited with code \d+|restore failed|exit \d+|pg_\w+: error): *)+/#.ignoresCase(), with: "")
    }

    /// Why something failed.
    static func of(_ text: String?) -> String {
        // MySQL's log is read like a backup, file by file.
        let error = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing(#/^replay the binary log: \S+\.\d+: the backup's (file|copy)/#) { $0.1 == "file" ? "a file of the log" : "the log's copy" }
        if let parts = error.groups(#"^(.*elsewhere (?:could not|cannot) be read: )([\s\S]+)$"#), let before = parts[1], let answer = parts[2] {
            return sentence(before + StorageProblem.reason(answer).replacing(#/^The storage/#, with: "the storage"))
        }
        if let known = find(here, error) { return known }
        let own = sentence(StorageProblem.withoutFiles(bare(error)))
        return own.isEmpty ? "The server gave no reason." : own
    }

    /// The safety backup, or the first look at the other database, failed: nothing was touched.
    private static let untouched = "^(nothing was changed|safety backup failed, nothing was copied|safety backup before restore failed, restore aborted|the backup of the current contents failed, so nothing was restored): "

    /// Why data was not brought back, and whether what was there is certainly as it was. `kind` is
    /// backup, moment or import.
    static func restore(_ kind: String, _ error: String) -> (reason: String, unchanged: Bool) {
        let begins = error.groups(untouched), text = begins?[0].map { String(error.dropFirst($0.count)) } ?? error
        if let what = begins?[1], what != "nothing was changed" { return ("What it holds now could not be backed up first. \(of(text))", true) }
        // Its own address is this one's: what failed there is on the side that is written to.
        let other = kind == "import" && !text.contains("\"127.0.0.1\"") ? find(there, text) : nil
        return (other ?? of(text), begins != nil || other != nil)
    }

    /// What keeps a copy from the storage elsewhere: most often the storage, else what is read here to copy it.
    static func elsewhere(_ error: String) -> String { StorageProblem(error) == nil ? of(error) : StorageProblem.reason(error) }

    private static let schemes = ["postgres": ["postgresql", "postgres"], "mysql": ["mysql", "mariadb"], "mongo": ["mongodb", "mongodb+srv"], "redis": ["redis", "rediss", "valkey"]]

    /// What is wrong with the address of a database to import from, where that can be seen before it is asked.
    static func address(_ address: String, engine: String, railway: String? = nil) -> String? {
        let known = schemes[engine] ?? schemes["postgres"]!
        guard let parts = address.groups(#"^([a-z+]+)://(.+)$"#), let scheme = parts[1], let rest = parts[2], known.contains(scheme) else { return "It begins with \(known[0])://" }
        let host = rest.groups(#"^(?:[^/?#]*@)?(\[[^\]]*\]|[^:/?#,]*)"#)?[1] ?? ""
        if host.isEmpty { return "It names no server" }
        if host.groups(#"^(localhost|127\.[\d.]+|\[::1\])$"#, options: .caseInsensitive) != nil { return "\(host) is this database itself: enter an address its server can reach" }
        if host.groups(#"\.railway\.internal$"#, options: .caseInsensitive) != nil { return "\(host) only works inside Railway\(railway.map { ": use \($0)" } ?? "")" }
        return nil
    }

    /// The words the server's messages begin with when they do not begin with a name. A message that
    /// begins with one of a service, a host or a field keeps it as it is written.
    private static let openers = #"^(a|actor|add|already|an|another|approve|at|automatic|base|before|between|block|branch|cancel|cannot|category|change|check|checksum|choose|collection|commit|connect|connection|copy|could|cross-origin|databases|deploy|deployment|device|each|email|enter|environment|every|filters|final|from|give|grant|high|internal|invalid|it|its|joining|key|kind|login|missing|mode|name|names|no|not|nothing|one|only|paste|plain|point-in-time|previews|public|put|query|read|rebuilds|repo|requiring|restore|role|rows|say|send|set|setup|some|start|step|stop|streaming|table|test|that|the|there|these|this|threshold|token|too|traffic|turn|two-step|type|unknown|unreadable|until|update|upload|variable|wait|you|your)(?=[\s,:'’]|$)"#

    /// The server's message as a sentence on the screen (web/src/lib/sentence.ts).
    static func sentence(_ message: String) -> String {
        let text = message.swapping(#"(?<=\p{L})'(?=\p{L})"#, "’")
        return text.has(openers) ? text.sentence : text
    }
}
