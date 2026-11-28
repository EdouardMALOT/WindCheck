import Charts
import SwiftUI
import WindCore

/// Figures across all sessions, oldest first, to see whether things improve.
struct ProgressionView: View {
    var sessions: [WindSession]
    var body: some View { ScrollView { ProgressionContent(sessions: sessions) } }
}

/// Separate from the ScrollView so the dev snapshot can render it.
struct ProgressionContent: View {
    var sessions: [WindSession]

    private struct Point: Identifiable {
        var id: UUID
        var date: Date
        var value: Double
        var tracked: Bool
    }

    private var ordered: [WindSession] { sessions.sorted { $0.stats.start < $1.stats.start } }

    private func points(_ value: (WindSession) -> Double?) -> [Point] {
        ordered.compactMap { s in value(s).map { Point(id: s.id, date: s.stats.start, value: $0, tracked: s.hasTrack) } }
    }

    var body: some View {
        let tracked = ordered.filter(\.hasTrack)
        let hours = ordered.reduce(0) { $0 + $1.stats.durationMinutes } / 60
        let best = ordered.compactMap(\.bestMaxSpeed).max()
        let turns = tracked.compactMap(\.stats.maneuvers).flatMap(\.turns)
        VStack(alignment: .leading, spacing: 18) {
                Text("Progression").font(.title2.bold())
                HStack(spacing: 28) {
                    stat("Sessions", "\(ordered.count)", "\(tracked.count) avec trace")
                    stat("Sur l'eau", "\(Format.one(hours)) h", nil)
                    stat("Meilleure Vmax", best.map { "\(Format.one($0)) nds" } ?? "—", nil)
                    stat("Virages réussis", turns.isEmpty ? "—" : "\(Int((Double(turns.filter(\.success).count) / Double(turns.count) * 100).rounded())) %",
                         turns.isEmpty ? nil : "\(turns.filter(\.success).count)/\(turns.count) au total")
                }
                chart("Vmax (10 s)", unit: "nds", color: .blue, points(\.bestMaxSpeed),
                      note: "Les sessions du journal (sans trace) sont en creux.")
                chart("Temps en planing", unit: "min", color: .orange,
                      points { $0.hasTrack ? $0.stats.planingMinutes : nil })
                chart("Virages réussis", unit: "%", color: .green, points { s in
                    s.stats.maneuvers?.successRate.map { $0 * 100 }
                }, domain: 0...100)
                chart("Chutes par heure", unit: "/h", color: .red, points { s in
                    guard let m = s.stats.maneuvers, s.stats.durationMinutes >= 10 else { return nil }
                    return Double(m.falls) / (s.stats.durationMinutes / 60)
                }, note: "Arrêts hors virage, loin du point de départ. Plus bas, c'est mieux.")
        }
        .padding()
    }

    /// All charts share the same dates, with room for the points at both ends.
    private var xDomain: ClosedRange<Date> {
        let first = ordered.first?.stats.start ?? Date(), last = ordered.last?.stats.start ?? Date()
        let pad = max(86_400, last.timeIntervalSince(first) * 0.03)
        return first.addingTimeInterval(-pad)...last.addingTimeInterval(pad)
    }

    private func stat(_ title: String, _ value: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
            if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder
    private func chart(_ title: String, unit: String, color: Color, _ pts: [Point],
                       domain: ClosedRange<Double>? = nil, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Text(unit).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let last = pts.last {
                    Text("dernière : \(Format.one(last.value)) \(unit)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if pts.isEmpty {
                Text("Pas encore de données").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                Chart {
                    ForEach(pts) { p in
                        LineMark(x: .value("Date", p.date), y: .value(title, p.value))
                            .foregroundStyle(color.opacity(0.5))
                    }
                    ForEach(pts) { p in
                        PointMark(x: .value("Date", p.date), y: .value(title, p.value))
                            .foregroundStyle(p.tracked ? color : color.opacity(0.35))
                            .symbolSize(p.tracked ? 50 : 35)
                    }
                    if pts.count >= 3 {
                        let mean = pts.map(\.value).reduce(0, +) / Double(pts.count)
                        RuleMark(y: .value("Moyenne", mean))
                            .foregroundStyle(Color.gray.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .annotation(position: .top, alignment: .leading) {
                                Text("moy. \(Format.one(mean))").font(.caption2).foregroundStyle(.secondary)
                            }
                    }
                }
                .chartXScale(domain: xDomain)
                .chartYScale(domain: domain ?? 0...max(1, (pts.map(\.value).max() ?? 1) * 1.15))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) {
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    }
                }
                .frame(height: 150)
            }
            if let note { Text(note).font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }
}
