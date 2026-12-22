import SwiftUI

extension TypeStep {
    /// The system's own style this step is on an iPhone and an iPad, where the reader sets the size.
    var style: Font.TextStyle {
        switch self {
        case .micro: .caption
        case .caption: .footnote
        case .body: .callout
        case .lead: .body
        case .subtitle: .headline
        case .title: .title2
        case .heading: .title
        case .display, .hero: .largeTitle
        }
    }

    /// Large text stands closer, as on the dashboard.
    var tracking: CGFloat {
        switch self {
        case .micro, .caption, .body, .lead: 0
        case .subtitle: -0.01
        case .title: -0.015
        case .heading: -0.025
        case .display, .hero: -0.03
        }
    }
}

extension Font {
    /// A step of the type scale: the dashboard's size on the Mac, the reader's on an iPhone.
    static func step(_ step: TypeStep, _ weight: Font.Weight = .regular, mono: Bool = false) -> Font {
        #if os(macOS)
        .system(size: step.points, weight: weight, design: mono ? .monospaced : .default)
        #else
        .system(step.style, design: mono ? .monospaced : .default, weight: weight)
        #endif
    }
}

extension Text {
    /// Sets the text in a step of the type scale: `Text("Online").type(.heading, .semibold)`.
    func type(_ step: TypeStep, _ weight: Font.Weight = .regular, mono: Bool = false) -> Text {
        font(.step(step, weight, mono: mono)).tracking(mono ? 0 : step.points * step.tracking)
    }
}

extension View {
    /// The type of every text inside that does not set its own.
    func type(_ step: TypeStep, _ weight: Font.Weight = .regular, mono: Bool = false) -> some View {
        font(.step(step, weight, mono: mono))
    }
}
