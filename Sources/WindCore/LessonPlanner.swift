import Foundation

/// How good a supervised group lesson would be. Worse first.
public enum LessonRating: Int, Comparable, Sendable {
    case unavailable = -1   // no forecast for these hours yet
    case notNavigable = 0   // too strong, gusty, rough, or north/south wind
    case tooLight = 1
    case light = 2          // manœuvres, no planing
    case good = 3           // planing possible, stronger or choppier than solo limits
    case ideal = 4          // solo planing conditions

    public static func < (a: LessonRating, b: LessonRating) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .unavailable: return "Prévision pas encore disponible"
        case .notNavigable: return "Non navigable (annulation probable)"
        case .tooLight: return "Pas assez de vent"
        case .light: return "Petit temps : manœuvres"
        case .good: return "Planing encadré (vent soutenu)"
        case .ideal: return "Idéal : planing"
        }
    }
}

public struct LessonOption: Identifiable, Equatable, Sendable {
    public var window: RulesConfig.LessonWindow
    public var start: Date
    public var end: Date
    public var rating: LessonRating
    public var reason: String          // what limits the rating, from the worst hour
    public var minWind: Double?
    public var maxWind: Double?
    public var maxGust: Double?
    public var direction: Double?
    public var maxWave: Double?
    /// Beyond AROME: ARPEGE alone, to confirm later.
    public var lowConfidence: Bool
    /// ECMWF fallback only: a trend.
    public var longRange: Bool
    public var id: Date { start }
}

public struct LessonAdvice: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        case keep
        case move(to: LessonOption)
        case waitForForecast
        /// Booked lesson looks bad, alternatives not forecast yet.
        case waitForAlternatives
        case allBad
    }
    public var booked: LessonOption
    public var alternatives: [LessonOption]
    public var verdict: Verdict

    /// Changes only when the advice changes, for notification dedup.
    public var key: String {
        let day = Int(booked.start.timeIntervalSince1970)
        switch verdict {
        case .keep: return "\(day)-keep"
        case let .move(o): return "\(day)-move-\(Int(o.start.timeIntervalSince1970))"
        case .waitForForecast: return "\(day)-wait"
        case .waitForAlternatives: return "\(day)-wait-alt"
        case .allBad: return "\(day)-bad"
        }
    }
}

/// Rates the booked lesson and its alternatives, and says whether moving is worth it.
/// Each option is rated by its worst hour; the booked one wins ties.
public struct LessonPlanner: Sendable {
    public var config: RulesConfig
    public var calendar: Calendar

    public init(config: RulesConfig, calendar: Calendar = .paris) {
        self.config = config
        self.calendar = calendar
    }

    public func rate(_ e: HourEvaluation) -> (LessonRating, String) {
        let c = config
        guard let wind = e.sample.wind, let gust = e.sample.gust, e.sample.direction != nil,
              let wave = e.sample.wave else { return (.unavailable, "Données manquantes") }
        if wind > c.club.maxWind || gust > c.club.maxGust {
            return (.notNavigable, "Trop fort (> \(fmt(c.club.maxWind)) nds ou rafales > \(fmt(c.club.maxGust)))")
        }
        // Near calm, direction and gust spread mean nothing: say there is no wind.
        let calm = min(c.maneuvers.minWind, c.east.minWind)
        if wind < calm { return (.tooLight, "Moins de \(fmt(calm)) nds") }
        if e.sector == .unassessed && !c.clubIgnoresSector { return (.notNavigable, "Vent ni ouest ni est (nord/sud : mauvais à l'Almanarre)") }
        if gust - wind > c.maxGustSpread && !c.clubIgnoresGustSpread { return (.notNavigable, "Vent instable (rafales − moyen > \(fmt(c.maxGustSpread)))") }
        if e.sector == .west && wave >= c.club.westMaxWaveExclusive { return (.notNavigable, "Vagues ≥ \(fmt(c.club.westMaxWaveExclusive)) m") }
        let minimum = e.sector == .west ? c.maneuvers.minWind : c.east.minWind
        if wind < minimum { return (.tooLight, "Moins de \(fmt(minimum)) nds") }
        if e.category == .soloPlaning { return (.ideal, "") }
        if wind >= c.planing.minWind { return (.good, e.sector == .east ? "Vent de terre soutenu" : "Plus fort ou plus agité que les limites solo") }
        return (.light, "Moins de \(fmt(c.planing.minWind)) nds : pas de planing")
    }

    public func option(_ w: RulesConfig.LessonWindow, start: Date, evaluations: [HourEvaluation], now: Date) -> LessonOption {
        let end = start.addingTimeInterval(Double(w.endHour - w.startHour) * 3600)
        let hours = evaluations.filter { $0.sample.time >= start && $0.sample.time < end }
        let expected = max(w.endHour - w.startHour, 1)
        var rating = LessonRating.ideal, reason = ""
        if hours.count < expected {
            rating = .unavailable; reason = "Hors de l'horizon de prévision"
        }
        for h in hours {
            let (r, why) = rate(h)
            if r < rating { rating = r; reason = why }
        }
        let strongest = hours.max { ($0.sample.wind ?? -1) < ($1.sample.wind ?? -1) }
        return LessonOption(
            window: w, start: start, end: end, rating: rating, reason: reason,
            minWind: hours.compactMap(\.sample.wind).min(),
            maxWind: hours.compactMap(\.sample.wind).max(),
            maxGust: hours.compactMap(\.sample.gust).max(),
            direction: strongest?.sample.direction,
            maxWave: hours.compactMap(\.sample.wave).max(),
            lowConfidence: end > now.addingTimeInterval(Double(config.aromeMaxLeadHours) * 3600),
            longRange: hours.contains { $0.sample.isLongRange })
    }

    /// Next start of `w` strictly after `after` (or ending after `after` when `ongoing`).
    func nextStart(of w: RulesConfig.LessonWindow, after: Date, ongoing: Bool) -> Date? {
        let day0 = calendar.startOfDay(for: after)
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: day0),
                  calendar.component(.weekday, from: day) == w.weekday,
                  let start = calendar.date(bySettingHour: w.startHour, minute: 0, second: 0, of: day) else { continue }
            let end = start.addingTimeInterval(Double(w.endHour - w.startHour) * 3600)
            if ongoing ? end > after : start > after { return start }
        }
        return nil
    }

    public func advice(evaluations: [HourEvaluation], now: Date) -> LessonAdvice? {
        guard let bookedWindow = config.lessons.first(where: \.booked),
              let bookedStart = nextStart(of: bookedWindow, after: now, ongoing: true) else { return nil }
        let booked = option(bookedWindow, start: bookedStart, evaluations: evaluations, now: now)

        // Alternatives: the next occurrence of each other window after the booked lesson.
        let alternatives = config.lessons.filter { !$0.booked }
            .compactMap { w in nextStart(of: w, after: bookedStart, ongoing: false).map { (w, $0) } }
            .filter { $0.1 > now }
            .map { option($0.0, start: $0.1, evaluations: evaluations, now: now) }
            .sorted { $0.start < $1.start }

        let verdict: LessonAdvice.Verdict
        let usable = alternatives.filter { $0.rating != .unavailable }
        if booked.rating == .unavailable {
            verdict = .waitForForecast
        } else if let best = usable.max(by: { $0.rating < $1.rating || ($0.rating == $1.rating && $0.start > $1.start) }),
                  best.rating > booked.rating, best.rating >= .light {
            verdict = .move(to: best)
        } else if booked.rating <= .tooLight && usable.count < alternatives.count {
            verdict = .waitForAlternatives
        } else if booked.rating <= .tooLight {
            verdict = .allBad
        } else {
            verdict = .keep
        }
        return LessonAdvice(booked: booked, alternatives: alternatives, verdict: verdict)
    }
}
