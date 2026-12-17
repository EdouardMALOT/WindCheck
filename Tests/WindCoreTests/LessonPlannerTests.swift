import Foundation
import Testing
@testable import WindCore

private let cal = Calendar.paris
private let engine = RulesEngine(config: .defaults)
private let planner = LessonPlanner(config: .defaults, calendar: cal)

/// 2026-11-27 is a Friday.
private func at(_ day: Int, _ h: Int) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h))!
}

private let monday = at(23, 12)

/// Hours of every lesson window, all at the same conditions unless overridden.
private func week(default d: (Double, Double, Double, Double) = (12, 15, 250, 0.3),
                  _ overrides: [Date: (Double, Double, Double, Double)] = [:]) -> [HourEvaluation] {
    let hours = [at(27, 15), at(27, 16), at(28, 10), at(28, 11), at(28, 13), at(28, 14),
                 at(28, 15), at(28, 16), at(29, 10), at(29, 11)]
    return hours.map { t in
        let (w, g, dir, wave) = overrides[t] ?? d
        return engine.evaluate(HourSample(time: t, wind: w, gust: g, directions: [dir], wave: wave))
    }
}

private let planing = (15.0, 19.0, 250.0, 0.3)
private let north = (15.0, 19.0, 340.0, 0.3)
private let calm = (5.0, 7.0, 250.0, 0.2)

private func h(_ e: (Double, Double, Double, Double)) -> HourEvaluation {
    engine.evaluate(HourSample(time: monday, wind: e.0, gust: e.1, directions: [e.2], wave: e.3))
}

@Suite("Notes de cours")
struct LessonRatingTests {
    @Test func ratings() {
        #expect(planner.rate(h(planing)).0 == .ideal)
        #expect(planner.rate(h((20, 26, 250, 0.6))).0 == .good)        // too strong for solo, fine supervised
        #expect(planner.rate(h((12, 15, 250, 0.7))).0 == .light)       // waves too big for solo manœuvres
        #expect(planner.rate(h((9.9, 12, 250, 0.3))).0 == .tooLight)
        #expect(planner.rate(h((7.9, 10, 90, 0.3))).0 == .tooLight)
        #expect(planner.rate(h((10, 14, 90, 0.3))).0 == .light)
        #expect(planner.rate(h((16, 22, 90, 0.3))).0 == .good)
        #expect(planner.rate(h(north)).0 == .notNavigable)
        #expect(planner.rate(h((2, 17, 340, 1.2))).0 == .tooLight)       // calm: no wind beats sector/spread/waves
        #expect(planner.rate(h((5, 30, 250, 0.3))).0 == .notNavigable)    // but gusts over the cap still count
        #expect(planner.rate(h((24.1, 27, 250, 0.3))).0 == .notNavigable)
        #expect(planner.rate(h((18, 28.1, 250, 0.3))).0 == .notNavigable)
        #expect(planner.rate(h((14, 24.1, 250, 0.3))).0 == .notNavigable) // spread > 10
        #expect(planner.rate(h((16, 20, 250, 1.0))).0 == .notNavigable)
        #expect(planner.rate(engine.evaluate(HourSample(time: monday, wind: 15, gust: 19, directions: [250], wave: nil))).0 == .unavailable)
    }

    @Test func instructorDecides() {
        var c = RulesConfig.defaults; c.clubIgnoresGustSpread = true; c.clubIgnoresSector = true
        let p = LessonPlanner(config: c), e = RulesEngine(config: c)
        let rate = { (x: (Double, Double, Double, Double)) in
            p.rate(e.evaluate(HourSample(time: monday, wind: x.0, gust: x.1, directions: [x.2], wave: x.3))).0 }
        #expect(rate((17.5, 28, 105, 0.9)) == .good)          // 17/12: spread 10.5
        #expect(rate((11.5, 14.2, 358, 1.5)) == .light)       // 12/12: north wind
        #expect(rate((18, 28.1, 250, 0.3)) == .notNavigable)  // club caps still apply
        #expect(rate((16, 20, 250, 1.0)) == .notNavigable)
    }
}

@Suite("Conseil de cours")
struct LessonAdviceTests {
    @Test func occurrences() throws {
        let a = try #require(planner.advice(evaluations: week(), now: monday))
        #expect(a.booked.start == at(27, 15) && a.booked.end == at(27, 17))
        #expect(a.alternatives.map(\.start) == [at(28, 10), at(28, 13), at(28, 15), at(29, 10)])
    }

    @Test func keepWhenEqual() throws {
        let a = try #require(planner.advice(evaluations: week(), now: monday))
        #expect(a.booked.rating == .light)
        #expect(a.verdict == .keep)
    }

    @Test func moveToEarliestBest() throws {
        let a = try #require(planner.advice(
            evaluations: week(default: calm, [at(28, 13): planing, at(28, 14): planing,
                                              at(29, 10): planing, at(29, 11): planing]),
            now: monday))
        guard case let .move(to) = a.verdict else { Issue.record("expected move"); return }
        #expect(to.start == at(28, 13) && to.rating == .ideal)
    }

    @Test func worstHourRatesTheOption() throws {
        let a = try #require(planner.advice(evaluations: week(default: planing, [at(27, 16): north]), now: monday))
        #expect(a.booked.rating == .notNavigable)
        guard case let .move(to) = a.verdict else { Issue.record("expected move"); return }
        #expect(to.start == at(28, 10))
    }

    @Test func neverMoveToTooLight() throws {
        let a = try #require(planner.advice(evaluations: week(default: north, [at(28, 10): calm, at(28, 11): calm]),
                                            now: monday))
        #expect(a.verdict == .allBad)
    }

    @Test func badBookedWithUnknownWeekendWaits() throws {
        let fridayOnly = week(default: north).filter { Calendar.paris.component(.day, from: $0.sample.time) == 27 }
        let a = try #require(planner.advice(evaluations: fridayOnly, now: monday))
        #expect(a.booked.rating == .notNavigable)
        #expect(a.verdict == .waitForAlternatives)
    }

    @Test func longRangeFlagged() throws {
        let evals = [at(27, 15), at(27, 16)].map {
            engine.evaluate(HourSample(time: $0, wind: 12, gust: 15, directions: [250], wave: 0.3, longRange: true))
        }
        let a = try #require(planner.advice(evaluations: evals, now: monday))
        #expect(a.booked.longRange && a.booked.rating == .light)
    }

    @Test func missingForecastWaits() throws {
        let a = try #require(planner.advice(evaluations: [], now: monday))
        #expect(a.verdict == .waitForForecast)
        #expect(a.booked.rating == .unavailable)
    }

    @Test func lowConfidenceBeyondArome() throws {
        let a = try #require(planner.advice(evaluations: week(), now: monday))
        #expect(a.booked.lowConfidence)
        let thursday = try #require(planner.advice(evaluations: week(), now: at(26, 12)))
        #expect(!thursday.booked.lowConfidence)
    }

    @Test func ongoingLessonStillShown() throws {
        let a = try #require(planner.advice(evaluations: week(), now: at(27, 16)))
        #expect(a.booked.start == at(27, 15))
    }

    @Test func keyChangesWithVerdict() throws {
        let keep = try #require(planner.advice(evaluations: week(), now: monday))
        let move = try #require(planner.advice(evaluations: week(default: calm, [at(28, 10): planing, at(28, 11): planing]), now: monday))
        #expect(keep.key != move.key)
    }
}

@Suite("Observations winds-up")
struct ObservationTests {
    let html = """
    name:"moy", data: [{x:1795451906000,y:25,o:"NO",color:"#E7BE0F",}
    ,{x:1795452026000,y:22,o:"ONO",color:"#E7BE0F",}
    ,{x:1795459320000,y:7,o:"O",color:"#E7BE0F",}]
    name:"minmax", data: [{x:1795451906000,low:21,high:35,},{x:1795452026000,low:20,high:27,},{x:1795459320000,low:0,high:0,}]
    name:"previs", data: [{x:1795453200000,y:23,o:"ONO"}]
    """

    @Test func parsesAndDropsMaskedPoints() {
        let o = ObservationParser.parse(html: html)
        #expect(o.count == 2)
        #expect(o[0].wind == 25 && o[0].gust == 35 && o[0].direction == 315)
        #expect(o[1].direction == 292.5)
        #expect(o[0].time == Date(timeIntervalSince1970: 1_795_451_906))
    }

    @Test func garbageGivesNothing() {
        #expect(ObservationParser.parse(html: "<html>maintenance</html>").isEmpty)
    }

    @Test func frenchCompass() {
        #expect(ObservationParser.degrees(fromFrench: "O") == 270)
        #expect(ObservationParser.degrees(fromFrench: "SO") == 225)
        #expect(ObservationParser.degrees(fromFrench: "W") == nil)
    }

    @Test func metar() {
        let json = """
        [{"obsTime":1795465800,"wdir":"VRB","wspd":3,"rawOb":"METAR LFTH 232030Z AUTO VRB03KT"},
         {"obsTime":1795460400,"wdir":310,"wspd":12,"wgst":22},
         {"obsTime":1795458600,"wdir":300}]
        """.data(using: .utf8)!
        let o = MetarParser.parse(json: json)
        #expect(o.count == 2)                                      // report without speed dropped
        #expect(o[0].wind == 12 && o[0].gust == 22 && o[0].direction == 310)
        #expect(o[1].direction == nil && o[1].gust == 3)           // variable, no gust
        #expect(MetarParser.parse(json: Data("oops".utf8)).isEmpty)
    }

    @Test func modelBias() throws {
        let t = Date(timeIntervalSince1970: 1_795_449_600) // on the hour
        let obs = [Observation(time: t.addingTimeInterval(600), wind: 20, gust: 25, direction: 315),
                   Observation(time: t.addingTimeInterval(1800), wind: 22, gust: 26, direction: 315)]
        let fc = [HourSample(time: t, wind: 24, gust: 30, directions: [300], wave: 1)]
        let c = try #require(ModelCheck.compute(observations: obs, forecast: fc))
        #expect(c.meanBias == 3 && c.hours == 1)
    }
}

@Suite("Fichier de réglages")
struct ConfigFileTests {
    @Test func oldFileGetsNewKeysFromDefaults() throws {
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(RulesConfig.defaults)) as! [String: Any]
        old.removeValue(forKey: "lessons")
        old.removeValue(forKey: "observationURL")
        var planing = old["planing"] as! [String: Any]
        planing["maxGust"] = 20
        old["planing"] = planing
        let c = try ConfigStore.decodeOverDefaults(JSONSerialization.data(withJSONObject: old))
        #expect(c.planing.maxGust == 20)                       // user value kept
        #expect(c.lessons == RulesConfig.defaults.lessons)      // new key filled
    }
}

@Suite struct ObservationListTests {
    func row(_ time: String, _ min: String, _ moy: String, _ max: String, _ dir: String, _ deg: String) -> String {
        """
        <div style="width:100%;" class="spotObsLine"> <div style="width:14%;">\(time)</div> <div style="width:9%; color:#888;">\(min)</div> <div style="width:9%; font-weight:bold;"><div class="wind" style="background:#1DEE44">\(moy)</div></div> <div style="width:9%; color:#888;">\(max)</div> <div style="width:8%; ">\(dir)</div> <div style="width:9%;" class="deg">\(deg)</div>
        """
    }

    @Test func readsRowsSkipsMaskedAndWrapsMidnight() {
        let html = row("00:05", "- -", "- -", "- -", "- -", "- -") + row("00:01", "5", "6", "8", "SE", "124")
            + row("23:58", "13", "14", "17", "ESE", "110")
        let day = Calendar.paris.date(from: DateComponents(year: 2026, month: 11, day: 28))!
        let obs = ObservationParser.parseList(html: html, day: day)
        #expect(obs.count == 2)
        let c = Calendar.paris
        #expect(c.component(.day, from: obs[0].time) == 27 && c.component(.hour, from: obs[0].time) == 23)
        #expect(obs[0].wind == 14 && obs[0].gust == 17 && obs[0].direction == 110)
        #expect(c.component(.day, from: obs[1].time) == 28 && obs[1].wind == 6)
    }

    @Test func mergeKeepsOneReadingPerMinute() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let a = [Observation(time: t, wind: 10, gust: 12, direction: 90)]
        let b = [Observation(time: t.addingTimeInterval(20), wind: 11, gust: 13, direction: 90),
                 Observation(time: t.addingTimeInterval(120), wind: 9, gust: 11, direction: 90)]
        #expect(ObservationParser.merge(a, b).map(\.wind) == [10, 9])
    }
}
