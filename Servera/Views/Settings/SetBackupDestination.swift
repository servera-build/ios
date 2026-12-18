import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

// Settings → Backups, where the off-site copies go and the kit that reads them
// (backups/Destination.tsx, backups/RecoveryKit.tsx, backups/providers.ts). Both are kept behind
// the password for a paired app (ADR 0079).

/// Where off-site copies go, as the server stores it. Read back, its secrets are `********`: sent
/// back as they are, the server keeps the stored ones.
struct SetBackupTarget: Codable, Sendable, Equatable {
    struct SFTP: Codable, Sendable, Equatable {
        var host: String
        var port: Int?
        var user: String
        var password: String?
        var privateKey: String?
        var hostKey: String?
        var insecureIgnoreHostKey: Bool?
    }

    struct S3: Codable, Sendable, Equatable {
        var endpoint: String
        var region: String?
        var bucket: String
        var accessKey: String?
        var secretKey: String?
        var pathStyle: Bool?
        var insecure: Bool?
    }

    var type: String
    var prefix: String?
    var recipient: String?
    var sftp: SFTP?
    var s3: S3?
}

/// A secret the server holds and does not give back.
let setRedacted = "********"

/// The places backups are usually copied to. Picking one fills in what it always uses (the port,
/// the endpoint's shape), so only the account's own details are asked for; "Other" keeps every field.
enum SetBackupProvider: String, CaseIterable, Identifiable {
    case hetzner, backblaze, r2, aws, wasabi, sftp, s3
    var id: String { rawValue }

    static let storageBoxPort = 23

    var name: String {
        switch self {
        case .hetzner: "Hetzner Storage Box"
        case .backblaze: "Backblaze B2"
        case .r2: "Cloudflare R2"
        case .aws: "Amazon S3"
        case .wasabi: "Wasabi"
        case .sftp: "Other SFTP server"
        case .s3: "Other S3-compatible"
        }
    }

    var note: String {
        switch self {
        case .hetzner: "SFTP"
        case .aws: "Any region"
        case .sftp: "Any server you can reach over SSH"
        case .s3: "MinIO, Scaleway, DigitalOcean Spaces…"
        default: "S3-compatible"
        }
    }

    var sftp: Bool { self == .hetzner || self == .sftp }

    /// The S3 endpoint a provider's region (or Cloudflare account ID) makes.
    func endpoint(_ value: String) -> String {
        let v = value.trimmingCharacters(in: .whitespaces)
        switch self {
        case .aws: return "s3.\(v).amazonaws.com"
        case .backblaze: return "s3.\(v).backblazeb2.com"
        case .r2: return "\(v).r2.cloudflarestorage.com"
        case .wasabi: return "s3.\(v).wasabisys.com"
        default: return v
        }
    }

    /// A Storage Box's user is the box's name, the first part of its host.
    static func storageBoxUser(_ host: String) -> String? {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard h.range(of: #"^u\d+(-sub\d+)?\.your-storagebox\.de$"#, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return String(h.split(separator: ".").first ?? "")
    }

    /// The provider a saved target was most likely made with, and the value its endpoint came from.
    static func guess(_ t: SetBackupTarget) -> (SetBackupProvider, String) {
        if t.type == "sftp" {
            return ((t.sftp?.host ?? "").lowercased().hasSuffix(".your-storagebox.de") ? .hetzner : .sftp, "")
        }
        let e = t.s3?.endpoint ?? ""
        let shapes: [(SetBackupProvider, String)] = [
            (.aws, #"^s3\.([^.]+)\.amazonaws\.com$"#), (.backblaze, #"^s3\.([^.]+)\.backblazeb2\.com$"#),
            (.r2, #"^([^.]+)\.r2\.cloudflarestorage\.com$"#), (.wasabi, #"^s3\.([^.]+)\.wasabisys\.com$"#),
        ]
        for (p, pattern) in shapes {
            if let re = try? NSRegularExpression(pattern: pattern),
               let m = re.firstMatch(in: e, range: NSRange(e.startIndex..., in: e)), let r = Range(m.range(at: 1), in: e) {
                return (p, String(e[r]))
            }
        }
        return (.s3, e)
    }

    static func name(_ t: SetBackupTarget) -> String { guess(t).0.name }

    /// How a saved target reads in one line.
    static func describe(_ t: SetBackupTarget) -> String {
        let prefix = t.prefix.flatMap { $0.isEmpty ? nil : " · /\($0.hasPrefix("/") ? String($0.dropFirst()) : $0)" } ?? ""
        if t.type == "sftp", let s = t.sftp { return "\(s.user)@\(s.host)\(prefix)" }
        if t.type == "s3", let s = t.s3 { return "\(s.bucket) · \(s.endpoint)\(prefix)" }
        return t.type
    }
}

/// An SFTP server's key, read from it so the person can check it before Servera trusts it.
struct SetSftpHostKey: Decodable, Sendable {
    let hostKey: String
    let type: String
    let fingerprint: String
}

/// The dialog that adds or changes the destination (DestinationDialog): the provider first, then
/// only what it needs, then for an SFTP server its key to trust. Saving writes, reads back and
/// deletes a test file.
struct SetDestinationSheet: View {
    let current: SetBackupTarget?
    let saved: () -> Void
    @Environment(Session.self) private var session
    @Environment(IdentityGate.self) private var gate
    @State private var step: Step
    @State private var provider: SetBackupProvider
    @State private var whereValue: String
    @State private var host: String
    @State private var port: String
    @State private var user: String
    @State private var useKey: Bool
    @State private var password: String
    @State private var privateKey: String
    @State private var hostKey: String
    @State private var keyFor: String
    @State private var bucket: String
    @State private var region: String
    @State private var accessKey: String
    @State private var secretKey: String
    @State private var pathStyle: Bool
    @State private var prefix: String
    @State private var insecure: Bool
    @State private var more: Bool
    @State private var offered: SetSftpHostKey?
    @State private var busy = false
    @State private var problem: String?

    enum Step { case pick, details, trust }

    init(current: SetBackupTarget?, saved: @escaping () -> Void) {
        self.current = current
        self.saved = saved
        let (p, value) = current.map(SetBackupProvider.guess) ?? (.hetzner, "")
        let s = current?.sftp
        let s3 = current?.s3
        _step = State(initialValue: current == nil ? .pick : .details)
        _provider = State(initialValue: p)
        _whereValue = State(initialValue: value)
        _host = State(initialValue: s?.host ?? "")
        _port = State(initialValue: String(s?.port ?? SetBackupProvider.storageBoxPort))
        _user = State(initialValue: s?.user ?? "")
        _useKey = State(initialValue: !(s?.privateKey ?? "").isEmpty)
        _password = State(initialValue: s?.password ?? "")
        _privateKey = State(initialValue: s?.privateKey ?? "")
        _hostKey = State(initialValue: s?.hostKey ?? "")
        _keyFor = State(initialValue: s.map { "\($0.host):\($0.port ?? 22)" } ?? "")
        _bucket = State(initialValue: s3?.bucket ?? "")
        _region = State(initialValue: s3?.region ?? "")
        _accessKey = State(initialValue: s3?.accessKey ?? "")
        _secretKey = State(initialValue: s3?.secretKey ?? "")
        _pathStyle = State(initialValue: s3?.pathStyle ?? false)
        _prefix = State(initialValue: current?.prefix ?? "servera")
        let insecure = (s?.insecureIgnoreHostKey ?? false) || (s3?.insecure ?? false)
        _insecure = State(initialValue: insecure)
        _more = State(initialValue: insecure)
    }

    private var portNumber: Int { provider == .hetzner ? SetBackupProvider.storageBoxPort : Int(port) ?? 22 }
    private var hostTrimmed: String { host.trimmingCharacters(in: .whitespaces) }

    private var title: String {
        switch step {
        case .pick: "Where should backups go?"
        case .trust: "Trust this server?"
        case .details: provider.name
        }
    }

    private var ready: Bool {
        if provider.sftp { return !hostTrimmed.isEmpty && !user.trimmingCharacters(in: .whitespaces).isEmpty }
        return !whereValue.trimmingCharacters(in: .whitespaces).isEmpty && !bucket.isEmpty && !accessKey.isEmpty && !secretKey.isEmpty
    }

    var body: some View {
        SetSheet(title: title,
                 cancel: step == .trust || (step == .details && current == nil) ? "Back" : "Cancel",
                 onCancel: back,
                 action: step == .pick ? nil : busy ? "Testing…" : step == .trust ? "Trust and Save" : "Test and Save",
                 actionEnabled: step == .trust || ready, busy: busy,
                 run: { Task { step == .trust ? await trust() : await submit() } }) {
            switch step {
            case .pick: picker
            case .details: details
            case .trust: trustView
            }
            if let problem { SetProblemNote(summary: problem) }
        }
        #if os(macOS)
        .frame(width: 520)
        #endif
    }

    @Environment(\.dismiss) private var dismiss

    private func back() {
        problem = nil
        switch step {
        case .trust: step = .details
        case .details where current == nil: step = .pick
        default: dismiss()
        }
    }

    // MARK: Steps

    private var picker: some View {
        CardList {
            ForEach(SetBackupProvider.allCases) { p in
                Button {
                    provider = p
                    if p == .hetzner { port = String(SetBackupProvider.storageBoxPort) } else if port == String(SetBackupProvider.storageBoxPort) { port = "22" }
                    step = .details
                } label: {
                    HStack(spacing: 12) {
                        SetMark(name: p.sftp ? "externaldrive" : "cloud", tone: Theme.fgMuted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                            Text(p.note).font(.caption).foregroundStyle(Theme.fgMuted)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("destination-\(p.rawValue)")
            }
        }
    }

    private func stored(_ value: String) -> String? { value == setRedacted ? "A value is stored; leave it to keep it." : nil }

    @ViewBuilder
    private var details: some View {
        if provider.sftp {
            HStack(alignment: .top, spacing: 12) {
                SetField(label: "Host", text: Binding(get: { host }, set: { value in
                    // A Storage Box's user is its name: filled in while it is empty or still the guess.
                    if provider == .hetzner, let guess = SetBackupProvider.storageBoxUser(value),
                       user.isEmpty || user == SetBackupProvider.storageBoxUser(host) { user = guess }
                    host = value
                }), placeholder: provider == .hetzner ? "u123456.your-storagebox.de" : "backup.example.com", keyboard: .URL)
                if provider != .hetzner {
                    SetField(label: "Port", text: $port, keyboard: .numberPad).frame(width: 96)
                }
            }
            SetField(label: "User", text: $user)
            if useKey {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Private key").font(.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                    TextEditor(text: $privateKey)
                        .font(.caption.monospaced())
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(height: 110)
                        .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                    Text(stored(privateKey) ?? "OpenSSH or PEM, without a passphrase.").font(.caption).foregroundStyle(Theme.fgSubtle)
                }
            } else {
                SetField(label: "Password", text: $password, hint: stored(password), secure: true).textContentType(.newPassword)
            }
            Button(useKey ? "Use a password instead" : "Use a private key instead") { useKey.toggle() }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(Theme.fgMuted)
        } else {
            if provider == .s3 {
                HStack(alignment: .top, spacing: 12) {
                    SetField(label: "Endpoint", text: $whereValue, placeholder: "s3.example.com", hint: "host[:port], without https://", keyboard: .URL)
                    SetField(label: "Region", text: $region, hint: "Optional.")
                }
            } else {
                SetField(label: provider == .r2 ? "Account ID" : "Region", text: $whereValue,
                         placeholder: [SetBackupProvider.aws: "eu-central-1", .backblaze: "eu-central-003", .wasabi: "eu-central-1"][provider] ?? "",
                         hint: provider.endpoint(whereValue.isEmpty ? (provider == .r2 ? "<account-id>" : "<region>") : whereValue))
            }
            SetField(label: "Bucket", text: $bucket)
            HStack(alignment: .top, spacing: 12) {
                SetField(label: "Access key", text: $accessKey)
                SetField(label: "Secret key", text: $secretKey, hint: stored(secretKey), secure: true).textContentType(.newPassword)
            }
        }
        VStack(alignment: .leading, spacing: 14) {
            Button { withAnimation(.snappy) { more.toggle() } } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).rotationEffect(.degrees(more ? 90 : 0))
                    Text("More options")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.fgMuted)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if more {
                SetField(label: provider.sftp ? "Folder" : "Key prefix", text: $prefix, placeholder: "servera")
                if provider == .s3 {
                    Toggle("Path-style addressing", isOn: $pathStyle).font(.subheadline).tint(Theme.success)
                }
                Toggle(isOn: $insecure) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle").font(.caption)
                        Text(provider.sftp ? "Skip checking the server’s identity" : "Use plain HTTP")
                        Text("(local tests only)").font(.caption).foregroundStyle(Theme.fgMuted)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.danger)
                }
                .tint(Theme.danger)
            }
        }
    }

    @ViewBuilder
    private var trustView: some View {
        if let offered {
            Text("Compare the fingerprint with the one your provider shows. Servera only connects to this server from now on.")
                .font(.subheadline).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                SetMark(name: "checkmark.shield", tone: Theme.fgMuted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(offered.fingerprint).font(.subheadline.monospaced()).foregroundStyle(Theme.fg).textSelection(.enabled)
                    Text("\(offered.type) · \(hostTrimmed):\(portNumber)").font(.caption).foregroundStyle(Theme.fgMuted)
                }
            }
        }
    }

    // MARK: Saving

    private func body(hostKey key: String? = nil) -> SetBackupTarget {
        let trimmedPrefix = prefix.trimmingCharacters(in: .whitespaces)
        if provider.sftp {
            let key = (key ?? hostKey).trimmingCharacters(in: .whitespaces)
            return SetBackupTarget(type: "sftp", prefix: trimmedPrefix.isEmpty ? nil : trimmedPrefix, sftp: .init(
                host: hostTrimmed, port: portNumber, user: user.trimmingCharacters(in: .whitespaces),
                password: !useKey && !password.isEmpty ? password : nil,
                privateKey: useKey && !privateKey.isEmpty ? privateKey : nil,
                hostKey: key.isEmpty ? nil : key, insecureIgnoreHostKey: insecure ? true : nil))
        }
        let regionValue: String? = provider == .r2 ? "auto" : provider == .s3 ? (region.trimmingCharacters(in: .whitespaces).isEmpty ? nil : region)
            : whereValue.trimmingCharacters(in: .whitespaces)
        return SetBackupTarget(type: "s3", prefix: trimmedPrefix.isEmpty ? nil : trimmedPrefix, s3: .init(
            endpoint: provider.endpoint(whereValue), region: regionValue, bucket: bucket.trimmingCharacters(in: .whitespaces),
            accessKey: accessKey.trimmingCharacters(in: .whitespaces), secretKey: secretKey,
            pathStyle: provider == .s3 && pathStyle ? true : nil, insecure: insecure ? true : nil))
    }

    /// An SFTP server's key is read from it and trusted once checked, as ssh asks; then it saves.
    private func submit() async {
        problem = nil
        if provider.sftp, !insecure, hostKey.isEmpty || keyFor != "\(hostTrimmed):\(portNumber)" {
            busy = true
            defer { busy = false }
            struct Body: Encodable, Sendable { let host: String; let port: Int }
            do {
                offered = try await session.client.call("POST", "/settings/backup-target/host-key", body: Body(host: hostTrimmed, port: portNumber))
                step = .trust
            } catch {
                problem = error.localizedDescription
            }
            return
        }
        await save(body())
    }

    private func trust() async {
        guard let offered else { return }
        hostKey = offered.hostKey
        keyFor = "\(hostTrimmed):\(portNumber)"
        await save(body(hostKey: offered.hostKey))
    }

    private func save(_ target: SetBackupTarget) async {
        busy = true
        problem = nil
        defer { busy = false }
        do {
            try await gate.run { try await session.client.send("PUT", "/settings/backup-target", body: target) }
            saved()
        } catch where !error.cancelled {
            problem = error.localizedDescription
        } catch {}
    }
}

// MARK: - Recovery kit

/// The age key that decrypts the off-site copies; reading it is audited.
struct SetRecoveryKey: Decodable, Sendable {
    let identity: String
    let recipient: String
}

/// The kit as a text file: everything needed to get backups back after losing the server.
struct SetRecoveryKit: Transferable, Sendable {
    let text: String
    let fileName: String

    init(key: SetRecoveryKey, host: String, made: Date = .now) {
        let day = made.formatted(.iso8601.year().month().day())
        text = """
        SERVERA RECOVERY KIT
        \(host) · made \(day)

        Keep this file somewhere that is not this server: a password manager, or printed.
        Anyone who has it can read this installation's off-site backups.

        1. Recovery key
           Decrypts the off-site backups (age).

        \(key.identity)

           Public key: \(key.recipient)

        2. Servera's secret key
           SERVERA_SECRET_KEY in /opt/servera/.env on the server. Copy it next to this
           file: restoring Servera's own database on a new server needs it too.

        3. Getting the backups back
           https://github.com/servera-build/servera/blob/main/docs/guides/backups.md

        """
        fileName = "servera-recovery-kit-\(host.split(separator: ":").first.map(String.init) ?? host).txt"
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { kit in
            let url = FileManager.default.temporaryDirectory.appending(path: kit.fileName)
            try kit.text.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}

/// The recovery kit as one row (RecoveryKit): whether it was saved, and when; getting it (the Mac
/// saves the file, the iPhone shares it), then saying it is kept somewhere off this server.
struct SetRecoveryKitRow: View {
    let savedAt: Date?
    let marked: () -> Void
    @Environment(Session.self) private var session
    @Environment(IdentityGate.self) private var gate
    @State private var kit: SetRecoveryKit?
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                SetMark(name: "key", tone: Theme.fgMuted)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recovery kit").font(.subheadline).foregroundStyle(Theme.fg)
                    if let problem {
                        Text(problem).font(.caption).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
                    } else if kit != nil {
                        Text("Keep it somewhere that is not this server, then confirm.").font(.caption).foregroundStyle(Theme.fgMuted)
                    } else if let savedAt {
                        Label("Saved \(setDate(savedAt)). It decrypts the off-site copies.", systemImage: "checkmark")
                            .font(.caption).foregroundStyle(Theme.success)
                    } else {
                        Text("Not saved yet: without it, the off-site copies cannot be read.")
                            .font(.caption).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(spacing: 8) {
                if let kit {
                    #if os(iOS)
                    ShareLink(item: kit, preview: SharePreview(kit.fileName)) {
                        Label("Share Kit", systemImage: "square.and.arrow.up").font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.fg)
                    #endif
                    SmallButton(title: "I’ve Saved It", primary: true, busy: busy) { Task { await markSaved() } }
                        .accessibilityIdentifier("kit-saved")
                } else {
                    SmallButton(title: savedAt == nil ? "Download Kit" : "Download Again", systemImage: "arrow.down.to.line", busy: busy) {
                        Task { await reveal() }
                    }
                    .accessibilityIdentifier("kit-download")
                }
            }
            .padding(.leading, 32)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func reveal() async {
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let key: SetRecoveryKey = try await gate.run { try await session.client.get("/settings/recovery-key") }
            let host = session.installation.server.host().map { h in session.installation.server.port.map { "\(h):\($0)" } ?? h } ?? "servera"
            let made = SetRecoveryKit(key: key, host: host)
            kit = made
            #if os(macOS)
            MacSave.text(made.text, name: made.fileName)
            #endif
        } catch where !error.cancelled {
            problem = error.localizedDescription
        } catch {}
    }

    private func markSaved() async {
        busy = true
        defer { busy = false }
        do {
            try await session.client.send("POST", "/settings/recovery-key/saved", body: Empty())
            kit = nil
            marked()
        } catch {
            problem = error.localizedDescription
        }
    }
}
