import Foundation
import Testing
@testable import WindCore

/// Builds a track heading east, one point per second, from (speed knots, seconds) legs.
private func track(_ legs: [(Double, Int)], start: Date = Date(timeIntervalSince1970: 1_795_000_000)) -> [TrackPoint] {
    let lat = 43.05, metresPerDegLon = 111_320 * cos(lat * .pi / 180)
    var t = start, lon = 6.13
    var pts = [TrackPoint(time: t, lat: lat, lon: lon)]
    for (kn, seconds) in legs {
        for _ in 0..<seconds {
            t = t.addingTimeInterval(1)
            lon += kn / TrackAnalyzer.knotsPerMs / metresPerDegLon
            pts.append(TrackPoint(time: t, lat: lat, lon: lon))
        }
    }
    return pts
}

@Suite("Analyse de trace")
struct TrackAnalyzerTests {
    let analyzer = TrackAnalyzer(planingSpeed: 12)

    @Test func speedsAndTimes() throws {
        let (s, series) = try #require(analyzer.analyze(track([(5, 60), (15, 30), (2, 60)])))
        #expect(abs(s.maxSpeed2s - 15) < 0.1)
        #expect(abs(s.maxSpeed10s - 15) < 0.1)
        #expect(abs(s.planingMinutes - 0.5) < 0.02)
        #expect(abs(s.movingMinutes - 1.5) < 0.02)     // 2 kn does not count as moving
        #expect(abs(s.durationMinutes - 2.5) < 0.01)
        #expect(abs(s.distanceKm - (5 * 60 + 15 * 30 + 2 * 60) / TrackAnalyzer.knotsPerMs / 1000) < 0.005)
        #expect(abs(s.averageMovingSpeed - (5 * 60 + 15 * 30) / 90.0) < 0.1)
        #expect(series.count >= 14)
    }

    @Test func shortBurstCountsFor2sNot10s() throws {
        let (s, _) = try #require(analyzer.analyze(track([(8, 30), (20, 3), (8, 30)])))
        #expect(s.maxSpeed2s > 19.5)
        #expect(s.maxSpeed10s < 12)
    }

    @Test func gpsGlitchIgnored() throws {
        var pts = track([(10, 60)])
        pts[30].lon += 0.01                   // ~800 m jump in one second
        let (s, _) = try #require(analyzer.analyze(pts))
        #expect(s.maxSpeed2s < 11)
        #expect(s.distanceKm < 0.35)
    }

    @Test func jumpContradictedByWatchIgnored() throws {
        // A 25 kn position jump while the watch reads 2 kn (seen on a fall).
        var pts = track([(2, 60)]).map { TrackPoint(time: $0.time, lat: $0.lat, lon: $0.lon, speed: 2 / TrackAnalyzer.knotsPerMs) }
        pts[30].lon += 25 / TrackAnalyzer.knotsPerMs / (111_320 * cos(43.05 * .pi / 180))
        let (s, _) = try #require(analyzer.analyze(pts))
        #expect(s.maxSpeed2s < 3)
        #expect(s.version == TrackAnalyzer.version)
    }

    @Test func briefPlaningIsNoise() throws {
        // Two seconds above the threshold in a slow session count as no planing.
        let (s, _) = try #require(analyzer.analyze(track([(5, 60), (15, 2), (5, 60)])))
        #expect(s.planingMinutes == 0)
    }

    @Test func gapIsAPause() throws {
        let a = track([(10, 60)])
        let b = track([(10, 60)], start: a.last!.time.addingTimeInterval(600)).map {
            TrackPoint(time: $0.time, lat: $0.lat, lon: $0.lon + 0.02)
        }
        let (s, _) = try #require(analyzer.analyze(a + b))
        #expect(abs(s.movingMinutes - 2) < 0.05)
        #expect(abs(s.durationMinutes - 12) < 0.1)
        #expect(s.maxSpeed2s < 11)
    }

    @Test func repeatedPointsDropped() throws {
        let pts = track([(10, 60)])
        let doubled = pts.flatMap { [$0, $0] }
        let (a, _) = try #require(analyzer.analyze(pts))
        let (b, _) = try #require(analyzer.analyze(doubled))
        #expect(abs(a.maxSpeed2s - b.maxSpeed2s) < 0.01 && abs(a.distanceKm - b.distanceKm) < 0.001)
    }

    @Test func tooFewPoints() {
        #expect(analyzer.analyze([]) == nil)
        #expect(analyzer.analyze(Array(track([(10, 1)]).prefix(1))) == nil)
    }
}

@Suite("GPX")
struct GPXTests {
    @Test func parsesTrackPoints() {
        let gpx = """
        <?xml version="1.0"?><gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">
        <wpt lat="1" lon="1"><time>2026-11-21T09:00:00Z</time></wpt>
        <trk><trkseg>
          <trkpt lat="43.05" lon="6.13"><time>2026-11-21T10:00:01.500Z</time></trkpt>
          <trkpt lat="43.0501" lon="6.1301"><ele>0</ele><time>2026-11-21T10:00:00Z</time><extensions><speed>4.2</speed></extensions></trkpt>
          <trkpt lat="43.06" lon="6.14"></trkpt>
        </trkseg></trk></gpx>
        """
        let pts = GPXParser.parse(Data(gpx.utf8))
        #expect(pts.count == 2)                            // waypoint and untimed point ignored
        #expect(pts[0].lat == 43.0501)                      // sorted by time
        #expect(pts[1].time == GPXParser.date("2026-11-21T10:00:01.500Z"))
    }
}

@Suite("GPX Waterspeed")
struct WaterspeedGPXTests {
    @Test func speedHeartRateAndType() throws {
        let gpx = """
        <gpx creator="Waterspeed" version="1.1" xmlns="http://www.topografix.com/GPX/1/1" xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v2">
        <metadata><time>2026-11-14T09:52:05.000Z</time></metadata>
        <trk><name>Windsurf, Matinée</name><type>Windsurf</type><trkseg>
          <trkpt lat="43.0732" lon="6.1263"><ele>0</ele><speed>5</speed><time>2026-11-14T09:52:05.000Z</time>
            <extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>120</gpxtpx:hr><gpxtpx:speed>5.1</gpxtpx:speed></gpxtpx:TrackPointExtension></extensions></trkpt>
          <trkpt lat="43.0733" lon="6.1264"><ele>0</ele><speed>7</speed><time>2026-11-14T09:52:06.000Z</time>
            <extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>140</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions></trkpt>
        </trkseg></trk></gpx>
        """
        let track = GPXParser.parseTrack(Data(gpx.utf8))
        #expect(track.activity == "Windsurf")
        #expect(track.points.map(\.speed) == [5, 7])          // plain <speed> wins over the extension
        #expect(track.points.map(\.heartRate) == [120, 140])
        let (s, _) = try #require(TrackAnalyzer().analyze(track.points))
        #expect(abs((s.deviceMaxSpeed ?? 0) - 7 * TrackAnalyzer.knotsPerMs) < 0.01)
        #expect(s.heartRateAverage == 130 && s.heartRateMax == 140)
    }
}

@Suite("Export CSV")
struct CSVTests {
    @Test func excelFrench() throws {
        let (stats, speeds) = try #require(TrackAnalyzer().analyze(track([(14.5, 60)])))
        var s = WindSession(fileName: "a.gpx", stats: stats, speeds: speeds)
        s.sailSize = 6.2; s.notes = "dit \"top\"; vent ok"; s.feeling = 4
        let data = SessionCSV.export([s])
        #expect(data.prefix(3) == Data([0xEF, 0xBB, 0xBF]))
        let text = String(decoding: data.dropFirst(3), as: UTF8.self)
        let lines = text.split(separator: "\r\n")
        #expect(lines.count == 2)
        #expect(lines[1].contains(";6,2;"))
        #expect(lines[1].contains("\"dit \"\"top\"\"; vent ok\""))
        // Same column count; the naive split sees one extra ";" inside the quoted note.
        #expect(lines[0].split(separator: ";").count == lines[1].split(separator: ";", omittingEmptySubsequences: false).count - 1)
    }
}

@Suite("Journal et verdict")
struct JournalVerdictTests {
    let cal = Calendar.paris
    func at(_ d: Int, _ h: Int, month: Int = 11) -> Date { cal.date(from: DateComponents(year: 2026, month: month, day: d, hour: h))! }

    func recorded(day: Int) -> WindSession {
        let st = SessionStats(start: at(day, 10), end: at(day, 11), distanceKm: 5, movingMinutes: 40, planingMinutes: 1,
                              maxSpeed2s: 14, maxSpeed10s: 13, averageMovingSpeed: 6, latitude: 43.07, longitude: 6.12)
        return WindSession(fileName: "s.gpx", stats: st, speeds: [])
    }

    @Test func mergeCompletesRecordedDayAndAddsOthers() {
        let entries = [
            JournalEntry(date: "2026-11-14", context: .club, board: "148 L sans dérive", sailSize: 5.0,
                         wind: "14-22", direction: "est", sea: "plat", maxSpeedKnots: 13.8, notes: "Première fois sans dérive"),
            JournalEntry(date: "2026-10-03", context: .solo, board: "Windsurfer LT", sailSize: 5.4, wind: "17-20",
                         notes: "Premier planing"),
        ]
        let r = SessionJournal.merge(entries, into: [recorded(day: 14)])
        #expect(r.added == 1 && r.completed == 1 && r.sessions.count == 2)
        let merged = r.sessions.first { $0.hasTrack }!
        #expect(merged.context == .club && merged.board == "148 L sans dérive" && merged.sailSize == 5.0)
        #expect(merged.reportedWind == "14-22" && merged.activity == "Windsurf")
        let manual = r.sessions.first { !$0.hasTrack }!
        #expect(manual.timeKnown == false && manual.bestMaxSpeed == nil && manual.notes == "Premier planing")
        // Merging twice does not duplicate.
        let again = SessionJournal.merge(entries, into: r.sessions)
        #expect(again.sessions.count == 2 && again.sessions.first { $0.hasTrack }!.notes == "Première fois sans dérive")
    }

    @Test func journalSetsTimeOfAnExistingEntry() {
        let first = SessionJournal.merge([JournalEntry(date: "2026-11-21", notes: "Cours")], into: [])
        var s = first.sessions[0]
        s.weather = SessionWeather(fetchedAt: Date())
        let r = SessionJournal.merge([JournalEntry(date: "2026-11-21", time: "10:00", durationMinutes: 120)], into: [s])
        let m = r.sessions[0]
        #expect(r.sessions.count == 1 && m.timeKnown == true && m.stats.durationMinutes == 120)
        #expect(m.stats.start == cal.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 10)))
        #expect(m.weather == nil)   // refetched for the new hours
    }

    @Test func journalTimeKept() {
        let r = SessionJournal.merge([JournalEntry(date: "2026-10-04", time: "14:30", durationMinutes: 90)], into: [])
        let s = r.sessions[0]
        #expect(s.timeKnown == true && s.stats.start == cal.date(bySettingHour: 14, minute: 30, second: 0, of: at(4, 0, month: 10)))
        #expect(s.stats.durationMinutes == 90)
    }

    @Test func verdictIsWorstHourOfSession() throws {
        var s = recorded(day: 14)
        s.weather = SessionWeather(fetchedAt: Date())
        s.weather?.hours = [HourSample(time: at(14, 10), wind: 15, gust: 19, directions: [250], wave: 0.3),
                            HourSample(time: at(14, 11), wind: 20, gust: 26, directions: [250], wave: 0.6)]
        let v = try #require(SessionVerdict.evaluate(s, config: .defaults))
        #expect(v.category == .clubOnly && !v.wholeDay)
        // Replayed with other settings: raise the planing caps and it becomes solo planing.
        var c = RulesConfig.defaults
        c.planing.maxWind = 20; c.planing.maxGust = 26
        #expect(SessionVerdict.evaluate(s, config: c)?.category == .soloPlaning)
    }

    @Test func verdictUnknownHourIsBestSlotOfDay() throws {
        var s = WindSession.manual(start: at(3, 12, month: 10), timeKnown: false)
        s.weather = SessionWeather(fetchedAt: Date())
        s.weather?.daylight = Daylight(sunrise: at(3, 7, month: 10), sunset: at(3, 19, month: 10))
        s.weather?.hours = (9...17).map { h in
            HourSample(time: at(3, h, month: 10), wind: h >= 13 && h <= 15 ? 15 : 6, gust: h >= 13 && h <= 15 ? 19 : 8,
                       directions: [250], wave: 0.3)
        }
        let v = try #require(SessionVerdict.evaluate(s, config: .defaults))
        #expect(v.wholeDay && v.category == .soloPlaning && v.reason.contains("13:00–16:00"))
    }

    @Test func noWeatherNoVerdict() {
        #expect(SessionVerdict.evaluate(recorded(day: 14), config: .defaults) == nil)
    }
}

/// Real model hours of the reference sessions (Open-Meteo historical forecast), replayed with
/// the thresholds adjusted on 2026-11-23 from what actually happened.
@Suite("Calibrage sur les sessions réelles")
struct CalibrationTests {
    let cal = Calendar.paris
    var adjusted: RulesConfig {
        var c = RulesConfig.defaults
        c.east.maxWindExclusive = 22; c.east.maxGust = 27
        c.club.eastMinWind = 22; c.club.eastGustTrigger = 27; c.club.maxGust = 30
        return c
    }

    func session(_ month: Int, _ day: Int, hour: Int?, _ hours: [(Int, Double, Double, [Double], Double)]) -> WindSession {
        let d = cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour ?? 12))!
        var s = WindSession.manual(start: d, durationMinutes: hour == nil ? 0 : 60 * Double(hours.count), timeKnown: hour != nil)
        s.weather = SessionWeather(fetchedAt: Date())
        s.weather?.daylight = Daylight(sunrise: cal.date(bySettingHour: 7, minute: 40, second: 0, of: d)!,
                                      sunset: cal.date(bySettingHour: 18, minute: 30, second: 0, of: d)!)
        s.weather?.hours = hours.map { h, w, g, dirs, wave in
            HourSample(time: cal.date(bySettingHour: h, minute: 0, second: 0, of: d)!, wind: w, gust: g, directions: dirs, wave: wave)
        }
        return s
    }

    @Test func oct3SoloEast() {
        let s = session(10, 3, hour: nil, [(9, 18.5, 24.1, [88, 87], 0.6), (10, 16.7, 24.5, [88, 95], 0.66),
                                           (11, 16.7, 23.7, [93, 102], 0.72), (12, 17.3, 23.1, [91, 98], 0.74),
                                           (13, 16.3, 22, [89, 94], 0.76), (14, 15.2, 20.8, [88, 96], 0.78)])
        let v = SessionVerdict.evaluate(s, config: adjusted)!
        #expect(v.category == .soloEast && v.limitLevel == .high)
        #expect(SessionVerdict.evaluate(s, config: .defaults)!.category == .clubOnly)
    }

    @Test func oct4SoloEast() {
        let s = session(10, 4, hour: nil, [(9, 18.3, 24.1, [87, 94], 1.18), (10, 19.1, 24.9, [88, 97], 1.22),
                                           (11, 20, 25.7, [88, 101], 1.24), (12, 20.8, 26.4, [89, 96], 1.2),
                                           (13, 19.4, 26.4, [88, 98], 1.18), (14, 15.4, 24.9, [86, 94], 1.14)])
        let v = SessionVerdict.evaluate(s, config: adjusted)!
        // 11 h–13 h reach 20 kn ("conditions limites"); the day's best window stays "limite haute".
        #expect(v.category == .soloEast && v.limitLevel == .high)
        #expect(v.hours.contains { $0.limitLevel == .limit })
    }

    @Test func nov10NothingToReport() {
        let s = session(11, 10, hour: nil, [(12, 13, 16.3, [87, 90], 1.1), (13, 12.2, 17.3, [90, 102], 1.06),
                                            (14, 13.9, 17.7, [96, 102], 1), (15, 12.4, 17.7, [91, 99], 0.96),
                                            (16, 11.3, 14.8, [88, 92], 0.94)])
        let v = SessionVerdict.evaluate(s, config: adjusted)!
        #expect(v.category == .soloEast && v.limitLevel == .none)
    }

    @Test func oct11StaysAshore() {
        let s = session(10, 11, hour: nil, [(9, 20.4, 25.9, [277, 262], 1.5), (10, 19.9, 26.2, [275, 251], 1.52),
                                            (11, 20.4, 26.6, [272, 260], 1.56), (12, 23.1, 29, [271, 259], 1.54),
                                            (13, 22.2, 29, [269, 260], 1.54), (14, 22.4, 28.2, [268, 264], 1.52)])
        #expect(SessionVerdict.evaluate(s, config: adjusted)!.category == .ashore)
    }

    @Test func nov14ClubNotAshore() {
        let s = session(11, 14, hour: 9, [(9, 18.6, 24.9, [74, 83], 0.98), (10, 20.4, 28.8, [98, 85], 1.04)])
        #expect(SessionVerdict.evaluate(s, config: adjusted)!.category == .clubOnly)
        #expect(SessionVerdict.evaluate(s, config: .defaults)!.category == .ashore)
    }

    @Test func nov21PlaningButLimitWaves() {
        // 10 h–12 h: no planing start, hard manœuvres.
        let s = session(11, 21, hour: 10, [(10, 16.3, 20.4, [271, 262], 0.96), (11, 16.4, 21.4, [275, 258], 0.96)])
        let v = SessionVerdict.evaluate(s, config: adjusted)!
        #expect(v.category == .soloPlaning && v.limitLevel == .limit && v.reason.contains("vagues"))
    }
}

@Suite struct CalorieTests {
    func session(hr: Double, minutes: Double, kcal: Double?) -> WindSession {
        var s = WindSession.manual(start: Date(timeIntervalSince1970: 1_800_000_000), durationMinutes: minutes, timeKnown: true)
        s.stats.heartRateAverage = hr
        s.calories = kcal
        return s
    }

    /// 28/11: 1 h 13, 121 bpm on average, 449 kcal on the watch.
    @Test func factorFittedOnWatchValues() {
        let known = session(hr: 120.9, minutes: 73.2, kcal: 449)
        let f = WindSession.calorieFactor([known])
        #expect(abs(f - 449 / (60.9 * 73.2)) < 1e-9)
        let other = session(hr: 110, minutes: 60, kcal: nil).calories(factor: f)!
        #expect(other.estimated && abs(other.kcal - 50 * 60 * f) < 1e-9)
        #expect(known.calories(factor: f)! == (449, false))
    }

    @Test func defaultFactorWithoutWatchValues() {
        #expect(WindSession.calorieFactor([session(hr: 110, minutes: 60, kcal: nil)]) == 0.1)
        #expect(session(hr: 0, minutes: 0, kcal: nil).calories(factor: 0.1) == nil)
    }
}


@Suite struct AIExportTests {
    @Test func listsSessionsOldestFirstWithProfileAndRules() {
        var a = WindSession.manual(start: Date(timeIntervalSince1970: 1_800_000_000), durationMinutes: 60, timeKnown: true)
        a.notes = "première\nsortie"; a.calories = 300
        var b = WindSession.manual(start: Date(timeIntervalSince1970: 1_800_500_000), durationMinutes: 45, timeKnown: false)
        b.reportedMaxSpeed = 9.5
        let text = SessionAIExport.text([b, a], config: .defaults, profile: "80 kg", calorieFactor: 0.1)
        #expect(text.contains("80 kg"))
        #expect(text.contains("Notes : première / sortie"))
        #expect(text.contains("300 kcal (montre)"))
        #expect(text.contains("Vmax notée : 9.5 nds"))
        #expect(text.range(of: "première")!.lowerBound < text.range(of: "Vmax notée")!.lowerBound)
        #expect(text.contains("```json"))
    }
}
