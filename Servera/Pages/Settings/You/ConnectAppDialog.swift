import SwiftUI

/// A code that signs one app in for two minutes: an iPhone scans it, a Mac opens it as a link. It
/// closes when the app has arrived.
struct ConnectAppDialog: View {
    let before: Set<UUID>
    let arrived: (SetDevice) -> Void
    @Environment(Session.self) private var session
    @State private var proof: Proof?
    @State private var code: Code?
    @State private var failure: Error?

    private struct Code: Decodable, Sendable { let link: String; let expiresAt: Date }

    var body: some View {
        DialogFrame("Connect iPhone or Mac", text: "Scan the code with an iPhone, or open its link on a Mac.") {
            if let failure {
                VStack(alignment: .leading, spacing: 16) {
                    Problem(failure)
                    if (failure as? APIError)?.onlyInDashboard != true { WorkButton("Try Again") { await make() } }
                }
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    let left = code.map { max(0, Int($0.expiresAt.timeIntervalSince(time.date).rounded())) }
                    VStack(spacing: 20) {
                        ZStack {
                            if let code {
                                QRCode(text: code.link, side: 220, label: "QR code that connects an app").opacity(left == 0 ? 0.12 : 1)
                                if left == 0 { WorkButton("New Code", .primary) { await make() } }
                            } else {
                                Skeleton(width: 220, height: 220, radius: Corner.card)
                            }
                        }
                        .animation(.surface, value: left == 0)
                        Text(left == 0 ? "This code has expired" : left.map { "Works for \($0 / 60):\($0 % 60 < 10 ? "0" : "")\($0 % 60)" } ?? " ")
                            .type(.body).monospacedDigit().foregroundStyle(.fgMuted)
                        WorkButton("Copy Link", done: "Copied") { if let code { Clipboard.copy(code.link) } }.disabled(code == nil || left == 0)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .modifier(Asking(proof: $proof))
        .task {
            if proof == nil { proof = Proof(session) }
            await make()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if let devices: [SetDevice] = try? await session.client.get("/account/devices"), let new = devices.first(where: { !before.contains($0.id) }) {
                    return arrived(new)
                }
            }
        }
    }

    private func make() async {
        guard let proof else { return }
        failure = nil
        do {
            code = try await proof.run { try await session.client.call("POST", "/account/devices/pairing") }
        } catch is CancellationError { if !Task.isCancelled { failure = APIError(status: 0, message: "The code needs you to confirm it is you.") } } catch { failure = error }
    }
}
