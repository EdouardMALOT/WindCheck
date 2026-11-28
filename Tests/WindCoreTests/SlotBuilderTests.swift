import Foundation
import Testing
@testable import WindCore

private let cal = Calendar.paris

private func at(_ h: Int, _ m: Int = 0, day: Int = 15) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 6, day: day, hour: h, minute: m))!
}

/// Sunrise 06:00, sunset 21:00 → usable window 06:30–20:00.
private let daylight = [Daylight(sunrise: at(6), sunset: at(21))]

private func eval(_ hour: Int, _ category: SessionCategory, wind: Double = 15) -> HourEvaluation {
    HourEvaluation(sample: HourSample(time: at(hour), wind: wind, gust: wind + 4, directions: [250], wave: 0.3),
                   category: category, sector: .west, sail: "6,2 m²", board: "LT", warnings: [], reasons: [])
}

private let builder = SlotBuilder(config: .defaults, calendar: cal)

@Suite("SlotBuilder")
struct SlotBuilderTests {
    @Test func oneHourIsTooShort() {
        #expect(builder.slots(from: [eval(10, .soloPlaning)], daylight: daylight).isEmpty)
    }

    @Test func twoHoursMakeASlot() {
        let s = builder.slots(from: [eval(10, .soloPlaning), eval(11, .soloPlaning)], daylight: daylight)
        #expect(s.count == 1)
        #expect(s[0].start == at(10) && s[0].end == at(12) && s[0].durationMinutes == 120)
    }

    @Test func categoryChangeSplits() {
        let s = builder.slots(from: [eval(10, .soloPlaning), eval(11, .soloPlaning),
                                     eval(12, .soloManeuvers), eval(13, .soloManeuvers)], daylight: daylight)
        #expect(s.map(\.category) == [.soloPlaning, .soloManeuvers])
    }

    @Test func ashoreHourBreaksTheRun() {
        let s = builder.slots(from: [eval(10, .soloPlaning), eval(11, .ashore), eval(12, .soloPlaning)],
                              daylight: daylight)
        #expect(s.isEmpty)
    }

    @Test func missingHourBreaksTheRun() {
        let s = builder.slots(from: [eval(10, .soloPlaning), eval(12, .soloPlaning)], daylight: daylight)
        #expect(s.isEmpty)
    }

    @Test func clippedToSunrisePlus30() {
        // 06:00 sample usable from 06:30 → 06:30–08:00 = 90 min: just enough.
        let s = builder.slots(from: [eval(6, .soloPlaning), eval(7, .soloPlaning)], daylight: daylight)
        #expect(s.count == 1 && s[0].start == at(6, 30) && s[0].durationMinutes == 90)
    }

    @Test func justUnderMinimumAfterClipping() {
        var c = RulesConfig.defaults
        c.minutesAfterSunrise = 31
        let s = SlotBuilder(config: c, calendar: cal)
            .slots(from: [eval(6, .soloPlaning), eval(7, .soloPlaning)], daylight: daylight)
        #expect(s.isEmpty)   // 89 min
    }

    @Test func clippedToSunsetMinusOneHour() {
        let s = builder.slots(from: [eval(18, .soloPlaning), eval(19, .soloPlaning), eval(20, .soloPlaning)],
                              daylight: daylight)
        #expect(s.count == 1 && s[0].end == at(20))
    }

    @Test func nightHoursIgnored() {
        #expect(builder.slots(from: [eval(3, .soloPlaning), eval(4, .soloPlaning)], daylight: daylight).isEmpty)
    }

    @Test func noDaylightDataMeansNoSlot() {
        #expect(builder.slots(from: [eval(10, .soloPlaning), eval(11, .soloPlaning)], daylight: []).isEmpty)
    }

    @Test func summaryUsesWorstValues() {
        let s = builder.slots(from: [eval(10, .soloPlaning, wind: 14), eval(11, .soloPlaning, wind: 17)],
                              daylight: daylight)
        #expect(s[0].maxWind == 17 && s[0].maxGust == 21)
    }

    @Test func bestCategory() {
        let slots = builder.slots(from: [eval(10, .soloManeuvers), eval(11, .soloManeuvers),
                                         eval(14, .soloPlaning), eval(15, .soloPlaning)], daylight: daylight)
        #expect(SlotBuilder.best(slots, now: at(8), withinHours: 48) == .soloPlaning)
        #expect(SlotBuilder.best(slots, now: at(8), withinHours: 5) == .soloManeuvers)
        #expect(SlotBuilder.best(slots, now: at(17), withinHours: 48) == .ashore)
    }
}
