import Foundation

/// What an axis counts, which decides how it steps and what it is called.
enum ChartUnit: Sendable {
    case count, percent, bytes, milliseconds, cores

    /// The least an axis reaches, so that next to nothing never looks like a mountain.
    fileprivate var least: Double {
        switch self {
        case .count: 4
        case .percent: 5
        case .bytes: 1024
        case .milliseconds: 10
        case .cores: 0.05
        }
    }
}

/// The y axis for values up to `max`: it begins at zero, steps by round numbers in the unit it is read
/// in (20, 40, 60 MB), and says that unit once, at its top.
struct ChartAxis: Equatable {
    struct Tick: Equatable { let at: Double; let label: String }

    let top: Double
    let ticks: [Tick]

    /// No more spaces between the lines of a grid than this.
    private static let most = 5.0

    init(upTo max: Double, _ unit: ChartUnit) {
        let reach = Swift.max(max.isFinite ? max : 0, unit.least)
        // What the values are called, and from a thousand on, and from a thousand of those.
        let names: [String] = switch unit {
        case .count: [""]
        case .percent: ["%"]
        case .bytes: [" B", " KB", " MB", " GB", " TB", " PB"]
        case .milliseconds: [" ms", " s"]
        case .cores: [" vCPU"]
        }
        var size = 1.0
        var step = Self.step(reach, whole: unit == .count)
        var steps: Int { Swift.max(1, Int((reach / size / step - 1e-9).rounded(.up))) }
        var unitAt = 0
        // An axis that would reach 1,000 MB is one of gigabytes, and one of 1,000 ms one of seconds.
        while unitAt < names.count - 1, step * Double(steps) >= 1000 {
            size *= unit == .bytes ? 1024 : 1000
            unitAt += 1
            step = Self.step(reach / size, whole: false)
        }
        let (last, name) = (steps, names[unitAt])
        let decimals = Self.decimals(step)
        let short = unit == .count && step * Double(last) >= 10_000
        top = Double(last) * step * size
        ticks = (0...last).map { i in
            let v = Double(i) * step
            let word = decimals > 0 && v > 0 ? String(format: "%.\(decimals)f", v) : short ? Format.short(v) : Format.count(Int(v.rounded()))
            return Tick(at: v * size, label: word + (i == last ? name : ""))
        }
    }

    /// The roundest step that reaches a height in a few of them.
    private static func step(_ max: Double, whole: Bool) -> Double {
        let raw = Swift.max(max / most, whole ? 1 : 0)
        let magnitude = pow(10, log10(raw).rounded(.down))
        // A hair of tolerance: 0.6 / 3 is a little more than 0.2. And 25 is round, 2.5 is not.
        return [1, 2, 2.5, 5, 10].first { n in
            let step = n * magnitude
            return step >= raw * (1 - 1e-9) && (step == step.rounded() || (!whole && n != 2.5))
        }.map { $0 * magnitude } ?? raw
    }

    /// How many decimals tell the steps apart.
    private static func decimals(_ step: Double) -> Int {
        (0..<6).first { let v = step * pow(10, Double($0)); return abs(v - v.rounded()) < 1e-6 } ?? 6
    }
}

/// The stretches, steps and names of values measured one after another.
enum ChartSteps {
    /// The stretches of a line that were measured without a break, by their first and last step.
    static func runs(_ values: [Double?]) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        for (i, v) in values.enumerated() where v != nil {
            if let last = out.last, last.upperBound == i - 1 { out[out.count - 1] = last.lowerBound...i } else { out.append(i...i) }
        }
        return out
    }

    /// The step nearest to a moment among those where something was measured.
    static func nearest(_ times: [Date], to at: Date, measured: (Int) -> Bool) -> Int? {
        times.indices.filter(measured).min { abs(times[$0].timeIntervalSince(at)) < abs(times[$1].timeIntervalSince(at)) }
    }

    /// The step a moment falls into, for a chart that is not the one pointed at.
    static func holding(_ at: Date, in times: [Date], step: TimeInterval) -> Int? {
        guard let i = times.lastIndex(where: { $0 <= at }), at < times[i] + step else { return nil }
        return i
    }

    /// What a count of each step is counted over: "per minute", "per 5 min".
    static func per(_ seconds: TimeInterval) -> String {
        let min = Int((seconds / 60).rounded())
        return min <= 1 ? "per minute" : min == 60 ? "per hour" : "per \(min) min"
    }

    /// How long one value covers, from the server's words for it: "1m0s", "1h0m0s".
    static func seconds(_ text: String) -> TimeInterval {
        var total = 0.0
        for match in text.matches(of: /(\d+(?:\.\d+)?)(h|ms|m|s)/) {
            total += (Double(match.1) ?? 0) * (["h": 3600, "m": 60, "s": 1, "ms": 0.001][String(match.2)] ?? 0)
        }
        return total
    }

    /// What is counted over a step is only known once the step is over: the one that is still running
    /// would always look like a fall.
    static func finished(_ values: [Double?]) -> [Double?] { values.isEmpty ? values : values.dropLast() + [nil] }

    /// What a step is called where its values are said: "14:05", "14:05 – 14:10", "20 Dec, 23:00 – 00:00".
    static func name(_ at: Date, step: TimeInterval, now: Date = .now) -> String {
        let day = Calendar.current.isDate(at, inSameDayAs: now) ? "" : Format.shortDate(at) + ", "
        return day + Format.time(at, seconds: false) + (step > 60 ? " – " + Format.time(at + step, seconds: false) : "")
    }
}

/// Round times between two others: on the minute, the quarter, the hour of the reader's own clock, and
/// at midnight once they are days apart.
struct TimeTicks {
    let at: [Date]
    let step: TimeInterval

    private static let steps: [TimeInterval] = [1, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 10800, 21600, 43200, 86400, 172_800, 345_600, 604_800]

    /// At most `most` of them.
    init(from: Date, until: Date, most: Int) {
        let length = until.timeIntervalSince(from)
        for step in Self.steps {
            // Over many days a noon between each two of them says nothing.
            if length / step > Double(most + 1) || (step < 86400 && length > 4 * 86400) { continue }
            let at = Self.times(from, until, step)
            if at.count <= most { self.at = at; self.step = step; return }
        }
        step = Self.steps.last!
        at = Self.times(from, until, step)
    }

    private static func times(_ from: Date, _ until: Date, _ step: TimeInterval) -> [Date] {
        let calendar = Calendar.current
        var out: [Date] = []
        // Counted from the reader's midnight, so six hours apart means 00, 06, 12 and 18 wherever they are.
        var day = calendar.startOfDay(for: from)
        while day <= until {
            let next = calendar.date(byAdding: .day, value: max(1, Int(step / 86400)), to: day) ?? until + 1
            var t = day
            while t < next, t <= until {
                if t >= from { out.append(t) }
                t += step >= 86400 ? next.timeIntervalSince(day) : step
            }
            day = next
        }
        return out
    }

    struct Mark { let name: String; let x: CGFloat }

    /// The times an axis of a width names and where the middle of each stands: under its moment, but
    /// never over the end, nor further before the start than there is room. One that had to move and
    /// would now touch the next one is left out, and over many weeks each that has no room.
    static func marks(from: Date, until: Date, width: CGFloat, room: CGFloat = 0, scale: CGFloat = 1, measure: (String) -> CGFloat) -> [Mark] {
        guard until > from, width > 0 else { return [] }
        // However wide it is, eight are enough to read any moment off.
        let ticks = TimeTicks(from: from, until: until, most: max(2, min(8, Int(width / (84 * scale)))))
        let all = ticks.at.map { date in
            let name = ticks.name(date), half = measure(name) / 2
            let own = CGFloat(date.timeIntervalSince(from) / until.timeIntervalSince(from)) * width
            return (name: name, half: half, own: own, x: max(half - room, min(own, width - half)))
        }
        let apart = CGFloat(ticks.step / until.timeIntervalSince(from)) * width
        let every = max(1, Int((((all.map(\.half).max() ?? 0) * 2 + 8) / apart).rounded(.up)))
        let kept = all.enumerated().filter { $0.offset % every == 0 }.map(\.element)
        return kept.indices.filter { i in
            kept[i].x == kept[i].own || [i - 1, i + 1].filter(kept.indices.contains).allSatisfy { abs(kept[i].x - kept[$0].x) > kept[i].half + kept[$0].half + 8 }
        }.map { Mark(name: kept[$0].name, x: kept[$0].x) }
    }

    /// What a round time is called on an axis: the clock, or the day where one begins.
    func name(_ date: Date) -> String {
        if step >= 86400 || (step >= 3600 && date == Calendar.current.startOfDay(for: date)) { return Format.shortDate(date) }
        return Format.time(date, seconds: step < 60)
    }
}
