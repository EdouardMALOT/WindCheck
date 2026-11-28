import Foundation

/// Direction changes and falls read from a 1 Hz track. Built for a long board sailed
/// with uphaul starts: a tack goes through a near stop, a fall is a stop that is not
/// part of a turn. These are estimates, not a log.
public struct Turn: Codable, Equatable, Sendable {
    public var time: Date
    public var fromCourse: Double
    public var toCourse: Double
    public var seconds: Double          // from leaving the old course to holding the new one
    public var success: Bool
    /// Never below 1 kn for 3 s: what Hoolan calls a successful transition.
    public var nonStop: Bool?
    public var headings: [Double]       // headings while still moving (≥ 1 kn) during the turn

    /// Tack if the board pointed into the wind on the way, jibe if it pointed downwind.
    public func kind(windFrom w: Double) -> TurnKind? {
        guard !headings.isEmpty else { return nil }
        let up = headings.map { abs(angleDiff($0, w)) }.min()!
        let down = headings.map { abs(angleDiff($0, w + 180)) }.min()!
        guard min(up, down) <= 45 else { return nil }
        return up <= down ? .tack : .jibe
    }
}

public enum TurnKind: Sendable { case tack, jibe }

public struct ManeuverStats: Codable, Equatable, Sendable {
    public var turns: [Turn]
    public var falls: Int
    /// Analyzer version that produced these figures; older ones are recomputed.
    public var version: Int?

    public var successful: Int { turns.filter(\.success).count }
    public var nonStop: Int { turns.filter { $0.nonStop == true }.count }
    public var successRate: Double? { turns.isEmpty ? nil : Double(successful) / Double(turns.count) }

    /// (done, successful) for one kind; nil wind means it cannot be told.
    public func count(_ kind: TurnKind, windFrom w: Double?) -> (Int, Int) {
        guard let w else { return (0, 0) }
        let t = turns.filter { $0.kind(windFrom: w) == kind }
        return (t.count, t.filter(\.success).count)
    }
}

public struct ManeuverAnalyzer: Sendable {
    /// Bumped whenever stored track figures must be recomputed (3: heart rate in the 10 s series).
    public static let version = 3
    public var movingSpeed = 2.0          // knots: sailing
    public var stoppedSpeed = 0.8         // knots: stopped (in the water or standing)
    public var minStop: TimeInterval = 8
    public var minRun: TimeInterval = 15  // a straight run shorter than this is part of a turn
    public var minTurnAngle = 100.0
    public var maxTurnSeconds: TimeInterval = 45
    public var maxStopInTurn: TimeInterval = 20
    /// Stops this close to where the track starts or ends are getting in or out, not falls.
    public var shoreRadius = 100.0

    public init() {}

    public func analyze(_ raw: [TrackPoint]) -> ManeuverStats? {
        var pts: [TrackPoint] = []
        for p in raw.sorted(by: { $0.time < $1.time }) where pts.last.map({ p.time.timeIntervalSince($0.time) >= 0.5 }) ?? true {
            pts.append(p)
        }
        let n = pts.count
        guard n >= 30 else { return nil }
        func t(_ i: Int) -> Date { pts[i].time }
        func gap(_ i: Int, _ j: Int) -> TimeInterval { t(j).timeIntervalSince(t(i)) }

        // Speed in knots: the watch's when present, positions otherwise; 3-point median.
        let rawKn: [Double] = (0..<n).map { i in
            if let v = pts[i].speed { return v * TrackAnalyzer.knotsPerMs }
            guard i > 0, gap(i - 1, i) > 0 else { return 0 }
            return TrackAnalyzer.distance(pts[i - 1], pts[i]) / gap(i - 1, i) * TrackAnalyzer.knotsPerMs
        }
        let kn: [Double] = (0..<n).map { i in
            let w = rawKn[max(0, i - 1)...min(n - 1, i + 1)].sorted()
            return w[w.count / 2]
        }
        // Course over ±2 points.
        let course: [Double] = (0..<n).map { bearing(pts[max(0, $0 - 2)], pts[min(n - 1, $0 + 2)]) }

        // Stops: long enough, right after sailing.
        var stops: [ClosedRange<Int>] = []
        var i = 0
        while i < n {
            guard kn[i] < stoppedSpeed else { i += 1; continue }
            var j = i
            while j + 1 < n && kn[j + 1] < stoppedSpeed { j += 1 }
            if gap(i, j) >= minStop && (kn[max(0, i - 6)..<i].max() ?? 0) >= movingSpeed { stops.append(i...j) }
            i = j + 1
        }

        // Straight runs: moving points whose course stays close to the run's recent course.
        var runs: [[Int]] = []
        var cur: [Int] = []
        for k in 0..<n where kn[k] >= movingSpeed {
            if let last = cur.last, gap(last, k) <= 8 {
                let recent = circularMean(cur.suffix(10).map { course[$0] })
                let older = cur.count >= 10 ? circularMean(cur.suffix(15).prefix(10).map { course[$0] }) : recent
                if abs(angleDiff(recent, course[k])) <= 45 && abs(angleDiff(older, course[k])) <= 60 {
                    cur.append(k); continue
                }
            }
            if !cur.isEmpty { runs.append(cur) }
            cur = [k]
        }
        if !cur.isEmpty { runs.append(cur) }
        runs = runs.filter { gap($0.first!, $0.last!) >= minRun }

        var turns: [Turn] = []
        var turnSpans: [ClosedRange<Int>] = []
        for (r1, r2) in zip(runs, runs.dropFirst()) {
            let c1 = circularMean(r1.map { course[$0] }), c2 = circularMean(r2.map { course[$0] })
            guard abs(angleDiff(c1, c2)) >= minTurnAngle else { continue }
            let a = r1.last { abs(angleDiff(c1, course[$0])) < 30 } ?? r1.last!
            let b = r2.first { abs(angleDiff(c2, course[$0])) < 30 } ?? r2.first!
            let longStop = stops.contains { $0.overlaps(a...b) && gap($0.lowerBound, $0.upperBound) > maxStopInTurn }
            let success = gap(a, b) <= maxTurnSeconds && !longStop
            var slow = 0.0, slowest = 0.0
            for k in a..<b {
                slow = kn[k] < 1 ? slow + gap(k, k + 1) : 0
                slowest = max(slowest, slow)
            }
            turns.append(Turn(time: t(a), fromCourse: c1, toCourse: c2, seconds: gap(a, b), success: success,
                              nonStop: slowest < 3,
                              headings: (a...b).filter { kn[$0] >= 1 }.map { course[$0] }))
            if success { turnSpans.append(a...b) }
        }
        // A stop inside a successful turn is the turn itself (uphaul tack), not a fall.
        let ends = [pts[0], pts[n - 1]]
        let falls = stops.filter { s in
            !turnSpans.contains { $0.overlaps(s) }
                && !ends.contains { TrackAnalyzer.distance($0, pts[s.lowerBound]) <= shoreRadius }
        }.count
        return ManeuverStats(turns: turns, falls: falls, version: Self.version)
    }
}

func angleDiff(_ a: Double, _ b: Double) -> Double {
    var d = (b - a).truncatingRemainder(dividingBy: 360)
    if d > 180 { d -= 360 }
    if d < -180 { d += 360 }
    return d
}

func circularMean(_ degrees: [Double]) -> Double {
    let x = degrees.reduce(0) { $0 + cos($1 * .pi / 180) }
    let y = degrees.reduce(0) { $0 + sin($1 * .pi / 180) }
    return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
}

func bearing(_ a: TrackPoint, _ b: TrackPoint) -> Double {
    let la1 = a.lat * .pi / 180, la2 = b.lat * .pi / 180, dLon = (b.lon - a.lon) * .pi / 180
    let y = sin(dLon) * cos(la2)
    let x = cos(la1) * sin(la2) - sin(la1) * cos(la2) * cos(dLon)
    return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
}
