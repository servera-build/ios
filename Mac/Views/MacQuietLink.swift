import SwiftUI

/// A quiet text link (text-caption text-fg-muted, underlined on hover).
struct MacQuietLink: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title).ds(DS.Text.caption).underline(hovering).foregroundStyle(hovering ? DS.fg : DS.fgMuted)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
