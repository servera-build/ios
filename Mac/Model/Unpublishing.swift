import Foundation

/// What was made at Cloudflare could not be taken away, and why.
struct StillPublished: Error, Equatable { let why: String }

/// Makes an installation private before it is deleted, and waits until what it made at Cloudflare is
/// gone: only the installation knows what that is, and it takes the way there with it.
@MainActor
struct Unpublishing {
    let state: () async throws -> Publishing
    let stop: () async throws -> Void
    var wait: (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    var clock: () -> Date = { .now }

    /// Seconds between two looks, for how long, and what one that does not say when it is done is given.
    private static let pause = 3.0, most = 120.0, unsaid = 60.0
    private static let noToken = "Cloudflare is not connected any more. Connect it in Settings, under Domains, and Servera takes everything away itself."

    /// `known`: this Mac knows it as published, or as not closed yet. One it does not know as that is not
    /// held by a server that does not answer.
    func run(known: Bool) async throws {
        var there = known
        do {
            var now = try await state()
            guard now.canStop || now.closing == true || (known && now.closing == nil) else { return try settled(now) }
            there = true
            if now.canStop {
                guard now.connected else { throw StillPublished(why: Self.noToken) }
                try await stop()
                now = try await state()
            }
            // One of before does not say when it is done, which takes seconds; but whether Cloudflare
            // answers it.
            guard now.closing != nil else {
                try await wait(Self.unsaid)
                now = try await state()
                guard now.connected else { throw StillPublished(why: Self.noToken) }
                if let why = now.problem { throw StillPublished(why: why) }
                return
            }
            let end = clock().addingTimeInterval(Self.most)
            var last: String?
            while now.closing == true {
                last = now.closingProblem ?? last
                guard clock() < end else { throw StillPublished(why: last ?? "Cloudflare did not answer in time.") }
                try await wait(Self.pause)
                now = try await state()
            }
            try settled(now)
        } catch let error where !(error is StillPublished || error is CancellationError) {
            guard there else { return }
            throw StillPublished(why: error.localizedDescription)
        }
    }

    /// Done, unless something had to be left there.
    private func settled(_ now: Publishing) throws {
        if now.closing != true, let why = now.closingProblem { throw StillPublished(why: why) }
    }
}

/// A step that can be given up while it runs. Whatever it made of that, what was to follow it does not.
@MainActor
final class Stoppable {
    private var task: Task<Void, any Error>?

    func run(_ work: @escaping @MainActor () async throws -> Void) async throws {
        let task = Task { try await work() }
        self.task = task
        defer { self.task = nil }
        do { try await task.value } catch { throw task.isCancelled ? CancellationError() : error }
        if task.isCancelled { throw CancellationError() }
    }

    func stop() { task?.cancel() }
}
