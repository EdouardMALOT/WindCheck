import Foundation
import Testing
@testable import WindCore

private let engine = RulesEngine(config: .defaults)
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// West 250°, calm sea unless overridden.
private func hour(_ wind: Double?, _ gust: Double?, dir: [Double] = [250], wave: Double? = 0.3) -> HourSample {
    HourSample(time: t0, wind: wind, gust: gust, directions: dir, wave: wave)
}

private func cat(_ wind: Double?, _ gust: Double?, dir: [Double] = [250], wave: Double? = 0.3) -> SessionCategory {
    engine.evaluate(hour(wind, gust, dir: dir, wave: wave)).category
}

@Suite("Secteurs")
struct SectorTests {
    @Test func westBounds() {
        #expect(engine.sector(for: 199.9) == .unassessed)
        #expect(engine.sector(for: 200) == .west)
        #expect(engine.sector(for: 290) == .west)
        #expect(engine.sector(for: 290.1) == .unassessed)
    }

    @Test func eastBounds() {
        #expect(engine.sector(for: 44.9) == .unassessed)
        #expect(engine.sector(for: 45) == .east)
        #expect(engine.sector(for: 135) == .east)
        #expect(engine.sector(for: 135.1) == .unassessed)
    }

    @Test func wrapAroundNorth() {
        let r = RulesConfig.SectorRange(from: 330, to: 30)
        #expect(r.contains(350) && r.contains(0) && r.contains(30) && r.contains(-10))
        #expect(!r.contains(31) && !r.contains(329))
    }

    @Test func unassessedSectorIsAshore() {
        #expect(cat(15, 18, dir: [320]) == .ashore)   // mistral
        #expect(cat(15, 18, dir: [170]) == .ashore)   // south
    }
}

@Suite("Seul – planing (ouest)")
struct PlaningTests {
    @Test func windBounds() {
        #expect(cat(13.9, 18) == .soloManeuvers)
        #expect(cat(14, 18) == .soloPlaning)
        #expect(cat(18, 22) == .soloPlaning)
        #expect(cat(18.1, 22) == .clubOnly)
    }

    @Test func gustBounds() {
        #expect(cat(16, 22) == .soloPlaning)
        #expect(cat(16, 22.1) == .ashore)   // not club: west club starts at 18 kn
        #expect(cat(18, 22.1) == .clubOnly)
    }

    @Test func waveBounds() {
        #expect(cat(15, 20, wave: 0.99) == .soloPlaning)
        #expect(cat(15, 20, wave: 1.0) == .ashore)
    }

    @Test func sailAdvice() {
        #expect(engine.evaluate(hour(14.9, 20)).sail == "5,7 m²")
        #expect(engine.evaluate(hour(15, 20)).sail == "5,4 m²")
        var gusty = RulesConfig.defaults; gusty.planing.maxGust = 30; gusty.maxGustSpread = 12
        #expect(RulesEngine(config: gusty).evaluate(hour(15, 23.1)).sail == "5,0 m²")  // gusts > mean + 8: one down
        #expect(engine.evaluate(hour(15, 20, wave: 0.7)).sail == "5,0 m²")  // west waves: one down
        #expect(engine.evaluate(hour(12, 15, dir: [90])).sail == "6,2 m²")  // east too
        #expect(engine.evaluate(hour(21, 24, dir: [90])).sail == "5,0 m²")  // club: club chart
        #expect(engine.evaluate(hour(18, 26, dir: [90])).sail == "5,4 m²")
        #expect(engine.evaluate(hour(30, 40)).sail == nil)                  // ashore
        #expect(engine.evaluate(hour(16, 20)).board == "Windsurfer LT")
    }
}

@Suite("Seul – manœuvres (ouest)")
struct ManeuversTests {
    @Test func windBounds() {
        #expect(cat(9.9, 12) == .ashore)
        #expect(cat(10, 12) == .soloManeuvers)
        #expect(cat(13.9, 18) == .soloManeuvers)
    }

    @Test func gustBounds() {
        #expect(cat(12, 18) == .soloManeuvers)
        #expect(cat(12, 18.1) == .ashore)
    }

    @Test func waveBounds() {
        #expect(cat(12, 15, wave: 0.49) == .soloManeuvers)
        #expect(cat(12, 15, wave: 0.5) == .ashore)
    }
}

@Suite("Seul – vent d'est")
struct EastTests {
    @Test func windBounds() {
        #expect(cat(7.9, 12, dir: [90]) == .ashore)
        #expect(cat(8, 12, dir: [90]) == .soloEast)
        #expect(cat(14.9, 18, dir: [90]) == .soloEast)
        #expect(cat(15, 18, dir: [90]) == .clubOnly)
    }

    @Test func gustBounds() {
        #expect(cat(12, 18, dir: [90]) == .soloEast)
        #expect(cat(12, 18.1, dir: [90]) == .clubOnly)
    }

    @Test func wavesDoNotMatterButMustExist() {
        #expect(cat(10, 14, dir: [90], wave: 1.5) == .soloEast)
        #expect(cat(10, 14, dir: [90], wave: nil) == .ashore)
    }

    @Test func alwaysWarns() {
        let e = engine.evaluate(hour(10, 14, dir: [90]))
        #expect(e.warnings.contains(RulesConfig.defaults.east.warning))
    }
}

@Suite("Club uniquement")
struct ClubTests {
    @Test func eastCaps() {
        #expect(cat(24, 28, dir: [90]) == .clubOnly)
        #expect(cat(24.1, 28, dir: [90]) == .ashore)
        #expect(cat(20, 28.1, dir: [90]) == .ashore)
    }

    @Test func westCaps() {
        #expect(cat(24, 28) == .clubOnly)
        #expect(cat(24.1, 28) == .ashore)
        #expect(cat(20, 28.1) == .ashore)
        #expect(cat(20, 26, wave: 0.99) == .clubOnly)
        #expect(cat(20, 26, wave: 1.0) == .ashore)
    }

    @Test func showsMessage() {
        let e = engine.evaluate(hour(20, 25))
        #expect(e.warnings.contains("Seulement en créneau club avec moniteur et bateau"))
    }
}

@Suite("Déclassement par rafales")
struct GustSpreadTests {
    @Test func spreadOfTenIsKept() {
        #expect(cat(8, 18, dir: [90]) == .soloEast)      // spread exactly 10
    }

    @Test func spreadAboveTenDowngrades() {
        #expect(cat(18, 28.1, dir: [90]) == .ashore)     // over the gust cap anyway
        #expect(cat(15, 25.1, dir: [90]) == .ashore)     // club -> ashore
        #expect(cat(18, 28) == .clubOnly)                // spread 10, kept
        #expect(cat(18.5, 28.6) == .ashore)              // club -> ashore
    }

    @Test func soloFallsToClub() {
        // Relax gust caps so only the spread rule acts.
        var c = RulesConfig.defaults
        c.planing.maxGust = 40
        let e = RulesEngine(config: c).evaluate(hour(15, 25.5))
        #expect(e.category == .clubOnly)
        #expect(e.warnings.first?.hasPrefix("Vent instable") == true)
    }
}

@Suite("Données manquantes")
struct MissingDataTests {
    @Test func anyMissingValueIsAshore() {
        #expect(cat(nil, 18) == .ashore)
        #expect(cat(15, nil) == .ashore)
        #expect(cat(15, 18, dir: []) == .ashore)
        #expect(cat(15, 18, wave: nil) == .ashore)
    }

    @Test func modelsDisagreeingOnDirectionFollowArome() {
        let e = RulesEngine(config: .defaults).evaluate(hour(15, 18, dir: [250, 320]))
        #expect(e.category == .soloPlaning && e.limitLevel == .high)
        #expect(cat(12, 16, dir: [250, 90]) == .soloManeuvers)
    }
}

@Suite("Conditions limites")
struct LimitTests {
    @Test func eastAboveFifteenOrGustyIsLimit() {
        var c = RulesConfig.defaults
        c.east.maxWindExclusive = 22; c.east.maxGust = 27
        let e = RulesEngine(config: c)
        func ev(_ w: Double, _ g: Double) -> HourEvaluation {
            e.evaluate(HourSample(time: t0, wind: w, gust: g, directions: [90], wave: 1.2))
        }
        #expect(ev(12, 16).limitLevel == .none)
        #expect(ev(15, 18).limitLevel == .high && ev(15, 18).category == .soloEast)
        #expect(ev(12, 18.1).limitLevel == .high)
        #expect(ev(19.9, 26).limitLevel == .high)
        #expect(ev(20, 26).limitLevel == .limit)
        #expect(ev(20, 26).warnings.first?.hasPrefix("Conditions limites") == true)
        #expect(ev(17, 22).warnings.first?.hasPrefix("Limite haute") == true)
    }

    @Test func westWavesFromPointSeven() {
        #expect(!engine.evaluate(hour(15, 19, wave: 0.69)).limit)
        let e = engine.evaluate(hour(15, 19, wave: 0.7))
        #expect(e.limitLevel == .limit && e.category == .soloPlaning)
    }

    @Test func clubAndAshoreNeverFlagged() {
        #expect(!engine.evaluate(hour(20, 25)).limit)              // club
        #expect(!engine.evaluate(hour(15, 19, wave: 1.2)).limit)   // ashore
    }
}

@Suite struct DirectionDisagreementTests {
    let engine = RulesEngine(config: .defaults)

    /// 28/11: AROME gives east, ARPEGE north. AROME decides, the hour is flagged.
    @Test func aromeDecidesOtherModelFlags() {
        let e = engine.evaluate(HourSample(time: Date(), wind: 11, gust: 15, directions: [96, 2], wave: 0.8))
        #expect(e.category == .soloEast)
        #expect(e.limitLevel == .high)
        #expect(e.warnings.first?.hasPrefix("Direction incertaine") == true)
    }

    @Test func sameSectorNoFlag() {
        let e = engine.evaluate(HourSample(time: Date(), wind: 11, gust: 15, directions: [73, 90], wave: 0.8))
        #expect(e.category == .soloEast && e.limitLevel == .none)
    }

    @Test func aromeNorthStaysAshore() {
        let e = engine.evaluate(HourSample(time: Date(), wind: 11, gust: 15, directions: [2, 96], wave: 0.8))
        #expect(e.category == .ashore)
    }
}


