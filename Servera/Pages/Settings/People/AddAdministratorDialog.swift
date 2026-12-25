import SwiftUI

/// Makes somebody who has an account an administrator of the installation.
struct AddAdministratorDialog: View {
    let people: [SetPerson]
    /// The installation said no: reads again what this was opened with.
    let refused: () async -> Void
    let added: (UUID) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var who: UUID?
    @State private var proof: Proof?
    @State private var failure: Error?

    init(people: [SetPerson], refused: @escaping () async -> Void, added: @escaping (UUID) async -> Void) {
        self.people = people
        self.refused = refused
        self.added = added
        _who = State(initialValue: people.count == 1 ? people[0].id : nil)
    }

    /// Nobody, once somebody else made them one.
    private var chosen: UUID? { people.first { $0.id == who }?.id }

    var body: some View {
        DialogFrame("Add Administrator", text: "An administrator can do everything on every server of this installation, and add and remove other administrators.") {
            VStack(alignment: .leading, spacing: 20) {
                WantsLine("Person", chosen == nil ? "Choose a person" : nil) {
                    DialogList(cap: 284) {
                        VStack(spacing: 0) {
                            ForEach(people) { person in
                                TickLine(person.who.breaking, note: person.name.isEmpty ? nil : person.email.breaking, on: who == person.id, one: true) { who = person.id }
                            }
                        }
                    }
                    .padding(.horizontal, -12)
                }
                if let failure { Problem(failure, pane: "administrators") }
            }
            .onChange(of: who) { failure = nil }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Add", .primary) { try await add() }.keyboardShortcut(.defaultAction)
        }
        .modifier(Asking(proof: $proof))
    }

    private func add() async throws {
        guard let who = chosen, let proof else { return }
        failure = nil
        do {
            try await proof.run { try await session.client.send("PUT", "/settings/administrators/\(who.uuidString)", body: [String: String]()) }
            await added(who)
            dismiss()
        } catch is CancellationError {} catch {
            if error is APIError { await refused() }
            if session.isAdmin { failure = error }
        }
    }
}
