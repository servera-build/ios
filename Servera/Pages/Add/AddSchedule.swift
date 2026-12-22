import Foundation

/// When something runs, read from how people say it (web/src/features/add/schedule.ts).
struct AddSchedule: Hashable, Sendable {
    let cron: String
    /// As people say it: "Daily at 09:30". An expression of their own is its own name.
    let name: String

    /// The schedules offered before anything is typed: the ones a service's Settings offers.
    static let presets = ["every 15 minutes", "hourly", "daily", "weekly"].compactMap(read)

    private static let days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    private static let dayNames = ["Sundays", "Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays"]
    private static let nicknames = ["@hourly": "0 * * * *", "@daily": "0 0 * * *", "@midnight": "0 0 * * *", "@weekly": "0 0 * * 0", "@monthly": "0 0 1 * *", "@yearly": "0 0 1 1 *"]
    private static let hourly = AddSchedule(cron: "0 * * * *", name: "Hourly")
    private static let minutely = AddSchedule(cron: "* * * * *", name: "Every minute")

    private static let every = AddPattern(#"^(?:every |each )?(\d+) ?(m|mins?|minutes?|h|hrs?|hours?)$"#)
    private static let everyMinute = AddPattern(#"^(?:every )?minute(?:ly)?$"#)
    private static let everyHour = AddPattern(#"^(?:hourly|every hour|each hour)$"#)
    private static let halfHour = AddPattern(#"^(?:every )?(?:half(?: an)? hour|30 minutes)$"#)
    private static let filler = AddPattern(#"\b(?:every|each|on|the|at|utc)\b"#)
    private static let daily = AddPattern(#"^(?:day|daily|night|nightly|morning|evening)$"#)
    private static let weekdays = AddPattern(#"^(?:weekdays?|work ?days?|monday (?:to|-) friday)$"#)
    private static let weekends = AddPattern(#"^weekends?$"#)
    private static let monthly = AddPattern(#"^(?:month|monthly|first(?: day)?(?: of)?(?: month)?)$"#)
    private static let dayOfMonth = AddPattern(#"^(\d{1,2})(?:st|nd|rd|th)?(?: of)?(?: month)?$"#)
    private static let letters = AddPattern("^[a-z]+$")

    /// A schedule in words or in cron's own five fields: "every 5 minutes", "weekdays at 9", "30 2 * * *".
    static func read(_ text: String) -> AddSchedule? {
        let t = squeezed(text.lowercased())
        if let cron = nicknames[t] { return AddSchedule(cron: cron, name: t) }
        if isCron(t) { return AddSchedule(cron: t, name: t) }

        if let found = every.first(in: t), let number = found[1], let unit = found[2] {
            let minutes = unit.hasPrefix("m")
            // A step that does not divide the hour or the day would start again uneven.
            guard let n = Int(number), n >= 1, (minutes ? 60 : 24) % n == 0 else { return nil }
            if n == 1 { return minutes ? minutely : hourly }
            if minutes, n == 60 { return hourly }
            return minutes ? AddSchedule(cron: "*/\(n) * * * *", name: "Every \(n) minutes") : AddSchedule(cron: "0 \(n == 24 ? "0" : "*/\(n)") * * *", name: "Every \(n) hours")
        }
        if everyMinute.fits(t) { return minutely }
        if everyHour.fits(t) { return hourly }
        if halfHour.fits(t) { return AddSchedule(cron: "*/30 * * * *", name: "Every 30 minutes") }

        guard let time = readTime(t) else { return nil }
        func on(_ days: String, _ name: String) -> AddSchedule {
            AddSchedule(cron: "\(time.minute) \(time.hour) \(days)", name: "\(name) at \(clock(time.hour * 60 + time.minute))")
        }
        let when = squeezed(filler.replacing(in: time.rest, with: " "))
        if when.isEmpty ? time.said : daily.fits(when) { return on("* * *", "Daily") }
        if weekdays.fits(when) { return on("* * 1-5", "Weekdays") }
        if weekends.fits(when) { return on("* * 6,0", "Weekends") }
        if when == "week" || when == "weekly" { return on("* * 1", "Mondays") }
        if monthly.fits(when) { return on("1 * *", "Monthly on the 1st") }
        if let day = dayOfMonth.first(in: when)?[1].flatMap({ Int($0) }), (1...28).contains(day) { return on("\(day) * *", "Monthly on the \(ordinal(day))") }
        guard letters.fits(when), let day = days.firstIndex(where: when.hasPrefix) else { return nil }
        return on("* * \(day)", dayNames[day])
    }

    private static func squeezed(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    private static let word = AddPattern(#"\b(?:at )?(noon|midnight)\b"#)
    private static let leading = AddPattern(#"(?:\bat |^)(\d{1,2})(?:[:.](\d{2}))? ?(am|pm)?(?= |$)"#)
    private static let later = AddPattern(#" (\d{1,2})(?:[:.](\d{2}) ?(am|pm)?| ?(am|pm))(?= |$)"#)

    /// The time in a text, and the text without it. Nothing said is the night, when little else runs.
    private static func readTime(_ t: String) -> (hour: Int, minute: Int, rest: String, said: Bool)? {
        func without(_ found: String?) -> String { found.flatMap { t.range(of: $0) }.map { t.replacingCharacters(in: $0, with: " ") } ?? t }
        if let word = word.first(in: t) { return (word[1] == "noon" ? 12 : 0, 0, without(word[0]), true) }
        guard let m = leading.first(in: t) ?? later.first(in: t) else { return (3, 0, t, false) }
        let half = m[3] ?? (m.count > 4 ? m[4] : nil)
        guard var hour = m[1].flatMap({ Int($0) }) else { return nil }
        let minute = m[2].flatMap { Int($0) } ?? 0
        if let half {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (half == "pm" ? 12 : 0)
        }
        return hour > 23 || minute > 59 ? nil : (hour, minute, without(m[0]), true)
    }

    private static func ordinal(_ n: Int) -> String {
        let end = switch n % 10 {
        case 1 where n != 11: "st"
        case 2 where n != 12: "nd"
        case 3 where n != 13: "rd"
        default: "th"
        }
        return "\(n)\(end)"
    }

    private static let ranges = [0...59, 0...23, 1...31, 1...12, 0...6]
    /// What may stand for a number, by field.
    private static let names: [[String]] = [[], [], [], ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"], days]
    private static let part = AddPattern(#"^(\*|\w+)(?:-(\w+))?(?:/(\d+))?$"#)

    /// Five fields as cron reads them: *, 5, 1-5, 1,15, and steps of these.
    static func isCron(_ text: String) -> Bool {
        let fields = text.components(separatedBy: " ")
        return fields.count == 5 && fields.enumerated().allSatisfy { i, field in
            field.components(separatedBy: ",").allSatisfy { piece in
                guard let m = part.first(in: piece), m[3] != "0" else { return false }
                return [m[1], m[2]].allSatisfy { value in
                    guard let value, value != "*", !names[i].contains(value) else { return true }
                    return Int(value).map(ranges[i].contains) ?? false
                }
            }
        }
    }

    /// A schedule that names an hour, said in the time of the person's own clock; none when that is UTC's.
    func local(offset: Int = TimeZone.current.secondsFromGMT() / 60) -> String? {
        let fields = cron.split(separator: " ")
        guard offset != 0, let minute = Int(fields[0]), let hour = Int(fields[1]) else { return nil }
        return Self.clock((hour * 60 + minute + offset + 1440) % 1440)
    }

    /// It names an hour of the day.
    var hasTime: Bool { Self.timed.fits(name) }
    private static let timed = AddPattern(#"\d\d:\d\d"#)
}
