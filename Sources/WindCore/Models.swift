import Foundation

/// How close a solo hour is to the limits.
public enum LimitLevel: Int, Codable, Comparable, Sendable {
    case none = 0
    case high = 1     // "limite haute": fine, upper end of what was done comfortably
    case limit = 2    // "conditions limites": go only if feeling sharp
    public static func < (a: LimitLevel, b: LimitLevel) -> Bool { a.rawValue < b.rawValue }
    public var label: String {
        switch self {
        case .none: return ""
        case .high: return "limite haute"
        case .limit: return "conditions limites"
        }
    }
}

/// Decision category, ordered from the most restrictive (ashore) to the best one.
public enum SessionCategory: Int, Codable, CaseIterable, Comparable, Sendable {
    case ashore = 0
    case clubOnly = 1
    case soloEast = 2
    case soloManeuvers = 3
    case soloPlaning = 4

    public static func < (a: SessionCategory, b: SessionCategory) -> Bool { a.rawValue < b.rawValue }

    /// One step more restrictive: any solo category falls to club, club falls to ashore.
    public var downgraded: SessionCategory {
        switch self {
        case .soloPlaning, .soloManeuvers, .soloEast: return .clubOnly
        case .clubOnly, .ashore: return .ashore
        }
    }

    public var label: String {
        switch self {
        case .soloPlaning: return "Seul – planing"
        case .soloManeuvers: return "Seul – manœuvres"
        case .soloEast: return "Seul – vent d'est"
        case .clubOnly: return "Club uniquement"
        case .ashore: return "À terre"
        }
    }
}

public enum WindSector: String, Codable, Sendable {
    case west      // west / south-west, onshore / side-on
    case east      // offshore
    case unassessed

    public var label: String {
        switch self {
        case .west: return "Ouest/Sud-Ouest"
        case .east: return "Est (terre)"
        case .unassessed: return "Non évalué"
        }
    }
}

/// One forecast hour after merging the models. Nil means the value is missing.
public struct HourSample: Codable, Equatable, Sendable {
    public var time: Date
    public var wind: Double?          // knots, worst model
    public var gust: Double?          // knots, worst model
    public var directions: [Double]   // degrees, one per available model (AROME first)
    public var wave: Double?          // metres
    /// Wind from the long-range fallback model only (ECMWF): a trend, not a forecast to act on.
    public var longRange: Bool?

    public init(time: Date, wind: Double?, gust: Double?, directions: [Double], wave: Double?, longRange: Bool = false) {
        self.time = time; self.wind = wind; self.gust = gust
        self.directions = directions; self.wave = wave
        self.longRange = longRange ? true : nil
    }

    public var isLongRange: Bool { longRange == true }

    public var direction: Double? { directions.first }
}

public struct Daylight: Codable, Equatable, Sendable {
    public var sunrise: Date
    public var sunset: Date
    public init(sunrise: Date, sunset: Date) { self.sunrise = sunrise; self.sunset = sunset }
}

public struct Forecast: Codable, Equatable, Sendable {
    public var hours: [HourSample]
    public var daylight: [Daylight]
    public var fetchedAt: Date
    public init(hours: [HourSample], daylight: [Daylight], fetchedAt: Date) {
        self.hours = hours; self.daylight = daylight; self.fetchedAt = fetchedAt
    }
}

public struct HourEvaluation: Equatable, Sendable {
    public var sample: HourSample
    public var category: SessionCategory
    public var sector: WindSector
    public var sail: String?
    public var board: String?
    public var warnings: [String]
    public var reasons: [String]   // why it is not better, for the detail view
    /// Index of `sail` in the config's sail chart: higher is smaller.
    public var sailStep: Int? = nil
    public var limitLevel: LimitLevel = .none
    public var limit: Bool { limitLevel != .none }
}

public struct Slot: Identifiable, Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var category: SessionCategory
    public var sector: WindSector
    public var maxWind: Double
    public var maxGust: Double
    public var direction: Double
    public var maxWave: Double?
    public var sail: String?
    public var board: String?
    public var warnings: [String]
    public var limitLevel: LimitLevel = .none
    public var limit: Bool { limitLevel != .none }

    /// Stable key used to avoid duplicate notifications.
    public var id: String { "\(category.rawValue)-\(Int(start.timeIntervalSince1970))-\(Int(end.timeIntervalSince1970))" }
    public var durationMinutes: Int { Int(end.timeIntervalSince(start) / 60) }
}

public enum Compass {
    public static func name(_ degrees: Double) -> String {
        let names = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                     "S", "SSO", "SO", "OSO", "O", "ONO", "NO", "NNO"]
        let i = Int((normalized(degrees) / 22.5).rounded()) % 16
        return names[i]
    }

    public static func normalized(_ d: Double) -> Double {
        let r = d.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }
}
