import SwiftUI

/// Where a copy of every backup goes: whose storage it is, what that one needs, and for an SFTP
/// server its identity. Saving writes a test file there, reads it back and deletes it.
struct StorageDialog: View {
    let current: StorageTarget?
    /// Why copies do not arrive there now, as the storage says it.
    let trouble: String?
    let saved: () async -> Void
    let remove: () -> Void

    private enum Step { case pick, details, trust }
    private struct HostKey: Decodable, Sendable { let hostKey: String; let type: String; let fingerprint: String }
    private struct Address: Encodable, Sendable { let host: String; let port: Int }
    private enum Stage { case saving, asking }

    @State private var step: Step
    @State private var draft: StorageDraft
    private let first: StorageDraft
    @State private var offered: HostKey?
    /// The server answers with another key than the one that was trusted before.
    @State private var changed = false
    @State private var works = false
    @State private var busy = false
    @State private var failure: (stage: Stage, answer: String)?
    @State private var tried = false
    @State private var advanced: Bool
    @State private var gate = IdentityGate()
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    init(current: StorageTarget?, trouble: String?, saved: @escaping () async -> Void, remove: @escaping () -> Void) {
        self.current = current
        self.trouble = trouble
        self.saved = saved
        self.remove = remove
        first = StorageDraft(current)
        _draft = State(initialValue: first)
        _advanced = State(initialValue: first.unusual)
        _step = State(initialValue: current == nil ? .pick : .details)
    }

    private var same: Bool { current != nil && draft == first }

    var body: some View {
        Identified(gate) {
            switch step {
            case .pick: pick
            case .details: details
            case .trust: trust
            }
        }
        .takesOnePress(step)
        .onChange(of: draft) { if !busy { failure = nil } }
        .onChange(of: draft.provider) { advanced = draft.unusual }
        .onChange(of: draft.insecure) { if draft.insecure { withAnimation(.panel) { advanced = true } } }
    }

    // MARK: Which one

    private var pick: some View {
        DialogFrame("Where Should Copies Go?", text: "Backups and buckets, encrypted before they leave.") {
            VStack(spacing: 0) {
                ForEach(StorageProvider.allCases) { p in
                    StoragePick(provider: p) {
                        if draft.provider != p { draft = StorageDraft(p) }
                        withAnimation(.panel) { step = .details }
                    }
                }
            }
            .padding(.horizontal, -12)
            .padding(.bottom, -8)
        }
    }

    // MARK: What it needs

    private var details: some View {
        DialogFrame(current == nil ? draft.provider.name : "Copies Elsewhere") {
            VStack(alignment: .leading, spacing: 20) {
                if current != nil {
                    FormField("Storage") {
                        PickerButton("Storage", selection: Binding(get: { draft.provider }, set: { p in
                            if p != draft.provider { draft = p == first.provider ? first : StorageDraft(p) }
                        }), options: StorageProvider.allCases.map { ($0, $0.name) }, asField: true)
                    }
                }
                StorageFields(draft: $draft, stored: draft.keepsSecret(of: current), fresh: current == nil)
                StorageAdvanced(draft: $draft, open: $advanced).id(draft.provider)
                if let problem { problem }
                if draft.moves(from: current) {
                    Text("The backups of the last two weeks are copied there. What is at the old place stays there.").type(.body).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .plainTyping()
            .modifier(ScrollsWhenTall())
        } footer: {
            if current == nil {
                Button("Back") { failure = nil; withAnimation(.panel) { step = .pick } }.dialogButton().disabled(busy)
            } else {
                Button("Remove…", action: remove).modifier(RemoveAside()).disabled(busy)
                Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            }
            WorkButton(works ? "It Works" : current == nil ? "Connect" : same ? "Test" : "Save", icon: works ? .check : nil, .primary) { await submit() }
                .keyboardShortcut(.defaultAction)
        }
    }

    /// What went wrong; until something is tried or changed, why the last copy did not arrive.
    private var problem: StorageTrouble? {
        guard !busy, !works else { return nil }
        if let failure {
            let answer = StorageProblem.answer(failure.answer)
            return StorageTrouble(problem: StorageProblem(answer) ?? StorageProblem(summary: failure.stage == .asking ? "It does not answer as an SFTP server does" : "A test file could not be written there and read back"), answer: answer)
        }
        guard same, !tried, let trouble, !trouble.isEmpty else { return nil }
        return StorageTrouble(problem: StorageProblem(trouble) ?? StorageProblem(summary: "The last copy did not arrive"), answer: trouble)
    }

    // MARK: Its identity

    private var trust: some View {
        DialogFrame(changed ? "It Has Another Identity Now" : "Is This Your Server?",
                    text: changed ? "Trust it only if you know why: it was reinstalled, or it moved. Otherwise somebody else may be answering for it."
                        : "Compare this fingerprint with the one your provider shows. From now on Servera connects to no other.", warning: changed) {
            if let offered {
                VStack(alignment: .leading, spacing: 4) {
                    Text(offered.fingerprint).type(.body, mono: true).foregroundStyle(.fg).lineLimit(1).minimumScaleFactor(0.7).textSelection(.enabled)
                    Text("\(offered.type), \(draft.address)").type(.caption).foregroundStyle(.fgMuted).textSelection(.enabled)
                }
            }
        } footer: {
            Button("Back") { withAnimation(.panel) { step = .details } }.dialogButton().disabled(busy)
            WorkButton("Trust", .primary) {
                guard let offered else { return }
                draft.hostKey = offered.hostKey
                draft.keyFor = draft.address
                await save()
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    private func submit() async {
        failure = nil
        tried = true
        if draft.needsTrust { await ask() } else { await save() }
    }

    /// An SFTP server shows its key before anyone signs in; it is trusted once somebody has compared it.
    private func ask() async {
        busy = true
        defer { busy = false }
        do {
            offered = try await session.client.post("/settings/backup-target/host-key", body: Address(host: draft.host.trimmingCharacters(in: .whitespaces), port: draft.port))
            withAnimation(.panel) { step = .trust }
        } catch { fail(.asking, error) }
    }

    private func save() async {
        busy = true
        do {
            let client = session.client, target = draft.target(current)
            try await gate.run { try await client.send("PUT", "/settings/backup-target", body: target) }
            busy = false
            await saved()
            guard same else { return dismiss() }
            withAnimation(.surface) { works = true }
            Task {
                try? await Task.sleep(for: .seconds(2.4))
                withAnimation(.surface) { works = false }
            }
        } catch {
            busy = false
            // Who it is has been settled: what is wrong now is mended in the form.
            withAnimation(.panel) {
                step = .details
                if StorageProblem.speaksPlain(error.localizedDescription) { advanced = true }
            }
            guard draft.provider.isSFTP, error.localizedDescription.contains("does not match the pinned key") else { return fail(.saving, error) }
            changed = true
            await ask()
        }
    }

    private func fail(_ stage: Stage, _ error: Error) {
        if !(error is CancellationError) { withAnimation(.surface) { failure = (stage, error.localizedDescription) } }
    }
}

/// What a storage did not do, what to do about it, and its own answer folded away.
private struct StorageTrouble: View {
    let problem: StorageProblem
    let answer: String
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(problem.summary).type(.body, .medium).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
            if !problem.fix.isEmpty { Text(problem.fix).type(.body).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true) }
            if !answer.isEmpty, answer != problem.summary {
                FoldButton("The whole message", open: $open, small: true).padding(.top, 2)
                if open { Text(answer).type(.micro, mono: true).foregroundStyle(.fgSubtle).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Words that open what is under them.
private struct FoldButton: View {
    let title: String
    @Binding var open: Bool
    var small = false

    init(_ title: String, open: Binding<Bool>, small: Bool = false) {
        self.title = title
        _open = open
        self.small = small
    }

    var body: some View {
        Button { withAnimation(.panel) { open.toggle() } } label: {
            HStack(spacing: 4) {
                Text(title).type(small ? .caption : .body, small ? .regular : .medium)
                Icon(.chevronRight, size: small ? 14 : 16).rotationEffect(.degrees(open ? 90 : 0))
            }
            .foregroundStyle(.fgMuted)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? "Expanded" : "Collapsed")
    }
}

private struct StoragePick: View {
    let provider: StorageProvider
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                StorageMark(provider: provider)
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.name).type(.body, .medium).foregroundStyle(.fg)
                    if let note = provider.note { Text(note).type(.caption).foregroundStyle(.fgMuted) }
                }
                Spacer(minLength: 0)
                Chevron()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background { if hovered { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(.surface2) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
    }
}

/// What this kind of storage needs.
private struct StorageFields: View {
    @Binding var draft: StorageDraft
    /// A secret is stored that still fits what is written.
    let stored: Bool
    /// The first field takes the keyboard.
    let fresh: Bool

    private var keeps: String? { stored ? "Leave it empty to keep the saved one." : nil }

    private func wants(_ words: String, for text: String, unless kept: Bool = false) -> String? {
        kept || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : words
    }

    var body: some View {
        if draft.provider.isSFTP { server } else { bucket }
    }

    @ViewBuilder private var server: some View {
        let box = draft.provider == .hetzner
        HStack(alignment: .top, spacing: 12) {
            FormField("Host", hint: box && !stored ? "Its SSH Support has to be on in Hetzner’s console." : nil, wants: wants("Enter the host", for: draft.host)) {
                Field("Host", text: Binding(get: { draft.host }, set: { next in
                    // A Storage Box's user is its name: filled in while the field is empty or still holds the guess.
                    if box, let guess = StorageProvider.boxUser(next), draft.user.isEmpty || draft.user == StorageProvider.boxUser(draft.host) { draft.user = guess }
                    draft.host = next
                }), prompt: box ? "u123456.your-storagebox.de" : "backup.example.com", focusesFirst: fresh)
            }
            if !box {
                FormField("Port") {
                    Field("Port", text: Binding(get: { draft.port > 0 ? String(draft.port) : "" }, set: { draft.port = Int($0.filter(\.isNumber).prefix(5)) ?? 0 }))
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                }
                .frame(width: 96)
            }
        }
        FormField("Username", wants: wants("Enter the username", for: draft.user)) { Field("Username", text: $draft.user) }
        Group {
            if draft.usesKey {
                FormField("Private key", hint: keeps ?? "OpenSSH or PEM, without a passphrase.", wants: wants("Paste the key", for: draft.privateKey, unless: stored)) {
                    TextArea("Private key", text: $draft.privateKey, prompt: stored ? "Unchanged" : "-----BEGIN OPENSSH PRIVATE KEY-----", mono: true, lines: 4...6)
                }
            } else {
                FormField("Password", hint: keeps, wants: wants("Enter the password", for: draft.password, unless: stored)) { Field("Password", text: $draft.password, prompt: stored ? "Unchanged" : "", secure: true) }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(draft.usesKey ? "Use a Password" : "Use a Private Key") { draft.usesKey.toggle() }
                .buttonStyle(.plain).type(.body).foregroundStyle(.fgMuted)
        }
    }

    @ViewBuilder private var bucket: some View {
        if draft.provider == .s3 {
            FormField("Endpoint", wants: wants("Enter the endpoint", for: draft.place)) {
                Field("Endpoint", text: Binding(get: { draft.place }, set: { draft.write(endpoint: $0) }), prompt: "s3.example.com", focusesFirst: fresh)
            }
        } else {
            let name = draft.provider == .r2 ? "Account ID" : "Region"
            FormField(name, hint: draft.place.trimmingCharacters(in: .whitespaces).isEmpty ? nil : draft.provider.endpoint(draft.place),
                      wants: wants(draft.provider == .r2 ? "Enter the ID" : "Enter the region", for: draft.place)) {
                Field(name, text: $draft.place, prompt: draft.provider == .backblaze ? "eu-central-003" : draft.provider == .r2 ? "" : "eu-central-1", focusesFirst: fresh)
            }
        }
        FormField("Bucket", wants: wants("Enter the bucket", for: draft.bucket)) { Field("Bucket", text: $draft.bucket) }
        FormField("Access key", wants: wants("Enter the access key", for: draft.accessKey)) { Field("Access key", text: $draft.accessKey) }
        FormField("Secret key", hint: keeps, wants: wants("Enter the secret key", for: draft.secretKey, unless: stored)) { Field("Secret key", text: $draft.secretKey, prompt: stored ? "Unchanged" : "", secure: true) }
    }
}

/// What most storages leave alone. It is open where something in it is not as usual.
private struct StorageAdvanced: View {
    @Binding var draft: StorageDraft
    @Binding var open: Bool
    /// It was already without the protection when the form opened.
    @State private var without: Bool

    init(draft: Binding<StorageDraft>, open: Binding<Bool>) {
        _draft = draft
        _open = open
        _without = State(initialValue: draft.wrappedValue.insecure)
    }

    /// Only what stands on one's own network is ever tried without it: a provider always has it.
    private var own: Bool { [.sftp, .s3].contains(draft.provider) || without }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FoldButton("Advanced", open: $open)
            if open {
                VStack(alignment: .leading, spacing: 20) {
                    FormField("Folder") { Field("Folder", text: $draft.prefix, prompt: "servera") }
                    if draft.provider == .s3 {
                        FormField("Region") { Field("Region", text: $draft.region, prompt: "Found by itself") }
                        toggle("Path-style addresses", nil, $draft.pathStyle)
                    }
                    if own {
                        if draft.provider.isSFTP {
                            toggle("Skip the identity check", "For tests on your own network only: anyone in between could read the password.", $draft.insecure)
                        } else {
                            toggle("Plain HTTP", "For tests on your own network only: anyone in between could read the access key.", $draft.insecure)
                        }
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func toggle(_ title: String, _ note: String?, _ on: Binding<Bool>) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(.body, .medium).foregroundStyle(.fg)
                if let note { Text(note).type(.caption).foregroundStyle(on.wrappedValue ? .danger : .fgSubtle).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            Toggle("", isOn: on).toggleStyle(.design).labelsHidden().accessibilityLabel(title)
        }
    }
}

/// New backups then stay where they are made.
struct RemoveStorageQuestion: View {
    let target: StorageTarget
    let removed: () async -> Void
    @Environment(Toasts.self) private var toasts
    @State private var gate = IdentityGate()
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Identified(gate) {
            QuestionFrame("Remove \(target.name)?", text: "New backups then stay on your own servers. The copies that are there already are not deleted.", action: "Remove") {
                let client = session.client
                try await gate.run { try await client.delete("/settings/backup-target") }
                dismiss()
                toasts.show("\(target.name) removed")
                await removed()
            }
        }
    }
}

/// The fields scroll in a window that cannot show them all; a phone's sheet scrolls as a whole.
private struct ScrollsWhenTall: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        // Room for the ring of the field in use, which the scroll view would cut.
        DialogScroll { content.padding(.vertical, 4) }.padding(.vertical, -4)
        #else
        content
        #endif
    }
}

private extension View {
    /// Addresses and keys are typed as they are.
    func plainTyping() -> some View {
        #if os(iOS)
        autocorrectionDisabled().textInputAutocapitalization(.never)
        #else
        autocorrectionDisabled()
        #endif
    }
}
