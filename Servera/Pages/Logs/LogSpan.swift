import Foundation

/// What a log or its histogram covers: a span back from now ("6h"), or from one time to another.
struct LogSpan: Hashable, Sendable {
    let from: String
    var until: String?

    init(from: String, until: String? = nil) {
        self.from = from
        self.until = until
    }

    init(_ from: Date, _ until: Date) {
        self.from = Self.text(from)
        self.until = Self.text(until)
    }

    static func text(_ date: Date) -> String { ISO8601DateFormatter.withFraction.string(from: date) }

    /// The spans the range control offers.
    static let presets: [(span: LogSpan, name: String)] = [
        (.init(from: "1h"), "Last hour"), (.init(from: "6h"), "Last 6 hours"), (.init(from: "24h"), "Last 24 hours"), (.init(from: "168h"), "Last 7 days"),
    ]

    /// What a menu of spans lists: the usual ones, and the one shown when it reaches back otherwise.
    var offered: [(span: LogSpan, name: String)] {
        guard let back, !Self.presets.contains(where: { $0.span.back == back }) else { return Self.presets }
        return (Self.presets + [(self, name())]).sorted { ($0.span.back ?? 0) < ($1.span.back ?? 0) }
    }

    /// How long a span back from now is.
    var back: TimeInterval? {
        guard let m = from.wholeMatch(of: /(\d+)([smh])/), let n = Double(m.1) else { return nil }
        return n * (m.2 == "s" ? 1 : m.2 == "m" ? 60 : 3600)
    }

    var end: Date? { until.flatMap(LogRecord.moment) }
    func start(_ now: Date = .now) -> Date { back.map { now - $0 } ?? LogRecord.moment(from) ?? now }

    func covers(_ at: Date, now: Date = .now) -> Bool { at >= start(now) && (end.map { at < $0 } ?? true) }

    /// What a span is called on its control: "Last hour", "14:02 – 14:31", "20 Dec, 23:50 – 21 Dec, 00:10".
    func name(now: Date = .now) -> String {
        if let back {
            if let preset = Self.presets.first(where: { $0.span.back == back }) { return preset.name }
            // 720h is 30 days.
            if back >= 86400, back.truncatingRemainder(dividingBy: 86400) == 0 { return "Last \(Int(back / 86400)) days" }
            let (n, word) = back >= 3600 && back.truncatingRemainder(dividingBy: 3600) == 0 ? (Int(back / 3600), "hour")
                : back >= 60 && back.truncatingRemainder(dividingBy: 60) == 0 ? (Int(back / 60), "minute") : (Int(back), "second")
            return n == 1 ? "Last \(word)" : "Last \(n) \(word)s"
        }
        let calendar = Calendar.current
        let start = self.start(now)
        let seconds = [start, end].contains { $0.map { Int($0.timeIntervalSince1970) % 60 != 0 } ?? false }
        func clock(_ d: Date) -> String { Format.time(d, seconds: seconds) }
        func dated(_ d: Date) -> String { "\(Format.shortDate(d)), \(clock(d))" }
        func midnight(_ d: Date) -> Bool { abs(d.timeIntervalSince(calendar.startOfDay(for: d))) < 1 }
        let begins = calendar.isDate(start, inSameDayAs: now) ? clock(start) : dated(start)
        guard let end else { return "Since \(begins)" }
        // What ends at midnight ends with the day before; whole days are their dates.
        let closes = midnight(end)
        let last = closes ? end - 1 : end
        let ends = closes ? "24:00" + (seconds ? ":00" : "") : clock(end)
        let same = calendar.isDate(start, inSameDayAs: last)
        if midnight(start), closes { return same ? Format.shortDate(start) : "\(Format.shortDate(start)) – \(Format.shortDate(last))" }
        return same ? "\(begins) – \(ends)" : "\(dated(start)) – \(Format.shortDate(last)), \(ends)"
    }

    /// The time a person typed, "9:05", "0905" or "9", as minutes of the day; nothing when it is none.
    static func clock(_ text: String) -> Int? {
        guard let m = text.trimmingCharacters(in: .whitespaces).wholeMatch(of: /(\d{1,2})(?:[:.\s]?(\d{2}))?/), let h = Int(m.1) else { return nil }
        let min = m.2.flatMap { Int($0) } ?? 0
        return min > 59 || h > 24 || (h == 24 && min > 0) ? nil : h * 60 + min
    }

    /// A minute of a day. 24:00 is the next day's first.
    static func at(_ minute: Int, of day: Date) -> Date {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        if minute == 1440 { return calendar.date(byAdding: .day, value: 1, to: start) ?? start + 86400 }
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? start + Double(minute) * 60
    }
}
