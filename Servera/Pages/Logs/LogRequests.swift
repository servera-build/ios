import SwiftUI

/// What the edge remembers of a service's requests: the last few thousand, in memory.
@MainActor
@Observable
final class RequestFeed {
    struct Request: Identifiable, Sendable {
        let id: Int
        /// Short, and the same whenever it is read again: an address names it.
        let key: String
        let entry: Entry
        let line: LogView.Line
    }

    struct Entry: Sendable {
        /// As the edge told it.
        let json: WrittenJSON
        let at: Date
        let method, host, path: String
        let status: Int
        let durationMs: Double
        let bytes: Double?
        let clientIp, proto, node, userAgent, requestId: String?

        init?(_ json: WrittenJSON) {
            guard let at = json["ts"]?.string.flatMap(LogRecord.moment), let status = json["status"]?.int else { return nil }
            func text(_ name: String) -> String? { json[name]?.string }
            (self.json, self.at, self.status) = (json, at, status)
            (method, host, path) = (text("method") ?? "", text("host") ?? "", text("path") ?? "")
            (durationMs, bytes) = (json["durationMs"]?.double ?? 0, json["bytes"]?.double)
            (clientIp, proto, node, userAgent, requestId) = (text("clientIp"), text("proto"), text("node"), text("userAgent"), text("requestId"))
        }

        /// The edge gives a request no number of its own: one is told from another by all that is known
        /// about it, in the dashboard's order, so that an address means the same one there.
        fileprivate var print: String {
            ["ts", "node", "method", "host", "path", "status", "durationMs", "clientIp"].map { name in
                if case .null? = json[name] { "" } else { json[name]?.plain ?? "" }
            }.joined(separator: " ")
        }

        /// All that is known about it, by name; the word that finds others like it where there is one.
        var facts: [(name: String, value: String, like: String?)] {
            func quoted(_ v: String) -> String { v.contains(where: \.isWhitespace) ? "\"\(v)\"" : v }
            func given(_ name: String, _ value: String?, _ like: ((String) -> String)? = nil) -> [(name: String, value: String, like: String?)] {
                value.flatMap { $0.isEmpty ? nil : [(name, $0, like?($0))] } ?? []
            }
            return [("Status", String(status), String(status)), ("Duration", Format.latency(durationMs), nil), ("Size", Format.bytes(bytes), nil), ("Domain", host, host)]
                + given("IP", clientIp) { $0 } + given("User agent", userAgent, quoted) + given("Protocol", proto) + given("Request ID", requestId) { $0 } + given("Server", node, quoted)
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

    /// `far`: one of all that are kept is looked for.
    func run(far: Bool) async {
        while !Task.isCancelled {
            await load(all == nil ? far ? Self.kept : 1000 : nil)
            try? await Task.sleep(for: .seconds(3))
        }
    }

    func retry() async { await load(1000) }
    func older() async { if more { await load(Self.kept) } }

    private func load(_ limit: Int?) async {
        guard !asking else { return }
        asking = true
        defer { asking = false }
        var query = query
        query["limit"] = String(limit ?? Self.kept)
        // Once the first are there only new ones are asked for, with a little of what is known: the
        // servers' clocks are not quite the same.
        if limit == nil, let last = all?.last { query["since"] = LogSpan.text(last.entry.at - 5) }
        do {
            let (entries, warnings) = try await Self.read(client.get(path, query: query))
            merge(entries)
            if let limit { more = entries.count >= limit && limit < Self.kept }
            if silent != warnings { silent = warnings }
            failure = nil
            if lost { lost = false }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            if all == nil { failure = Unread.why(error) } else { lost = true }
        }
    }

    /// Requests with their keys, newest first, and how many servers were silent.
    private nonisolated static func read(_ data: Data) async throws -> ([(key: String, entry: Entry)], Int) {
        try await Task.detached {
            let json = try WrittenJSON(data)
            var times: [String: Int] = [:]
            let entries = (json["entries"]?.array ?? []).compactMap(Entry.init).map { entry in
                let print = entry.print, n = times[print, default: 0]
                times[print] = n + 1
                return (short(n > 0 ? "\(print) \(n)" : print), entry)
            }
            return (entries, json["warnings"]?.array?.count ?? 0)
        }.value
    }

    /// A text as a few letters (cyrb53), as the dashboard makes them.
    nonisolated static func short(_ text: String) -> String {
        var a: UInt32 = 0xDEAD_BEEF, b: UInt32 = 0x41C6_CE57
        for c in text.utf16 {
            a = (a ^ UInt32(c)) &* 2_654_435_761
            b = (b ^ UInt32(c)) &* 1_597_334_677
        }
        a = ((a ^ (a >> 16)) &* 2_246_822_507) ^ ((b ^ (b >> 13)) &* 3_266_489_909)
        b = ((b ^ (b >> 16)) &* 2_246_822_507) ^ ((a ^ (a >> 13)) &* 3_266_489_909)
        return String(UInt64(b & 0x1F_FFFF) << 32 + UInt64(a), radix: 36)
    }

    private func merge(_ entries: [(key: String, entry: Entry)]) {
        var added: [Request] = []
        for (key, entry) in entries.reversed() where known.insert(key).inserted {
            count += 1
            let cells = ["method": entry.method, "status": String(entry.status), "took": Format.latency(entry.durationMs)]
            added.append(Request(id: count, key: key, entry: entry, line: .init(id: count, at: entry.at, text: entry.path, level: entry.status >= 500 ? "error" : nil, cells: cells)))
        }
        guard !added.isEmpty || all == nil else { return }
        var list = (all ?? []) + added
        if let first = added.first, let last = all?.last, first.entry.at < last.entry.at { list.sort { $0.entry.at < $1.entry.at } }
        all = list.suffix(Self.kept)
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
    @Binding var place: LogPlace
    @ViewBuilder var lead: Lead
    @State private var feed: RequestFeed?
    @State private var look = LogLook.shared
    @Environment(\.isWide) private var wide
    @Environment(\.scenePhase) private var phase

    private static var columns: [LogView.Column] { [.init(id: "method", letters: 7), .init(id: "status", letters: 3), .init(id: "took", letters: 6, end: true)] }

    /// The search; before anyone wrote one, the class of answers an address asked for.
    private var q: String { place.q.isEmpty && place.requests != "http" ? place.requests ?? "" : place.q }
    private func search(_ q: String) { place = LogPlace(q: q, requests: "http", request: place.request) }

    /// The number of the open request; one that is no longer kept has none of its own.
    private var open: Binding<Int?> {
        Binding {
            guard let key = place.request, let all = feed?.all else { return nil }
            return all.last { $0.key == key }?.id ?? -1
        } set: { id in
            place.request = id.flatMap { id in feed?.all?.last { $0.id == id }?.key }
        }
    }

    var body: some View {
        let q = q
        let fits = RequestFeed.matcher(q)
        let shown = (feed?.all ?? []).filter { fits($0.entry) }
        LogPlaces(open: open) {
            LogToolbar {
                lead
            } search: {
                LogSearchField(value: q, search: search)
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
                EmptyState(q.isEmpty ? "No requests yet" : "Nothing matches") { if !q.isEmpty { Button("Clear Search") { search("") }.buttonStyle(.pill()) } }
                    .frame(maxHeight: .infinity)
            } else {
                LogView(lines: shown.map(\.line), grows: true, columns: Self.columns, wraps: look.wraps, brief: true,
                        words: LogQuery.words(in: q).filter { $0.wholeMatch(of: /[1-5](xx|XX)/) == nil }, selected: open.wrappedValue, onSelect: { open.wrappedValue = $0 },
                        onOlder: feed?.more == true ? { Task { await feed?.older() } } : nil,
                        note: feed?.lost == true ? "Reconnecting" : (feed?.silent ?? 0) > 0 ? "\(Format.plural(feed?.silent ?? 0, "server")) did not answer" : nil, covered: !wide && place.request != nil)
            }
        } detail: { id, beside in
            if let request = feed?.all?.last(where: { $0.id == id }) {
                RequestDetail(project: project, item: item, entry: request.entry, beside: beside, narrow: { search(LogQuery.narrowed(q, by: $0)) }, line: { place = LogPlace(line: $0) }) { place.request = nil }.id(id)
            } else {
                LogDetailFrame(title: "Request", beside: beside, close: { place.request = nil }) {} content: { EmptyState("This request is no longer kept") }
            }
        }
        .task(id: phase == .background) {
            guard phase != .background else { return }
            if feed == nil { feed = RequestFeed(project.client, service: item.id, query: project.query) }
            await feed?.run(far: place.request != nil)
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
        LogDetailFrame(title: LogText.exact(entry.at), beside: beside, close: close) {
            CopyButton("\(entry.method) https://\(entry.host)\(entry.path)")
        } content: {
            LogMessage("\(entry.method) \(entry.path)")
            VStack(spacing: 0) {
                ForEach(entry.facts, id: \.name) { fact in LogFact(name: fact.name, value: fact.value, filter: fact.like, narrow: narrow) }
            }
            if !output.isEmpty { LogAround(title: "Output", lines: output, open: line) {} }
        }
        .task {
            // It is logged when it is answered, so what the service wrote about it came before.
            let source = LogSource(client: project.client, project: project.id, environment: project.query, service: item.id)
            let span = LogSpan(entry.at - entry.durationMs / 1000 - 1, entry.at + 1)
            output = (try? await source.page("", span, limit: 50))?.lines.map(\.line).firsts.suffix(12) ?? []
        }
    }
}
