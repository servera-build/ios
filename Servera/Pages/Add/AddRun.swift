import Foundation

/// A `docker run` command, as a README gives it, written as the Compose file that starts the same: the
/// import then carries its ports, volumes and variables, and names what it cannot
/// (web/src/features/add/dockerRun.ts).
enum AddRun {
    /// Options that stand alone; any other is followed by its value.
    private static let alone: Set = ["detach", "init", "interactive", "no-healthcheck", "oom-kill-disable", "privileged", "publish-all", "quiet", "read-only", "rm", "sig-proxy", "tty"]
    private static let short: [Character: String] = [
        "d": "detach", "e": "env", "h": "hostname", "i": "interactive", "l": "label", "m": "memory", "p": "publish", "P": "publish-all", "q": "quiet", "t": "tty", "u": "user", "v": "volume", "w": "workdir",
    ]

    /// Stands for what the shell would have worked out: "$(openssl rand -hex 32)".
    private static let workedOut = "\u{E000}"
    private static func known(_ value: String) -> Bool { !value.contains(workedOut) }

    private static let goesOn = AddPattern(#"\s*\\\s*\n\s*"#)
    private static let command = AddPattern(#"^\s*(?:\$\s+|sudo\s+)*((?:docker|podman)\s+(?:container\s+)?run\s.+)$"#, .anchorsMatchLines)
    private static let upToRun = AddPattern(#"^.*?\srun\s+"#)
    private static let here = AddPattern(#"\$\(\s*pwd\s*\)|\$\{?PWD\}?"#, .caseInsensitive)
    private static let shell = AddPattern(#"\$\([^()]*\)|`[^`]*`"#)
    private static let long = AddPattern(#"^--([\w-]+)(?:=(.*))?$"#, .dotMatchesLineSeparators)
    private static let named = AddPattern(#"^\w[^:]*:"#)
    private static let beforeName = AddPattern("^[^a-z0-9]+")
    private static let notInName = AddPattern("[^a-z0-9_-]+")
    private static let ofThatMachine = AddPattern("^[^:]*[$\u{E000}][^:]*")

    /// The command in one line, wherever in a text it stands: a line that ends in "\" goes on in the next.
    static func line(in text: String) -> String? { command.first(in: goesOn.replacing(in: text, with: " "))?[1] }

    static func read(_ text: String) -> (image: String, content: String)? {
        guard let line = Self.line(in: text) else { return nil }
        let words = split(shell.replacing(in: here.replacing(in: upToRun.replacing(in: line, with: ""), with: "."), with: workedOut))

        var options: [(name: String, value: String)] = []
        var i = 0
        func next() -> String {
            i += 1
            return i < words.count ? words[i] : ""
        }
        while i < words.count, words[i].hasPrefix("-") {
            if let long = long.first(in: words[i]), let name = long[1] {
                options.append((name, long[2] ?? (alone.contains(name) ? "true" : next())))
            } else {
                // "-it", "-p80:80", "-dp 80:80"
                let letters = words[i].dropFirst()
                if let at = letters.firstIndex(where: { !alone.contains(short[$0] ?? String($0)) }) {
                    var value = letters[letters.index(after: at)...]
                    if value.hasPrefix("=") { value.removeFirst() }
                    options.append((short[letters[at]] ?? String(letters[at]), value.isEmpty ? next() : String(value)))
                }
            }
            i += 1
        }
        guard i < words.count, !words[i].isEmpty else { return nil }
        let image = words[i]

        func given(_ name: String) -> [String] { options.filter { $0.name == name }.map(\.value) }
        func every(_ name: String) -> [String] { given(name).filter(known) }
        func one(_ name: String) -> String? { every(name).last }
        func list(_ values: [String]) -> Yaml { .list(values) }
        func said(_ name: String) -> Yaml? { one(name).map(Yaml.text) }
        let mounts = given("volume").map(bind) + given("mount").compactMap(mounted)
        let volumes = mounts.filter(named.fits).map { String($0.prefix { $0 != ":" }) }
        let network = one("network") ?? one("net")
        let name = notInName.replacing(in: beforeName.replacing(in: (one("name") ?? AddNames.image(image)).lowercased(), with: ""), with: "-")

        let service: [(String, Yaml?)] = [
            ("image", .text(image)),
            // Lists, as Docker runs both without a shell.
            ("entrypoint", list(one("entrypoint").map { [$0] } ?? [])),
            ("command", list(words[(i + 1)...].filter(known))),
            ("ports", list(every("publish"))),
            ("expose", list(every("expose"))),
            ("volumes", list(mounts)),
            ("environment", .map(once(given("env").map(variable)))),
            ("env_file", list(every("env-file"))),
            ("user", said("user")),
            ("working_dir", said("workdir")),
            ("restart", said("restart")),
            ("cpus", said("cpus")),
            ("mem_limit", said("memory")),
            ("shm_size", said("shm-size")),
            ("healthcheck", .map([("test", list(one("health-cmd").map { ["CMD-SHELL", $0] } ?? []))])),
            // Not carried over, and said so in the import.
            ("network_mode", network == "host" ? .text("host") : nil),
            ("privileged", one("privileged") == "true" ? .yes : nil),
            ("cap_add", list(every("cap-add"))),
            ("devices", list(every("device"))),
            ("gpus", one("gpus").flatMap { $0.isEmpty ? nil : .text("all") }),
        ]
        return (image, Yaml.map([("services", .map([(name, .map(service))])), ("volumes", .map(once(volumes.map { ($0, .nothing) })))]).written())
    }

    /// The words of a command, as a shell tells them apart, up to where the next one begins. A "$" that it
    /// would leave alone is doubled, as Compose writes one.
    private static func split(_ command: String) -> [String] {
        let all = Array(command)
        var words: [String] = []
        var word: String?
        var quote: Character?
        var i = 0
        while i < all.count {
            let c = all[i]
            if c == "\\", quote != "'", quote == nil || i + 1 < all.count && "\"\\$".contains(all[i + 1]) {
                i += 1
                word = (word ?? "") + (i < all.count ? all[i] == "$" ? "$$" : String(all[i]) : "")
            } else if let open = quote {
                if c == open { quote = nil } else { word = (word ?? "") + (open == "'" && c == "$" ? "$$" : String(c)) }
            } else if c == "\"" || c == "'" {
                quote = c
                word = word ?? ""
            } else if c.isWhitespace {
                if let word { words.append(word) }
                word = nil
            } else if ";&|<>".contains(c) || c == "#" && word == nil {
                break
            } else {
                word = (word ?? "") + String(c)
            }
            i += 1
        }
        return words + (word.map { [$0] } ?? [])
    }

    /// "KEY=value"; a key alone, or a value the shell would have worked out, is asked for.
    private static func variable(_ text: String) -> (String, Yaml?) {
        guard let at = text.firstIndex(of: "=") else { return (text, .text("${\(text)}")) }
        let key = String(text[..<at]), value = String(text[text.index(after: at)...])
        return (key, .text(known(value) ? value : "${\(key)}"))
    }

    /// Each key once, where it was first said, with what was said last.
    private static func once(_ pairs: [(String, Yaml?)]) -> [(String, Yaml?)] {
        var kept: [(String, Yaml?)] = []
        for pair in pairs { if let at = kept.firstIndex(where: { $0.0 == pair.0 }) { kept[at] = pair } else { kept.append(pair) } }
        return kept
    }

    /// A folder of the machine is one wherever it is; its path may be one that only that machine knows.
    private static func bind(_ volume: String) -> String { ofThatMachine.replacing(in: volume, with: ".") }

    /// "type=volume,source=data,target=/data" as "data:/data".
    private static func mounted(_ mount: String) -> String? {
        var parts: [String: String] = [:]
        for part in mount.split(separator: ",") {
            let sides = part.components(separatedBy: "=")
            if sides.count > 1 { parts[sides[0]] = sides[1] }
        }
        guard let target = parts["target"] ?? parts["destination"] ?? parts["dst"], parts["type"] != "tmpfs" else { return nil }
        return (parts["source"] ?? parts["src"]).map { bind("\($0):\(target)") } ?? target
    }
}

/// YAML with every text in quotes, as JSON writes them; what is not there is left out.
private indirect enum Yaml {
    case text(String), yes, nothing, list([String]), map([(String, Yaml?)])

    func written(_ indent: String = "") -> String {
        guard case .map(let pairs) = self else { return "" }
        return pairs.map { key, value in
            let name = "\(indent)\(key):"
            switch value {
            case nil: return ""
            case .nothing: return "\(name)\n"
            case .yes: return "\(name) true\n"
            case .text(let text): return "\(name) \(Self.quoted(text))\n"
            case .list(let values): return values.isEmpty ? "" : "\(name)\n" + values.map { "\(indent)  - \(Self.quoted($0))\n" }.joined()
            case .map:
                let inside = value!.written(indent + "  ")
                return inside.isEmpty ? "" : "\(name)\n\(inside)"
            }
        }.joined()
    }

    private static func quoted(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case _ where scalar.value < 0x20: out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}
