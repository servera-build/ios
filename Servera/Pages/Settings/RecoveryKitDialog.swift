import SwiftUI

/// The recovery kit: one text file with the key that opens the copies elsewhere, saved to a file on the
/// Mac and shared on a phone. It counts as saved once somebody says that it is kept away from the
/// server; fetching it is written in the activity log.
struct RecoveryKitDialog: View {
    let savedAt: Date?
    let target: StorageTarget?
    let saved: (Date) -> Void
    @State private var gate = IdentityGate()
    /// It left the app in this dialog.
    @State private var has = false
    #if os(iOS)
    @State private var file: URL?
    #endif
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    struct Key: Decodable, Sendable { let identity: String; let recipient: String }
    private struct Saved: Decodable, Sendable { let kitSavedAt: Date }

    #if os(macOS)
    private let word = "Save to a File…", again = "Save Again…"
    #else
    private let word = "Share…", again = "Share Again…"
    #endif

    var body: some View {
        Identified(gate) {
            DialogFrame("Recovery Kit", text: "Copies elsewhere are encrypted. If this server is lost, only the key in this file opens them: keep it in a password manager or printed, never only here.") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Servera’s own backup needs its secret key too. Read it on the server, and keep it with the file.").type(.body).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                    CopyField("grep SERVERA_SECRET_KEY /opt/servera/.env").minimumScaleFactor(0.8)
                }
            } footer: {
                WorkButton(has || savedAt != nil ? again : word, has || savedAt != nil ? .secondary : .primary) { try await get() }
                if has {
                    WorkButton("I’ve Saved It", .primary) {
                        let answer: Saved = try await session.client.call("POST", "/settings/recovery-key/saved")
                        saved(answer.kitSavedAt)
                        dismiss()
                    }
                }
            }
        }
        #if os(iOS)
        .sheet(item: Binding(get: { file.map(Shared.init) }, set: { if $0 == nil { finish() } })) { shared in
            ShareFile(file: shared.id) { if $0 { withAnimation(.surface) { has = true } } }.presentationDetents([.medium, .large])
        }
        #endif
    }

    private func get() async throws {
        let client = session.client, host = session.installation.server.host() ?? "servera"
        var key: Key?
        try await gate.run { key = try await client.get("/settings/recovery-key") }
        guard let key else { return }
        let text = Self.text(key, target: target, host: host), name = "servera-recovery-kit-\(host).txt"
        #if os(macOS)
        guard let place = await MacSave.place(for: name) else { return }
        try Data(text.utf8).write(to: place, options: .atomic)
        // It opens every backup: for its owner's eyes only.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: place.path(percentEncoded: false))
        withAnimation(.surface) { has = true }
        #else
        let place = FileManager.default.temporaryDirectory.appending(path: name)
        try Data(text.utf8).write(to: place, options: [.atomic, .completeFileProtection])
        file = place
        #endif
    }

    #if os(iOS)
    private struct Shared: Identifiable { let id: URL }

    /// The app keeps no copy of the key.
    private func finish() {
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }
    #endif

    static func text(_ key: Key, target: StorageTarget?, host: String, now: Date = .now) -> String {
        let place = target.map { [$0.name, $0.detail].filter { !$0.isEmpty }.joined(separator: ", ") } ?? "Nowhere yet. Settings → Backups says where, once they go somewhere."
        return """
        SERVERA RECOVERY KIT
        \(host) · made \(now.formatted(.iso8601.year().month().day()))

        Keep this file somewhere that is not this server: a password manager, or printed.
        Whoever has it can read the copies of this installation's backups.

        1. The recovery key
           It opens the copies elsewhere (age).

        \(key.identity)

           Public key: \(key.recipient)

        2. Where the copies are
           \(place)

        3. Servera's secret key
           SERVERA_SECRET_KEY in /opt/servera/.env on the server. Copy it next to this
           file: restoring Servera's own backup on a new server needs it too.

        4. Getting everything back
           https://github.com/servera-build/servera/blob/main/docs/guides/disaster-recovery.md

        """
    }
}
