import SwiftUI

/// Where lines come from: a project's environment, or one of its services.
struct LogSource: Sendable {
    let client: APIClient
    let project: UUID
    let environment: [String: String]
    var service: UUID?

    private var path: String { "/projects/\(project.uuidString.lowercased())/logs" }

    private func query(_ q: String, _ span: LogSpan, _ more: [String: String]) -> [String: String] {
        var query = environment.merging(more) { $1 }
        if !q.isEmpty { query["q"] = q }
        query["from"] = span.from
        if let until = span.until { query["until"] = until }
        if let service { query["services"] = service.uuidString.lowercased() }
        return query
    }

    func page(_ q: String, _ span: LogSpan, before: String? = nil, after: String? = nil, limit: Int = 300) async throws -> LogPage {
        var more = ["limit": String(limit)]
        more["before"] = before
        more["after"] = after
        return try LogPage(try await client.get(path, query: query(q, span, more)) as Data)
    }

    /// A line and the `n` its service wrote before and after it; nothing once it is no longer kept.
    func around(_ line: Int, _ n: Int) async throws -> [LogRecord]? {
        do {
            return try LogPage(try await client.get("\(path)/\(line)/context", query: environment.merging(["n": String(n)]) { $1 }) as Data).lines
        } catch let error as APIError where error.status == 404 { return nil }
    }

    struct Bar: Equatable, Sendable {
        let at: Date
        let total: Int
        let errors: Int
    }

    func bars(_ q: String, _ span: LogSpan, steps: Int) async throws -> [Bar] {
        struct Answer: Decodable, Sendable {
            struct Bucket: Decodable, Sendable { let ts: Date; let error, warn, info, debug: Int? }
            let buckets: [Bucket]
        }
        let answer: Answer = try await client.get("\(path)/histogram", query: query(q, span, ["steps": String(steps)]))
        return answer.buckets.map { Bar(at: $0.ts, total: ($0.error ?? 0) + ($0.warn ?? 0) + ($0.info ?? 0) + ($0.debug ?? 0), errors: $0.error ?? 0) }
    }

    func fields() async throws -> [String] {
        struct Answer: Decodable, Sendable { let attributes: [String]? }
        return (try await client.get("\(path)/attributes", query: environment) as Answer).attributes ?? []
    }
}

/// The lines of one search: the newest first, older and newer ones as the reader comes to them, and
/// new ones as they are written. A span someone chose is kept to; without one it grows as the reader
/// goes back.
@MainActor
@Observable
final class LogFeed {
    enum Status: Equatable { case loading, ready, failed(String, unreadable: Bool) }

    let source: LogSource
    let q: String
    @ObservationIgnored let words: [String]
    /// The span that was chosen, and the line to begin at instead of the newest.
    private let asked: LogSpan?
    private let at: Int?

    private(set) var status = Status.loading
    private(set) var records: [LogRecord] = []
    /// The same lines as they are read.
    private(set) var lines: [LogView.Line] = []
    /// The span the lines are from.
    private(set) var span: LogSpan
    /// There is more before the first line, and after the last.
    private(set) var hasOlder = false
    private(set) var hasNewer = false
    /// The server has stopped answering; the feed goes on asking.
    private(set) var lost = false
    /// The line that is, or comes just before, the one it began at.
    private(set) var start: Int?

    /// Whatever was asked in an earlier turn no longer matters.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var asking = (older: false, newer: false)
    @ObservationIgnored private var away = false
    @ObservationIgnored private var gathered = 0
    @ObservationIgnored private var silent = 0
    /// How far it has looked by itself, and before which moment.
    @ObservationIgnored private var reach = 0
    @ObservationIgnored private var chosen: Bool
    @ObservationIgnored private var centre: Date?

    /// How far a feed looks back by itself: a busy place shows its last hour, a quiet one its week, or
    /// its month where the installation keeps one.
    private static let back = ["1h", "24h", "168h", "720h"]
    /// With fewer lines than this it looks further.
    private static let enough = 40
    /// Looking further may take this long; then what there is shows, and the rest is added above it.
    private static let patience = Duration.milliseconds(400)
    private static let catchUp = 500
    private static let every = Duration.seconds(2)
    /// Lines kept while following: above the first number the oldest are let go, down to the second.
    private static let many = 6000, keep = 5000
    /// Lines that may gather below someone who reads further up; then the feed waits for them.
    private static let ahead = 2000

    init(_ source: LogSource, q: String = "", span: LogSpan? = nil, at: Int? = nil) {
        self.source = source
        self.q = q
        asked = span
        self.at = at
        chosen = span != nil
        words = LogQuery.words(in: q)
        self.span = span ?? LogSpan(from: Self.back[0])
    }

    /// Reads for as long as someone shows it.
    func run() async {
        if status != .ready { await begin() }
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.every)
            guard !Task.isCancelled, status == .ready, span.until == nil else { continue }
            if away, gathered >= Self.ahead, !hasNewer { hasNewer = true }
            if !(away && hasNewer) { await follow() }
        }
    }

    func retry() async { await begin() }

    /// Whether someone reads further up: nothing they read is taken away then.
    func reading(_ away: Bool) {
        if away != self.away { gathered = 0 }
        self.away = away
    }

    func older() async {
        guard hasOlder, !asking.older, let first = records.first else { return }
        asking.older = true
        let turn = turn
        defer { if turn == self.turn { asking.older = false } }
        do {
            let before = first.cursor()
            var reach = reach
            var page = try await source.page(q, span, before: before)
            // Nothing left in this span: one that holds an older line, if there is one.
            while turn == self.turn, page.lines.isEmpty, !page.more, canWiden(reach) {
                reach += 1
                page = try await source.page(q, reaching(reach), before: before)
            }
            guard turn == self.turn else { return }
            guard !page.lines.isEmpty else { hasOlder = page.more; return }
            let read = await Self.read(page.lines)
            guard turn == self.turn else { return }
            self.reach = reach
            span = reaching(reach)
            records = page.lines + records
            lines = read + lines
            hasOlder = page.more || canWiden(reach)
        } catch {} // The next scroll asks again.
    }

    func newer() async { if hasNewer { await follow() } }

    /// Leaves what is on display for the end of the span.
    func newest() async { await begin(atEnd: true) }

    private func canWiden(_ reach: Int) -> Bool { !chosen && reach < Self.back.count - 1 }

    private func reaching(_ reach: Int) -> LogSpan {
        if chosen, let asked { return asked }
        guard let centre else { return LogSpan(from: Self.back[reach]) }
        let from = centre - (LogSpan(from: Self.back[reach]).back ?? 0)
        return LogSpan(from: LogSpan.text(Date(timeIntervalSince1970: (from.timeIntervalSince1970 / 60).rounded(.down) * 60)))
    }

    private struct Found {
        var reach: Int
        var span: LogSpan
        var records: [LogRecord]
        var lines: [LogView.Line]
        var older: Bool
        var newer: Bool
        var start: Int?
    }

    /// The first lines of a span: its newest, or the ones on both sides of the line it begins at.
    private func first(_ reach: Int, _ line: LogRecord?) async throws -> Found {
        let span = reaching(reach)
        guard let line else {
            let page = try await source.page(q, span)
            return Found(reach: reach, span: span, records: page.lines, lines: await Self.read(page.lines), older: page.more, newer: false)
        }
        async let before = source.page(q, span, before: line.cursor(1))
        async let after = source.page(q, span, after: line.cursor())
        let (page, rest) = try await (before, after)
        let records = page.lines + rest.lines
        return Found(reach: reach, span: span, records: records, lines: await Self.read(records), older: page.more, newer: rest.more, start: (page.lines.last ?? rest.lines.first)?.id)
    }

    private func show(_ f: Found) {
        reach = f.reach
        silent = 0
        span = f.records.isEmpty ? reaching(f.reach) : f.span
        records = f.records
        lines = f.lines
        hasOlder = f.older || (!f.records.isEmpty && canWiden(f.reach))
        hasNewer = f.newer
        start = f.start
        lost = false
        status = .ready
    }

    private func begin(atEnd: Bool = false) async {
        turn += 1
        let turn = turn
        asking = (false, false)
        gathered = 0
        if status != .ready { status = .loading }
        do {
            var line: LogRecord?
            if let at, !atEnd { line = try await source.around(at, 1)?.first { $0.id == at } }
            centre = line?.at
            chosen = asked.map { asked in line.map { asked.covers($0.at) } ?? true } ?? false
            var found = try await first(0, line)
            var reach = 0
            while turn == self.turn, found.records.count < Self.enough, !found.older, !found.newer, canWiden(reach) {
                reach += 1
                let next = reach
                let further = Task { try await first(next, line) }
                let early = found
                let patience = Task {
                    try await Task.sleep(for: Self.patience)
                    guard !early.records.isEmpty, turn == self.turn else { return }
                    asking.older = true
                    show(early)
                }
                defer { patience.cancel() }
                do {
                    let more = try await withTaskCancellationHandler { try await further.value } onCancel: { further.cancel() }
                    // The span it is called by is the shortest that holds all of them.
                    if more.records.count > found.records.count { found = more } else { found.reach = reach }
                } catch {
                    if found.records.isEmpty { throw error }
                    break
                }
            }
            guard turn == self.turn, !Task.isCancelled else { return }
            asking.older = false
            show(found)
        } catch {
            guard turn == self.turn, !Self.isCancelled(error) else { return }
            let refused = (error as? APIError).map { (400..<500).contains($0.status) } ?? false
            status = .failed(error.localizedDescription, unreadable: refused && !q.isEmpty)
        }
    }

    /// What comes after the last line: further down in the span, or written since.
    private func follow() async {
        guard !asking.newer else { return }
        asking.newer = true
        let turn = turn
        defer { if turn == self.turn { asking.newer = false } }
        let last = records.last
        do {
            let page = if let last { try await source.page(q, span, after: last.cursor(), limit: Self.catchUp) } else { try await source.page(q, span) }
            let read = await Self.read(page.lines)
            guard turn == self.turn else { return }
            silent = 0
            // Too much was written meanwhile to read all of it: go on from the end.
            if last != nil, page.more, !away, !hasNewer { return await begin(atEnd: true) }
            if lost { lost = false }
            if !page.lines.isEmpty {
                if away { gathered += page.lines.count }
                let drops = !away && records.count + page.lines.count > Self.many
                records = drops ? Array((records + page.lines).suffix(Self.keep)) : records + page.lines
                lines = drops ? Array((lines + read).suffix(Self.keep)) : lines + read
                if drops { hasOlder = true }
                if last == nil { reach = 0; span = reaching(0); hasOlder = page.more || canWiden(0) }
            }
            if last != nil, page.more != hasNewer { hasNewer = page.more }
        } catch {
            guard turn == self.turn, !Self.isCancelled(error) else { return }
            // One answer may go missing without a word about it.
            silent += 1
            if silent > 1, !lost { lost = true }
        }
    }

    private nonisolated static func read(_ records: [LogRecord]) async -> [LogView.Line] {
        await Task.detached { records.map(\.line) }.value
    }

    private static func isCancelled(_ error: Error) -> Bool { error is CancellationError || (error as? URLError)?.code == .cancelled }
}

/// What someone wants to see of a line, kept on this device: a project's lines and one service's own
/// are looked at differently.
@MainActor
@Observable
final class LogLook {
    static let shared = LogLook()

    var wraps: Bool { didSet { keep("wraps", wraps) } }
    var fields: Bool { didSet { keep("fields", fields) } }
    /// Which service, among a project's lines.
    var service: Bool { didSet { keep("service", service) } }
    /// Which replica: among a project's lines, and among one service's.
    var replica: Bool { didSet { keep("replica", replica) } }
    var ownReplica: Bool { didSet { keep("ownReplica", ownReplica) } }

    private init() {
        func kept(_ name: String, _ usual: Bool) -> Bool { UserDefaults.standard.object(forKey: "logs.\(name)") as? Bool ?? usual }
        wraps = kept("wraps", true)
        fields = kept("fields", true)
        service = kept("service", true)
        replica = kept("replica", false)
        ownReplica = kept("ownReplica", true)
    }

    private func keep(_ name: String, _ on: Bool) { UserDefaults.standard.set(on, forKey: "logs.\(name)") }
}
