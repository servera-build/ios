import Foundation

/// Data being brought back, followed by the server's word from the press to its end. No request stays open
/// meanwhile, and none is sent again: data would be put back a second time, over what was written since.
/// The same steps as the dashboard's (web/src/features/backups/restoring.ts).
@MainActor
enum Restoring {
    typealias Restore = RecoveryState.Restore

    /// Its answer was lost, and the installation is from before it could say whether it runs.
    struct Unsure: Error {}

    /// What did not reach the server at all.
    private static let unsent: Set<URLError.Code> = [.notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed]

    /// The answer did not come through; what was asked for may go on all the same.
    static func isCut(_ error: Error) -> Bool {
        if let error = error as? URLError { return !unsent.contains(error.code) && error.code != .cancelled }
        guard let status = (error as? APIError)?.status else { return false }
        return status == 0 || status >= 500
    }

    /// How often one asks, three seconds apart, whether a restore began whose answer was cut off. It is no
    /// span of time: a phone in a pocket asks nothing.
    private static let patience = 40

    /// `begin` answers nil when the server goes on with it, and what came of it when the server, an older
    /// one, answered at its end. `before` is when the restore before this one started. `tells`: the server
    /// says what it restores, so that no word of one means that none began.
    static func follow(begin: () async throws -> Restore?, last: () async throws -> Restore?, before: Date?, tells: Bool = false,
                       pause: (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) async throws -> Restore {
        func ask(times: Int = .max) async throws -> Restore? {
            var left = times
            while true {
                do { return try await last() } catch {
                    left -= 1
                    guard error is URLError || isCut(error), left > 0 else { throw error }
                    try await pause(3)
                }
            }
        }
        do {
            if let over = try await begin() { return over }
        } catch let lost where isCut(lost) {
            let now: Restore?
            do { now = try await ask(times: patience) } catch {
                if error is CancellationError { throw error }
                throw isCut(error) || error is URLError ? lost : Unsure()
            }
            guard let now else { throw tells ? lost : Unsure() }
            if now.startedAt == before { throw lost }
        }
        while true {
            // It is held in memory: one that is not known any more ended with the Servera that did it.
            guard let now = try await ask(), now.startedAt != before else {
                throw APIError(status: 409, message: "Servera restarted while the data was being restored: restore it again")
            }
            if let error = now.error, !error.isEmpty { throw APIError(status: 409, message: error) }
            if now.finishedAt != nil { return now }
            try await pause(2)
        }
    }
}
