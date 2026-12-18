import SwiftUI

/// lib/highlight.tsx: a small highlighter for the snippets the dashboard shows (shell commands,
/// JSON, Markdown and prose with `inline code`), in the .syn-* colours. Nothing is evaluated.
enum DSHighlight {
    enum Lang { case shell, json, markdown, prose }

    /// The language a snippet is in, as the dashboard picks it for its snippets.
    static func guess(_ code: String, title: String? = nil) -> Lang {
        if title?.hasSuffix(".md") == true { return .markdown }
        if code.trimmingCharacters(in: .whitespaces).hasPrefix("{") { return .json }
        return .shell
    }

    static func code(_ code: String, _ lang: Lang) -> AttributedString {
        var out = AttributedString()
        for (i, line) in code.components(separatedBy: "\n").enumerated() {
            if i > 0 { out += AttributedString("\n") }
            switch lang {
            case .shell: out += shell(line)
            case .json: out += json(line)
            case .markdown: out += markdown(line)
            case .prose: out += prose(line)
            }
        }
        return out
    }

    private static func span(_ text: some StringProtocol, _ color: Color?, bold: Bool = false) -> AttributedString {
        var s = AttributedString(String(text))
        if let color { s.foregroundColor = color }
        if bold { s.inlinePresentationIntent = .stronglyEmphasized }
        return s
    }

    private static let shellToken = try! NSRegularExpression(
        pattern: #"(\s+)|('[^']*'|"[^"]*")|(https?://[^\s'"`]+)|(\|\||&&|\||;|>|<)|(--?[A-Za-z][\w-]*(?:=\S+)?)|([A-Z_][A-Z0-9_]*=)|(\S+)"#)

    static func shell(_ line: String) -> AttributedString {
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("#") { return span(line, DS.synMuted) }
        var out = AttributedString()
        var commandNext = true
        let ns = line as NSString
        for m in shellToken.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let text = ns.substring(with: m.range)
            func has(_ group: Int) -> Bool { m.range(at: group).location != NSNotFound }
            if has(1) { out += span(text, nil); continue }
            if has(2) { out += span(text, DS.synStr) }
            else if has(3) { out += span(text, DS.synUrl) }
            else if has(4) { out += span(text, DS.synMuted); commandNext = true; continue }
            else if has(5) { out += span(text, DS.synFlag) }
            else if has(6) { out += span(text, DS.synKey); continue }
            else if commandNext {
                out += span(text, DS.synCmd)
                commandNext = text == "export" || text == "sudo"
                continue
            } else { out += span(text, nil) }
            commandNext = false
        }
        return out
    }

    private static let jsonToken = try! NSRegularExpression(pattern: #"("(?:[^"\\]|\\.)*")(\s*:)?|([{}\[\],:])|([^"{}\[\],:]+)"#)

    static func json(_ line: String) -> AttributedString {
        var out = AttributedString()
        let ns = line as NSString
        for m in jsonToken.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let text = ns.substring(with: m.range)
            if m.range(at: 1).location != NSNotFound {
                let colon = m.range(at: 2).location != NSNotFound
                out += span(ns.substring(with: m.range(at: 1)), colon ? DS.synKey : DS.synStr)
                if colon { out += span(ns.substring(with: m.range(at: 2)), DS.synMuted) }
            } else if m.range(at: 3).location != NSNotFound {
                out += span(text, DS.synMuted)
            } else {
                out += span(text, nil)
            }
        }
        return out
    }

    static func prose(_ line: String) -> AttributedString {
        var out = AttributedString()
        // Split on `code`, keeping the code spans.
        var rest = Substring(line)
        while let open = rest.firstIndex(of: "`"),
              let close = rest[rest.index(after: open)...].firstIndex(of: "`") {
            out += links(rest[..<open])
            out += span("`", DS.synMuted)
            out += shell(String(rest[rest.index(after: open)..<close]))
            out += span("`", DS.synMuted)
            rest = rest[rest.index(after: close)...]
        }
        out += links(rest)
        return out
    }

    private static let url = try! NSRegularExpression(pattern: #"https?://[^\s'"`)]+"#)

    private static func links(_ text: Substring) -> AttributedString {
        let s = String(text), ns = s as NSString
        var out = AttributedString()
        var at = 0
        for m in url.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += span(ns.substring(with: NSRange(location: at, length: m.range.location - at)), nil)
            out += span(ns.substring(with: m.range), DS.synUrl)
            at = m.range.location + m.range.length
        }
        out += span(ns.substring(from: at), nil)
        return out
    }

    static func markdown(_ line: String) -> AttributedString {
        if line.range(of: #"^#{1,6}\s"#, options: .regularExpression) != nil { return span(line, DS.synCmd, bold: true) }
        if let r = line.range(of: #"^(\s*)([-*]|\d+\.)(\s)"#, options: .regularExpression) {
            let head = String(line[r])
            let lead = head.prefix(while: { $0 == " " })
            let marker = head.dropFirst(lead.count).dropLast()
            return span(lead, nil) + span(marker, DS.synMuted) + span(" ", nil) + prose(String(line[r.upperBound...]))
        }
        return prose(line)
    }
}

/// The AI accent's edge (.ai-edge): a one-point line in the AI gradient along a box's top, 18 in
/// from its corners.
struct DSAIEdge: View {
    var body: some View {
        LinearGradient(colors: [.clear, DS.ai1, DS.ai2, DS.ai3, .clear], startPoint: .leading, endPoint: .trailing)
            .frame(height: 1)
            .opacity(0.9)
            .padding(.horizontal, 18)
            .accessibilityHidden(true)
    }
}
