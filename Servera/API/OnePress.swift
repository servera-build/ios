import Foundation

/// One press sends one request. The same change asked for again while it is on its way, or within a
/// double click, is the same press: it gets the same answer. What was refused is asked anew, and so is
/// everything after another change was sent, since that may have made the answer an old one. Nothing is kept
/// for longer than that: what was sent may be a password, and what came back a token.
final class OnePress: @unchecked Sendable {
    typealias Answer = (Data, HTTPURLResponse?)

    static let shared = OnePress()

    private final class Sent {
        let what: [Data]
        let at = Date.now
        var task: Task<Answer, Error>!
        var ended = false
        var waiting = 1
        init(_ what: [Data]) { self.what = what }
    }

    /// Guards everything below, and what a `Sent` holds.
    private let lock = NSLock()
    private var last: Sent?
    /// Whether anything of a press is still held.
    var holds: Bool { lock.withLock { last != nil } }

    func send(_ what: [Data], _ work: @escaping @Sendable () async throws -> Answer) async throws -> Answer {
        nonisolated(unsafe) let sent = join(what, work)
        let task = lock.withLock { sent.task! }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { self.leave(sent) }
    }

    private func join(_ what: [Data], _ work: @escaping @Sendable () async throws -> Answer) -> Sent {
        lock.withLock {
            if let last, last.what == what, !last.ended || Date.now.timeIntervalSince(last.at) < Motion.doubleClick {
                last.waiting += 1
                return last
            }
            nonisolated(unsafe) let sent = Sent(what)
            sent.task = Task {
                do {
                    let answer = try await work()
                    self.lock.withLock { sent.ended = true }
                    let rest = Motion.doubleClick - Date.now.timeIntervalSince(sent.at)
                    Task {
                        if rest > 0 { try? await Task.sleep(for: .seconds(rest)) }
                        self.forget(sent)
                    }
                    return answer
                } catch {
                    self.forget(sent)
                    throw error
                }
            }
            last = sent
            return sent
        }
    }

    private func forget(_ sent: Sent) {
        lock.withLock { if last === sent { last = nil } }
    }

    /// Whoever asked is gone: with nobody left to hear the answer, the request ends too.
    private func leave(_ sent: Sent) {
        lock.withLock {
            sent.waiting -= 1
            guard sent.waiting == 0, !sent.ended else { return }
            sent.task.cancel()
            if last === sent { last = nil }
        }
    }
}
