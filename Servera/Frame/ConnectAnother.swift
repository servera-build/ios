import SwiftUI

/// Another installation beside this one: its code, then the question whether to trust it.
struct ConnectAnother: View {
    let close: () -> Void
    @Environment(AppModel.self) private var app
    @State private var offered: PairingLink?

    var body: some View {
        #if os(macOS)
        MacConnectAnother(close: close)
        #else
        WelcomeView(onLink: { offered = $0 }, onDemo: { close(); app.startDemo() })
            .overlay(alignment: .topTrailing) { IconButton(.x, "Close", size: 20, action: close).padding(12) }
            .dialog(item: $offered, size: .small) { ConnectSheet(link: $0) }
            .onChange(of: app.current?.id) { close() }
        #endif
    }
}
