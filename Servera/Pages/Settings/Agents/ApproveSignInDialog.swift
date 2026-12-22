import SwiftUI

/// Allows a `servera login`, a person's or an agent's: the code is read off the terminal and typed
/// here, never taken from a link, and saying yes asks for Face ID.
struct ApproveSignInDialog: View {
    let approved: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var found: Waiting?
    /// What it is for, once chosen: before that, an agent is for its project and a person for everything.
    @State private var picked: Bool?
    @State private var problem: String?

    /// What waits for an answer (`GET /cli/login-info`).
    struct Waiting: Decodable, Sendable {
        struct Project: Decodable, Sendable { let id: UUID; let name: String }

        let approved: Bool
        let client: String
        let createdAt: Date
        let ip: String
        let userCode: String
        let requestedFromHere: Bool?
        /// The coding agent it says it runs under, and the project of the folder it was started in.
        let agent: String?
        let project: Project?

        /// Which terminal asks: the agent in it, when it says so, and its computer.
        var who: String {
            guard let agent, !agent.isEmpty else { return client.isEmpty ? "The Servera CLI" : client }
            return client.isEmpty ? agent : "\(agent) on \(client)"
        }

        var address: String { ip.isEmpty ? "Not known" : requestedFromHere.map { "\(ip), \($0 ? "this" : "another") network" } ?? ip }
    }
    private struct Answer: Encodable, Sendable { let userCode: String; let approve: Bool; let projectId: UUID? }

    var body: some View {
        if let found {
            let me = session.user?.email ?? "you"
            DialogFrame("Allow This Terminal?", text: found.project == nil ? "\(found.who) asks to do everything \(me) can." : "\(found.who) asks to sign in as \(me).") {
                VStack(alignment: .leading, spacing: 20) {
                    if let project = found.project {
                        VStack(spacing: 8) {
                            Choice("My agent, on this project", text: "Only \(project.name), for 30 days", on: onlyProject(found)) { picked = true }
                            Choice("Me, everywhere", text: "Everything you can do", on: !onlyProject(found)) { picked = false }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("What is it for?")
                    }
                    FactList([("Code", found.userCode), ("Address", found.address), ("Requested", Format.ago(found.createdAt))])
                    Text(problem ?? "Did someone send you this code? Do not allow it.").type(.caption).foregroundStyle(problem == nil ? .fgMuted : .danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                WorkButton("Don’t Allow") { await answer(false, found) }
                WorkButton("Allow", .primary) { await answer(true, found) }.keyboardShortcut(.defaultAction)
            }
            .dialogStep()
        } else {
            DialogFrame("Sign In a Terminal", text: "Enter the code it shows.") {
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
                Button("Cancel") { dismiss() }.dialogButton()
                WorkButton("Continue", .primary) { await look() }.disabled(code.count != 9).keyboardShortcut(.defaultAction)
            }
            .dialogStep()
        }
    }

    private func onlyProject(_ waiting: Waiting) -> Bool { waiting.project != nil && picked ?? (waiting.agent?.isEmpty == false) }

    /// The code as the CLI prints it, however it is typed: upper case, a dash after four characters.
    static func neat(_ text: String) -> String {
        let characters = String(text.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(8))
        return characters.count > 4 ? "\(characters.prefix(4))-\(characters.dropFirst(4))" : characters
    }

    private func look() async {
        guard code.count == 9 else { return }
        do {
            let answer: Waiting = try await session.client.get("/cli/login-info", query: ["code": code])
            if answer.approved { problem = "This terminal is signed in already." } else {
                problem = nil
                withAnimation(.panel) { found = answer }
            }
        } catch let error as APIError where error.status == 404 {
            problem = "This code is not right, or it has expired."
        } catch { problem = Unread.why(error) }
    }

    private func answer(_ approve: Bool, _ waiting: Waiting) async {
        if approve { guard await OwnerCheck.confirm("Sign in \(waiting.who)", asked: true) else { return } }
        problem = nil
        do {
            try await session.client.send("POST", "/cli/login/approve",
                                          body: Answer(userCode: waiting.userCode, approve: approve, projectId: approve && onlyProject(waiting) ? waiting.project?.id : nil))
            dismiss()
            await approved()
        } catch let error as APIError where error.status == 404 {
            // It ran out while they were reading: a new one is asked for.
            code = ""
            withAnimation(.panel) { found = nil }
            problem = "This code has expired. Enter a new one."
        } catch { problem = Unread.why(error) }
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
