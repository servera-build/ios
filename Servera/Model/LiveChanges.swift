import Foundation
import Observation

/// One change the installation announces (GET /changes, lib/liveChanges.ts on the dashboard):
/// which project and resource changed, as ids, never content. Installation-wide changes (settings,
/// servers) carry no ids.
struct LiveChange: Decodable, Sendable {
    let project: UUID?
    let kind: String
    let action: String
    let target: UUID?
}

/// What an AI agent, the CLI, a teammate or a finishing deploy changes appears while a screen is
/// open: the installation streams which project changed, and the screens that show it load again
/// at once instead of on their next poll. Changes that arrive together are taken as one batch.
///
/// A window follows the stream while someone looks at it, on the Mac and on a phone alike. Where there
/// is none (an older installation, the demo) `wait` is the poll it was.
@MainActor
@Observable
final class LiveChanges {
    /// The stream is open: screens can wait for a change rather than poll.
    private(set) var connected = false
    /// Grows with every batch.
    private(set) var revision = 0

    @ObservationIgnored private let installation: Installation
    @ObservationIgnored private var pending: [LiveChange] = []
    @ObservationIgnored private var flush: Task<Void, Never>?
    @ObservationIgnored private var waiters: [UUID: Waiter] = [:]

    private struct Waiter {
        let project: UUID?
        let continuation: CheckedContinuation<Void, Never>
    }

    init(installation: Installation) {
        self.installation = installation
    }

    /// Follows the stream until the task is cancelled, connecting again after a pause when it
    /// drops or is refused (an older installation without it, the demo).
    func run() async {
        while !Task.isCancelled {
            do {
                let opened: @Sendable () -> Void = { [weak self] in Task { @MainActor in self?.opened() } }
                for try await event in installation.client().events("/changes", onOpen: opened) {
                    guard event.name == "change", let change = try? APIClient.decode(LiveChange.self, from: event.data) else { continue }
                    receive(change)
                }
            } catch {}
            if connected {
                connected = false
                // Back to polling: whoever waits looks now, then sleeps as before.
                wake(nil)
            }
            try? await Task.sleep(for: .seconds(15))
        }
        connected = false
    }

    private func opened() {
        guard !connected else { return }
        connected = true
        // Things may have changed while the stream was down: everyone looks again.
        wake(nil)
    }

    /// Waits before a screen loads again: `seconds`, as its poll did, or, while the stream is open,
    /// until a change touches `project` (any change when nil), with a slower poll as a safety net.
    /// Work under way (`busy`) keeps its pace: not every end is announced, a cron job's deployment is not.
    static func wait(_ live: LiveChanges?, seconds: Double, project: UUID? = nil, busy: Bool = false) async {
        guard let live, live.connected else {
            try? await Task.sleep(for: .seconds(seconds))
            return
        }
        let fallback = pace(seconds, busy: busy)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { try? await Task.sleep(for: .seconds(fallback)) }
            group.addTask { await live.next(touching: project) }
            await group.next()
            group.cancelAll()
        }
    }

    /// How long a screen waits for a change before it looks by itself.
    nonisolated static func pace(_ seconds: Double, busy: Bool) -> Double { busy ? seconds : max(seconds * 4, 60) }

    private func receive(_ change: LiveChange) {
        pending.append(change)
        flush?.cancel()
        flush = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            let batch = self.pending
            self.pending = []
            self.revision += 1
            let ids = Set(batch.flatMap { [$0.project, $0.target].compactMap { $0 } })
            // A change with no project (settings, servers) concerns every screen.
            self.wake(batch.contains { $0.project == nil } ? nil : ids)
        }
    }

    /// Resumes the screens waiting for these projects; all of them when `ids` is nil.
    private func wake(_ ids: Set<UUID>?) {
        for (key, waiter) in waiters {
            guard ids == nil || waiter.project.map({ ids!.contains($0) }) ?? true else { continue }
            waiters[key] = nil
            waiter.continuation.resume()
        }
    }

    private func next(touching project: UUID?) async {
        let key = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume()
                } else {
                    waiters[key] = Waiter(project: project, continuation: continuation)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(key) }
        }
    }

    private func cancel(_ key: UUID) {
        waiters.removeValue(forKey: key)?.continuation.resume()
    }
}
