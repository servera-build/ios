import Foundation

/// Where Servera runs, as it says itself (GET /system/home, ADR 0115).
struct SystemHome: Decodable, Sendable {
    let nodeId: UUID
    let name: String
    /// When it came there from another server.
    var movedAt: Date?
    /// The dashboard's address, and whether it leads to the new home by now.
    var url: String?
    var reachable: Bool?
}

/// What an installation answered when it was asked for that.
enum HomeWord: Sendable {
    case said(SystemHome)
    /// It is of before, or this person does not administer it.
    case nothing
    /// Nobody answered: the VM is off, or passes nothing on.
    case silent

    init(_ error: any Error) { self = (400..<500).contains((error as? APIError)?.status ?? 0) ? .nothing : .silent }

    var home: SystemHome? { if case .said(let home) = self { home } else { nil } }
}

/// How this app reaches an installation that moved away from this Mac.
enum HomeWay: Equatable {
    /// At its own address, from now on.
    case itself
    /// Only through this Mac yet, which it does answer through.
    case thisMac
    /// Neither: nobody answers, or it does not tell this person where it is.
    case unknown

    /// Where the app could not go on at the installation's own address.
    static func left(by word: HomeWord) -> HomeWay { if case .said = word { .thisMac } else { .unknown } }
}

/// The app may lose its way to the installation with this Mac's VM. A person can remove it all the same.
struct LastWay: LocalizedError {
    var errorDescription: String? { "Servera does not answer this app at its new address, and this Mac may be the only way there. You can remove it all the same in the settings of that Servera, under This Mac." }
}

/// The VM was last seen in the middle of a move and does not say how that ended. A person can remove it all
/// the same.
struct UnreadVM: LocalizedError {
    var errorDescription: String? { HostAsk.unread }
}

/// Whether the app leaves this Mac's own address for that of the installation's new server.
enum HomeFollowing {
    /// The address to try, or nil. Only the helper knows for certain that the installation left this Mac: a
    /// copy that was made the home by hand says it moved too. Where nobody passes on any more, the address the
    /// helper has is all there is.
    static func next(_ installation: Installation, helper: HostStatus?, word: HomeWord) -> URL? {
        guard installation.local != nil, let helper, helper.passesOn else { return nil }
        let address: String? = switch word {
        case .said(let home): home.movedAt != nil && home.reachable == true ? home.url : nil
        case .nothing: nil
        case .silent: helper.installationURL
        }
        guard let url = address.flatMap(MacSignIn.server(from:)), url != installation.server, let host = url.host()?.lowercased() else { return nil }
        // The token goes there. Without TLS only a development installation has a name.
        guard url.scheme == "https" || host.hasSuffix(".localhost") else { return nil }
        return url
    }

    private struct Answer: Decodable { let installation: UUID }

    /// An answer to GET /api/home is this installation's: the id is the one it was paired by.
    static func isSame(_ answer: Data, as installation: Installation) -> Bool {
        (try? JSONDecoder().decode(Answer.self, from: answer))?.installation == installation.id
    }

    /// The installation answers there and knows this app. Its id is asked first, without the token: a name may
    /// still lead to somebody else.
    static func answers(_ url: URL, as installation: Installation) async -> Bool {
        let request = URLRequest(url: url.appending(path: "/api/home"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              isSame(data, as: installation) else { return false }
        let me: Me? = try? await APIClient(server: url, token: installation.client().token).get("/me")
        return me != nil
    }
}

extension Installation {
    func askHome() async -> HomeWord {
        do { return .said(try await client().get("/system/home")) } catch { return HomeWord(error) }
    }
}

/// What Remove on this Mac takes away.
enum MacRemoval: Equatable {
    /// The installation in the VM, with what it made at Cloudflare and its keys.
    case installation
    /// Only a server of an installation that moved: its list decides, and nothing of the installation goes.
    case server
    case no(String)

    /// `seen`: the helper has just looked into the VM. Where it could not, the installation's own word that it
    /// moved is enough to leave everything alone.
    static func of(_ helper: HostStatus?, seen: Bool, home: SystemHome?) -> MacRemoval {
        guard let helper else { return .installation }
        if helper.moving == true { return .no(HostAsk.moving) }
        if helper.passesOn { return .server }
        if !seen, home?.movedAt != nil { return .no("Servera moved to another server, and this Mac does not say yet what it still holds. Try again in a minute.") }
        return .installation
    }

    /// Whether the installation may live on elsewhere when this VM is gone: then nothing of it is closed at
    /// Cloudflare, and its recovery keys stay. So it is with an old copy, and with a VM that does not say how a
    /// move ended.
    static func mayLiveOn(_ helper: HostStatus?, seen: Bool) -> Bool {
        helper?.isCopy == true || (!seen && helper?.unsettled == true)
    }
}
