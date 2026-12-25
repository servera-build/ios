import Foundation

/// What a service starts with: a command that a shell runs, or a program and its arguments that run without
/// one (ADR 0132). It is one setting to a person, and one line (web/src/lib/startCommand.ts).
enum StartCommand {
    /// What a shell takes as one word as it stands.
    private static let plain = try! NSRegularExpression(pattern: #"^[^\s\x{0B}\x{FEFF}'"\\$`!*?\[\]{}()<>|\&;#~]+\z"#)
    private static let variable = try! NSRegularExpression(pattern: #"\$\{\{\s*([A-Za-z_][A-Za-z0-9_]*)\s*\}\}"#)

    private static func word(_ text: String) -> String {
        if plain.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil { return text }
        return "'\(text.replacingOccurrences(of: "'", with: #"'\''"#, options: .literal))'"
    }

    /// Arguments in one line, as a shell would be given them: an edited line is an ordinary start command, with
    /// a shell around it. A ${{NAME}} is therefore the variable that a shell reads.
    static func written(_ args: [String]) -> String {
        args.map { arg in
            let whole = arg as NSString, names = variable.matches(in: arg, range: NSRange(location: 0, length: whole.length))
            if names.isEmpty { return word(arg) }
            var line = "", from = 0
            func rest(to end: Int) { if end > from { line += word(whole.substring(with: NSRange(location: from, length: end - from))) } }
            for name in names {
                rest(to: name.range.location)
                line += "\"$\(whole.substring(with: name.range(at: 1)))\""
                from = NSMaxRange(name.range)
            }
            rest(to: whole.length)
            return line
        }
        .joined(separator: " ")
    }

    private static func args(_ config: JSONValue) -> [String] { (config["deploy.startArgs"].array ?? []).compactMap(\.string) }

    /// What a service starts with, in one line; empty when that is its image's own.
    static func text(_ config: JSONValue) -> String {
        if let command = config["deploy.startCommand"].string, !command.isEmpty { return command }
        return written(args(config))
    }

    /// Whether it runs without a shell.
    static func isList(_ config: JSONValue) -> Bool { !args(config).isEmpty }

    /// Puts a typed line into the settings: a start command, or the arguments that run now, once it is their line again.
    static func take(_ typed: String, into config: inout JSONValue, running: JSONValue?) {
        var command = JSONValue.text(typed), list: [JSONValue] = []
        if let running, typed == text(running) {
            command = running["deploy.startCommand"]
            list = running["deploy.startArgs"].array ?? []
        }
        config["deploy.startCommand"] = command
        // The server keeps a list that it is not told of, so an empty one takes it away. One from before lists
        // refuses the word, and has none to take away.
        if !list.isEmpty || !config["deploy.startArgs"].isNull { config["deploy.startArgs"] = .array(list) }
    }
}
