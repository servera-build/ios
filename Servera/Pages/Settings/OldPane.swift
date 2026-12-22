import SwiftUI

/// A pane from before the new design, until it is rebuilt.
struct OldPane: View {
    let pane: SetPane
    var body: some View { SetPaneView(pane: pane).frame(minHeight: 720) }
}
