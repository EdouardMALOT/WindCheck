import Foundation
import Testing
@testable import WindCore

@Suite("ForecastDecoder")
struct ForecastDecoderTests {
    let forecast = """
    {"hourly":{"time":["2026-11-23T10:00","2026-11-23T11:00","2026-11-26T10:00"],
      "wind_speed_10m_meteofrance_arome_france_hd":[14.0,12.0,30.0],
      "wind_gusts_10m_meteofrance_arome_france_hd":[18.0,15.0,40.0],
      "wind_direction_10m_meteofrance_arome_france_hd":[250,250,250],
      "wind_speed_10m_meteofrance_arpege_europe":[12.0,16.0,null],
      "wind_gusts_10m_meteofrance_arpege_europe":[20.0,19.0,null],
      "wind_direction_10m_meteofrance_arpege_europe":[300,240,null],
      "wind_speed_10m_ecmwf_ifs025":[30.0,30.0,9.0],
      "wind_gusts_10m_ecmwf_ifs025":[40.0,40.0,12.0],
      "wind_direction_10m_ecmwf_ifs025":[250,250,90]},
     "daily":{"time":["2026-11-23"],
      "sunrise_meteofrance_arome_france_hd":["2026-11-23T07:37"],
      "sunset_meteofrance_arome_france_hd":["2026-11-23T17:05"],
      "sunrise_meteofrance_arpege_europe":["2026-11-23T07:38"],
      "sunset_meteofrance_arpege_europe":["2026-11-23T17:04"]}}
    """.data(using: .utf8)!

    let marine = """
    {"hourly":{"time":["2026-11-23T10:00","2026-11-23T11:00"],"wave_height":[0.4,null]}}
    """.data(using: .utf8)!

    var now: Date { ForecastDecoder.localTime.date(from: "2026-11-23T08:00")! }

    @Test func strongestWindAromeGusts() throws {
        let f = try ForecastDecoder.decode(forecast: forecast, marine: marine, aromeMaxLeadHours: 48, now: now)
        #expect(f.hours[0].wind == 14 && f.hours[0].gust == 18)   // gusts: AROME HD's, not ARPEGE's 20
        #expect(f.hours[0].directions == [250, 300])
        #expect(f.hours[1].wind == 16 && f.hours[1].gust == 16)   // AROME's 15 raised to the wind
    }

    @Test func ecmwfOnlyWhereMeteoFranceIsMissing() throws {
        let f = try ForecastDecoder.decode(forecast: forecast, marine: marine, aromeMaxLeadHours: 48, now: now)
        #expect(f.hours[0].wind == 14 && !f.hours[0].isLongRange)   // ECMWF's 30 kn ignored
        // AROME dropped beyond 48 h, ARPEGE null: ECMWF fills in, flagged.
        #expect(f.hours[2].wind == 9 && f.hours[2].directions == [90] && f.hours[2].isLongRange)
    }

    @Test func northWestIsRaised() throws {
        let nw = """
        {"hourly":{"time":["2026-11-23T10:00","2026-11-26T10:00"],
          "wind_speed_10m_meteofrance_arome_france_hd":[15.0,null],
          "wind_gusts_10m_meteofrance_arome_france_hd":[20.0,null],
          "wind_direction_10m_meteofrance_arome_france_hd":[315,null],
          "wind_speed_10m_meteofrance_arpege_europe":[12.0,null],
          "wind_gusts_10m_meteofrance_arpege_europe":[18.0,null],
          "wind_direction_10m_meteofrance_arpege_europe":[250,null],
          "wind_speed_10m_ecmwf_ifs025":[9.0,15.0],
          "wind_gusts_10m_ecmwf_ifs025":[12.0,20.0],
          "wind_direction_10m_ecmwf_ifs025":[315,315]}}
        """.data(using: .utf8)!
        let f = try ForecastDecoder.decode(forecast: nw, marine: marine, aromeMaxLeadHours: 48, now: now)
        // AROME says north-west: 15 → 0.49 + 1.16 × 15, AROME's gusts 20 → 1.13 × 20.
        #expect(abs(f.hours[0].wind! - 17.89) < 0.01)
        #expect(abs(f.hours[0].gust! - 22.6) < 0.01)
        // ECMWF fallback is not corrected.
        #expect(f.hours[1].wind == 15 && f.hours[1].gust == 20 && f.hours[1].isLongRange)
    }

    @Test func correctionOnlyInNorthWestAndEast() {
        #expect(SpotCorrection.adjust(wind: 15, gust: 20, direction: 270) == (15, 20))
        #expect(SpotCorrection.adjust(wind: 15, gust: 20, direction: 340) == (15, 20))
        #expect(SpotCorrection.adjust(wind: 15, gust: 20, direction: 60) == (15, 20))
        #expect(SpotCorrection.adjust(wind: 15, gust: 20, direction: nil) == (15, 20))
        let light = SpotCorrection.adjust(wind: 2, gust: 3, direction: 300)
        #expect(light.wind! >= 2 && light.gust! >= light.wind!)
    }

    @Test func eastGustsAreLowered() {
        // 25 kn of gusts → 0.69 + 0.88 × 25 = 22.69; the mean wind is untouched.
        let e = SpotCorrection.adjust(wind: 18, gust: 25, direction: 90)
        #expect(e.wind == 18 && abs(e.gust! - 22.69) < 0.01)
        // Never below the mean wind, never raised.
        #expect(SpotCorrection.adjust(wind: 20, gust: 21, direction: 80).gust == 20)
        #expect(SpotCorrection.adjust(wind: 3, gust: 4, direction: 100).gust == 4)
    }

    @Test func missingWaveStaysNil() throws {
        let f = try ForecastDecoder.decode(forecast: forecast, marine: marine, aromeMaxLeadHours: 48, now: now)
        #expect(f.hours[0].wave == 0.4 && f.hours[1].wave == nil)
    }

    @Test func shortestDaylight() throws {
        let f = try ForecastDecoder.decode(forecast: forecast, marine: marine, aromeMaxLeadHours: 48, now: now)
        #expect(f.daylight.count == 1)
        #expect(f.daylight[0].sunrise == ForecastDecoder.localTime.date(from: "2026-11-23T07:38"))
        #expect(f.daylight[0].sunset == ForecastDecoder.localTime.date(from: "2026-11-23T17:04"))
    }
}
