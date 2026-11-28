import Foundation
import Testing
@testable import WindCore

/// Builds a 1 Hz track from (seconds, heading, knots) legs.
private func track(_ legs: [(Int, Double, Double)]) -> [TrackPoint] {
    var lat = 43.07, lon = 6.125, t = Date(timeIntervalSince1970: 1_800_000_000)
    var pts: [TrackPoint] = []
    for (seconds, heading, knots) in legs {
        for _ in 0..<seconds {
            let m = knots / TrackAnalyzer.knotsPerMs
            lat += m * cos(heading * .pi / 180) / 111_320
            lon += m * sin(heading * .pi / 180) / (111_320 * cos(lat * .pi / 180))
            t += 1
            pts.append(TrackPoint(time: t, lat: lat, lon: lon, speed: m))
        }
    }
    return pts
}

/// Wind from 120° (ESE), legs north and south as at L'Almanarre.
@Suite struct ManeuverTests {
    let wind = 120.0

    @Test func jibeAtSpeed() throws {
        let m = try #require(ManeuverAnalyzer().analyze(track(
            [(60, 180, 5)] + stride(from: 200.0, through: 340, by: 20).map { (2, $0, 4.0) } + [(60, 355, 5)])))
        #expect(m.turns.count == 1 && m.successful == 1 && m.falls == 0)
        #expect(m.count(.jibe, windFrom: wind) == (1, 1))
        #expect(m.nonStop == 1)
    }

    @Test func uphaulTack() throws {
        // Heads up into the wind, stops 10 s while stepping round the mast, leaves north.
        let m = try #require(ManeuverAnalyzer().analyze(track(
            [(60, 180, 5), (3, 160, 3), (3, 140, 2), (3, 125, 1.2), (10, 300, 0.2), (3, 40, 1.5), (60, 0, 5)])))
        #expect(m.turns.count == 1 && m.successful == 1)
        #expect(m.falls == 0)
        #expect(m.count(.tack, windFrom: wind) == (1, 1))
        #expect(m.nonStop == 0)
    }

    @Test func fallKeepsCourse() throws {
        let m = try #require(ManeuverAnalyzer().analyze(track([(60, 0, 5), (20, 200, 0.1), (60, 5, 5)])))
        #expect(m.turns.isEmpty)
        #expect(m.falls == 1)
    }

    @Test func turnWithLongStopFails() throws {
        let m = try #require(ManeuverAnalyzer().analyze(track(
            [(60, 180, 5), (3, 140, 2), (90, 250, 0.2), (60, 0, 5)])))
        #expect(m.turns.count == 1 && m.successful == 0)
        #expect(m.falls == 1)
        #expect(m.successRate == 0)
    }

    @Test func stopsAtTheLaunchSpotAreNotFalls() throws {
        // Sails off, stops 20 m out (getting on), sails, comes back and stops at the beach.
        let m = try #require(ManeuverAnalyzer().analyze(track(
            [(8, 270, 5), (20, 0, 0.1), (60, 270, 5), (20, 0, 0.1), (60, 270, 5), (128, 90, 5), (20, 0, 0.1)])))
        #expect(m.falls == 1)   // only the one 150 m out
    }
}
