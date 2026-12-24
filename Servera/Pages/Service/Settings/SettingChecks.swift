import Foundation

/// What a setting's field takes (Validate in the server's internal/model/config.go), and why not, in a
/// sentence. Nil when the text can be saved; empty leaves a setting unset.
enum SettingCheck {
    typealias Check = (String) -> String?

    static func whole(_ range: ClosedRange<Int>) -> Check {
        { text in
            text.isEmpty || text.allSatisfy(\.isASCIIDigit) && Int(text).map(range.contains) == true ? nil
                : "Use a whole number from \(Format.count(range.lowerBound)) to \(Format.count(range.upperBound))."
        }
    }

    /// Any amount, a fraction too, up to a most that makes sense.
    static func amount(upTo most: Double?) -> Check {
        { text in
            if text.isEmpty { return nil }
            if text.wholeMatch(of: /\d+(\.\d+)?/) != nil, let n = Double(text), n <= most ?? .infinity { return nil }
            return most.map { "Use a number up to \(Format.trim($0))." } ?? "Use a number."
        }
    }

    /// As Add reads it: its page or the command that pulls it names an image too.
    static func image(_ text: String) -> String? {
        text.isEmpty || AddUnderstand.readImage(text) != nil ? nil : "An image has a name like ghcr.io/owner/app:1.2, in lower case."
    }

    static func user(_ text: String) -> String? {
        text.isEmpty || text.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9_.-]{0,31}(:[A-Za-z0-9_][A-Za-z0-9_.-]{0,31})?/) != nil ? nil
            : "Use a name or a number, with an optional group: 1000:1000."
    }

    static func absolute(_ text: String) -> String? {
        text.isEmpty || text.hasPrefix("/") && text.count <= 255 ? nil : "Start with a slash: /app."
    }

    static func httpPath(_ text: String) -> String? { text.isEmpty || text.hasPrefix("/") ? nil : "Start with a slash: /health." }

    /// A folder or a file of the repository.
    static func inside(_ text: String) -> String? { text.contains("..") ? "It has to be inside the repository." : nil }

    static func staticFolder(_ text: String) -> String? {
        if text.hasPrefix("/") || text.split(separator: "/").contains("..") { return "It has to be inside the root directory, without a slash in front." }
        return text.wholeMatch(of: /[\p{L}\p{N}._@+~\/-]*/) != nil ? nil : "Use only letters, digits and . _ - @ + ~ /"
    }

    /// The address a cron job calls. What a variable holds is only known when it is sent.
    static func requestURL(_ text: String) -> String? {
        if text.isEmpty { return "It needs a URL to call." }
        if text.contains("${{") { return text.replacing(/\$\{\{[^{}]*\}\}/, with: "").contains(where: \.isWhitespace) ? "A URL has no spaces." : nil }
        return AddRequest.isAddress(text) ? nil : "Use a whole address: https://api.example.com/jobs."
    }

    static func headers(_ lines: [String]) -> String? {
        lines.first { $0.prefixMatch(of: /[A-Za-z0-9_!#$%&'*+.^`|~-]+:\s*\S/) == nil }.map { "Write “\($0.count > 24 ? "\($0.prefix(24))…" : $0)” as Name: value." }
    }

    static func requestSize(_ request: JSONValue) -> String? {
        let all = [request["url"].string ?? "", request["body"].string ?? ""] + (request["headers"].array ?? []).compactMap(\.string)
        return all.reduce(0) { $0 + $1.utf8.count } > 64 * 1024 ? "The URL, the headers and the body can have 64 KB together." : nil
    }

    /// Where a volume is mounted: a folder of its own.
    static func mountPath(_ text: String) -> String? {
        guard text.hasPrefix("/") else { return "Start with a slash: /data." }
        return text.allSatisfy { $0 == "/" } || text.split(separator: "/").contains("..") ? "Use a folder of its own, like /data." : nil
    }

    /// A domain and a port as they were meant, when an address was pasted: "https://shop.acme.dev:8080/cart".
    static func address(_ text: String) -> (hostname: String, port: String?) {
        let rest = text.trimmingCharacters(in: .whitespacesAndNewlines).replacing(/^[a-zA-Z]+:\/\//, with: "")
        guard let read = rest.prefixMatch(of: /([^\/:?#]*)(?::(\d+)(?=[\/?#]|$))?/) else { return ("", nil) }
        let typed = read.1.lowercased().replacing(/\.$/, with: "")
        // "müller.de" is stored as DNS has it: "xn--mller-kva.de".
        let hostname = typed.allSatisfy(\.isASCII) ? typed : URLComponents(string: "http://\(typed)")?.encodedHost ?? typed
        return (hostname, read.2.map(String.init))
    }

    /// Whether an address says how it is opened: the port in it is then the visitor's, not the service's.
    static func hasScheme(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).prefixMatch(of: /[a-zA-Z]+:\/\//) != nil }

    static func domain(_ text: String) -> String? {
        text.isEmpty || text.wholeMatch(of: /(\*\.)?([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]/) != nil ? nil
            : "A domain looks like app.example.com."
    }

    // MARK: Sizes

    /// "512 MB", "1.5 GB", "2g": what someone means by a size, in MB. A small bare number is gigabytes.
    static func memory(_ text: String) -> Double? {
        guard let m = text.trimmingCharacters(in: .whitespaces).lowercased().wholeMatch(of: /(\d+(?:[.,]\d+)?)\s*(m|mb|mib|g|gb|gib)?/),
              let n = Double(m.1.replacing(",", with: ".")) else { return nil }
        let inGB = m.2.map { $0.hasPrefix("g") } ?? (n < 64)
        return (inGB ? n * 1024 : n).rounded()
    }

    /// A limit as it is set, to the megabyte: 1536 is "1.5 GB", 1300 stays "1300 MB".
    static func memoryText(_ mb: Double) -> String {
        mb >= 1024 && (mb / 256).rounded() == mb / 256 ? "\(plain(mb / 1024)) GB" : "\(plain(mb)) MB"
    }

    static func memoryLimit(_ text: String) -> String? {
        if text.isEmpty { return nil }
        guard let mb = memory(text) else { return "Use a size like 512 MB or 2 GB." }
        return mb < 16 ? "Nothing runs in less than 16 MB." : nil
    }

    /// "0.5", "2 vCPU", "500m": a share of the server's processors.
    static func processors(_ text: String) -> Double? {
        guard let m = text.trimmingCharacters(in: .whitespaces).lowercased().wholeMatch(of: /(\d+(?:[.,]\d+)?|[.,]\d+)\s*(m|v?cpus?|cores?)?/),
              let n = Double("0" + m.1.replacing(",", with: ".")) else { return nil }
        return ((m.2 == "m" ? n / 1000 : n) * 100).rounded() / 100
    }

    static func processorText(_ cpus: Double) -> String { "\(plain(cpus)) vCPU" }

    static func processorLimit(_ text: String) -> String? {
        if text.isEmpty { return nil }
        guard let cpus = processors(text) else { return "Use a number of processors, like 0.5 or 2." }
        return cpus < 0.05 ? "Use at least 0.05." : nil
    }

    /// A number as it is typed: "1.5", "2", never grouped.
    static func plain(_ n: Double) -> String { n == n.rounded() ? String(Int(n)) : String(n) }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
