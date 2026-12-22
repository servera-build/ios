import SwiftUI

/// What the edge remembers of a service's requests: the last few thousand, in memory.
@MainActor
@Observable
final class RequestFeed {
    struct Request: Identifiable, Sendable {
        let id: Int
        let entry: Entry
        let line: LogView.Line
    }

    struct Entry: Decodable, Sendable {
        let ts: Date
        let method, host, path: String
        let status: Int
        let durationMs: Double
        let bytes: Double?
        let clientIp, proto, node, userAgent, requestId: String?

        /// The edge gives a request no number of its own: one is told from another by all that is known about it.
        var print: String { "\(ts.timeIntervalSince1970) \(node ?? "") \(method) \(host) \(path) \(status) \(durationMs) \(clientIp ?? "")" }

        /// All that is known about it, by name; the word that finds others like it where there is one.
        var facts: [(name: String, value: String, like: String?)] {
            func quoted(_ v: String) -> String { v.contains(where: \.isWhitespace) ? "\"\(v)\"" : v }
            func given(_ name: String, _ value: String?, _ like: ((String) -> String)? = nil) -> [(name: String, value: String, like: String?)] {
                value.flatMap { $0.isEmpty ? nil : [(name, $0, like?($0))] } ?? []
            }
            return [("Status", String(status), String(status)), ("Duration", Format.latency(durationMs), nil), ("Size", Format.bytes(bytes), nil), ("Domain", host, host)]
                + given("IP", clientIp) { $0 } + given("User agent", userAgent, quoted) + given("Protocol", proto) + given("Request ID", requestId) { $0 } + given("Server", node, quoted)
        }

        var json: WrittenJSON {
            .object([("ts", .string(LogSpan.text(ts))), ("node", node.map(WrittenJSON.string) ?? .null), ("method", .string(method)), ("host", .string(host)), ("path", .string(path)),
                     ("proto", proto.map(WrittenJSON.string) ?? .null), ("status", .number(String(status))), ("durationMs", .number(Format.trim(durationMs))),
                     ("bytes", bytes.map { .number(String(Int($0))) } ?? .null), ("clientIp", clientIp.map(WrittenJSON.string) ?? .null),
                     ("userAgent", userAgent.map(WrittenJSON.string) ?? .null), ("requestId", requestId.map(WrittenJSON.string) ?? .null)])
        }
    }

    private let client: APIClient
    private let path: String
    private let query: [String: String]
    /// Oldest first.
    private(set) var all: [Request]?
    private(set) var more = false
    private(set) var failure: String?
    private(set) var lost = false
    /// Servers that did not answer.
    private(set) var silent = 0
    @ObservationIgnored private var known: Set<String> = []
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var asking = false

    /// The edge keeps this many, and nothing older.
    private static let kept = 5000

    init(_ client: APIClient, service: UUID, query: [String: String]) {
        self.client = client
        path = "/services/\(service.uuidString.lowercased())/http-logs"
        self.query = query
    }

    func run() async {
        while !Task.isCancelled {
            await load(all == nil ? 1000 : nil)
            try? await Task.sleep(for: .seconds(3))
        }
    }

    func retry() async { await load(1000) }
    func older() async { if more { await load(Self.kept) } }

    private func load(_ limit: Int?) async {
        guard !asking else { return }
        asking = true
        defer { asking = false }
        struct Answer: Decodable, Sendable { let entries: [Entry]?; let warnings: [String]? }
        var query = query
        query["limit"] = String(limit ?? Self.kept)
        // Once the first are there only new ones are asked for, with a little of what is known: the
        // servers' clocks are not quite the same.
        if limit == nil, let last = all?.last { query["since"] = LogSpan.text(last.entry.ts - 5) }
        do {
            let answer: Answer = try await client.get(path, query: query)
            let entries = answer.entries ?? []
            merge(entries)
            if let limit { more = entries.count >= limit && limit < Self.kept }
            if silent != answer.warnings?.count ?? 0 { silent = answer.warnings?.count ?? 0 }
            failure = nil
            if lost { lost = false }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            if all == nil { failure = error.localizedDescription } else { lost = true }
        }
    }

    /// The answers come newest first.
    private func merge(_ entries: [Entry]) {
        var times: [String: Int] = [:]
        var added: [Request] = []
        for entry in entries.reversed() {
            let print = entry.print
            let n = times[print, default: 0]
            times[print] = n + 1
            guard known.insert(n > 0 ? "\(print) \(n)" : print).inserted else { continue }
            count += 1
            let cells = ["method": entry.method, "status": String(entry.status), "took": Format.latency(entry.durationMs)]
            added.append(Request(id: count, entry: entry, line: .init(id: count, at: entry.ts, text: entry.path, level: entry.status >= 500 ? "error" : nil, cells: cells)))
        }
        guard !added.isEmpty || all == nil else { return }
        var list = (all ?? []) + added
        if let first = added.first, let last = all?.last, first.entry.ts < last.entry.ts { list.sort { $0.entry.ts < $1.entry.ts } }
        all = list.suffix(Self.kept * 2)
    }

    /// Whether a request fits a search: every word of it stands in the method, address, status, person
    /// or program. 5xx is a class of statuses, and a word after - must not be there.
    static func matcher(_ q: String) -> (Entry) -> Bool {
        let tests = LogQuery.tokens(q).map { t -> (Entry) -> Bool in
            let not = t.count > 1 && t.hasPrefix("-")
            let word = (not ? String(t.dropFirst()) : t).replacing("\"", with: "").lowercased()
            let kind = word.wholeMatch(of: /([1-5])xx/).flatMap { Int($0.1) }
            let status = word.wholeMatch(of: /[1-5]\d\d/) != nil ? Int(word) : nil
            return { r in
                let fits = kind.map { r.status / 100 == $0 } ?? (r.status == status || [r.method, r.host + r.path, r.clientIp, r.userAgent, r.requestId, r.node].contains { $0?.lowercased().contains(word) == true })
                return fits != not
            }
        }
        return { r in tests.allSatisfy { $0(r) } }
    }
}

/// What a service was asked through its domains: the same lines as its output, the newest at the end.
struct LogRequests<Lead: View>: View {
    let project: ProjectModel
    let item: CanvasService
    /// Opens a line of the service's output.
    let line: (Int) -> Void
    let lead: Lead
    @State private var feed: RequestFeed?
    @State private var q: String
    @State private var open: Int?
    @State private var look = LogLook.shared
    @Environment(\.isWide) private var wide
    @Environment(\.scenePhase) private var phase

    /// `search`: what it begins with, "5xx" from where failed requests are told.
    init(project: ProjectModel, item: CanvasService, search: String, line: @escaping (Int) -> Void, @ViewBuilder lead: () -> Lead) {
        self.project = project
        self.item = item
        self.line = line
        self.lead = lead()
        _q = State(initialValue: search)
    }

    private static var columns: [LogView.Column] { [.init(id: "method", letters: 7), .init(id: "status", letters: 3), .init(id: "took", letters: 6, end: true)] }

    var body: some View {
        let fits = RequestFeed.matcher(q)
        let shown = (feed?.all ?? []).filter { fits($0.entry) }
        LogPlaces(open: Binding { open.flatMap { id in feed?.all?.first { $0.id == id } }?.id } set: { open = $0 }) {
            LogToolbar {
                lead
            } search: {
                LogSearchField(value: q) { q = $0 }
            } trail: {
                LogMenu {
                    Button("Download") { try? HandedFile.give(shown.map(\.entry.json.json).joined(separator: "\n"), name: LogFormat.file("\(item.service.name)-requests", "jsonl")) }
                        .disabled(shown.isEmpty)
                    Divider()
                    Toggle("Wrap Lines", isOn: $look.wraps)
                }
            }
            Color.clear.frame(height: wide ? 12 : 8)
        } list: { _ in
            if feed?.all == nil {
                if let failure = feed?.failure { PageError(failure) { await feed?.retry() }.frame(maxHeight: .infinity) } else { LogShapes(stacks: true) }
            } else if shown.isEmpty, feed?.more != true {
                EmptyState(q.isEmpty ? "No requests yet" : "Nothing matches") { if !q.isEmpty { Button("Clear Search") { q = "" }.buttonStyle(.pill()) } }
                    .frame(maxHeight: .infinity)
            } else {
                LogView(lines: shown.map(\.line), grows: true, columns: Self.columns, wraps: look.wraps, brief: true,
                        words: LogQuery.words(in: q).filter { $0.wholeMatch(of: /[1-5](xx|XX)/) == nil }, selected: open, onSelect: { open = $0 },
                        onOlder: feed?.more == true ? { Task { await feed?.older() } } : nil,
                        note: feed?.lost == true ? "Reconnecting" : (feed?.silent ?? 0) > 0 ? "\(Format.plural(feed?.silent ?? 0, "server")) did not answer" : nil, covered: !wide && open != nil)
            }
        } detail: { id, beside in
            if let request = feed?.all?.first(where: { $0.id == id }) {
                RequestDetail(project: project, item: item, entry: request.entry, beside: beside, narrow: { q = LogQuery.narrowed(q, by: $0) }, line: line) { open = nil }.id(id)
            }
        }
        .task(id: phase == .background) {
            guard phase != .background else { return }
            if feed == nil { feed = RequestFeed(project.client, service: item.id, query: project.query) }
            await feed?.run()
        }
    }
}

/// One request: what was asked, how it went, and what the service wrote meanwhile.
private struct RequestDetail: View {
    let project: ProjectModel
    let item: CanvasService
    let entry: RequestFeed.Entry
    let beside: Bool
    let narrow: (String) -> Void
    let line: (Int) -> Void
    let close: () -> Void
    @State private var output: [LogView.Line] = []

    var body: some View {
        LogDetailFrame(title: LogText.exact(entry.ts), beside: beside, close: close) {
            CopyButton("\(entry.method) https://\(entry.host)\(entry.path)")
        } content: {
            LogMessage("\(entry.method) \(entry.path)")
            VStack(spacing: 0) {
                ForEach(entry.facts, id: \.name) { fact in LogFact(name: fact.name, value: fact.value, filter: fact.like, narrow: narrow) }
            }
            if !output.isEmpty { LogAround(title: "Output", lines: output, open: { id in close(); line(id) }) {} }
        }
        .task {
            // It is logged when it is answered, so what the service wrote about it came before.
            let source = LogSource(client: project.client, project: project.id, environment: project.query, service: item.id)
            let span = LogSpan(entry.ts - entry.durationMs / 1000 - 1, entry.ts + 1)
            output = (try? await source.page("", span, limit: 50))?.lines.map(\.line).firsts.suffix(12) ?? []
        }
    }
}
