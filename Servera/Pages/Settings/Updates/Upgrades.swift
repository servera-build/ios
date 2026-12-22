import SwiftUI

/// The version and the upgrade, watched through Servera's own restart (ADR 0070): while it is away
/// the same questions are asked until the new version answers.
@MainActor
@Observable
final class Upgrades {
    private(set) var version: SetVersion?
    /// How it upgrades.
    private(set) var upgrade: SetUpgrade?
    private(set) var failure: String?
    /// Servera does not answer: it restarts on the new version.
    private(set) var away = false
    /// There is an upgrade to greet: decided when none is under way any more, before it counts as seen.
    private(set) var greets = false
    /// Said while it goes on, when it was asked for or nothing is known yet.
    private(set) var checking = false
    /// Why Servera did not answer the last check.
    private(set) var unanswered: String?

    private var decided = false
    private var checked = false
    private var misses = 0

    /// A check older than this is made again when the page opens.
    private static let fresh = 10.0 * 60

    var underWay: Bool { upgrade?.underWay == true }

    func watch(_ session: Session, changed: () async -> Void) async {
        while !Task.isCancelled {
            await read(session)
            if !Task.isCancelled { await follow(session, changed: changed) }
            try? await Task.sleep(for: .seconds(underWay ? 2 : 60))
        }
    }

    func read(_ session: Session) async {
        let client = session.client
        do {
            async let v: SetVersion = client.get("/system/version")
            async let u: SetUpgrade = client.get("/system/upgrade")
            let (version, upgrade) = try await (v, u)
            withAnimation(.surface) {
                self.version = version
                self.upgrade = upgrade
                away = false
            }
            failure = nil
            misses = 0
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            misses += 1
            if underWay { if misses > 1 { withAnimation(.surface) { away = true } } } else if version == nil { failure = Unread.why(error) }
        }
    }

    private func follow(_ session: Session, changed: () async -> Void) async {
        guard let version, misses == 0 else { return }
        if underWay { decided = false; return }
        if !decided, let upgrade {
            decided = true
            withAnimation(.surface) { greets = version.justUpgraded(upgrade) }
            if !version.updateAvailable, version.upgradedAt != nil, !Version.same(version.notice?.seen, version.current) {
                if let seen: SetVersion = try? await session.client.call("POST", "/system/version/notice", body: ["seen": version.current]) { self.version = seen }
            }
            // The rest of the app hears of the new version.
            if greets { await changed() }
        }
        if !checked, version.checkEnabled, Version.isRelease(version.current), version.checkedAt.map({ -$0.timeIntervalSinceNow > Self.fresh }) ?? true {
            checked = true
            try? await check(session, byHand: false)
        }
    }

    /// Looks for a newer release now.
    func check(_ session: Session, byHand: Bool = true) async throws {
        withAnimation(.surface) { checking = byHand || version?.checkedAt == nil }
        defer { withAnimation(.surface) { checking = false } }
        // Long enough to be seen when the answer comes at once.
        async let seen: Void? = try? await Task.sleep(for: .seconds(0.6))
        do {
            let now: SetVersion = try await session.client.call("POST", "/system/version/check")
            _ = await seen
            let other = now.latest?.version != version?.latest?.version
            version = now
            unanswered = nil
            // Whether Servera can go to a release is asked again once the release is known.
            if other { await read(session) }
        } catch {
            withAnimation(.surface) { unanswered = error.localizedDescription }
            if byHand { throw error }
        }
    }
}
