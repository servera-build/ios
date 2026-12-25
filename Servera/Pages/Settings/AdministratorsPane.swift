import SwiftUI

/// Who administers the installation (ADR 0128): everything on every server, and who else does.
struct AdministratorsPane: View {
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @State private var found: SetAdministrators?
    @State private var failure: Error?
    @State private var proof: Proof?
    @State private var asking: Asked?
    @State private var fresh: UUID?
    /// One is no administrator any more: the page stays as it is until the question has closed.
    @State private var leaves = false

    private enum Asked: Identifiable {
        case add, remove(SetPerson)
        var id: String {
            switch self {
            case .add: "add"
            case .remove(let person): person.id.uuidString
            }
        }
    }

    var body: some View {
        if !session.isAdmin, session.user != nil, !leaves {
            EmptyState("Only administrators can open this") {}
        } else if (failure as? APIError)?.status == 404 {
            EmptyState("Administrators need a newer Servera", text: "Update this installation in Settings, Updates.")
        } else {
            Group {
                if let found { list(found) } else if let failure { Pane { UnreadRow("Administrators", Unread.why(failure), retry: load) } } else { SkeletonRows(2, marks: true) }
            }
            .modifier(Asking(proof: $proof, here: asking == nil))
            .task { await load() }
            .whenBack(load)
            .readsAgain(load)
            .dialog(item: $asking, closed: { if leaves { route.open(settings: .people) } }) { dialog($0) }
        }
    }

    private func list(_ all: SetAdministrators) -> some View {
        Pane {
            ForEach(all.administrators) { row($0, of: all.administrators.count) }
            if all.people.isEmpty { EmptyRow("Everybody else needs an account first: invite them under People") } else {
                ListAction("Add Administrator…", .plus, width: 32) { asking = .add }
            }
        }
    }

    private func row(_ person: SetPerson, of count: Int) -> some View {
        NamedRow(person.who, aside: person.id == session.user?.id ? "you" : nil, note: person.name.isEmpty ? nil : person.email, value: person.disabled == true ? "Disabled" : nil) {
            PersonPicture(name: person.who, address: person.avatar).opacity(person.disabled == true ? 0.5 : 1)
        } trail: {
            FactsMenu("More for \(person.who)", facts: [person.disabled == true ? "Disabled by the identity provider" : nil]) {
                Button("Copy Email") { Clipboard.copy(person.email) }
                Divider()
                KeptButton("Remove as Administrator…", why: PeopleRules.kept(person, of: count)) { asking = .remove(person) }
            }
        }
        .fresh(fresh == person.id)
    }

    @ViewBuilder
    private func dialog(_ asked: Asked) -> some View {
        switch asked {
        case .add:
            AddAdministratorDialog(people: found?.people ?? []) { added in
                fresh = added
                await load()
            }
        case .remove(let person):
            let mine = person.id == session.user?.id
            QuestionFrame(mine ? "Stop Being an Administrator?" : "Remove \(person.who) as Administrator?",
                          text: mine ? "You lose the servers and the installation’s settings at once. Your account and your workspaces stay. Another administrator can add you again."
                              : "They lose the servers and the installation’s settings at once. Their account and their workspaces stay.",
                          action: "Remove") { try await remove(person, mine: mine) }
                .modifier(Asking(proof: $proof))
        }
    }

    private func remove(_ person: SetPerson, mine: Bool) async throws {
        try await proof?.run {
            // Somebody else may have done it a moment ago.
            do { try await session.client.delete("/settings/administrators/\(person.id.uuidString)") } catch let error as APIError where error.status == 404 {}
        }
        if mine {
            leaves = true
            await session.load()
        }
        asking = nil
        if !mine { await load() }
    }

    private func load() async {
        guard !leaves else { return }
        do {
            let all: SetAdministrators = try await session.client.get("/settings/administrators")
            withAnimation(found == nil ? nil : .panel) { found = all }
            failure = nil
        } catch {
            guard !Task.isCancelled else { return }
            // Somebody else took the role: what is an administrator's goes.
            if (error as? APIError)?.status == 403 { await session.load() }
            if found == nil { failure = error }
        }
    }
}
