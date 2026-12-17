import Foundation

/// Every threshold of the decision engine. Stored as readable JSON in Application Support.
/// The app never relaxes these values by itself: only the user can, in Settings.
public struct RulesConfig: Codable, Equatable, Sendable {

    public struct Spot: Codable, Equatable, Sendable {
        public var name: String
        public var latitude: Double
        public var longitude: Double
    }

    /// Inclusive range of directions in degrees; from > to wraps through north.
    public struct SectorRange: Codable, Equatable, Sendable {
        public var from: Double
        public var to: Double
        public func contains(_ degrees: Double) -> Bool {
            let d = Compass.normalized(degrees)
            return from <= to ? (d >= from && d <= to) : (d >= from || d <= to)
        }
    }

    public struct Planing: Codable, Equatable, Sendable {
        public var minWind: Double        // inclusive
        public var maxWind: Double        // inclusive
        public var maxGust: Double        // inclusive
        public var maxWaveExclusive: Double
        public var board: String
    }

    public struct Maneuvers: Codable, Equatable, Sendable {
        public var minWind: Double          // inclusive
        public var maxWindExclusive: Double
        public var maxGust: Double          // inclusive
        public var maxWaveExclusive: Double
        public var board: String
    }

    /// Sail advised from this mean wind upwards (chart sorted by wind).
    public struct SailStep: Codable, Equatable, Sendable {
        public var fromWind: Double
        public var sail: String
        public init(fromWind: Double, sail: String) { self.fromWind = fromWind; self.sail = sail }
    }

    public struct East: Codable, Equatable, Sendable {
        public var minWind: Double          // inclusive
        public var maxWindExclusive: Double
        public var maxGust: Double          // inclusive
        public var board: String
        public var warning: String
    }

    public struct Club: Codable, Equatable, Sendable {
        public var eastMinWind: Double      // east from this mean wind, inclusive...
        public var eastGustTrigger: Double  // ...or gusts strictly above this
        public var westMinWind: Double      // inclusive
        public var westMaxWaveExclusive: Double
        public var maxWind: Double          // inclusive, both sectors
        public var maxGust: Double          // inclusive, both sectors
        public var board: String
        public var message: String
    }

    /// Weekly group lesson: one booked window and the ones it can be moved to.
    public struct LessonWindow: Codable, Equatable, Hashable, Sendable {
        public var weekday: Int      // Calendar weekday: 1 = dimanche … 6 = vendredi, 7 = samedi
        public var startHour: Int
        public var endHour: Int
        public var booked: Bool
        public init(weekday: Int, startHour: Int, endHour: Int, booked: Bool) {
            self.weekday = weekday; self.startHour = startHour; self.endHour = endHour; self.booked = booked
        }
    }

    public struct Webcam: Codable, Equatable, Hashable, Sendable {
        public var name: String
        public var url: String      // embeddable player page
    }

    /// Solo hours inside the rules but flagged "conditions limites".
    public struct Limits: Codable, Equatable, Sendable {
        public var eastWindFrom: Double       // offshore mean wind, inclusive: "limite haute"
        public var eastGustAbove: Double      // offshore gusts strictly above: "limite haute"
        public var eastWindLimitFrom: Double  // offshore mean wind, inclusive: "conditions limites"
        public var westWaveFrom: Double       // metres, inclusive: "conditions limites"
    }

    public var spot: Spot
    public var westSector: SectorRange
    public var eastSector: SectorRange
    public var planing: Planing
    public var maneuvers: Maneuvers
    public var east: East
    public var club: Club
    /// gust - mean above this downgrades the hour one category.
    public var limits: Limits
    public var maxGustSpread: Double
    /// In a group lesson the instructor decides: the gust spread and a north/south wind
    /// do not make it "non navigable" when these are set.
    public var clubIgnoresGustSpread: Bool
    public var clubIgnoresSector: Bool
    /// Sail for a solo hour, from the mean wind; one size down when gusts exceed the
    /// mean by more than sailGustSpreadDown, and one more in west waves from limits.westWaveFrom.
    public var sailChart: [SailStep]
    /// Same for a club hour, on the club board.
    public var clubSailChart: [SailStep]
    public var sailGustSpreadDown: Double
    public var minSlotMinutes: Int
    public var minutesAfterSunrise: Int
    public var minutesBeforeSunset: Int
    /// AROME HD is used up to this lead time, ARPEGE alone beyond.
    public var aromeMaxLeadHours: Int
    public var refreshIntervalHours: Double
    public var notificationHorizonHours: Int
    public var notifiedCategories: [SessionCategory]
    public var lessons: [LessonWindow]
    public var notifyLessonAdvice: Bool
    /// Public winds-up spot page, read for the observed wind (shown 2 h late). Empty disables it.
    public var observationURL: String
    /// METAR station read in real time (Hyères airport, inland: reads well below the beach in mistral).
    public var airportICAO: String
    public var webcams: [Webcam]
    /// Board speed counted as planing in the session log.
    public var planingSpeedKnots: Double
    /// Per-board override of planingSpeedKnots (a long board planes earlier).
    public var boardPlaningSpeeds: [String: Double]
    /// Folder scanned for new GPX exports (e.g. an iCloud Drive folder). Empty disables it.
    public var sessionImportFolder: String

    /// Index in chart (sailChart or clubSailChart) for one hour; nil without a chart.
    public func sailStep(in chart: [SailStep], wind: Double, gust: Double, wave: Double?, sector: WindSector) -> Int? {
        guard !chart.isEmpty else { return nil }
        var i = chart.lastIndex { wind >= $0.fromWind } ?? 0
        if gust - wind > sailGustSpreadDown { i += 1 }
        if sector == .west, let wave, wave >= limits.westWaveFrom { i += 1 }
        return min(i, chart.count - 1)
    }

    public func planingSpeed(for board: String) -> Double { boardPlaningSpeeds[board] ?? planingSpeedKnots }

    public static let defaults = RulesConfig(
        spot: Spot(name: "L'Almanarre, Hyères", latitude: 43.065, longitude: 6.130),
        westSector: SectorRange(from: 200, to: 290),
        eastSector: SectorRange(from: 45, to: 135),
        planing: Planing(minWind: 14, maxWind: 18, maxGust: 22, maxWaveExclusive: 1.0,
                         board: "Windsurfer LT"),
        maneuvers: Maneuvers(minWind: 10, maxWindExclusive: 14, maxGust: 18, maxWaveExclusive: 0.5,
                             board: "Windsurfer LT (virements, empannages)"),
        east: East(minWind: 8, maxWindExclusive: 15, maxGust: 18,
                   board: "Windsurfer LT, dérive sortie — rester à moins de 100–150 m du bord, uniquement si club ouvert ou autres pratiquants sur l'eau",
                   warning: "Vent de terre : le vent est souvent plus fort au large qu'au bord. Rentrer dès que ça forcit."),
        club: Club(eastMinWind: 15, eastGustTrigger: 18, westMinWind: 18, westMaxWaveExclusive: 1.0,
                   maxWind: 24, maxGust: 28,
                   board: "148 L sans dérive ou Techno 160 D (Funboard Center)",
                   message: "Seulement en créneau club avec moniteur et bateau"),
        limits: Limits(eastWindFrom: 15, eastGustAbove: 18, eastWindLimitFrom: 20, westWaveFrom: 0.7),
        maxGustSpread: 10,
        clubIgnoresGustSpread: false,
        clubIgnoresSector: false,
        sailChart: [
            SailStep(fromWind: 0, sail: "6,2 m²"), SailStep(fromWind: 13, sail: "5,7 m²"),
            SailStep(fromWind: 15, sail: "5,4 m²"), SailStep(fromWind: 17, sail: "5,0 m²"),
            SailStep(fromWind: 20, sail: "4,5 m²"),
        ],
        clubSailChart: [
            SailStep(fromWind: 0, sail: "6,0 m²"), SailStep(fromWind: 17, sail: "5,4 m²"),
            SailStep(fromWind: 19, sail: "5,0 m²"),
        ],
        sailGustSpreadDown: 8,
        minSlotMinutes: 90,
        minutesAfterSunrise: 30,
        minutesBeforeSunset: 60,
        aromeMaxLeadHours: 48,
        refreshIntervalHours: 3,
        notificationHorizonHours: 72,
        notifiedCategories: [.soloPlaning],
        lessons: [
            LessonWindow(weekday: 6, startHour: 15, endHour: 17, booked: true),
            LessonWindow(weekday: 7, startHour: 10, endHour: 12, booked: false),
            LessonWindow(weekday: 7, startHour: 13, endHour: 15, booked: false),
            LessonWindow(weekday: 7, startHour: 15, endHour: 17, booked: false),
            LessonWindow(weekday: 1, startHour: 10, endHour: 12, booked: false),
        ],
        notifyLessonAdvice: true,
        observationURL: "https://www.winds-up.com/spot/1709/",
        airportICAO: "LFTH",
        webcams: [
            Webcam(name: "Almanarre", url: "https://www.youtube.com/watch?v=mGaeBFaOabU"),
            Webcam(name: "Olbia", url: "https://www.vision-environnement.com/live/player/hyeres30.php"),
        ],
        planingSpeedKnots: 10,
        boardPlaningSpeeds: [:],
        sessionImportFolder: "~/Library/Mobile Documents/iCloud~TNT~Waterspeed/Documents"
    )
}

/// Reads and writes the JSON config file. Falls back to defaults if the file is missing or invalid.
public struct ConfigStore: Sendable {
    public let url: URL

    public init(url: URL = AppPaths.directory.appendingPathComponent("rules.json")) {
        self.url = url
    }

    public func load() -> RulesConfig {
        guard let data = try? Data(contentsOf: url) else {
            try? save(.defaults)
            return .defaults
        }
        // Keys added in a later version take their default value instead of
        // making the whole file invalid.
        guard let config = try? Self.decodeOverDefaults(data) else { return .defaults }
        if config != (try? JSONDecoder().decode(RulesConfig.self, from: data)) { try? save(config) }
        return config
    }

    static func decodeOverDefaults(_ data: Data) throws -> RulesConfig {
        let defaults = try JSONSerialization.jsonObject(with: JSONEncoder().encode(RulesConfig.defaults))
        let file = try JSONSerialization.jsonObject(with: data)
        let merged = merge(defaults, file)
        return try JSONDecoder().decode(RulesConfig.self, from: JSONSerialization.data(withJSONObject: merged))
    }

    private static func merge(_ base: Any, _ over: Any) -> Any {
        guard var b = base as? [String: Any], let o = over as? [String: Any] else { return over }
        for (k, v) in o { b[k] = b[k].map { merge($0, v) } ?? v }
        return b
    }

    public func save(_ config: RulesConfig) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: url, options: .atomic)
    }
}

public enum AppPaths {
    public static var directory: URL {
        // Dev aid: run on a copy of the data.
        if let dir = ProcessInfo.processInfo.environment["ALMANARRE_DATA_DIR"] {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            // Folder name predates the WindCheck rename; kept so existing data stays.
            .appendingPathComponent("AlmanarreWind", isDirectory: true)
    }
}
