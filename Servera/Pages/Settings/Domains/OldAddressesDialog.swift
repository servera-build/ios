import SwiftUI

/// The addresses from before a move: what still uses them, and the two ways out, back or for good.
struct OldAddressesDialog: View {
    let domains: InstallationDomains
    /// It opened because someone wants to change the addresses again: one move at a time.
    let again: Bool
    let changed: (InstallationDomains?) async -> Void
    /// Takes this app to the new address, before the old one stops answering.
    let follow: () async throws -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.list
    @State private var proof: Proof?
    @State private var identity = Identity()
    @State private var typed = ""
    @State private var failure: String?

    private enum Step { case list, back, retire }

    var body: some View {
        if let old = domains.previous {
            // A move may have changed one of the two only.
            let two = old.panel != domains.panel && old.base != domains.base
            let one = old.panel != domains.panel ? old.panel : "*.\(old.base)"
            let both = two ? "\(old.panel) and *.\(old.base)" : one
            Group {
                switch step {
                case .list: list(both, two)
                case .back:
                    let passkeys = old.panel != domains.panel && (domains.passkeys ?? 0) > 0 ? " Passkeys made at \(domains.panel) stop working; those from \(old.panel) work again." : ""
                    confirmed("Move Back to \(one)?",
                              "Every name made since the move goes back too. The addresses in use now keep answering until you retire them.\(passkeys)",
                              action: "Move Back", path: "move-back", name: old.panel)
                case .retire:
                    let left = pending
                    let them = two ? "them" : "it"
                    confirmed("Retire \(two ? "the Old Addresses" : both)?",
                              "\(both) \(two ? "stop" : "stops") answering for good\(left == 0 ? "" : ", and \(Format.plural(left, "thing that still uses \(them) breaks", "things that still use \(them) break"))"). This cannot be undone.",
                              action: "Retire", path: "retire", name: old.panel, danger: true)
                }
            }
            .modifier(Asking(proof: $proof))
            .takesOnePress(step)
            .transition(.opacity)
            .animation(.surface, value: step)
        }
    }

    private var pending: Int { (domains.todo ?? []).count { $0.state == "pending" } }

    private var todo: [InstallationDomains.Todo] {
        let order = ["pending", "info", "done"]
        return order.flatMap { state in (domains.todo ?? []).filter { $0.state == state } }
    }

    private func list(_ both: String, _ two: Bool) -> some View {
        DialogFrame("Old Addresses", text: "\(both) still \(two ? "answer" : "answers"), so nothing that uses \(two ? "them" : "it") breaks.\(again ? " Retire \(two ? "them" : "it") before you change the addresses again." : "")") {
            DialogList {
                VStack(spacing: 0) {
                    ForEach(todo) { t in
                        if t.id != todo.first?.id { Hairline().padding(.horizontal, 20) }
                        TodoLine(todo: t)
                    }
                }
            }
            .padding(.horizontal, -20)
        } footer: {
            Button("Move Back…") { step = .back }.dialogButton()
            Button("Retire…") { step = .retire }.dialogButton()
        }
    }

    private func confirmed(_ title: String, _ text: String, action: String, path: String, name: String, danger: Bool = false) -> some View {
        DialogFrame(title, text: text) {
            VStack(alignment: .leading, spacing: 20) {
                if danger {
                    let written = typed.trimmingCharacters(in: .whitespaces)
                    FormField("Type \(name) to confirm", wants: written == name ? nil : written.isEmpty ? "Type the name" : "That is another name") { Field("Name", text: $typed, focusesFirst: true).addressWords() }
                }
                OwnerFields(identity: $identity, failure: failure, first: !danger)
            }
        } footer: {
            Button("Back") { (step, identity, typed, failure) = (.list, Identity(), "", nil) }.dialogButton()
            WorkButton(action, danger ? .danger : .primary) { await run(path, name) }
        }
    }

    private struct Request: Encodable, Sendable { let password: String; let code: String; let to: String?; let name: String? }

    private func run(_ path: String, _ name: String) async {
        guard let proof else { return }
        failure = nil
        let retire = path == "retire", who = identity.trimmed
        do {
            if retire {
                do { try await follow() } catch {
                    failure = "This \(DeviceWord.this) does not reach \(domains.panel) yet: \(error.localizedDescription) Try again once it does, or it would lose this Servera."
                    return
                }
            }
            let d: InstallationDomains = try await proof.run {
                try await session.client.post("/settings/domains/\(path)", body: Request(password: who.password, code: who.code, to: retire ? nil : name, name: retire ? name : nil))
            }
            dismiss()
            await changed(d)
        } catch is CancellationError {} catch { failure = error.said }
    }
}

/// One thing that may still use an old address: its name, and on a press what to do about it.
private struct TodoLine: View {
    let todo: InstallationDomains.Todo
    private static let first = 20

    var body: some View {
        if todo.state == "done" {
            HStack(spacing: 16) {
                DrawnCheck().foregroundStyle(.success)
                Text(todo.title).type(.body).foregroundStyle(.fgMuted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: Size.row)
        } else {
            let items = todo.items ?? []
            FoldRow(title: todo.title, value: items.isEmpty ? nil : "\(items.count) left") {
                Dot(todo.state == "pending" ? .warning : .neutral).frame(width: 16)
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    if !todo.detail.isEmpty { Text(todo.detail).foregroundStyle(.fgMuted) }
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(items.prefix(Self.first), id: \.self) { Text($0).foregroundStyle(.fg) }
                            if items.count > Self.first { Text("And \(items.count - Self.first) more").foregroundStyle(.fgMuted) }
                        }
                    }
                    ForEach(todo.values ?? [], id: \.label) { v in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(v.label).foregroundStyle(.fgMuted)
                            if v.value.contains(" ") { Text(v.value).foregroundStyle(.fg) } else { CopiedValue(v.value) }
                        }
                    }
                }
                .type(.body)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 32)
            }
        }
    }
}

/// What this device is called in a sentence.
enum DeviceWord {
    #if os(macOS)
    static let this = "Mac"
    #else
    @MainActor static var this: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
    #endif
}
