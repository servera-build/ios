import Foundation

/// A regular expression that is read once and says what it caught.
struct AddPattern: @unchecked Sendable {
    private let expression: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        // The patterns are written below, not typed by anyone.
        expression = try! NSRegularExpression(pattern: pattern, options: options)
    }

    /// The first match and its groups; nil for a group that took no part.
    func first(in text: String) -> [String?]? {
        let whole = NSRange(text.startIndex..., in: text)
        guard let match = expression.firstMatch(in: text, range: whole) else { return nil }
        return (0..<match.numberOfRanges).map { i in Range(match.range(at: i), in: text).map { String(text[$0]) } }
    }

    func fits(_ text: String) -> Bool { expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }

    /// Where each match begins, counted in UTF-16 units.
    func places(in text: String) -> [Int] { expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map(\.range.location) }

    func replacing(in text: String, with template: String) -> String {
        expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}

extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Without the slashes at its ends.
    var unslashed: String { trimmingCharacters(in: CharacterSet(charactersIn: "/")) }

    var withoutGit: String { hasSuffix(".git") ? String(dropLast(4)) : String(self) }
}
