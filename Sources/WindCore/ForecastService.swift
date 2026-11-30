import Foundation

/// Fetches Open-Meteo forecast + marine data and merges the models (worst value wins).
public struct ForecastService: Sendable {
    public static let models = ["meteofrance_arome_france_hd", "meteofrance_arpege_europe"]
    /// Used only for hours that no Météo-France model covers (ARPEGE stops around D+4/D+5).
    public static let fallbackModel = "ecmwf_ifs025"
    /// Past days kept in the response, to compare with the wind measured on the spot.
    public static let pastDays = 3

    public var session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    public func fetch(config: RulesConfig, now: Date = Date()) async throws -> Forecast {
        let (forecastData, marineData) = try await (get(forecastURL(config)), get(marineURL(config)))
        return try ForecastDecoder.decode(forecast: forecastData, marine: marineData,
                                          aromeMaxLeadHours: config.aromeMaxLeadHours, now: now)
    }

    func forecastURL(_ c: RulesConfig) -> URL {
        var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        u.queryItems = [
            .init(name: "latitude", value: String(c.spot.latitude)),
            .init(name: "longitude", value: String(c.spot.longitude)),
            .init(name: "hourly", value: "wind_speed_10m,wind_gusts_10m,wind_direction_10m"),
            .init(name: "daily", value: "sunrise,sunset"),
            .init(name: "models", value: (Self.models + [Self.fallbackModel]).joined(separator: ",")),
            .init(name: "wind_speed_unit", value: "kn"),
            .init(name: "timezone", value: "Europe/Paris"),
            .init(name: "forecast_days", value: "7"),
            .init(name: "past_days", value: String(Self.pastDays)),
        ]
        return u.url!
    }

    func marineURL(_ c: RulesConfig) -> URL {
        var u = URLComponents(string: "https://marine-api.open-meteo.com/v1/marine")!
        u.queryItems = [
            .init(name: "latitude", value: String(c.spot.latitude)),
            .init(name: "longitude", value: String(c.spot.longitude)),
            .init(name: "hourly", value: "wave_height"),
            .init(name: "timezone", value: "Europe/Paris"),
            .init(name: "forecast_days", value: "7"),
            .init(name: "past_days", value: String(Self.pastDays)),
        ]
        return u.url!
    }

    private func get(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ForecastError.http((response as? HTTPURLResponse)?.statusCode ?? -1, url.host ?? "")
        }
        return data
    }
}

public enum ForecastError: LocalizedError {
    case http(Int, String)
    case format(String)

    public var errorDescription: String? {
        switch self {
        case let .http(code, host): return "Erreur HTTP \(code) (\(host))"
        case let .format(what): return "Réponse inattendue : \(what)"
        }
    }
}

public enum ForecastDecoder {
    private struct Response: Decodable {
        var hourly: [String: [Value]]
        var daily: [String: [Value]]?
    }

    /// Accepts numbers, strings and nulls in the same array.
    private enum Value: Decodable {
        case number(Double), text(String), null
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() { self = .null }
            else if let d = try? c.decode(Double.self) { self = .number(d) }
            else { self = .text(try c.decode(String.self)) }
        }
        var number: Double? { if case let .number(d) = self { return d }; return nil }
        var text: String? { if case let .text(s) = self { return s }; return nil }
    }

    static let localTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Paris")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f
    }()

    public static func decode(forecast: Data, marine: Data, aromeMaxLeadHours: Int, now: Date) throws -> Forecast {
        let f = try JSONDecoder().decode(Response.self, from: forecast)
        let m = try JSONDecoder().decode(Response.self, from: marine)

        guard let times = f.hourly["time"]?.compactMap({ $0.text.flatMap(localTime.date(from:)) }) else {
            throw ForecastError.format("hourly.time absent")
        }

        // Waves indexed by time: both APIs share the grid, but do not rely on it.
        var waves: [Date: Double] = [:]
        if let mt = m.hourly["time"], let wh = m.hourly["wave_height"] {
            for (t, h) in zip(mt, wh) {
                if let d = t.text.flatMap(localTime.date(from:)), let v = h.number { waves[d] = v }
            }
        }

        func series(_ variable: String, _ model: String) -> [Value] {
            f.hourly["\(variable)_\(model)"] ?? f.hourly[variable] ?? []
        }

        let aromeLimit = now.addingTimeInterval(Double(aromeMaxLeadHours) * 3600)
        var hours: [HourSample] = []
        for (i, t) in times.enumerated() {
            var winds: [Double] = [], gusts: [Double] = [], dirs: [Double] = []
            var aromeGust: Double?
            func add(_ model: String) {
                let w = series("wind_speed_10m", model)
                let g = series("wind_gusts_10m", model)
                let d = series("wind_direction_10m", model)
                guard i < w.count, i < g.count, i < d.count,
                      let wv = w[i].number, let gv = g[i].number, let dv = d[i].number else { return }
                winds.append(wv); gusts.append(gv); dirs.append(dv)
                if model.contains("arome") { aromeGust = gv }
            }
            for model in ForecastService.models where !(model.contains("arome") && t > aromeLimit) { add(model) }
            let longRange = winds.isEmpty
            var wind = winds.max(), gust = gusts.max()
            if longRange {
                add(ForecastService.fallbackModel)
                wind = winds.max(); gust = gusts.max()
            } else {
                // Gusts from AROME HD alone when it covers the hour: the max with ARPEGE
                // over-forecast them by ~2 kn at L'Almanarre (+0.8 kn with AROME alone).
                if let g = aromeGust, let w = wind { gust = max(g, w) }
                // North-west under-forecast, east gusts over-forecast at L'Almanarre (see SpotCorrection).
                (wind, gust) = SpotCorrection.adjust(wind: wind, gust: gust, direction: dirs.first)
            }
            hours.append(HourSample(time: t, wind: wind, gust: gust,
                                    directions: dirs, wave: waves[t], longRange: longRange && !winds.isEmpty))
        }

        // Sunrise/sunset: earliest sunset and latest sunrise across models (shortest day).
        var daylight: [Daylight] = []
        if let daily = f.daily, let days = daily["time"] {
            for i in days.indices {
                var rises: [Date] = [], sets: [Date] = []
                for (key, values) in daily where i < values.count {
                    guard let d = values[i].text.flatMap(localTime.date(from:)) else { continue }
                    if key.hasPrefix("sunrise") { rises.append(d) }
                    if key.hasPrefix("sunset") { sets.append(d) }
                }
                if let r = rises.max(), let s = sets.min() { daylight.append(Daylight(sunrise: r, sunset: s)) }
            }
        }
        return Forecast(hours: hours, daylight: daylight, fetchedAt: now)
    }
}

/// Last good forecast on disk, so the app shows something offline.
public struct ForecastCache: Sendable {
    public let url: URL
    public init(url: URL = AppPaths.directory.appendingPathComponent("forecast-cache.json")) { self.url = url }

    public func load() -> Forecast? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return try? d.decode(Forecast.self, from: data)
    }

    public func save(_ forecast: Forecast) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        try? e.encode(forecast).write(to: url, options: .atomic)
    }
}
