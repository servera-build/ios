import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// A line of the environment's log store (GET /projects/{id}/logs, ADR 0020).
struct ProjLogRecord: Decodable, Sendable, Identifiable, Hashable {
    let id: Int
    let ts: Date
    let serviceId: UUID
    let service: String
    let deploymentId: UUID?
    let replica: String
    let stream: String
    let level: String
    let message: String
    let attributes: [String: JSONValue]?

    /// The fields of a structured line, in name order.
    var fields: [(String, String)] {
        (attributes ?? [:]).sorted { $0.key < $1.key }.map { ($0.key, ProjLogFormat.text($0.value)) }
    }
}

/// A page of lines: the newest of the range, and the cursors to older and newer ones.
struct ProjLogPage: Decodable, Sendable {
    let entries: [ProjLogRecord]
    let hasMore: Bool
    let newest: String?
    let oldest: String?
}

/// How many lines each step of the range holds, by level.
struct ProjLogHistogramData: Decodable, Sendable {
    struct Bucket: Decodable, Sendable, Identifiable {
        let ts: Date
        let error: Int
        let warn: Int
        let info: Int
        let debug: Int
        var id: Date { ts }
        var total: Int { error + warn + info + debug }
        func count(_ level: String) -> Int {
            switch level {
            case "error": error
            case "warn": warn
            case "info": info
            default: debug
            }
        }
    }
    let buckets: [Bucket]
}

/// How the dashboard writes logs (logFormat.ts): ranges, levels, times and exports.
enum ProjLogFormat {
    /// Quick ranges, newest first in what they cover.
    static let quickRanges = [("5m", "5 min"), ("15m", "15 min"), ("30m", "30 min"), ("1h", "1 hour"), ("3h", "3 hours"),
                              ("6h", "6 hours"), ("24h", "1 day"), ("168h", "7 days"), ("720h", "30 days")]

    static let levels = ["error", "warn", "info", "debug"]

    static func isRelative(_ from: String) -> Bool { from.range(of: #"^\d+[mh]$"#, options: .regularExpression) != nil }

    /// 15m, 3h as seconds.
    static func duration(_ v: String) -> TimeInterval {
        let n = Double(v.dropLast()) ?? 0
        return v.hasSuffix("h") ? n * 3600 : n * 60
    }

    /// Level → the colour of its marker: red errors, amber warnings, blue info, grey debug.
    static func color(_ level: String) -> Color {
        switch level {
        case "error": Theme.danger
        case "warn": Theme.warning
        case "info": Theme.series1
        default: Theme.fgSubtle
        }
    }

    static func label(_ level: String) -> String {
        ["error": "Error", "warn": "Warning", "info": "Info", "debug": "Debug"][level] ?? level
    }

    /// "GMT+1" for the device's zone.
    static func zone(_ date: Date = .now) -> String {
        let off = TimeZone.current.secondsFromGMT(for: date) / 60
        let h = abs(off) / 60
        let m = abs(off) % 60
        return "GMT\(off >= 0 ? "+" : "-")\(h)\(m > 0 ? String(format: ":%02d", m) : "")"
    }

    /// "16 Dec 2026, 10:47" without seconds, "16 Dec 2026, 10:47:06" with them.
    static func absolute(_ date: Date, seconds: Bool = true) -> String {
        "\(date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).day().month(.abbreviated).year())), \(Clock.time(date, seconds: seconds))"
    }

    static func text(_ v: JSONValue) -> String {
        if case .string(let s) = v { return s }
        let data = (try? JSONEncoder().encode(v)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func iso(_ date: Date) -> String { ISO8601DateFormatter.withFraction.string(from: date) }

    /// A line as the dashboard exports it to JSON (asJSON).
    static func json(_ l: ProjLogRecord, project: UUID? = nil, environment: UUID? = nil, pretty: Bool = false) -> String {
        var tags: [String: JSONValue] = [
            "service": .string(l.serviceId.uuidString.lowercased()), "serviceName": .string(l.service),
            "deployment": l.deploymentId.map { .string($0.uuidString.lowercased()) } ?? .null,
            "replica": .string(l.replica), "stream": .string(l.stream),
        ]
        if let project { tags["project"] = .string(project.uuidString.lowercased()) }
        if let environment { tags["environment"] = .string(environment.uuidString.lowercased()) }
        let object: JSONValue = .object([
            "timestamp": .string(iso(l.ts)), "message": .string(l.message), "severity": .string(l.level),
            "attributes": .object(l.attributes ?? [:]), "tags": .object(tags),
        ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(object)) ?? Data(), as: UTF8.self)
    }

    enum Export: String, Sendable, CaseIterable {
        case text, json, csv

        var title: String { switch self { case .text: "Plain Text"; case .json: "JSON"; case .csv: "CSV" } }
        var fileExtension: String { switch self { case .text: "log"; case .json: "jsonl"; case .csv: "csv" } }
    }

    private static func csvCell(_ s: String) -> String {
        s.contains(where: { $0 == "\"" || $0 == "," || $0 == "\n" }) ? "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\"" : s
    }

    /// Lines as plain text, JSON (one object per line) or CSV.
    static func export(_ lines: [ProjLogRecord], _ format: Export) -> String {
        switch format {
        case .json:
            return lines.map { json($0) }.joined(separator: "\n")
        case .csv:
            let head = "timestamp,service,level,message,attributes,deployment,replica"
            return ([head] + lines.map { l in
                [iso(l.ts), l.service, l.level, l.message, l.attributes.map { text(.object($0)) } ?? "",
                 l.deploymentId?.uuidString.lowercased() ?? "", l.replica].map(csvCell).joined(separator: ",")
            }).joined(separator: "\n")
        case .text:
            return lines.map { l in
                "\(iso(l.ts)) \(l.service) [\(l.level)] \(l.message)\(l.attributes.map { " " + text(.object($0)) } ?? "")"
            }.joined(separator: "\n")
        }
    }
}

/// Lines to share as a file, written when the person picks where they go.
struct ProjLogExport: Transferable, Sendable {
    let lines: [ProjLogRecord]
    let format: ProjLogFormat.Export
    let name: String

    var fileName: String { "\(name).\(format.fileExtension)" }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { export in
            let url = FileManager.default.temporaryDirectory.appending(path: export.fileName)
            try ProjLogFormat.export(export.lines, export.format).write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}

/// The lines of one search (LogStream): the newest page of its range, older pages on demand, newer
/// ones while live, and the lines around one line when it is looked at in context.
@MainActor
@Observable
final class ProjLogStream {
    let context: ProjectContext
    let q: String
    let from: String
    let until: String?

    var first: Loadable<ProjLogPage> = .loading
    var older: [ProjLogRecord] = []
    var newer: [ProjLogRecord] = []
    private var olderCursor: String?
    private var olderMore: Bool?
    private var newestCursor: String?
    var around: (focus: Int, lines: [ProjLogRecord])?

    init(context: ProjectContext, q: String, from: String, until: String?) {
        self.context = context
        self.q = q
        self.from = from
        self.until = until
    }

    var lines: [ProjLogRecord] { older + (first.value?.entries ?? []) + newer }
    var shown: [ProjLogRecord] { around?.lines ?? lines }
    var hasMore: Bool { olderMore ?? first.value?.hasMore ?? false }

    private var path: String { "/projects/\(context.project.id.uuidString)/logs" }

    private func query(_ extra: [String: String]) -> [String: String] {
        var q = context.query
        if !self.q.isEmpty { q["q"] = self.q }
        q["from"] = from
        if let until { q["until"] = until }
        return q.merging(extra) { $1 }
    }

    func load() async {
        do {
            first = .loaded(try await context.client.get(path, query: query(["limit": "300"])))
        } catch {
            first = .failed(error.localizedDescription)
        }
    }

    /// Live tail: the lines newer than the newest shown.
    func tail() async {
        guard around == nil, let page = first.value, let after = newestCursor ?? page.newest else { return }
        var params = query(["after": after, "limit": "500"])
        params.removeValue(forKey: "until")
        guard let next: ProjLogPage = try? await context.client.get(path, query: params), !next.entries.isEmpty else { return }
        newer = Array((newer + next.entries).suffix(5000))
        newestCursor = next.newest
    }

    func loadOlder() async {
        guard let cursor = olderCursor ?? first.value?.oldest else { return }
        guard let res: ProjLogPage = try? await context.client.get(path, query: query(["before": cursor, "limit": "300"])) else { return }
        older = res.entries + older
        olderCursor = res.oldest ?? cursor
        olderMore = res.hasMore
    }

    /// The lines just before and after one, from the same service.
    func openContext(_ id: Int) async throws {
        struct Answer: Decodable, Sendable {
            let entries: [ProjLogRecord]
            let focus: Int
        }
        let answer: Answer = try await context.client.get("\(path)/\(id)/context", query: context.query)
        around = (answer.focus, answer.entries)
    }
}
