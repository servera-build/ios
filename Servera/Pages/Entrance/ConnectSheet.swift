import SwiftUI

/// Asks before connecting to the installation a link names: a link can come from anyone.
struct ConnectSheet: View {
    let link: PairingLink
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?
    /// The code was used or is too old: only a new one helps.
    @State private var over = false
    @State private var work: Task<Void, Error>?

    var body: some View {
        // Closed while it connects, it does not connect.
        question.onDisappear { work?.cancel() }
    }

    private var question: some View {
        DialogFrame("Connect to This Servera?", text: "Only if you just asked it for this code.") {
            VStack(alignment: .leading, spacing: 12) {
                Text(address).type(.subtitle, .medium).foregroundStyle(.fg).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let failure {
                    Text(failure).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).transition(.opacity)
                }
            }
            .animation(.surface, value: failure)
        } footer: {
            Button(over ? "Close" : "Cancel") { dismiss() }.dialogButton(leaves: true)
            if !over {
                WorkButton(failure == nil ? "Connect" : "Try Again", .primary, action: connect)
                    .dialogButton()
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("connect")
            }
        }
    }

    private var address: String {
        guard let host = link.server.host() else { return link.server.absoluteString }
        return link.server.port.map { "\(host):\($0)" } ?? host
    }

    private func connect() async {
        failure = nil
        do {
            let work = Task { try await model.pair(link) }
            self.work = work
            try await work.value
            dismiss()
        } catch is URLError {
            failure = "No answer. Check that this \(Self.device) can reach it."
        } catch let error as APIError where error.status == 404 && error.message?.contains("pairing code") == true {
            failure = "This code was used, or it is too old. Show a new one on your dashboard."
            over = true
        } catch {
            failure = error.localizedDescription
        }
    }

    #if os(iOS)
    private static let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    #else
    private static let device = "Mac"
    #endif
}
