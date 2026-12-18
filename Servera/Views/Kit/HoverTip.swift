import SwiftUI

extension View {
    /// A tooltip on something that is not a control: a text, a dot, an icon. The Mac's help tags
    /// show only on controls, so there it is the dashboard's own tooltip, after 300 ms of hover;
    /// elsewhere it stays a help tag.
    @ViewBuilder
    func hoverTip(_ text: String?) -> some View {
        #if os(macOS)
        modifier(DSTooltipModifier(text: text))
        #else
        if let text { help(text) } else { self }
        #endif
    }
}
