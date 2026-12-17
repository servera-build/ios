import SwiftUI

/// What the installation says about a pending `servera login` (GET /cli/login-info).
struct CLILoginInfo: Decodable, Sendable, Equatable {
    let approved: Bool
    let client: String
    let createdAt: Date
    let ip: String
    let userAgent: String
    let userCode: String
}

private struct CLILoginApproval: Encodable, Sendable {
    let userCode: String
    let approve: Bool
}

/// Settings → CLI Sign-in: approves a `servera login` from this phone, as the dashboard's
/// /cli-login page does. The code is typed from the terminal, never taken from a link, and the
/// approval asks for Face ID (ADR 0075).
struct SetCLIPane: View {
    @Environment(Session.self) private var session
    @State private var code = ""
    @State private var info: CLILoginInfo?
    @State private var outcome: Outcome?
    @State private var looking = false
    @State private var acting = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    enum Outcome: Equatable { case approved(String), denied }

    private var installation: Installation { session.installation }

    var body: some View {
        SetPaneBody(pane: .cli) {
            if let outcome {
                done(outcome)
            } else if let info {
                request(info)
            } else {
                entry
            }
        }
        .animation(.snappy, value: info)
        .animation(.snappy, value: outcome)
    }

    // MARK: The code

    private var entry: some View {
        VStack(alignment: .leading, spacing: 16) {
            SetField(label: "Code", text: $code, placeholder: "XXXX-XXXX", mono: true, keyboard: .asciiCapable,
                     capitalization: .characters, error: problem)
                .focused($focused)
                .submitLabel(.continue)
                .onChange(of: code) { if problem != nil { problem = nil } }
                .onSubmit { Task { await lookUp() } }
                .accessibilityIdentifier("cli-code")
            Button {
                Task { await lookUp() }
            } label: {
                if looking { ProgressView().tint(Theme.accentFg) } else { Text("Continue") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(Self.normalized(code) == nil || looking)
            .accessibilityIdentifier("cli-continue")
        }
        .onAppear { focused = true }
    }

    // MARK: The request

    private func request(_ info: CLILoginInfo) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            CardList {
                ValueRow(label: "Code", value: info.userCode, mono: true)
                ValueRow(label: "Machine", value: info.client.isEmpty ? "Unnamed" : info.client)
                ValueRow(label: "Address", value: info.ip, mono: true)
                ValueRow(label: "Asked", value: setRelative(info.createdAt))
            }
            if let problem {
                SetProblemNote(summary: problem)
            }
            VStack(spacing: 10) {
                Button {
                    Task { await answer(approve: true, info) }
                } label: {
                    if acting { ProgressView().tint(Theme.accentFg) } else { Label("Approve", systemImage: "faceid") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("cli-approve")
                Button("Deny") { Task { await answer(approve: false, info) } }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("cli-deny")
            }
            .disabled(acting)
        }
    }

    // MARK: The outcome

    private func done(_ outcome: Outcome) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            switch outcome {
            case .approved(let client):
                SetStatus(tone: Theme.success, title: "Approved",
                          detail: "The CLI on \(client.isEmpty ? "that machine" : client) is signed in.")
            case .denied:
                SetStatus(tone: Theme.fgMuted, title: "Denied", detail: "That CLI stays signed out.")
            }
            Button("Approve another") {
                code = ""
                info = nil
                problem = nil
                self.outcome = nil
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .accessibilityIdentifier("cli-done")
    }

    // MARK: Calls

    private func lookUp() async {
        guard let code = Self.normalized(code), !looking else { return }
        looking = true
        problem = nil
        defer { looking = false }
        do {
            let found: CLILoginInfo = try await installation.client().get("/cli/login-info", query: ["code": code])
            if found.approved {
                problem = "This code was already approved."
            } else {
                focused = false
                info = found
            }
        } catch let error as APIError where error.status == 404 {
            problem = "No sign-in waits for this code. It may have expired: run servera login again."
        } catch {
            problem = error.localizedDescription
        }
    }

    private func answer(approve: Bool, _ info: CLILoginInfo) async {
        if approve {
            let machine = info.client.isEmpty ? "the CLI" : "the CLI on \(info.client)"
            guard await OwnerCheck.confirm("Sign in \(machine)") else { return }
        }
        acting = true
        problem = nil
        defer { acting = false }
        do {
            try await installation.client().send("POST", "/cli/login/approve",
                                                  body: CLILoginApproval(userCode: info.userCode, approve: approve))
            outcome = approve ? .approved(info.client) : .denied
        } catch let error as APIError where error.status == 404 {
            problem = "This sign-in expired or was answered elsewhere."
        } catch {
            problem = error.localizedDescription
        }
    }

    // MARK: The code's shape

    /// The code as the CLI prints it, however it was typed (upper case, the dash after four
    /// characters); nil unless it has eight letters and digits.
    static func normalized(_ text: String) -> String? {
        let chars = text.uppercased().filter { $0.isLetter || $0.isNumber }
        return chars.count == 8 ? "\(chars.prefix(4))-\(chars.dropFirst(4))" : nil
    }
}
