import SwiftUI

extension String {
    /// A long address goes on in the next line between its parts: before a dot, a colon, a slash or an at sign, and after
    /// a hyphen. Without a place to break it is given a hyphen, which reads as part of it.
    var breaking: String {
        replacingOccurrences(of: #"(?<=[^\s/:])(?=[.:/@][\w*])|(?<=\w[-_+])(?=\w)"#, with: "\u{200B}", options: .regularExpression)
    }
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
        // No language: a word that does not fit would get the hyphen of its own.
        .typesettingLanguage(.init(languageCode: Locale.LanguageCode("zxx")))
        .accessibilityLabel(name)
    }
}
