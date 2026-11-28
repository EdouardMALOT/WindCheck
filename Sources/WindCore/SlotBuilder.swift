import Foundation

/// Groups evaluated hours into sessions. Each sample covers [time, time + 1 h),
/// clipped to the usable daylight window (sunrise + N min, sunset − M min).
public struct SlotBuilder: Sendable {
    public var config: RulesConfig
    public var calendar: Calendar
    /// Also cut slots where the limit level changes (used to find the calmest window of a day).
    public var splitByLimit = false

    public init(config: RulesConfig, calendar: Calendar = .paris) {
        self.config = config
        self.calendar = calendar
    }

    /// Usable interval of the sample's hour, or nil if it is outside daylight.
    public func usableInterval(for time: Date, daylight: [Daylight]) -> DateInterval? {
        guard let day = daylight.first(where: { calendar.isDate($0.sunrise, inSameDayAs: time) }) else {
            return nil
        }
        let open = day.sunrise.addingTimeInterval(Double(config.minutesAfterSunrise) * 60)
        let close = day.sunset.addingTimeInterval(-Double(config.minutesBeforeSunset) * 60)
        let start = max(time, open)
        let end = min(time.addingTimeInterval(3600), close)
        return start < end ? DateInterval(start: start, end: end) : nil
    }

    public func slots(from evaluations: [HourEvaluation], daylight: [Daylight]) -> [Slot] {
        var result: [Slot] = []
        var run: [(HourEvaluation, DateInterval)] = []

        func flush() {
            defer { run.removeAll() }
            guard let first = run.first, let last = run.last else { return }
            let start = first.1.start, end = last.1.end
            guard end.timeIntervalSince(start) >= Double(config.minSlotMinutes) * 60 else { return }
            let evals = run.map(\.0)
            let strongest = evals.max { ($0.sample.wind ?? 0) < ($1.sample.wind ?? 0) }!
            // One warning per kind ("Limite haute : …"), taken from the windiest hour.
            func kind(_ w: String) -> String { w.components(separatedBy: " : ").first ?? w }
            var kinds: [String] = []
            for w in evals.flatMap(\.warnings) where !kinds.contains(kind(w)) { kinds.append(kind(w)) }
            let windiest = evals.sorted { ($0.sample.wind ?? 0) > ($1.sample.wind ?? 0) }.flatMap(\.warnings)
            let warnings = kinds.compactMap { k in windiest.first { kind($0) == k } }
            result.append(Slot(
                start: start, end: end,
                category: first.0.category,
                sector: strongest.sector,
                maxWind: evals.compactMap(\.sample.wind).max() ?? 0,
                maxGust: evals.compactMap(\.sample.gust).max() ?? 0,
                direction: strongest.sample.direction ?? 0,
                maxWave: evals.compactMap(\.sample.wave).max(),
                // The smallest sail any hour of the slot calls for.
                sail: evals.max { ($0.sailStep ?? -1) < ($1.sailStep ?? -1) }?.sail,
                board: strongest.board,
                warnings: warnings,
                limitLevel: evals.map(\.limitLevel).max() ?? .none))
        }

        for e in evaluations.sorted(by: { $0.sample.time < $1.sample.time }) {
            guard e.category != .ashore,
                  let interval = usableInterval(for: e.sample.time, daylight: daylight) else {
                flush(); continue
            }
            if let last = run.last, last.0.category != e.category || last.1.end != interval.start
                || (splitByLimit && last.0.limitLevel != e.limitLevel) {
                flush()
            }
            run.append((e, interval))
        }
        flush()
        return result
    }

    /// Best category among slots starting before `now + hours`, ignoring slots already over.
    public static func best(_ slots: [Slot], now: Date, withinHours hours: Int) -> SessionCategory {
        let limit = now.addingTimeInterval(Double(hours) * 3600)
        return slots.filter { $0.end > now && $0.start < limit }.map(\.category).max() ?? .ashore
    }
}

public extension Calendar {
    static var paris: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        return c
    }
}
