import Foundation
import Testing
@testable import WindCore

@Suite("NotificationPlanner")
struct NotificationPlannerTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func slot(_ startH: Double, _ endH: Double, _ c: SessionCategory = .soloPlaning) -> Slot {
        Slot(start: now.addingTimeInterval(startH * 3600), end: now.addingTimeInterval(endH * 3600),
             category: c, sector: .west, maxWind: 15, maxGust: 19, direction: 250, maxWave: 0.3,
             sail: nil, board: nil, warnings: [])
    }

    func eval(_ h: Double, _ c: SessionCategory) -> HourEvaluation {
        HourEvaluation(sample: HourSample(time: now.addingTimeInterval(h * 3600), wind: 12, gust: 15,
                                          directions: [250], wave: 0.3),
                       category: c, sector: .west, sail: nil, board: nil, warnings: [], reasons: [])
    }

    func run(_ slots: [Slot], _ notified: [NotifiedSlot], evals: [HourEvaluation] = []) -> ([NotificationEvent], [NotifiedSlot]) {
        let r = NotificationPlanner.plan(slots: slots, evaluations: evals, notified: notified,
                                         categories: [.soloPlaning], horizonHours: 72, now: now)
        return (r.events, r.notified)
    }

    @Test func newSlotNotifiedOnce() {
        let (e1, n1) = run([slot(10, 12)], [])
        #expect(e1 == [.new(slot(10, 12))])
        let (e2, _) = run([slot(10, 12)], n1)
        #expect(e2.isEmpty)
    }

    @Test func resizedSlotIsNotNew() {
        let (_, n1) = run([slot(10, 12)], [])
        let (e2, n2) = run([slot(11, 14)], n1)
        #expect(e2.isEmpty)
        #expect(n2 == [NotifiedSlot(category: .soloPlaning, start: slot(11, 14).start, end: slot(11, 14).end)])
    }

    @Test func beyondHorizonOrOtherCategoryIgnored() {
        #expect(run([slot(73, 75)], []).0.isEmpty)
        #expect(run([slot(10, 12, .soloManeuvers)], []).0.isEmpty)
    }

    @Test func downgradedSlotReported() {
        let (_, n1) = run([slot(10, 12)], [])
        let (e2, n2) = run([slot(10, 12, .soloManeuvers)], n1, evals: [eval(10, .soloManeuvers), eval(11, .soloManeuvers)])
        #expect(e2 == [.downgraded(n1[0], now: .soloManeuvers)])
        #expect(n2.isEmpty)
    }

    @Test func cancelledSlotReportedAsAshore() {
        let (_, n1) = run([slot(10, 12)], [])
        let (e2, _) = run([], n1)
        #expect(e2 == [.downgraded(n1[0], now: .ashore)])
    }

    @Test func pastSlotDroppedSilently() {
        let past = NotifiedSlot(category: .soloPlaning, start: now.addingTimeInterval(-3 * 3600), end: now)
        let (e, n) = run([], [past])
        #expect(e.isEmpty && n.isEmpty)
    }
}
