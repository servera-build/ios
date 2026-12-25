import Foundation
import Observation

/// Who is signed in on an installation, and which workspace is in view: what every screen asks
/// before it shows what the person may see and do (GET /me).
@MainActor
@Observable
final class Session {
    struct User: Decodable, Sendable, Equatable {
        let id: UUID
        let email: String
        let name: String
        let twoStep: Bool?
        /// An administrator of the installation (servers, settings, upgrades).
        let admin: Bool?
        /// Their picture's address (ADR 0084), or nil: the initials show instead.
        let avatar: String?
        /// A passkey of theirs confirms a risky step from here (ADR 0130). An older installation does not say.
        let confirmsWithPasskey: Bool?
    }

    struct Workspace: Decodable, Sendable, Identifiable, Hashable {
        let id: UUID
        let name: String
        let slug: String?
        let role: String?
        let logo: String?
    }

    struct Invitation: Decodable, Sendable, Identifiable, Hashable {
        let id: UUID
        let workspace: String?
        let role: String?
        let invitedBy: String?
    }

    private struct Me: Decodable, Sendable {
        let user: User
        let workspaces: [Workspace]?
        let invitations: [Invitation]?
        let baseDomain: String?
        let door: String?
    }

    let installation: Installation
    // Each tells of its change once more when the new value is there, as Route.place does and for its reason: what
    // comes once at a start would otherwise stay unseen, and an administrator's phone was without its Servers.
    private(set) var user: User? { didSet { if user != oldValue { withMutation(keyPath: \.user) {} } } }
    /// Why it is not known who is signed in, once that was asked.
    private(set) var failure: String? { didSet { if failure != oldValue { withMutation(keyPath: \.failure) {} } } }
    private(set) var workspaces: [Workspace] = [] { didSet { if workspaces != oldValue { withMutation(keyPath: \.workspaces) {} } } }
    private(set) var invitations: [Invitation] = [] { didSet { if invitations != oldValue { withMutation(keyPath: \.invitations) {} } } }
    private(set) var baseDomain: String? { didSet { if baseDomain != oldValue { withMutation(keyPath: \.baseDomain) {} } } }
    /// The installation is new enough for extensions (ADR 0129); nil until an administrator's app has asked.
    private(set) var knowsExtensions: Bool? { didSet { if knowsExtensions != oldValue { withMutation(keyPath: \.knowsExtensions) {} } } }
    /// The installation is new enough to show its administrators (ADR 0128); nil until an administrator's app has asked.
    private(set) var knowsAdministrators: Bool? { didSet { if knowsAdministrators != oldValue { withMutation(keyPath: \.knowsAdministrators) {} } } }
    /// How the outside reaches it (ADR 0099); "none" while it is private.
    private(set) var door: String? { didSet { if door != oldValue { withMutation(keyPath: \.door) {} } } }
    /// Nobody else is in the workspace in view; nil until it is known.
    private(set) var alone: Bool? { didSet { if alone != oldValue { withMutation(keyPath: \.alone) {} } } }
    /// When it was last asked for; nil when that failed.
    @ObservationIgnored private var asked: Date?
    /// How often it was asked for, and which of those was answered last.
    @ObservationIgnored private var turns = (asked: 0, answered: 0)
    @ObservationIgnored private var following: Task<Void, Never>?
    var workspaceID: UUID? {
        didSet {
            UserDefaults.standard.set(workspaceID?.uuidString, forKey: storeKey)
            if workspaceID != oldValue { withMutation(keyPath: \.workspaceID) {} }
        }
    }

    init(installation: Installation) {
        self.installation = installation
        workspaceID = UserDefaults.standard.string(forKey: "workspace-\(installation.id.uuidString)").flatMap(UUID.init(uuidString:))
    }

    private var storeKey: String { "workspace-\(installation.id.uuidString)" }

    var client: APIClient { installation.client() }
    var isAdmin: Bool { user?.admin == true }
    /// It answers on its own computer only: a link to it leads nowhere on another one.
    var isPrivate: Bool { door.map { $0 == "none" } ?? installation.isPrivate }
    var workspace: Workspace? { workspaces.first { $0.id == workspaceID } ?? workspaces.first }

    /// The person's role in the workspace in view: owner, admin, member or viewer.
    var role: String { workspace?.role ?? "viewer" }
    var isWorkspaceAdmin: Bool { role == "owner" || role == "admin" }

    /// What changes elsewhere: another administrator gives and takes that role, a browser adds and removes a passkey, an
    /// update brings pages. So it is read again when the app comes back to the front, and when a connection comes back
    /// after a minute. After a while away both happen at once, and one reading is enough.
    func loadAgain(after seconds: TimeInterval = 2) async { if isOld(after: seconds) { await load() } }

    func isOld(after seconds: TimeInterval) -> Bool {
        guard let asked else { return true }
        let lacks = user == nil || isAdmin && (knowsAdministrators == false || knowsExtensions == false)
        return -asked.timeIntervalSinceNow > (lacks ? min(2, seconds) : seconds)
    }

    /// Reads it now: something was just done that changes it, or the installation refused what it allowed.
    func load() async {
        asked = .now
        turns.asked += 1
        let turn = turns.asked
        let me: Me
        do { me = try await client.get("/me") } catch {
            guard turn == turns.asked else { return }
            asked = nil
            if !Task.isCancelled { failure = error.localizedDescription }
            return
        }
        // One that was asked for later knows more.
        guard turn > turns.answered else { return }
        turns.answered = turn
        failure = nil
        user = me.user
        workspaces = me.workspaces ?? []
        invitations = me.invitations ?? []
        baseDomain = me.baseDomain
        if isAdmin {
            async let extensions = knowsExtensions == true ? true : client.knows("/extensions")
            async let administrators = knowsAdministrators == true ? true : client.knows("/settings/administrators")
            let known = await (extensions, administrators)
            knowsExtensions = known.0 ?? knowsExtensions
            knowsAdministrators = known.1 ?? knowsAdministrators
        }
        // Published, from here or in a browser, or private again: what is opened and copied follows.
        if installation.local != nil {
            struct Named: Decodable, Sendable { let panelUrl: String }
            if me.door == "none" {
                if installation.publishedURL != nil { installation.closingSince = .now }
                installation.publishedURL = nil
                followClosing()
            } else if me.door != nil, let named: Named = try? await client.get("/settings/domains") {
                installation.publishedURL = URL(string: named.panelUrl)
                installation.closingSince = nil
            }
        }
        door = me.door
        if workspace?.id != workspaceID { workspaceID = workspace?.id }
        struct People: Decodable, Sendable {
            struct Person: Decodable, Sendable {}
            let members: [Person]?
        }
        guard let id = workspace?.id else { alone = true; return }
        let people: People? = try? await client.get("/workspaces/\(id.uuidString)/members")
        // What was not answered changes nothing that is known.
        if people != nil || alone == nil { alone = (people?.members?.count ?? 1) < 2 }
    }

    /// Asks until all it made at Cloudflare is gone: that takes seconds, or an internet that comes back.
    private func followClosing() {
        guard following == nil, installation.closingSince != nil else { return }
        following = Task { [weak self] in
            var pause = 3.0
            while await self?.stillCloses() == true {
                try? await Task.sleep(for: .seconds(pause))
                pause = min(60, pause * 1.5)
            }
            self?.following = nil
        }
    }

    /// False once there is nothing more to hear. A server of before does not say, and is given its time.
    private func stillCloses() async -> Bool {
        guard let since = installation.closingSince else { return false }
        guard let now: Publishing = try? await client.get("/settings/publish") else { return true }
        guard let closing = now.closing else {
            if since.timeIntervalSinceNow < -600 { installation.closingSince = nil }
            return installation.closingSince != nil
        }
        if !closing, now.closingProblem == nil { installation.closingSince = nil }
        return closing
    }
}
