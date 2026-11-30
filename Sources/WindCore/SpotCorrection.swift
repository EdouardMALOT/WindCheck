import Foundation

/// Correction of the Météo-France forecast for L'Almanarre, measured against the winds-up station
/// (analysis/model-vs-windsup, 28/02/2025 → 29/11/2026, 10 h–18 h). Sectors use AROME's direction,
/// as the app does. Two biases came out clear and stable from one year to the next:
/// - north-west: the real wind is stronger than announced (about −2.8 kn on the mean wind,
///   −3.0 kn on AROME HD's gusts): both are raised;
/// - east: AROME HD's gusts are too strong (about +1.8 kn, up to +3 kn above 16 kn): they are lowered.
/// Other sectors need no correction. The ECMWF fallback is left as it is: the corrections were
/// fitted on AROME HD/ARPEGE only.
public enum SpotCorrection {
    /// North-west sector, 45° wide (292.5° ..< 337.5°).
    public static let northWest: Range<Double> = 292.5..<337.5
    /// East sector, 45° wide (67.5° ..< 112.5°).
    public static let east: Range<Double> = 67.5..<112.5

    /// real ≈ a + b × forecast. Wind: max of AROME HD/ARPEGE. Gusts: AROME HD's (never below the wind).
    /// North-west, fitted on 218 hours: wind and gusts only ever raised.
    public static let windA = 0.49, windB = 1.16
    public static let gustA = 0.0, gustB = 1.13
    /// East, fitted on 1 545 hours: gusts only ever lowered (MAE 3.1 → 2.65 kn, cross-validated by day).
    public static let eastGustA = 0.69, eastGustB = 0.88

    public static func applies(direction: Double?) -> Bool {
        guard let d = direction.map(normalized) else { return false }
        return northWest.contains(d) || east.contains(d)
    }

    /// Corrected mean wind and gust; the gust always stays ≥ the wind.
    public static func adjust(wind: Double?, gust: Double?, direction: Double?) -> (wind: Double?, gust: Double?) {
        guard let d = direction.map(normalized) else { return (wind, gust) }
        var w = wind, g = gust
        if northWest.contains(d) {
            w = wind.map { max($0, windA + windB * $0) }
            g = gust.map { max($0, gustA + gustB * $0) }
        } else if east.contains(d) {
            g = gust.map { min($0, eastGustA + eastGustB * $0) }
        } else {
            return (wind, gust)
        }
        if let wv = w, let gv = g, gv < wv { g = wv }
        return (w, g)
    }

    private static func normalized(_ d: Double) -> Double {
        let r = d.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }
}
