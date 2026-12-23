import SwiftUI

extension String {
    /// A long address goes on in the next line between its parts: before a dot, a colon, a slash or an at sign, and after
    /// a hyphen. Without a place to break it is given a hyphen, which reads as part of it.
    var breaking: String {
        replacingOccurrences(of: #"(?<=[^\s/:])(?=[.:/@][\w*])|(?<=\w[-_+])(?=\w)"#, with: "\u{200B}", options: .regularExpression)
    }

    /// The same in a sentence: a short name, or a version, goes to the next line in one piece. In very large type a
    /// line does not hold those either.
    func breaking(at size: DynamicTypeSize) -> String {
        guard contains(" "), !size.isAccessibilitySize else { return breaking }
        return split(separator: " ", omittingEmptySubsequences: false).map { $0.count > 20 ? String($0).breaking : String($0) }.joined(separator: " ")
    }
}

extension View {
    /// Without a language a word that does not fit gets no hyphen, which would read as part of a name.
    func unhyphenated(_ on: Bool = true) -> some View { typesettingLanguage(.init(languageCode: Locale.LanguageCode("zxx")), isEnabled: on) }
}

/// A name of the net, or of an image, which breaks between its parts where it has to break.
struct HostName: View {
    let name: String
    /// Pressing it opens it elsewhere: an arrow follows its last word.
    var opens = false
    private static let arrow = DSIcons.arrowUpRight.image(16)

    init(_ name: String, opens: Bool = false) {
        self.name = name
        self.opens = opens
    }

    var body: some View {
        Group {
            if opens { Text("\(Text(name.breaking))\(Text("\u{2060}\u{00A0}\(Text(Self.arrow).baselineOffset(-3))").foregroundStyle(.fgSubtle).underline(false))") } else { Text(name.breaking) }
        }
        .lineSpacing(3)
        .unhyphenated()
        .accessibilityLabel(name)
    }
}
