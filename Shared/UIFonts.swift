import SwiftUI

/// The text styles the shared screens use, as `.font(.ui.subheadline)`. On the iPhone they are the
/// system's own text styles, unchanged. On the Mac, where those styles are 10–11 points, they are
/// the dashboard's type scale (web/src/index.css): 13 for body text, 12 for captions, 14 and 18 for
/// headings (docs/mac-design.md).
enum UIFonts {
    #if os(macOS)
    static var largeTitle: Font { .system(size: 28, weight: .bold) }
    static var title: Font { .system(size: 22, weight: .semibold) }
    static var title2: Font { .system(size: 18, weight: .semibold) }
    static var title3: Font { .system(size: 18) }
    static var headline: Font { .system(size: 14, weight: .semibold) }
    static var body: Font { .system(size: 13) }
    static var callout: Font { .system(size: 13) }
    static var subheadline: Font { .system(size: 13) }
    static var footnote: Font { .system(size: 12) }
    static var caption: Font { .system(size: 12) }
    static var caption2: Font { .system(size: 11) }
    #else
    static var largeTitle: Font { .largeTitle }
    static var title: Font { .title }
    static var title2: Font { .title2 }
    static var title3: Font { .title3 }
    static var headline: Font { .headline }
    static var body: Font { .body }
    static var callout: Font { .callout }
    static var subheadline: Font { .subheadline }
    static var footnote: Font { .footnote }
    static var caption: Font { .caption }
    static var caption2: Font { .caption2 }
    #endif
}

extension Font {
    /// The shared screens' text styles (UIFonts).
    static var ui: UIFonts.Type { UIFonts.self }
}
