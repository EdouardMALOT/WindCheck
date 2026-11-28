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

    @Test func worstModelWins() throws {
        let f = try ForecastDecoder.decode(forecast: forecast, marine: marine, aromeMaxLeadHours: 48, now: now)
        #expect(f.hours[0].wind == 14 && f.hours[0].gust == 20)
        #expect(f.hours[0].directions == [250, 300])
        #expect(f.hours[1].wind == 16 && f.hours[1].gust == 19)
    }

    @Test func ecmwfOnlyWhereMeteoFranceIsMissing() throws {
        let f = try ForecastDecoder.decode(forecast: forecast, marine: marine, aromeMaxLeadHours: 48, now: now)
        #expect(f.hours[0].wind == 14 && !f.hours[0].isLongRange)   // ECMWF's 30 kn ignored
        // AROME dropped beyond 48 h, ARPEGE null: ECMWF fills in, flagged.
        #expect(f.hours[2].wind == 9 && f.hours[2].directions == [90] && f.hours[2].isLongRange)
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
