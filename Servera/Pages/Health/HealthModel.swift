import SwiftUI

/// Something Health asks the server for.
enum HealthAsk: Hashable, Sendable {
    case series(HealthMetric, [String])
    case usage
    case lines(String, [String])
    case requests(String, [String])
}

/// How an environment does over time: what stands on Health, and what it shows, kept current for as
/// long as someone looks.
@MainActor
@Observable
final class HealthModel {
    struct Series: Decodable, Sendable {
        struct Line: Decodable, Sendable { let id, name: String; let values: [Double?]? }
        let times: [Date]?
        let step: String?
        let series: [Line]?
        let warnings: [String]?
    }

    struct Usage: Decodable, Sendable {
        let cpu, memoryBytes, diskBytes, egressBytes, requests, errors: Double
        let running, services: Int
    }

    struct Request: Decodable, Sendable {
        let ts: Date
        let method, host, path: String
        let status: Int
        let durationMs: Double
        let service: String
        let serviceId: UUID
    }

    enum Answer: Sendable { case series(Series), usage(Usage), lines([LogRecord]), requests([Request]) }

    struct Shown: Sendable {
        let answer: Answer
        /// The range it is of; while another is read it stays, pale.
        let hours: Int
    }

    static let ranges: [(value: Int, label: String)] = [(1, "1 hr"), (6, "6 hr"), (24, "24 hr"), (168, "7 days")]

    private let client: APIClient
    private let path: String
    private let environment: [String: String]

    private(set) var shown: [HealthAsk: Shown] = [:]
    private(set) var unread: Set<HealthAsk> = []
    private(set) var failures: [HealthFailure] = []
    /// Servers that did not answer, by name.
    private(set) var silent: [String] = []
    /// Everything has been answered once, or waited for long enough: it comes in one piece.
    private(set) var ready = false

    /// As many lines as stand in the height of a chart.
    static let lines = 9

    init(_ client: APIClient, project: UUID, environment: [String: String]) {
        self.client = client
        path = "/projects/\(project.uuidString.lowercased())"
        self.environment = environment
    }

    func run(_ asks: Set<HealthAsk>, hours: Int, services: [UUID], domains: Bool) async {
        while !Task.isCancelled {
            await read(asks, hours: hours, services: services, domains: domains)
            // Where a step is an hour, a minute more or less is not seen.
            try? await Task.sleep(for: .seconds(hours > 24 ? 60 : 15))
        }
    }

    private func read(_ asks: Set<HealthAsk>, hours: Int, services: [UUID], domains: Bool) async {
        let patience = Task { try await Task.sleep(for: .milliseconds(600)); if !ready { withAnimation(.surface) { ready = true } } }
        async let wrong: Void = trouble(hours: hours, services: services, domains: domains)
        await withTaskGroup(of: Void.self) { group in
            for ask in asks { group.addTask { await self.read(ask, hours: hours) } }
        }
        await wrong
        patience.cancel()
        if !Task.isCancelled, !ready { withAnimation(.surface) { ready = true } }
    }

    var isWrong: Bool { !failures.isEmpty || !silent.isEmpty }

    /// None of the charts could be read: that is said once.
    func isUnread(_ blocks: [HealthAsk]) -> Bool {
        let charts = blocks.filter { if case .series = $0 { true } else { false } }
        return !charts.isEmpty && charts.allSatisfy { unread.contains($0) && shown[$0] == nil }
    }

    func again(_ asks: [HealthAsk], hours: Int) async {
        await withTaskGroup(of: Void.self) { group in for ask in asks { group.addTask { await self.read(ask, hours: hours) } } }
    }

    /// Reads one of them again.
    func read(_ ask: HealthAsk, hours: Int) async {
        do {
            let answer = try await answer(ask, hours: hours)
            guard !Task.isCancelled else { return }
            shown[ask] = Shown(answer: answer, hours: hours)
            unread.remove(ask)
        } catch {
            if !Task.isCancelled, shown[ask] == nil { unread.insert(ask) }
        }
    }

    private func query(_ hours: Int, _ services: [String], _ more: [String: String] = [:]) -> [String: String] {
        var query = environment.merging(more) { $1 }
        query["since"] = "\(hours)h"
        if !services.isEmpty { query["services"] = services.joined(separator: ",") }
        return query
    }

    private func answer(_ ask: HealthAsk, hours: Int) async throws -> Answer {
        switch ask {
        case .series(let metric, let services):
            return .series(try await client.get("\(path)/observability", query: query(hours, services, ["metric": metric.rawValue])))
        case .usage:
            return .usage(try await client.get("\(path)/observability/usage", query: query(hours, [])))
        case .lines(let search, let services):
            return .lines(try await written(search, hours: hours, services: services, limit: Self.lines))
        case .requests(let status, let services):
            struct Page: Decodable, Sendable { let entries: [Request]? }
            var query = query(hours, services, ["limit": String(Self.lines)])
            if !status.isEmpty { query["status"] = status }
            let page: Page = try await client.get("\(path)/observability/http-logs", query: query)
            return .requests((page.entries ?? []).reversed())
        }
    }

    private func written(_ search: String, hours: Int, services: [String], limit: Int) async throws -> [LogRecord] {
        var query = environment.merging(["q": search, "from": "\(hours)h", "limit": String(limit)]) { $1 }
        if !services.isEmpty { query["services"] = services.joined(separator: ",") }
        return try LogPage(try await client.get("\(path)/logs", query: query) as Data).lines
    }

    // MARK: What went wrong

    private static let page = 100

    private func trouble(hours: Int, services: [UUID], domains: Bool) async {
        async let lines = failedLines(hours: hours, services: services)
        var requests: Series?, errors: Series?
        if domains {
            async let asked = client.get("\(path)/observability", query: query(hours, [], ["metric": "requests"])) as Series
            async let failed = client.get("\(path)/observability", query: query(hours, [], ["metric": "errors"])) as Series
            requests = try? await asked
            errors = try? await failed
        }
        let written = await lines
        guard !Task.isCancelled, written != nil || errors != nil else { return }
        let all = HealthFailure.together((requests.flatMap { r in errors.map { HealthFailure.requests(r, $0) } } ?? []) + (written ?? []))
        let quiet = Set(((requests?.warnings ?? []) + (errors?.warnings ?? [])).compactMap { $0.split(separator: ":").first.map { $0.trimmingCharacters(in: .whitespaces) } }).sorted()
        withAnimation(.panel) {
            if failures != all { failures = all }
            if silent != quiet { silent = quiet }
        }
    }

    /// The newest errors of every service. One that writes a page of them would hide the others, so
    /// they are asked again without it; how many there are in all is then counted by the server.
    private func failedLines(hours: Int, services: [UUID]) async -> [HealthFailure]? {
        let search = "@level:error"
        var lines: [LogRecord] = []
        var crowded: Set<UUID> = []
        var rest: [UUID] = []
        for _ in 0..<5 {
            guard let page = try? await written(search, hours: hours, services: rest.map { $0.uuidString.lowercased() }, limit: Self.page) else { return lines.isEmpty ? nil : HealthFailure.lines(lines, [:]) }
            lines += page
            guard page.count >= Self.page else { break }
            crowded.formUnion(page.compactMap(\.service))
            rest = services.filter { !crowded.contains($0) }
            if rest.isEmpty { break }
        }
        var total: [UUID: Int] = [:]
        for id in crowded {
            struct Counted: Decodable, Sendable { struct Bucket: Decodable, Sendable { let error: Int? }; let buckets: [Bucket]? }
            let query = environment.merging(["q": search, "from": "\(hours)h", "steps": "10", "services": id.uuidString.lowercased()]) { $1 }
            if let counted: Counted = try? await client.get("\(path)/logs/histogram", query: query) { total[id] = (counted.buckets ?? []).reduce(0) { $0 + ($1.error ?? 0) } }
        }
        return HealthFailure.lines(lines, total)
    }
}

/// What went wrong in a service in the span Health shows.
struct HealthFailure: Identifiable, Equatable, Sendable {
    let service: UUID
    let name: String
    /// How many of its requests failed: "38 of 1,240 requests failed".
    var requests: String?
    /// What the newest error it wrote says.
    var words: String?
    /// How many errors it wrote, when it was more than one.
    var errors: String?
    /// The last time something went wrong.
    var at: Date

    var id: UUID { service }

    /// Each service once, with all that went wrong in it, the newest first.
    static func together(_ all: [HealthFailure]) -> [HealthFailure] {
        var by: [UUID: HealthFailure] = [:]
        for f in all {
            guard var one = by[f.service] else { by[f.service] = f; continue }
            one.requests = one.requests ?? f.requests
            one.words = one.words ?? f.words
            one.errors = one.errors ?? f.errors
            one.at = max(one.at, f.at)
            by[f.service] = one
        }
        return by.values.sorted { $0.at > $1.at }
    }

    /// What each service failed to answer, out of its requests and the share of them that failed.
    static func requests(_ requests: HealthModel.Series, _ errors: HealthModel.Series) -> [HealthFailure] {
        (errors.series ?? []).compactMap { s in
            guard let id = UUID(uuidString: s.id) else { return nil }
            let asked = requests.series?.first { $0.id == s.id }?.values ?? []
            // The two were asked for at once but not as one, so a step can be missing in one of them.
            let by = Dictionary(zip(requests.times ?? [], asked).map { ($0, $1 ?? 0) }) { $1 }
            var failed = 0.0
            var last: Date?
            for (at, share) in zip(errors.times ?? [], s.values ?? []) {
                guard let share, share > 0 else { continue }
                failed += max(1, ((by[at] ?? 0) * share / 100).rounded())
                last = at
            }
            guard let last else { return nil }
            let all = max(failed, by.values.reduce(0, +))
            let words = failed == all ? (all == 1 ? "The only request failed" : "All \(Format.count(Int(all))) requests failed") : "\(Format.count(Int(failed))) of \(Format.count(Int(all))) requests failed"
            return HealthFailure(service: id, name: s.name, requests: words, at: last)
        }
    }

    /// The errors services wrote, one entry each with the newest one's words. `total` knows better
    /// than the lines where there are more.
    static func lines(_ lines: [LogRecord], _ total: [UUID: Int]) -> [HealthFailure] {
        Dictionary(grouping: lines.filter { $0.service != nil }) { $0.service! }.compactMap { id, own in
            guard let newest = own.max(by: { $0.at < $1.at }) else { return nil }
            let n = max(own.count, total[id] ?? 0)
            // Without the sign some frameworks put before an error.
            let first = newest.line.text.split(separator: "\n").lazy
                .map { $0.drop { !($0.isLetter || $0.isNumber || $0.isPunctuation) }.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            let words = first ?? newest.line.fields.map { "\($0.name)=\($0.value)" }.joined(separator: "  ")
            return HealthFailure(service: id, name: newest.serviceName, words: words.isEmpty ? "An error without words" : words,
                                 errors: n > 1 ? Format.plural(n, "error") : nil, at: newest.at)
        }
    }
}

/// What someone arranged on Health, saved for the environment. Every change shows at once and is
/// saved as it is made; one that cannot be saved goes back.
@MainActor
@Observable
final class HealthBoard {
    private struct Document: Codable, Sendable { let blocks: [[String: JSONValue]]? }

    private let client: APIClient
    private let path: String
    private let environment: [String: String]
    private(set) var saved: [HealthBlock]?
    private(set) var failed = false
    /// Whether anything here can be asked for over the web.
    var domains = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var changes = 0

    init(_ client: APIClient, project: UUID, environment: [String: String]) {
        self.client = client
        path = "/projects/\(project.uuidString.lowercased())/dashboard"
        self.environment = environment
    }

    /// What stands there: the arranged blocks, or the ones Health draws by itself.
    var blocks: [HealthBlock]? { saved.map(standing) }
    var isArranged: Bool { saved.map { !HealthBlock.drawsItself($0) } ?? false }
    private func standing(_ blocks: [HealthBlock]) -> [HealthBlock] { HealthBlock.drawsItself(blocks) ? HealthBlock.standard(domains: domains) : blocks }

    func load() async {
        do {
            let turn = changes
            let document: Document = try await client.get(path, query: environment)
            guard turn == changes else { return }
            saved = (document.blocks ?? []).map(HealthBlock.init(raw:))
            failed = false
        } catch { if !Task.isCancelled, saved == nil { failed = true } }
    }

    func change(_ toasts: Toasts?, offer: String? = nil, _ next: ([HealthBlock]) -> [HealthBlock]) { put(next(blocks ?? []), toasts, offer: offer) }

    /// `offer`: the message that offers to take it back.
    private func put(_ blocks: [HealthBlock], _ toasts: Toasts?, offer: String? = nil) {
        let before = saved
        withAnimation(.panel) { saved = blocks }
        changes += 1
        let turn = changes, earlier = work
        // One after the other, so that the last one made is the one that stays.
        work = Task {
            await earlier?.value
            do {
                try await client.send("PUT", path, query: environment, body: Document(blocks: blocks.map(\.raw)))
            } catch {
                // It is undone already.
                if let offered = toasts?.notes.last(where: { $0.actionTitle != nil && $0.text == offer }) { toasts?.remove(offered.id) }
                toasts?.fail(error)
                if turn == changes { withAnimation(.panel) { saved = before }; await load() }
            }
        }
    }

    func add(_ kind: String, _ toasts: Toasts?) -> String {
        let block = (blocks ?? []).fresh(kind)
        change(toasts) { $0 + [block] }
        return block.id
    }

    func remove(_ block: HealthBlock, _ toasts: Toasts?) {
        let before = saved ?? []
        let at = (blocks ?? []).firstIndex { $0.id == block.id } ?? 0
        let words = "\(block.shownTitle) removed"
        change(toasts, offer: words) { $0.filter { $0.id != block.id } }
        let turn = changes
        toasts?.show(words, action: "Undo") { [weak self] in
            guard let self else { return }
            // Everything as it was, or only this one when more was changed since.
            if changes == turn { put(before, toasts) } else { change(toasts) { var all = $0; all.insert(block, at: min(at, all.count)); return all } }
        }
    }

    func reset(_ toasts: Toasts?) {
        let before = saved ?? []
        let words = "Default charts are back"
        put([], toasts, offer: words)
        toasts?.show(words, action: "Undo") { [weak self] in self?.put(before, toasts) }
    }
}
