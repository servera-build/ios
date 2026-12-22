import SwiftUI

/// The servers everything runs on.
struct ServersPage: View {
    var body: some View { ServersScreen() }
}

/// One server.
struct ServerPage: View {
    let server: UUID
    var body: some View { NodeScreen(nodeID: server).id(server) }
}
