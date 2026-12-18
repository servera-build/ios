import SwiftUI

/// Asks before connecting to the installation a link names, and connects.
struct ConnectSheet: View {
    let link: PairingLink
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var connecting = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Mark(motion: connecting ? .loop : .still)
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Theme.fg)
                    .padding(.top, 24)
                    .padding(.bottom, 20)
                Text("Connect to this installation?")
                    .font(.ui.title3.weight(.bold))
                    .foregroundStyle(Theme.fg)
                Text(link.server.host() ?? link.server.absoluteString)
                    .font(.ui.callout.monospaced())
                    .foregroundStyle(Theme.fg)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                    .padding(.top, 12)
                Text("Only one you signed in to and asked for a code.")
                    .font(.ui.footnote)
                    .foregroundStyle(Theme.fgMuted)
                    .multilineTextAlignment(.center)
                    .padding(.top, 12)
                if let failure {
                    Text(failure)
                        .font(.ui.footnote)
                        .foregroundStyle(Theme.danger)
                        .multilineTextAlignment(.center)
                        .padding(.top, 12)
                }
                Spacer()
                Button {
                    Task { await connect() }
                } label: {
                    Text(connecting ? "Connecting…" : "Connect")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(connecting)
                .padding(.bottom, 24)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
            .background(Theme.bg)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(Theme.fg)
                }
            }
        }
        .presentationDetents([.medium])
        .presentationBackground(Theme.bg)
        .interactiveDismissDisabled(connecting)
    }

    private func connect() async {
        connecting = true
        failure = nil
        defer { connecting = false }
        do {
            try await model.pair(link)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}
