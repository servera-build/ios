import SwiftUI

/// Approves a `servera login`: the code is read off the terminal and typed here, never taken from a
/// link, and the approval asks for Face ID.
struct ApproveSignInDialog: View {
    let approved: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var found: Waiting?
    @State private var problem: String?

    /// What waits for an answer (`GET /cli/login-info`).
    private struct Waiting: Decodable, Sendable {
        let approved: Bool
        let client: String
        let createdAt: Date
        let ip: String
        let userCode: String
        var name: String { client.isEmpty ? "The CLI" : client }
    }
    private struct Answer: Encodable, Sendable { let userCode: String; let approve: Bool }

    var body: some View {
        if let found {
            DialogFrame("Sign In \(found.name)?", text: "It will do what you can do, until you sign it out.") {
                VStack(alignment: .leading, spacing: 20) {
                    FactList([("Code", found.userCode), ("Address", found.ip), ("Asked", Format.ago(found.createdAt))])
                    if let problem { Text(problem).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true) }
                }
            } footer: {
                WorkButton("Deny") { await answer(false, found) }
                WorkButton("Approve", .primary) { await answer(true, found) }.keyboardShortcut(.defaultAction)
            }
            .dialogStep()
        } else {
            DialogFrame("Approve a Sign-In", text: "Type the code that servera login shows.") {
                FormField("Code", error: problem) {
                    Field("Code", text: $code, prompt: "XXXX-XXXX", mono: true, wrong: problem != nil, focusesFirst: true) { Task { await look() } }
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.characters)
                        .keyboardType(.asciiCapable)
                        #endif
                }
                .onChange(of: code) { _, now in
                    let neat = Self.neat(now)
                    if neat != now { code = neat } else { problem = nil }
                }
            } footer: {
                Button("Cancel") { dismiss() }.dialogButton(leaves: true)
                WorkButton("Continue", .primary) { await look() }.disabled(code.count != 9).keyboardShortcut(.defaultAction)
            }
            .dialogStep()
        }
    }

    /// The code as the CLI prints it, however it is typed: upper case, a dash after four characters.
    static func neat(_ text: String) -> String {
        let characters = String(text.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(8))
        return characters.count > 4 ? "\(characters.prefix(4))-\(characters.dropFirst(4))" : characters
    }

    private func look() async {
        guard code.count == 9 else { return }
        do {
            let answer: Waiting = try await session.client.get("/cli/login-info", query: ["code": code])
            if answer.approved { problem = "This code was already approved" } else {
                problem = nil
                withAnimation(.panel) { found = answer }
            }
        } catch let error as APIError where error.status == 404 {
            problem = "No sign-in waits for this code. It may have expired: run servera login again"
        } catch { problem = error.localizedDescription }
    }

    private func answer(_ approve: Bool, _ waiting: Waiting) async {
        if approve { guard await OwnerCheck.confirm("Sign in \(waiting.name)", asked: true) else { return } }
        problem = nil
        do {
            try await session.client.send("POST", "/cli/login/approve", body: Answer(userCode: waiting.userCode, approve: approve))
            dismiss()
            await approved()
        } catch let error as APIError where error.status == 404 {
            problem = "This sign-in has expired, or was answered elsewhere"
        } catch { problem = error.localizedDescription }
    }
}

/// A few facts, the names in one column and what they say in another.
struct FactList: View {
    let facts: [(String, String)]

    init(_ facts: [(String, String)]) { self.facts = facts.filter { !$0.1.isEmpty } }

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 10) {
            ForEach(facts, id: \.0) { name, says in
                GridRow {
                    Text(name).type(.body).foregroundStyle(.fgMuted)
                    Text(says).type(.body).foregroundStyle(.fg).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
