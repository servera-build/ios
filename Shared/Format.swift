import Foundation

/// Numbers, sizes and times, written as everywhere else in Servera (web/src/lib/format.ts): English
/// words, the day before the month, a 24-hour clock.
enum Format {
    static let locale = Locale(identifier: "en_GB")
    private static let minute = 60.0
    private static let hour = 3600.0
    private static let day = 86400.0

    /// How long ago, rounded down ("48 min ago", "yesterday"), then the date; a time ahead reads
    /// "in 3 hr".
    static func ago(_ date: Date?, now: Date = .now) -> String {
        guard let date else { return "—" }
        let d = now.timeIntervalSince(date)
        if d < -30 { return ahead(-d, date) }
        if d < minute { return "just now" }
        if d < hour { return "\(Int(d / minute)) min ago" }
        if d < day { return "\(Int(d / hour)) hr ago" }
        if d < 2 * day { return "yesterday" }
        if d < 30 * day { return "\(Int(d / day)) days ago" }
        return Format.date(date)
    }

    private static func ahead(_ d: Double, _ date: Date) -> String {
        if d < hour { return "in \(max(1, Int((d / minute).rounded()))) min" }
        if d < day { return "in \(Int((d / hour).rounded())) hr" }
        if d < 1.5 * day { return "tomorrow" }
        if d < 30 * day { return "in \(Int((d / day).rounded())) days" }
        return Format.date(date)
    }

    /// How long something is so, in one unit: "48 min", "3 hr", "12 days".
    static func age(_ seconds: Double) -> String {
        if seconds < minute { return "\(max(0, Int(seconds))) s" }
        if seconds < hour { return "\(Int(seconds / minute)) min" }
        if seconds < day { return "\(Int(seconds / hour)) hr" }
        return plural(Int(seconds / day), "day")
    }

    /// How long something took, in at most two units: "0.4 s", "2 min 5 s", "1 hr 3 min", "85 days".
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        if seconds < 10 { return "\(trim((seconds * 10 + 0.000001).rounded(.down) / 10)) s" }
        if seconds < minute { return "\(Int(seconds)) s" }
        if seconds < hour { return two(Int(seconds / minute), "min", Int(seconds.truncatingRemainder(dividingBy: minute)), "s") }
        if seconds < day { return two(Int(seconds / hour), "hr", Int(seconds.truncatingRemainder(dividingBy: hour) / minute), "min") }
        return plural(Int(seconds / day), "day")
    }

    private static func two(_ a: Int, _ one: String, _ b: Int, _ other: String) -> String { b > 0 ? "\(a) \(one) \(b) \(other)" : "\(a) \(one)" }

    /// One decimal below ten, none from ten, never ".0".
    static func trim(_ value: Double) -> String {
        let r = (value * 10).rounded() / 10
        if r >= 10 { return String(Int(value.rounded())) }
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
    }

    /// A size, in steps of 1024: "512 B", "3.5 MB", "65 MB".
    static func bytes(_ n: Double?) -> String {
        guard let n, n.isFinite else { return "—" }
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var v = n
        var i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        if i == 0 { return "\(Int(v.rounded())) B" }
        if trim(v) == "1024", i < units.count - 1 { return "1 \(units[i + 1])" }
        return "\(trim(v)) \(units[i])"
    }

    static func megabytes(_ mb: Double) -> String { bytes(mb * 1_048_576) }

    static func percent(_ n: Double) -> String {
        guard n.isFinite else { return "—" }
        return n > 0 && n < 0.1 ? "<0.1%" : "\(trim(n))%"
    }

    /// How many a minute: "12/min", "0.4/min", "<0.1/min".
    static func perMinute(_ n: Double) -> String {
        guard n.isFinite else { return "—" }
        return n > 0 && n < 0.1 ? "<0.1/min" : "\(n < 10 ? trim(n) : count(Int(n.rounded())))/min"
    }

    /// A response time, from milliseconds: "240 ms", "1.3 s".
    static func latency(_ ms: Double) -> String {
        guard ms.isFinite else { return "—" }
        if ms > 0, ms < 1 { return "<1 ms" }
        return ms.rounded() < 1000 ? "\(Int(ms.rounded())) ms" : "\(trim(ms / 1000)) s"
    }

    /// CPU in cores, two decimals while that says anything: "0.04 vCPU", "1.5 vCPU".
    static func cores(_ v: Double) -> String {
        guard v.isFinite else { return "—" }
        if v > 0, v < 0.01 { return "<0.01 vCPU" }
        if v >= 1 { return "\(trim(v)) vCPU" }
        let r = (v * 100).rounded() / 100
        return "\(r == r.rounded() ? String(Int(r)) : (r * 10 == (r * 10).rounded() ? String(format: "%.1f", r) : String(format: "%.2f", r))) vCPU"
    }

    /// A number in full: "14,310".
    static func count(_ n: Int) -> String { n.formatted(.number.locale(locale)) }

    /// A number where there is little room: "6.3k".
    static func short(_ n: Double) -> String {
        guard n.isFinite else { return "—" }
        if abs(n) < 1000 { return trim(n) }
        if abs(n) < 999_500 { return "\(trim(n / 1000))k" }
        return abs(n) < 999_500_000 ? "\(trim(n / 1_000_000))M" : "\(trim(n / 1_000_000_000))B"
    }

    static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(count(n)) \(n == 1 ? one : many ?? one + "s")" }

    /// "4 Mar 2026"
    static func date(_ date: Date) -> String { date.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated).year()) }
    /// "29 Dec": a day close enough that its year goes without saying.
    static func shortDate(_ date: Date) -> String { date.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated)) }
    /// "16 Dec 2026, 11:40:25"
    static func dateTime(_ date: Date, seconds: Bool = true) -> String {
        "\(Format.date(date)), \(time(date, seconds: seconds))"
    }
    /// "17:21:54"
    static func time(_ date: Date, seconds: Bool = true) -> String {
        date.formatted(Date.FormatStyle(locale: locale).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(seconds ? .twoDigits : .omitted))
    }
    /// A day and a time without the year: "4 Mar, 17:05".
    static func dayTime(_ date: Date) -> String {
        "\(shortDate(date)), \(time(date, seconds: false))"
    }

    /// When something happened, after what happened: "at 14:02", "yesterday around 14:02", "on 12 December
    /// at 14:02". A line never breaks before the time.
    static func at(_ date: Date, now: Date = .now, about: Bool = false) -> String {
        let clock = "\(about ? "around" : "at")\u{a0}\(time(date, seconds: false))"
        switch dayLabel(date, now: now) {
        case "Today": return clock
        case "Yesterday": return "yesterday \(clock)"
        default:
            let day = Date.FormatStyle(locale: locale).day().month(.wide), calendar = Calendar.current
            return "on \(date.formatted(calendar.component(.year, from: date) == calendar.component(.year, from: now) ? day : day.year())) \(clock)"
        }
    }

    /// "Today", "Yesterday", or the date: the heading of a day in a list of events.
    static func dayLabel(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) { return "Yesterday" }
        return calendar.component(.year, from: date) == calendar.component(.year, from: now) ? shortDate(date) : Format.date(date)
    }
}
