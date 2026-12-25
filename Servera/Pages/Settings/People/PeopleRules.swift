import Foundation

/// Who comes first among people, and who may do what to whom (features/settings/people/people.ts).
enum PeopleRules {
    static let roles: [(role: String, label: String, hint: String)] = [
        ("viewer", "Viewer", "Sees projects, logs and usage, not variables; changes nothing"),
        ("member", "Member", "Deploys, and changes services, variables and domains"),
        ("admin", "Admin", "Also invites people and changes project settings"),
        ("owner", "Owner", "Everything, including deleting projects and the workspace"),
    ]

    static func label(_ role: String) -> String { roles.first { $0.role == role }?.label ?? role }

    /// Owners give every role; admins never make an owner.
    static func roles(for mine: String) -> [(role: String, label: String, hint: String)] { roles.filter { mine == "owner" || $0.role != "owner" } }

    /// Owners manage everyone, admins everyone but owners.
    static func mayManage(_ mine: String, _ theirs: String) -> Bool { mine == "owner" || (mine == "admin" && theirs != "owner") }

    /// You first, then by what each may do, then by name; accounts that cannot sign in last.
    static func inOrder(_ members: [SetMember], me: UUID?) -> [SetMember] {
        func rank(_ m: SetMember) -> Int { (m.id == me ? 0 : 100) + (m.disabled == true ? 10 : 0) - (roles.firstIndex { $0.role == m.role } ?? 0) }
        return members.sorted { rank($0) != rank($1) ? rank($0) < rank($1) : $0.who.localizedCaseInsensitiveCompare($1.who) == .orderedAscending }
    }

    /// The names that more than one person has: their rows say the email too.
    static func sharedNames(_ members: [SetMember]) -> Set<String> {
        Set(Dictionary(grouping: members.map(\.name).filter { !$0.isEmpty }) { $0 }.filter { $0.value.count > 1 }.keys)
    }

    /// Why an administrator cannot stop being one.
    static func kept(_ person: SetPerson, of administrators: Int) -> String? {
        person.needed != true ? nil : administrators == 1 ? "The only administrator" : "Nobody else has a password or a passkey"
    }
}

extension SetMember {
    var who: String { name.isEmpty ? email : name }
}
