import SwiftUI

/// The account's passkeys: one row with how many, which opens to them. A browser makes one, for the
/// dashboard's address.
struct PasskeyRows: View {
    let keys: AccountPasskeys
    let changed: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @State private var open = false
    @State private var asking: Asking?
    @State private var fresh: UUID?

    private struct Asking: Identifiable {
        let key: AccountPasskeys.Passkey
        let removes: Bool
        var id: String { "\(key.id) \(removes)" }
    }

    var body: some View {
        Group {
            if keys.passkeys.isEmpty {
                Row("Passkeys") { InBrowser("Add", action: add).accessibilityLabel("Add a passkey in the dashboard") }
            } else {
                Row("Passkeys", value: keys.count, action: { withAnimation(.panel) { open.toggle() } }) {
                    Icon(.chevronDown, size: 16).foregroundStyle(.fgSubtle).rotationEffect(.degrees(open ? 180 : 0)).padding(.trailing, -4)
                }
                .accessibilityValue(open ? "Open" : "Closed")
                if open {
                    ForEach(keys.passkeys) { key in row(key).padding(.leading, 16).fresh(fresh == key.id) }
                    if keys.origin?.isEmpty == false {
                        ActionRow("Add a Passkey", icon: .plus, action: add) { Icon(.arrowUpRight, size: 16).foregroundStyle(.fgSubtle) }
                            .padding(.leading, 16)
                            .accessibilityHint("Opens the dashboard")
                    }
                }
            }
        }
        .dialog(item: $asking) { asked in
            if asked.removes {
                RemovePasskey(key: asked.key, changed: changed)
            } else {
                RenamePasskey(key: asked.key) {
                    await changed()
                    fresh = asked.key.id
                }
            }
        }
    }

    private func row(_ key: AccountPasskeys.Passkey) -> some View {
        NamedRow(key.name, note: key.note, value: key.lastUsedAt.map { Format.ago($0) } ?? "Not used yet", at: key.lastUsedAt) {} trail: {
            FactsMenu("More for \(key.name)", facts: key.facts) {
                Button("Rename…") { asking = Asking(key: key, removes: false) }
                Button("Remove…", role: .destructive) { asking = Asking(key: key, removes: true) }
            }
        }
    }

    private func add() { openURL(session.installation.dashboardURL.appending(path: "settings/you")) }
}

private struct RenamePasskey: View {
    let key: AccountPasskeys.Passkey
    let changed: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var failure: String?

    init(key: AccountPasskeys.Passkey, changed: @escaping () async -> Void) {
        self.key = key
        self.changed = changed
        _name = State(initialValue: key.name)
    }

    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        DialogFrame("Rename \(key.name)") {
            FormField("Name", error: failure, wants: typed.isEmpty ? "Enter a name" : nil) { Field("Name", text: $name, wrong: failure != nil, focusesFirst: true) }
                .onChange(of: name) { _, now in
                    failure = nil
                    if now.count > 60 { name = String(now.prefix(60)) }
                }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Rename", .primary) { await rename() }.keyboardShortcut(.defaultAction)
        }
    }

    private func rename() async {
        guard typed != key.name else { return dismiss() }
        do {
            try await session.client.patch("/account/passkeys/\(key.id.uuidString)", body: ["name": typed])
            dismiss()
            await changed()
        } catch { withAnimation(.surface) { failure = error.said } }
    }
}

private struct RemovePasskey: View {
    let key: AccountPasskeys.Passkey
    let changed: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var proof: Proof?
    @State private var identity = Identity()
    @State private var failure: String?

    var body: some View {
        DialogFrame("Remove \(key.name)?", text: "It cannot sign you in any more. Browsers that signed in with it are signed out.") {
            OwnerFields(identity: $identity, failure: failure)
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Remove", .danger) { await remove() }
        }
        .modifier(Asking(proof: $proof))
        .onChange(of: identity) { failure = nil }
    }

    private func remove() async {
        guard let proof else { return }
        failure = nil
        do {
            try await proof.run { try await session.client.send("DELETE", "/account/passkeys/\(key.id.uuidString)", body: identity.trimmed) }
            dismiss()
            await changed()
        } catch is CancellationError {} catch { failure = error.said }
    }
}

/// A small button for what only a browser can do: it goes to the dashboard.
struct InBrowser: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                Icon(.arrowUpRight, size: 14)
            }
        }
        .buttonStyle(.pill(.secondary, .small))
        .help("Opens the dashboard")
    }
}
