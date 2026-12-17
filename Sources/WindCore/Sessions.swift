import Foundation

// MARK: - Model

public struct TrackPoint: Codable, Equatable, Sendable {
    public var time: Date
    public var lat: Double
    public var lon: Double
    public var speed: Double?        // m/s, measured by the device (Waterspeed <speed>)
    public var heartRate: Double?
    public init(time: Date, lat: Double, lon: Double, speed: Double? = nil, heartRate: Double? = nil) {
        self.time = time; self.lat = lat; self.lon = lon; self.speed = speed; self.heartRate = heartRate
    }
}

/// What the GPX file says beyond the points.
public struct GPXTrack: Sendable {
    public var points: [TrackPoint]
    public var activity: String?     // <type>, e.g. "Windsurf", "Windfoil"
}

public struct SpeedSample: Codable, Equatable, Sendable {
    public var time: Date
    public var knots: Double
    public var heartRate: Double?
}

public struct SessionStats: Codable, Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var distanceKm: Double
    public var movingMinutes: Double      // speed ≥ movingSpeed
    public var planingMinutes: Double     // speed ≥ planingSpeed
    public var maxSpeed2s: Double         // knots, best 2 s average
    public var maxSpeed10s: Double        // knots, best 10 s average
    public var averageMovingSpeed: Double // knots
    public var latitude: Double           // track centre
    public var longitude: Double
    public var deviceMaxSpeed: Double?    // knots, highest speed reported by the watch
    public var heartRateAverage: Double?
    public var heartRateMax: Double?
    public var planingRuns: Int?          // separate glides at planing speed, ≥ 2 s each
    public var planingThreshold: Double?  // knots used for planingMinutes / planingRuns
    public var maneuvers: ManeuverStats?
    /// TrackAnalyzer version that produced these figures; older ones are recomputed.
    public var version: Int?

    public var durationMinutes: Double { end.timeIntervalSince(start) / 60 }
}

public struct SessionWeather: Codable, Equatable, Sendable {
    public var modelWindMean: Double?
    public var modelWindMax: Double?
    public var modelGustMax: Double?
    public var modelDirection: Double?
    public var waveMax: Double?
    public var observedWindMean: Double?
    public var observedWindMax: Double?
    public var observedGustMax: Double?
    public var observedDirection: Double?
    public var fetchedAt: Date
    /// Model hours of the session (or of the whole day when the hour is unknown),
    /// kept so the recommendation can be replayed with the current settings.
    public var hours: [HourSample]?
    public var daylight: Daylight?
    /// winds-up readings around the session (30 min before and after), for the chart.
    public var observations: [Observation]?
}

public enum SessionContext: String, Codable, CaseIterable, Sendable {
    case solo, club, unknown
    public var label: String {
        switch self {
        case .solo: return "Seul"
        case .club: return "Cours club"
        case .unknown: return "Non noté"
        }
    }
}

public struct WindSession: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var fileName: String
    public var activity: String?
    public var importedAt: Date
    public var stats: SessionStats
    public var speeds: [SpeedSample]          // 10 s averages, for the chart
    public var weather: SessionWeather?
    // Filled in by the user.
    public var context: SessionContext
    public var board: String
    public var sailSize: Double?
    public var sailName: String
    public var harness: Bool
    public var feeling: Int                   // 0 = not rated, 1…5
    public var notes: String
    // Wind and sea as noted by the user (free text, e.g. "17-20", "est", "plat").
    public var reportedWind: String?
    public var reportedDirection: String?
    public var reportedSea: String?
    /// Vmax noted by hand (km/h read on the watch, converted), for sessions without a track.
    public var reportedMaxSpeed: Double?
    /// False for a journal entry whose hour is unknown (start is noon that day).
    public var timeKnown: Bool?
    /// Active calories read on the watch; GPX files do not carry them.
    public var calories: Double?

    public var hasTrack: Bool { !fileName.isEmpty }

    /// A session written in the journal, without a recorded track.
    public static func manual(start: Date, durationMinutes: Double = 0, timeKnown: Bool) -> WindSession {
        var s = WindSession(fileName: "", stats: SessionStats(
            start: start, end: start.addingTimeInterval(durationMinutes * 60), distanceKm: 0, movingMinutes: 0,
            planingMinutes: 0, maxSpeed2s: 0, maxSpeed10s: 0, averageMovingSpeed: 0, latitude: 0, longitude: 0),
            speeds: [])
        s.timeKnown = timeKnown
        return s
    }

    /// HR above rest × minutes: what an estimate of active calories scales with.
    public var heartRateLoad: Double? {
        guard let hr = stats.heartRateAverage, stats.durationMinutes > 0 else { return nil }
        return max(0, hr - 60) * stats.durationMinutes
    }

    /// Calories read on the watch, else estimated from heart rate with `factor`
    /// (kcal per minute per beat above 60).
    public func calories(factor: Double) -> (kcal: Double, estimated: Bool)? {
        if let c = calories { return (c, false) }
        return heartRateLoad.map { ($0 * factor, true) }
    }

    /// Factor fitted on the sessions whose watch calories are known; 0,1 without any.
    public static func calorieFactor(_ sessions: [WindSession]) -> Double {
        let known = sessions.compactMap { s in s.calories.flatMap { c in s.heartRateLoad.map { (c, $0) } } }
        let load = known.map(\.1).reduce(0, +)
        return load > 0 ? known.map(\.0).reduce(0, +) / load : 0.1
    }

    /// Best known top speed: measured on a track, else noted by hand.
    public var bestMaxSpeed: Double? {
        hasTrack ? stats.maxSpeed10s : reportedMaxSpeed
    }

    public init(fileName: String, stats: SessionStats, speeds: [SpeedSample]) {
        id = UUID(); self.fileName = fileName; importedAt = Date()
        self.stats = stats; self.speeds = speeds
        context = .solo; board = "Windsurfer LT"; sailSize = nil; sailName = ""
        harness = true; feeling = 0; notes = ""
    }
}

// MARK: - GPX

public enum GPXParser {
    /// Track points with a time, in order. Waypoints and route points are ignored.
    public static func parse(_ data: Data) -> [TrackPoint] { parseTrack(data).points }

    public static func parseTrack(_ data: Data) -> GPXTrack {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return GPXTrack(points: delegate.points.sorted { $0.time < $1.time }, activity: delegate.activity)
    }

    static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var points: [TrackPoint] = []
        var activity: String?
        private var lat: Double?, lon: Double?, time: Date?, speed: Double?, hr: Double?
        private var inPoint = false, inTrack = false, text = ""

        func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            text = ""
            if name == "trk" { inTrack = true }
            if name == "trkpt" {
                inPoint = true
                lat = attributes["lat"].flatMap(Double.init)
                lon = attributes["lon"].flatMap(Double.init)
                time = nil; speed = nil; hr = nil
            }
        }

        func parser(_ p: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Element names may carry a namespace prefix (gpxtpx:hr).
            let local = name.split(separator: ":").last.map(String.init) ?? name
            if inPoint {
                switch local {
                case "time": time = GPXParser.date(value)
                case "speed": speed = speed ?? Double(value)
                case "hr": hr = Double(value)
                default: break
                }
            } else if inTrack && local == "type" && !value.isEmpty {
                activity = value
            }
            if name == "trkpt" {
                inPoint = false
                if let lat, let lon, let time {
                    points.append(TrackPoint(time: time, lat: lat, lon: lon, speed: speed, heartRate: hr))
                }
            }
        }
    }
}

// MARK: - Statistics

public struct TrackAnalyzer: Sendable {
    public var movingSpeed: Double = 3        // knots
    public var planingSpeed: Double = 12      // knots
    /// Segments faster than this are GPS glitches (beginner on a long board).
    public var maxPlausibleSpeed: Double = 40
    /// A longer gap between two points is a pause, not motion.
    public var maxGap: TimeInterval = 30
    /// A position jump this much faster than the watch speed is a GPS glitch (often a fall).
    public var maxExcessOverWatch: Double = 8

    public init(planingSpeed: Double = 12) { self.planingSpeed = planingSpeed }

    public static let version = 3
    static let knotsPerMs = 1.943844

    public static func distance(_ a: TrackPoint, _ b: TrackPoint) -> Double {
        let r = 6_371_000.0
        let dLat = (b.lat - a.lat) * .pi / 180, dLon = (b.lon - a.lon) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    public func analyze(_ raw: [TrackPoint]) -> (SessionStats, [SpeedSample])? {
        // One point per second at most: Waterspeed repeats points.
        var pts: [TrackPoint] = []
        for p in raw.sorted(by: { $0.time < $1.time }) where pts.last.map({ p.time.timeIntervalSince($0.time) >= 0.5 }) ?? true {
            pts.append(p)
        }
        guard pts.count >= 2, let first = pts.first, let last = pts.last else { return nil }

        // Valid segments: no long gap, no impossible speed. Cumulated distance for windows.
        var cum = [0.0], valid = [Bool]()
        var distance = 0.0, moving = 0.0, movingDist = 0.0, planing = 0.0
        for i in 1..<pts.count {
            let dt = pts[i].time.timeIntervalSince(pts[i - 1].time)
            let d = Self.distance(pts[i - 1], pts[i])
            let kn = d / dt * Self.knotsPerMs
            let watch = [pts[i - 1].speed, pts[i].speed].compactMap { $0 }.max().map { $0 * Self.knotsPerMs }
            let ok = dt <= maxGap && kn <= maxPlausibleSpeed && watch.map { kn <= $0 + maxExcessOverWatch } ?? true
            valid.append(ok)
            cum.append(cum[i - 1] + (ok ? d : 0))
            guard ok else { continue }
            distance += d
            if kn >= movingSpeed { moving += dt; movingDist += d }
            if kn >= planingSpeed { planing += dt }
        }

        func best(over seconds: TimeInterval) -> Double {
            var bestKn = 0.0, j = 0
            for i in 0..<pts.count {
                if j < i { j = i }
                while j < pts.count - 1 && pts[j].time.timeIntervalSince(pts[i].time) < seconds { j += 1 }
                let dt = pts[j].time.timeIntervalSince(pts[i].time)
                // The window must be close to the target length and contain no glitch.
                guard dt >= seconds, dt <= seconds + 2, !valid[i..<j].contains(false) else { continue }
                bestKn = max(bestKn, (cum[j] - cum[i]) / dt * Self.knotsPerMs)
            }
            return bestKn
        }

        // Planing from the watch speed when the file has it (smoother than positions).
        var runs = 0
        if pts.filter({ $0.speed != nil }).count * 2 >= pts.count {
            planing = 0
            var runLength = 0.0
            func closeRun() { if runLength >= 2 { runs += 1 }; runLength = 0 }
            for i in 1..<pts.count {
                let dt = pts[i].time.timeIntervalSince(pts[i - 1].time)
                if let v = pts[i].speed, v * Self.knotsPerMs >= planingSpeed, v * Self.knotsPerMs <= maxPlausibleSpeed, dt <= maxGap {
                    planing += dt; runLength += dt
                } else { closeRun() }
            }
            closeRun()
        } else {
            var runLength = 0.0
            for i in 1..<pts.count {
                let dt = pts[i].time.timeIntervalSince(pts[i - 1].time)
                let kn = Self.distance(pts[i - 1], pts[i]) / dt * Self.knotsPerMs
                if valid[i - 1] && kn >= planingSpeed { runLength += dt } else { if runLength >= 2 { runs += 1 }; runLength = 0 }
            }
            if runLength >= 2 { runs += 1 }
        }

        // One or two seconds above the threshold is measurement noise, not planing.
        if planing <= 2 { planing = 0 }

        // 10 s averages for the chart.
        var series: [SpeedSample] = []
        var bucketStart = 0
        for i in 1..<pts.count where pts[i].time.timeIntervalSince(pts[bucketStart].time) >= 10 || i == pts.count - 1 {
            let dt = pts[i].time.timeIntervalSince(pts[bucketStart].time)
            if dt > 0, dt <= 10 + maxGap, !valid[bucketStart..<i].contains(false) {
                let hr = pts[bucketStart..<i].compactMap(\.heartRate)
                series.append(SpeedSample(time: pts[bucketStart].time, knots: (cum[i] - cum[bucketStart]) / dt * Self.knotsPerMs,
                                          heartRate: hr.isEmpty ? nil : hr.reduce(0, +) / Double(hr.count)))
            }
            bucketStart = i
        }

        let stats = SessionStats(
            start: first.time, end: last.time,
            distanceKm: distance / 1000,
            movingMinutes: moving / 60, planingMinutes: planing / 60,
            maxSpeed2s: best(over: 2), maxSpeed10s: best(over: 10),
            averageMovingSpeed: moving > 0 ? movingDist / moving * Self.knotsPerMs : 0,
            latitude: pts.map(\.lat).reduce(0, +) / Double(pts.count),
            longitude: pts.map(\.lon).reduce(0, +) / Double(pts.count),
            deviceMaxSpeed: pts.compactMap(\.speed).filter { $0 * Self.knotsPerMs <= maxPlausibleSpeed }.max().map { $0 * Self.knotsPerMs },
            heartRateAverage: { let h = pts.compactMap(\.heartRate); return h.isEmpty ? nil : h.reduce(0, +) / Double(h.count) }(),
            heartRateMax: pts.compactMap(\.heartRate).max(),
            planingRuns: runs, planingThreshold: planingSpeed,
            maneuvers: ManeuverAnalyzer().analyze(pts), version: Self.version)
        return (stats, series)
    }
}

// MARK: - Weather at the time of a session

public struct SessionWeatherService: Sendable {
    public init() {}

    /// Model and waves at the track's position; observed wind from winds-up when the
    /// session is within 5 km of the configured spot.
    public func fetch(for session: WindSession, config: RulesConfig) async -> SessionWeather {
        var stats = session.stats
        if !session.hasTrack {
            // Journal entry: weather at the spot; the whole daylight when the hour is unknown.
            stats.latitude = config.spot.latitude; stats.longitude = config.spot.longitude
            if session.timeKnown != true || stats.end <= stats.start {
                let cal = Calendar.paris
                let day = cal.startOfDay(for: stats.start)
                stats.start = cal.date(bySettingHour: 9, minute: 0, second: 0, of: day)!
                stats.end = cal.date(bySettingHour: 18, minute: 0, second: 0, of: day)!
            }
        }
        return await fetch(for: stats, config: config)
    }

    public func fetch(for stats: SessionStats, config: RulesConfig) async -> SessionWeather {
        let day = Self.dayFormatter.string(from: stats.start)
        let endDay = Self.dayFormatter.string(from: stats.end)
        var w = SessionWeather(fetchedAt: Date())

        // Hours the session touches.
        let from = Date(timeIntervalSince1970: (stats.start.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        func inSession(_ t: Date) -> Bool { t >= from && t < stats.end }

        if let fc = try? await model(lat: stats.latitude, lon: stats.longitude, from: day, to: endDay, start: stats.start) {
            let hours = fc.hours.filter { inSession($0.time) }
            let winds = hours.compactMap(\.wind)
            w.modelWindMean = winds.isEmpty ? nil : winds.reduce(0, +) / Double(winds.count)
            w.modelWindMax = winds.max()
            w.modelGustMax = hours.compactMap(\.gust).max()
            w.modelDirection = hours.max { ($0.wind ?? 0) < ($1.wind ?? 0) }?.direction
            w.waveMax = hours.compactMap(\.wave).max()
            w.hours = hours
            w.daylight = fc.daylight.first { Calendar.paris.isDate($0.sunrise, inSameDayAs: stats.start) }
        }

        let spot = TrackPoint(time: stats.start, lat: config.spot.latitude, lon: config.spot.longitude)
        let centre = TrackPoint(time: stats.start, lat: stats.latitude, lon: stats.longitude)
        let nearStation = !config.observationURL.isEmpty && TrackAnalyzer.distance(spot, centre) < 5000
        if !nearStation { w.observations = [] }   // nothing to fetch, do not retry
        if nearStation,
           let all = try? await ObservationService().fetch(urlString: config.observationURL, day: stats.start) {
            w.observations = all.filter { $0.time >= stats.start.addingTimeInterval(-1800) && $0.time <= stats.end.addingTimeInterval(1800) }
            let obs = all.filter { $0.time >= stats.start && $0.time <= stats.end }
            if !obs.isEmpty {
                w.observedWindMean = obs.map(\.wind).reduce(0, +) / Double(obs.count)
                w.observedWindMax = obs.map(\.wind).max()
                w.observedGustMax = obs.map(\.gust).max()
                w.observedDirection = obs.max { $0.wind < $1.wind }?.direction
            }
        }
        return w
    }

    private func model(lat: Double, lon: Double, from: String, to: String, start: Date) async throws -> Forecast {
        func url(_ base: String, _ items: [URLQueryItem]) -> URL {
            var u = URLComponents(string: base)!
            u.queryItems = [.init(name: "latitude", value: String(lat)), .init(name: "longitude", value: String(lon)),
                            .init(name: "timezone", value: "Europe/Paris"),
                            .init(name: "start_date", value: from), .init(name: "end_date", value: to)] + items
            return u.url!
        }
        let forecast = url("https://historical-forecast-api.open-meteo.com/v1/forecast", [
            .init(name: "hourly", value: "wind_speed_10m,wind_gusts_10m,wind_direction_10m"),
            .init(name: "daily", value: "sunrise,sunset"),
            .init(name: "models", value: ForecastService.models.joined(separator: ",")),
            .init(name: "wind_speed_unit", value: "kn"),
        ])
        let marine = url("https://marine-api.open-meteo.com/v1/marine", [.init(name: "hourly", value: "wave_height")])
        let (f, _) = try await URLSession.shared.data(from: forecast)
        let (m, _) = try await URLSession.shared.data(from: marine)
        // Lead time 0: AROME is kept for every hour of the day.
        return try ForecastDecoder.decode(forecast: f, marine: m, aromeMaxLeadHours: 48, now: start)
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Paris")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

// MARK: - Storage

/// sessions.json in Application Support, plus a copy of each imported GPX in tracks/.
public struct SessionStore: Sendable {
    public let directory: URL
    public init(directory: URL = AppPaths.directory) { self.directory = directory }

    var file: URL { directory.appendingPathComponent("sessions.json") }
    public var tracks: URL { directory.appendingPathComponent("tracks", isDirectory: true) }

    public func load() -> [WindSession] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return (try? d.decode([WindSession].self, from: data)) ?? []
    }

    public func save(_ sessions: [WindSession]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(sessions.sorted { $0.stats.start > $1.stats.start }).write(to: file, options: .atomic)
    }

    /// Parses a GPX file into a new session and archives the file. Nil if it has no usable track.
    public func makeSession(from url: URL, planingSpeed: Double) throws -> WindSession? {
        let data = try Data(contentsOf: url)
        let track = GPXParser.parseTrack(data)
        guard let (stats, speeds) = TrackAnalyzer(planingSpeed: planingSpeed).analyze(track.points) else { return nil }
        try FileManager.default.createDirectory(at: tracks, withIntermediateDirectories: true)
        let archived = tracks.appendingPathComponent(url.lastPathComponent)
        if !FileManager.default.fileExists(atPath: archived.path) { try data.write(to: archived) }
        var session = WindSession(fileName: url.lastPathComponent, stats: stats, speeds: speeds)
        session.activity = track.activity
        return session
    }
}

// MARK: - CSV

public enum SessionCSV {
    /// Excel (French locale): semicolon separator, decimal comma, UTF-8 with BOM.
    public static func export(_ sessions: [WindSession]) -> Data {
        let day = DateFormatter(); day.locale = Locale(identifier: "fr_FR")
        day.timeZone = TimeZone(identifier: "Europe/Paris"); day.dateFormat = "yyyy-MM-dd;HH:mm"
        func n(_ v: Double?, _ digits: Int = 1) -> String {
            guard let v else { return "" }
            return String(format: "%.\(digits)f", v).replacingOccurrences(of: ".", with: ",")
        }
        func t(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var lines = ["Date;Heure;Activité;Durée (min);Sur l'eau (min);Planing (min);Distance (km);Vmax 2 s (nds);Vmax 10 s (nds);Vitesse moy. (nds);Vmax montre (nds);FC moy.;FC max;Contexte;Planche;Voile (m²);Voile;Harnais;Ressenti;Vent modèle moy. (nds);Vent modèle max;Rafales modèle;Direction modèle (°);Vent réel moy. (nds);Vent réel max;Rafales réelles;Direction réelle (°);Vagues (m);Notes;Fichier"]
        for s in sessions.sorted(by: { $0.stats.start < $1.stats.start }) {
            let st = s.stats, w = s.weather
            lines.append([
                day.string(from: st.start), t(s.activity ?? ""), n(st.durationMinutes, 0), n(st.movingMinutes, 0), n(st.planingMinutes, 0),
                n(st.distanceKm, 2), n(st.maxSpeed2s), n(st.maxSpeed10s), n(st.averageMovingSpeed),
                n(st.deviceMaxSpeed), n(st.heartRateAverage, 0), n(st.heartRateMax, 0),
                s.context.label, t(s.board), n(s.sailSize), t(s.sailName), s.harness ? "oui" : "non",
                s.feeling > 0 ? String(s.feeling) : "",
                n(w?.modelWindMean), n(w?.modelWindMax), n(w?.modelGustMax), n(w?.modelDirection, 0),
                n(w?.observedWindMean), n(w?.observedWindMax), n(w?.observedGustMax), n(w?.observedDirection, 0),
                n(w?.waveMax), t(s.notes), t(s.fileName),
            ].joined(separator: ";"))
        }
        return Data([0xEF, 0xBB, 0xBF]) + Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }
}

extension SessionWeather {
    init(fetchedAt: Date) {
        self.init(modelWindMean: nil, modelWindMax: nil, modelGustMax: nil, modelDirection: nil, waveMax: nil,
                  observedWindMean: nil, observedWindMax: nil, observedGustMax: nil, observedDirection: nil,
                  fetchedAt: fetchedAt)
    }
}

// MARK: - What the app would have said

public struct SessionVerdict: Equatable, Sendable {
    public var category: SessionCategory
    public var reason: String
    /// For a club lesson: the lesson rating over the same hours.
    public var lessonRating: LessonRating?
    public var hours: [HourEvaluation]
    /// True when the hour of the session is unknown: best slot of the day instead.
    public var wholeDay: Bool
    public var limitLevel: LimitLevel = .none
    public var limit: Bool { limitLevel != .none }

    /// Replays the rules on the stored model hours with the given settings.
    /// Known hours: the most restrictive hour of the session. Unknown hour: the best slot of the day.
    public static func evaluate(_ s: WindSession, config: RulesConfig) -> SessionVerdict? {
        guard let samples = s.weather?.hours, !samples.isEmpty else { return nil }
        let engine = RulesEngine(config: config)
        let evals = samples.map(engine.evaluate)
        let wholeDay = !s.hasTrack && s.timeKnown != true
        let planner = LessonPlanner(config: config)
        if wholeDay {
            // Best slot of the day: best category, then the calmest limit level, then the longest.
            let daylight = s.weather?.daylight.map { [$0] } ?? []
            var builder = SlotBuilder(config: config)
            builder.splitByLimit = true
            var slots = builder.slots(from: evals, daylight: daylight)
            if slots.isEmpty { slots = SlotBuilder(config: config).slots(from: evals, daylight: daylight) }
            func rank(_ s: Slot) -> (Int, Int, Int) { (s.category.rawValue, -s.limitLevel.rawValue, s.durationMinutes) }
            let best = slots.max { rank($0) < rank($1) }
            let lesson = evals.map { planner.rate($0).0 }.max()
            return SessionVerdict(category: best?.category ?? .ashore,
                                  reason: best.map { "Meilleur créneau \(hhmm($0.start))–\(hhmm($0.end))" + ($0.limit ? " · " + ($0.warnings.first ?? "") : "") } ?? "Aucun créneau dans la journée",
                                  lessonRating: s.context == .club ? lesson : nil, hours: evals, wholeDay: true,
                                  limitLevel: best?.limitLevel ?? .none)
        }
        let worst = evals.min { $0.category < $1.category }!
        let lesson = evals.map { planner.rate($0) }.min { $0.0 < $1.0 }
        let limited = evals.filter { $0.category == worst.category }.max { $0.limitLevel < $1.limitLevel }
            .flatMap { $0.limit ? $0 : nil }
        return SessionVerdict(category: worst.category,
                              reason: (worst.reasons + (limited ?? worst).warnings).first ?? "",
                              lessonRating: s.context == .club ? lesson?.0 : nil, hours: evals, wholeDay: false,
                              limitLevel: limited?.limitLevel ?? .none)
    }

    private static func hhmm(_ d: Date) -> String {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Paris"); f.dateFormat = "HH:mm"
        return f.string(from: d)
    }
}

// MARK: - Journal import

/// One line of a hand-written journal (JSON), merged into the base.
public struct JournalEntry: Codable, Equatable, Sendable {
    public var date: String               // yyyy-MM-dd
    public var time: String?              // HH:mm, if known
    public var durationMinutes: Double?
    public var context: SessionContext?
    public var board: String?
    public var sailSize: Double?
    public var sailName: String?
    public var wind: String?
    public var direction: String?
    public var sea: String?
    public var maxSpeedKnots: Double?
    public var notes: String?
    public var calories: Double?
}

public enum SessionJournal {
    /// Adds the entries: one on the same day as a recorded session completes it, others become
    /// sessions without a track. Fields already filled in the base are kept.
    public static func merge(_ entries: [JournalEntry], into sessions: [WindSession]) -> (sessions: [WindSession], added: Int, completed: Int) {
        var result = sessions, added = 0, completed = 0
        let cal = Calendar.paris
        let day = SessionWeatherService.dayFormatter
        for e in entries {
            guard let d = day.date(from: e.date) else { continue }
            if let i = result.firstIndex(where: { cal.isDate($0.stats.start, inSameDayAs: d) }) {
                fill(&result[i], from: e, overwriteDefaults: true)
                // A journal entry can give the hour of a session noted without it.
                if !result[i].hasTrack, result[i].timeKnown != true, let start = time(e.time, on: d) {
                    result[i].stats.start = start
                    result[i].stats.end = start.addingTimeInterval((e.durationMinutes ?? 0) * 60)
                    result[i].timeKnown = true
                    result[i].weather = nil
                }
                completed += 1
            } else {
                var start = cal.date(bySettingHour: 12, minute: 0, second: 0, of: d)!
                var known = false
                if let t = e.time, let parts = Optional(t.split(separator: ":").compactMap { Int($0) }), parts.count == 2,
                   let s = cal.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: d) {
                    start = s; known = true
                }
                var s = WindSession.manual(start: start, durationMinutes: e.durationMinutes ?? 0, timeKnown: known)
                s.fileName = ""
                fill(&s, from: e, overwriteDefaults: true)
                result.append(s)
                added += 1
            }
        }
        result.sort { $0.stats.start > $1.stats.start }
        return (result, added, completed)
    }

    private static func time(_ t: String?, on day: Date) -> Date? {
        let parts = t?.split(separator: ":").compactMap { Int($0) } ?? []
        guard parts.count == 2 else { return nil }
        return Calendar.paris.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day)
    }

    private static func fill(_ s: inout WindSession, from e: JournalEntry, overwriteDefaults: Bool) {
        if let c = e.context, s.context == .solo || s.context == .unknown || overwriteDefaults { s.context = c }
        if let b = e.board, !b.isEmpty { s.board = b }
        if s.sailSize == nil { s.sailSize = e.sailSize }
        if s.sailName.isEmpty, let n = e.sailName { s.sailName = n }
        if s.reportedWind?.isEmpty ?? true { s.reportedWind = e.wind }
        if s.reportedDirection?.isEmpty ?? true { s.reportedDirection = e.direction }
        if s.reportedSea?.isEmpty ?? true { s.reportedSea = e.sea }
        if s.reportedMaxSpeed == nil { s.reportedMaxSpeed = e.maxSpeedKnots }
        if s.calories == nil { s.calories = e.calories }
        if let n = e.notes, !n.isEmpty, !s.notes.contains(n) { s.notes = s.notes.isEmpty ? n : s.notes + "\n" + n }
        s.activity = "Windsurf"
    }
}
