import Foundation

// Moments a database can go back to: reading a typed time, and what happened around it. The same as
// the dashboard's (web/src/features/backups/moments.ts).

/// The first and the last moment there is, in whole seconds: a database goes back to seconds.
struct MomentSpan: Equatable {
    let from: Date
    let to: Date

    init(from: Date, to: Date) {
        self.from = Date(timeIntervalSince1970: from.timeIntervalSince1970.rounded(.up))
        self.to = Date(timeIntervalSince1970: to.timeIntervalSince1970.rounded(.down))
    }

    func clamp(_ date: Date) -> Date { min(to, max(from, date)) }

    /// The local days it touches, newest first, each by its start.
    var days: [Date] {
        let calendar = Calendar.current
        var out: [Date] = [], day = calendar.startOfDay(for: to)
        let first = calendar.startOfDay(for: from)
        while day >= first {
            out.append(day)
            guard let before = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return out
    }
}

enum Clocks {
    /// What a database restored to a moment is called: first what tells it from the one it is of, which a phone cuts last.
    static func restoredName(_ name: String, at moment: Date, now: Date = .now) -> String {
        // One restored from a restored one is of the same database.
        let of = name.replacing(/^(\d{1,2} [A-Z][a-z]{2,3} )?\d{2}:\d{2} (UTC )?/, with: "")
        return "\(Calendar.current.isDate(moment, inSameDayAs: now) ? "" : "\(Format.shortDate(moment)) ")\(Format.time(moment, seconds: false)) \(of)"
    }

    /// A time as people type it: "14:02", "14:02:11", "1402", "9.05", "2:02 pm". Nil when it is none.
    static func parse(_ text: String) -> (h: Int, m: Int, s: Int)? {
        var rest = text.trimmingCharacters(in: .whitespaces).lowercased()
        var half: Character?
        if let match = rest.firstMatch(of: /\s*([ap])\.?m\.?$/) {
            half = match.1.first
            rest = String(rest[..<match.range.lowerBound])
        }
        var parts: [Int]
        if rest.wholeMatch(of: /\d{3,6}/) != nil {
            // Digits alone: the last two are minutes, or seconds when there are more than four.
            let digits = Array(rest), n = digits.count
            let cuts = n > 4 ? [0..<(n - 4), (n - 4)..<(n - 2), (n - 2)..<n] : [0..<(n - 2), (n - 2)..<n]
            parts = cuts.compactMap { Int(String(digits[$0])) }
        } else if rest.wholeMatch(of: /\d{1,2}([:. ]\d{2}){0,2}/) != nil {
            parts = rest.split(whereSeparator: { ":. ".contains($0) }).compactMap { Int($0) }
        } else { return nil }
        if parts.count == 1, half == nil { return nil }
        parts += [0, 0]
        var h = parts[0]
        if let half {
            guard (1...12).contains(h) else { return nil }
            h = h % 12 + (half == "p" ? 12 : 0)
        }
        return h < 24 && parts[1] < 60 && parts[2] < 60 ? (h, parts[1], parts[2]) : nil
    }

    /// A day and a typed time as a moment; nil when the time cannot be read.
    static func moment(on day: Date, _ text: String) -> Date? {
        parse(text).flatMap { Calendar.current.date(bySettingHour: $0.h, minute: $0.m, second: $0.s, of: day) }
    }
}

/// Something that may have changed the data, or a backup of it.
struct MomentEvent: Equatable, Identifiable {
    enum Kind { case deploy, restore, imported, backup }
    let id: String
    /// Data written up to here is untouched by it.
    let at: Date
    let kind: Kind
    var service: String?
    /// What was deployed: a commit's first line, or the note it was deployed with.
    var detail: String?
    var failed = false

    var words: String {
        switch kind {
        case .deploy: "\(service ?? "A service") \(failed ? "failed to deploy" : "deployed")"
        // Known from the backup made before it, not how it ended.
        case .restore: "Restore started"
        case .imported: "Import started"
        case .backup: "Backup"
        }
    }

    /// The moment its line stands for: just before what changed the data, or with a backup in it.
    var moment: Date {
        let second = at.timeIntervalSince1970
        return Date(timeIntervalSince1970: kind == .backup ? second.rounded(.up) : second.rounded(.down) - 1)
    }
}

extension KeptBackup {
    /// The second it is of.
    var moment: Date { Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded(.up)) }
}

extension [KeptBackup] {
    /// The backup of a moment, which can be put back in place.
    func at(_ moment: Date) -> KeptBackup? { first { $0.good && $0.own && $0.moment == moment } }
}

/// A deployment as the timeline reads it.
struct PastDeployment: Decodable, Sendable, Equatable {
    struct Source: Decodable, Sendable, Equatable { let message: String?; let release: String? }
    let id: String
    let status: String
    let statusDetail: String?
    let source: Source?
    let changeMessage: String?
    let config: JSONValue?
    let createdAt: Date
    let buildStartedAt: Date?
    let startedAt: Date?

    /// When its own code first ran, the earliest it can have changed any data: its pre-deploy command
    /// runs at the end of the build, its containers after it. Nil when none of it ran.
    var ranAt: Date? {
        let prepares = !(config?["deploy.preDeployCommand"].string ?? "").isEmpty || !(source?.release ?? "").isEmpty || (statusDetail ?? "").contains(/pre-deploy command/.ignoresCase())
        return prepares ? buildStartedAt : startedAt
    }
}

/// What was deployed around a database.
struct DeployedAround: Equatable {
    var services: [(name: String, deployments: [PastDeployment])] = []
    /// Where the lists end, when a service was deployed more often than is listed.
    var since: Date?

    static func == (a: Self, b: Self) -> Bool {
        a.since == b.since && a.services.count == b.services.count && zip(a.services, b.services).allSatisfy { $0.name == $1.name && $0.deployments == $1.deployments }
    }

    /// What happened to a database in a span, newest first.
    func happenings(_ backups: [KeptBackup], in span: MomentSpan) -> [MomentEvent] {
        var out: [MomentEvent] = []
        for (name, deployments) in services {
            for d in deployments {
                guard let at = d.ranAt else { continue }
                let note = [d.changeMessage, d.source?.message?.split(separator: "\n").first.map(String.init)].compactMap { $0 }.first { !$0.isEmpty }
                out.append(MomentEvent(id: d.id, at: at, kind: .deploy, service: name, detail: note, failed: ["failed", "crashed"].contains(d.status)))
            }
        }
        for b in backups where b.good && b.own {
            // A backup taken before a restore or an import ends where that begins.
            let kind: MomentEvent.Kind = b.trigger == "pre-restore" ? .restore : b.trigger == "pre-import" ? .imported : .backup
            out.append(MomentEvent(id: b.id, at: kind == .backup ? b.createdAt : b.finishedAt ?? b.createdAt, kind: kind))
        }
        let calendar = Calendar.current
        let within = out.filter { MomentEvent(id: "", at: $0.at, kind: .deploy).moment >= span.from && $0.at <= span.to }.sorted { $0.at > $1.at }
        // Backups with nothing between them say the same: the newest of a day stands for them.
        return within.enumerated().filter { i, h in
            !(i > 0 && h.kind == .backup && within[i - 1].kind == .backup && calendar.isDate(h.at, inSameDayAs: within[i - 1].at))
        }.map(\.element)
    }
}

/// The lines of the list, newest first, from the last moment of a span down to its first.
struct MomentTimeline: Equatable {
    struct Line: Equatable, Identifiable {
        enum Kind: Equatable {
            /// The last moment there is, and whether that is now.
            case end(now: Bool)
            /// A day's name, above what happened on it.
            case day(String)
            case happening(MomentEvent)
            /// Deployments before this are more than the server lists.
            case gap
            /// The first moment there is to go back to.
            case start
        }
        let id: String
        let kind: Kind
        /// Where it stands in time: what is later than the chosen moment stands above it.
        let at: Date
        /// The moment it leads to when it is chosen.
        var moment: Date?

        /// A row of its own, on the rail; a day's name and the gap are not.
        var told: Bool {
            switch kind {
            case .day, .gap: false
            default: true
            }
        }
    }

    let lines: [Line]

    /// The span reaches to now, unless it `ends`.
    init(_ list: [MomentEvent], in span: MomentSpan, since: Date?, now: Date, ends: Bool) {
        var lines: [Line] = []
        let calendar = Calendar.current
        var day: Date?
        // A day's name stands at its end, midnight: a moment later that day is still under it.
        func under(_ date: Date) {
            let start = calendar.startOfDay(for: date)
            guard start != day else { return }
            day = start
            lines.append(Line(id: "day-\(start.timeIntervalSince1970)", kind: .day(Format.dayLabel(date, now: now)), at: calendar.date(byAdding: .day, value: 1, to: start) ?? start))
        }
        under(span.to)
        lines.append(Line(id: "end", kind: .end(now: !ends), at: span.to, moment: span.to))
        var gap = since.flatMap { $0 > span.from ? $0 : nil }
        for h in list {
            if let from = gap, h.at < from {
                lines.append(Line(id: "gap", kind: .gap, at: from))
                gap = nil
            }
            under(h.at)
            lines.append(Line(id: h.id, kind: .happening(h), at: h.at, moment: h.moment))
        }
        if let from = gap { lines.append(Line(id: "gap", kind: .gap, at: from)) }
        under(span.from)
        lines.append(Line(id: "start", kind: .start, at: span.from, moment: span.from))
        self.lines = lines
    }

    /// How many lines come after `moment`: what a database brought back to then does not hold. The end
    /// stays above it, though it is the moment itself: nothing comes after it.
    func after(_ moment: Date) -> Int {
        (lines.lastIndex { $0.at > moment || $0.id == "end" } ?? -1) + 1
    }

    /// The moment at a place between the lines, for a hand that moves through them: a line stands at
    /// half past its number, and time runs evenly from one to the next.
    func moment(at place: Double, in span: MomentSpan) -> Date {
        let x = min(max(place - 0.5, 0), Double(lines.count - 1)), i = min(Int(x), lines.count - 1), next = min(i + 1, lines.count - 1)
        let a = span.clamp(lines[i].at), b = span.clamp(lines[next].at)
        let at = a.addingTimeInterval(b.timeIntervalSince(a) * (x - Double(i)))
        // Whole minutes where a point of the way is more than a few seconds.
        let step = a.timeIntervalSince(b) > 600 ? 60.0 : 1
        return span.clamp(Date(timeIntervalSince1970: (at.timeIntervalSince1970 / step).rounded() * step))
    }
}

extension [MomentEvent] {
    /// Where the picker opens: just before the newest thing of the last day that changed something,
    /// else an hour ago.
    func firstMoment(in span: MomentSpan) -> Date {
        let changed = first { $0.kind != .backup && span.to.timeIntervalSince($0.at) < 86400 }
        return span.clamp(changed?.moment ?? span.to.addingTimeInterval(-3600))
    }
}
