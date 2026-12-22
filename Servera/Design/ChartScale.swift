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
        var size = 1.0
        var name = switch unit {
        case .percent: "%"
        case .milliseconds: " ms"
        case .cores: " vCPU"
        case .count, .bytes: ""
        }
        if unit == .bytes {
            let sizes = ["B", "KB", "MB", "GB", "TB", "PB"]
            var i = 0
            // 1,000 MB and more read as gigabytes, which begin at 1,024.
            while reach / size > 1000, i < sizes.count - 1 { size *= 1024; i += 1 }
            name = " " + sizes[i]
        }
        var step = Self.step(reach / size, whole: unit == .count)
        if unit == .milliseconds, step * (reach / step - 1e-9).rounded(.up) >= 1000 {
            size = 1000
            name = " s"
            step = Self.step(reach / size, whole: false)
        }
        let steps = Swift.max(1, Int((reach / size / step - 1e-9).rounded(.up)))
        let decimals = Self.decimals(step)
        let full = step * Double(steps) < 10_000
        top = Double(steps) * step * size
        ticks = (0...steps).map { i in
            let v = Double(i) * step
            let word = v == 0 ? "0" : unit == .count ? (full ? Format.count(Int(v)) : Format.short(v)) : String(format: "%.\(decimals)f", v)
            return Tick(at: v * size, label: word + (i == steps ? name : ""))
        }
    }

    /// The roundest step that reaches a height in a few of them.
    private static func step(_ max: Double, whole: Bool) -> Double {
        let raw = Swift.max(max / most, whole ? 1 : 0)
        let magnitude = pow(10, log10(raw).rounded(.down))
        // A hair of tolerance: 0.6 / 3 is a little more than 0.2.
        return [1, 2, 2.5, 5, 10].map { $0 * magnitude }.first { $0 >= raw * (1 - 1e-9) && (!whole || $0 == $0.rounded()) } ?? raw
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

    private static let steps: [TimeInterval] = [1, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 10800, 21600, 43200, 86400, 172_800, 604_800]

    /// At most `most` of them.
    init(from: Date, until: Date, most: Int) {
        let length = until.timeIntervalSince(from)
        let step = Self.steps.first { length / $0 <= Double(max(1, most)) } ?? Self.steps.last!
        self.step = step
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
        at = out
    }

    /// What a round time is called on an axis: the clock, or the day where one begins.
    func name(_ date: Date) -> String {
        if step >= 86400 || (step >= 3600 && date == Calendar.current.startOfDay(for: date)) { return Format.shortDate(date) }
        return Format.time(date, seconds: step < 60)
    }
}
