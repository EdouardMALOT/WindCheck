import Foundation

/// Observed wind at the spot station (winds-up), to check the models against reality.
public struct Observation: Codable, Equatable, Sendable {
    public var time: Date
    public var wind: Double        // knots, mean
    public var gust: Double        // knots, max over the period
    public var direction: Double?  // degrees, from the compass label
}

public enum ObservationParser {
    /// Reads the Highcharts series embedded in the public spot page.
    /// Free pages hide the last ~2 h: those points have min = max = 0 and are dropped.
    public static func parse(html: String) -> [Observation] {
        guard let moy = section(html, from: "name:\"moy\"", to: "name:\"minmax\""),
              let minmax = section(html, from: "name:\"minmax\"", to: "name:\"previs\"") ?? section(html, from: "name:\"minmax\"", to: nil)
        else { return [] }

        var ranges: [String: (Double, Double)] = [:]
        for m in matches(#"\{x:(\d+),low:(\d+(?:\.\d+)?),high:(\d+(?:\.\d+)?)"#, in: minmax) {
            ranges[m[0]] = (Double(m[1])!, Double(m[2])!)
        }
        var result: [Observation] = []
        for m in matches(#"\{x:(\d+),y:(\d+(?:\.\d+)?),o:"([A-Z]*)""#, in: moy) {
            guard let (low, high) = ranges[m[0]], high > 0 || low > 0,
                  let ms = Double(m[0]), let y = Double(m[1]) else { continue }
            result.append(Observation(time: Date(timeIntervalSince1970: ms / 1000), wind: y, gust: high,
                                      direction: degrees(fromFrench: m[2])))
        }
        return result.sorted { $0.time < $1.time }
    }

    /// Reads the table of readings ("Voir les relevés précédents", `?loadMore=1`): today's
    /// readings since the morning, newest first. Masked rows ("- -") are dropped. `day` is
    /// the day of the newest row; a time later than the row above it belongs to the day before.
    public static func parseList(html: String, day: Date, calendar: Calendar = .paris) -> [Observation] {
        let num = #"(\d+(?:\.\d+)?|- -)"#
        let pattern = #"class="spotObsLine">\s*<div[^>]*>(\d{1,2}):(\d{2})</div>\s*<div[^>]*>"# + num
            + #"</div>\s*<div[^>]*><div class="wind"[^>]*>"# + num + #"</div></div>\s*<div[^>]*>"# + num
            + #"</div>\s*<div[^>]*>[^<]*</div>\s*<div[^>]*class="deg">"# + num
        var result: [Observation] = []
        var current = calendar.startOfDay(for: day)
        var previousMinutes = Int.max
        for m in matches(pattern, in: Substring(html)) {
            guard let h = Int(m[0]), let mi = Int(m[1]) else { continue }
            let minutes = h * 60 + mi
            if minutes > previousMinutes { current = calendar.date(byAdding: .day, value: -1, to: current)! }
            previousMinutes = minutes
            guard let wind = Double(m[3]), let gust = Double(m[4]),
                  let t = calendar.date(bySettingHour: h, minute: mi, second: 0, of: current) else { continue }
            result.append(Observation(time: t, wind: wind, gust: gust, direction: Double(m[5])))
        }
        return result.sorted { $0.time < $1.time }
    }

    /// Union of two readings lists, one reading per minute.
    public static func merge(_ a: [Observation], _ b: [Observation]) -> [Observation] {
        var byMinute: [Int: Observation] = [:]
        for o in a + b { byMinute[Int(o.time.timeIntervalSince1970 / 60)] = byMinute[Int(o.time.timeIntervalSince1970 / 60)] ?? o }
        return byMinute.values.sorted { $0.time < $1.time }
    }

    /// French compass label (O = ouest) to degrees.
    public static func degrees(fromFrench label: String) -> Double? {
        let names = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                     "S", "SSO", "SO", "OSO", "O", "ONO", "NO", "NNO"]
        return names.firstIndex(of: label).map { Double($0) * 22.5 }
    }

    private static func section(_ s: String, from: String, to: String?) -> Substring? {
        guard let a = s.range(of: from) else { return nil }
        let rest = s[a.upperBound...]
        guard let to else { return rest }
        guard let b = rest.range(of: to) else { return nil }
        return rest[..<b.lowerBound]
    }

    private static func matches(_ pattern: String, in s: Substring) -> [[String]] {
        let re = try! NSRegularExpression(pattern: pattern)
        let str = String(s)
        return re.matches(in: str, range: NSRange(str.startIndex..., in: str)).map { m in
            (1..<m.numberOfRanges).map { String(str[Range(m.range(at: $0), in: str)!]) }
        }
    }
}

public struct ObservationService: Sendable {
    public init() {}

    /// Readings of `day` (today when nil). The page alone only charts the last 4 h: for today
    /// the table of readings (`loadMore=1`) goes back to the morning; a past day (`date=`)
    /// is charted in full.
    public func fetch(urlString: String, day: Date? = nil, now: Date = Date()) async throws -> [Observation] {
        guard !urlString.isEmpty else { return [] }
        let cal = Calendar.paris
        let today = day.map { cal.isDate($0, inSameDayAs: now) } ?? true
        let sep = urlString.contains("?") ? "&" : "?"
        let query = today ? "loadMore=1" : "date=\(SessionWeatherService.dayFormatter.string(from: day!))"
        guard let url = URL(string: urlString + sep + query) else { return [] }
        var request = URLRequest(url: url)
        request.setValue("WindCheck/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw ForecastError.http((response as? HTTPURLResponse)?.statusCode ?? -1, url.host ?? "")
        }
        let html = String(decoding: data, as: UTF8.self)
        let chart = ObservationParser.parse(html: html)
        return today ? ObservationParser.merge(chart, ObservationParser.parseList(html: html, day: now)) : chart
    }
}

/// Model vs observation over the last hours that have both.
public struct ModelCheck: Equatable, Sendable {
    public var hours: Int
    public var meanBias: Double     // model − observed, knots (positive: model too strong)
    public var lastObservation: Observation

    public static func compute(observations: [Observation], forecast: [HourSample], lastHours: Int = 3) -> ModelCheck? {
        guard let last = observations.last else { return nil }
        let from = last.time.addingTimeInterval(-Double(lastHours) * 3600)
        var diffs: [Double] = []
        // Hourly mean of the observations, against the forecast sample of that hour.
        let byHour = Dictionary(grouping: observations.filter { $0.time > from }) {
            Date(timeIntervalSince1970: ($0.time.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        }
        for (hour, obs) in byHour {
            guard let model = forecast.first(where: { $0.time == hour })?.wind else { continue }
            diffs.append(model - obs.map(\.wind).reduce(0, +) / Double(obs.count))
        }
        guard !diffs.isEmpty else { return nil }
        return ModelCheck(hours: diffs.count, meanBias: diffs.reduce(0, +) / Double(diffs.count), lastObservation: last)
    }
}

/// Real-time airport observations from the aviationweather.gov METAR API (free, no key).
public enum MetarParser {
    private struct Report: Decodable {
        var obsTime: Double?
        var wdir: Flexible?
        var wspd: Double?
        var wgst: Double?
    }

    /// wdir is a number, or "VRB" for variable wind.
    private enum Flexible: Decodable {
        case number(Double), text(String)
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) { self = .number(d) } else { self = .text(try c.decode(String.self)) }
        }
    }

    public static func parse(json: Data) -> [Observation] {
        guard let reports = try? JSONDecoder().decode([Report].self, from: json) else { return [] }
        return reports.compactMap { r in
            guard let t = r.obsTime, let speed = r.wspd else { return nil }
            var dir: Double?
            if case let .number(d) = r.wdir { dir = d }
            return Observation(time: Date(timeIntervalSince1970: t), wind: speed, gust: r.wgst ?? speed, direction: dir)
        }
        .sorted { $0.time < $1.time }
    }
}

public struct MetarService: Sendable {
    public init() {}

    public func fetch(icao: String, hours: Int = 12) async throws -> [Observation] {
        let id = icao.trimmingCharacters(in: .whitespaces).uppercased()
        guard id.count == 4, id.allSatisfy({ $0.isLetter || $0.isNumber }),
              let url = URL(string: "https://aviationweather.gov/api/data/metar?ids=\(id)&format=json&hours=\(hours)")
        else { return [] }
        var request = URLRequest(url: url)
        request.setValue("WindCheck/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw ForecastError.http((response as? HTTPURLResponse)?.statusCode ?? -1, url.host ?? "")
        }
        return MetarParser.parse(json: data)
    }
}
