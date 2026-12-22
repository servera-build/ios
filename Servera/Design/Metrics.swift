import SwiftUI

/// The few sizes everything is made of (docs/design.md, "Sizes").
enum Size {
    #if os(macOS)
    /// The bar is the window's title bar: its height keeps the window's buttons in the middle.
    static let bar: CGFloat = 52
    static let button: CGFloat = 36
    static let field: CGFloat = 40
    /// The one thing to do on a page that has nothing else yet, and a form's main button on a phone.
    static let tall: CGFloat = 44
    /// What a finger or a pointer can press, however small it is drawn.
    static let target: CGFloat = 32
    #else
    static let bar: CGFloat = 56
    static let button: CGFloat = 38
    static let field: CGFloat = 50
    static let tall: CGFloat = 50
    static let target: CGFloat = 44
    #endif
    static let smallButton: CGFloat = 32
    static let row: CGFloat = 52
    static let icon: CGFloat = 18
    /// From this width on a page is a laptop's: the places in the bar, words beside panes.
    static let wide: CGFloat = 700
    /// From here on the bar has room for every name of the path and the state's words.
    static let roomy: CGFloat = 1100
}

/// How wide the content is: a column to read, more for what stands side by side, or all of it.
enum PageWidth {
    case column, frame, wide, full

    var points: CGFloat? {
        switch self {
        case .column: 656
        case .frame: 912
        case .wide: 1056
        case .full: nil
        }
    }
}

extension EnvironmentValues {
    /// The window has a laptop's room (Size.wide): the bar carries the places, panes stand beside
    /// their list.
    @Entry var isWide = false
    /// How much of the window's foot the places take on a phone: toasts show above them.
    @Entry var foot: CGFloat = 0
}
