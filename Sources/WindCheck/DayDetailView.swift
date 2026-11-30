import Charts
import SwiftUI
import WindCore

struct DayDetailView: View {
    var day: Date
    var body: some View {
        ScrollView { DayDetailContent(day: day) }
    }
}

struct DayDetailContent: View {
    @EnvironmentObject var model: AppModel
    var day: Date

    var body: some View {
        let evals = model.evaluations(on: day)
        let slots = model.slots(on: day)
        let c = model.config
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(Format.dayTitle(day)).font(.title2.bold())
                    if let d = model.daylight(on: day) {
                        Text("☀︎ \(Format.hour.string(from: d.sunrise)) – \(Format.hour.string(from: d.sunset))")
                            .foregroundStyle(.secondary)
                    }
                }

                let shown = evals.filter { shownHours.contains($0.sample.time) }
                VStack(spacing: 6) {
                    windChart(shown, slots, c).frame(height: 280)
                    hourStrip(shown, c).frame(height: 74)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.035)))

                if model.isPast(day) {
                    Label("Jour passé : prévision des runs les plus récents d'Open-Meteo pour chaque heure, comparée au vent mesuré (winds-up, en violet).",
                          systemImage: "clock.arrow.circlepath")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if slots.isEmpty {
                    Text("Aucun créneau ce jour.").foregroundStyle(.secondary)
                } else {
                    ForEach(slots) { SlotRow(slot: $0) }
                }

                Text("Détail horaire").font(.headline)
                HourTable(evals: evals)
            }
            .padding()
    }

    // MARK: charts

    /// Sessions only happen in daytime: 8 h – 18 h.
    private var shownHours: ClosedRange<Date> {
        let start = model.calendar.startOfDay(for: day)
        return start.addingTimeInterval(8 * 3600)...start.addingTimeInterval(18 * 3600)
    }

    /// Half an hour of margin so the 8 h and 18 h columns are not cut.
    private var dayDomain: ClosedRange<Date> {
        shownHours.lowerBound.addingTimeInterval(-1800)...shownHours.upperBound.addingTimeInterval(1800)
    }

    /// Hours outside the usable daylight window, within the shown range.
    private var nightRanges: [(Date, Date)] {
        let lo = dayDomain.lowerBound, hi = dayDomain.upperBound
        guard let d = model.daylight(on: day) else { return [(lo, hi)] }
        let open = d.sunrise.addingTimeInterval(Double(model.config.minutesAfterSunrise) * 60)
        let close = d.sunset.addingTimeInterval(-Double(model.config.minutesBeforeSunset) * 60)
        return [(lo, max(lo, open)), (min(hi, close), hi)].filter { $0.0 < $0.1 }
    }

    private func yTop(_ evals: [HourEvaluation], _ c: RulesConfig) -> Double {
        let peak = evals.compactMap(\.sample.gust).max() ?? 0
        return (max(peak, c.planing.maxGust) / 5).rounded(.up) * 5 + 5
    }

    private func windChart(_ evals: [HourEvaluation], _ slots: [Slot], _ c: RulesConfig) -> some View {
        let top = yTop(evals, c)
        return Chart {
            ForEach(nightRanges, id: \.0) { r in
                RectangleMark(xStart: .value("Début", r.0), xEnd: .value("Fin", r.1))
                    .foregroundStyle(Color.gray.opacity(0.07))
            }
            // Planing range of the west rules, very light.
            RectangleMark(yStart: .value("", c.planing.minWind), yEnd: .value("", c.planing.maxWind))
                .foregroundStyle(Color.green.opacity(0.06))

            // Slots: a soft wash plus a coloured bar along the top.
            ForEach(slots) { s in
                RectangleMark(xStart: .value("Début", s.start), xEnd: .value("Fin", s.end))
                    .foregroundStyle(s.category.color.opacity(0.08))
                RectangleMark(xStart: .value("Début", s.start), xEnd: .value("Fin", s.end),
                              yStart: .value("", top - 1.6), yEnd: .value("", top - 0.4))
                    .foregroundStyle(s.category.color)
                    .clipShape(Capsule())
                    .annotation(position: .bottom, alignment: .leading, spacing: 2) {
                        Label(s.category.label, systemImage: s.category.symbol)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(s.category.color)
                    }
            }

            // Mean–gust band.
            ForEach(evals, id: \.sample.time) { e in
                if let w = e.sample.wind, let g = e.sample.gust {
                    AreaMark(x: .value("Heure", e.sample.time),
                             yStart: .value("Moyen", w), yEnd: .value("Rafales", g))
                        .foregroundStyle(LinearGradient(colors: [Color.red.opacity(0.28), Color.orange.opacity(0.10)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                }
            }
            ForEach(evals, id: \.sample.time) { e in
                if let g = e.sample.gust {
                    LineMark(x: .value("Heure", e.sample.time), y: .value("Nœuds", g), series: .value("", "Rafales"))
                        .foregroundStyle(by: .value("Série", "Rafales"))
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                        .interpolationMethod(.monotone)
                }
            }
            ForEach(evals, id: \.sample.time) { e in
                if let w = e.sample.wind {
                    LineMark(x: .value("Heure", e.sample.time), y: .value("Nœuds", w), series: .value("", "Vent moyen"))
                        .foregroundStyle(by: .value("Série", "Vent moyen"))
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Heure", e.sample.time), y: .value("Nœuds", w))
                        .foregroundStyle(e.category.color)
                        .symbolSize(28)
                }
            }

            ForEach(model.observations(on: day).filter { shownHours.contains($0.time) }, id: \.time) { o in
                PointMark(x: .value("Heure", o.time), y: .value("Nœuds", o.wind))
                    .foregroundStyle(by: .value("Série", "Réel (winds-up)"))
                    .symbolSize(12)
            }
            ForEach(model.airport(on: day).filter { shownHours.contains($0.time) }, id: \.time) { o in
                PointMark(x: .value("Heure", o.time), y: .value("Nœuds", o.wind))
                    .foregroundStyle(by: .value("Série", "Aéroport"))
                    .symbol(.square)
                    .symbolSize(16)
            }
        }
        .chartForegroundStyleScale(["Vent moyen": Color.primary.opacity(0.85), "Rafales": Color.red.opacity(0.7),
                                    "Réel (winds-up)": Color.purple, "Aéroport": Color.brown])
        .chartLegend(position: .top, alignment: .trailing, spacing: 10)
        .chartYScale(domain: 0...top)
        .chartYAxis {
            AxisMarks(position: .leading, values: .stride(by: 5)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.secondary.opacity(0.25))
                AxisValueLabel { if let n = v.as(Double.self) { Text("\(Int(n))").frame(width: 24, alignment: .trailing) } }
            }
        }
        .chartYAxisLabel("nds", position: .topLeading)
        .chartXAxis { hourAxis }
        .chartXScale(domain: dayDomain)
    }

    /// One column per hour: direction arrow and wave height.
    private func hourStrip(_ evals: [HourEvaluation], _ c: RulesConfig) -> some View {
        Chart {
            ForEach(nightRanges, id: \.0) { r in
                RectangleMark(xStart: .value("Début", r.0), xEnd: .value("Fin", r.1))
                    .foregroundStyle(Color.gray.opacity(0.07))
            }
            ForEach(evals, id: \.sample.time) { e in
                if let d = e.sample.direction {
                    PointMark(x: .value("Heure", e.sample.time), y: .value("", 1))
                        .symbol {
                            VStack(spacing: 0) {
                                WindArrow(degrees: d).font(.callout.weight(.semibold))
                                Text(Compass.name(d)).font(.caption2)
                            }
                            .foregroundStyle(e.category.color)
                        }
                }
                if let w = e.sample.wave {
                    PointMark(x: .value("Heure", e.sample.time), y: .value("", 0))
                        .symbol {
                            VStack(spacing: 0) {
                                Image(systemName: "water.waves").font(.caption)
                                Text(Format.one(w)).font(.caption2.monospacedDigit())
                            }
                            .foregroundStyle(waveColor(w, c))
                        }
                }
            }
        }
        .chartYScale(domain: -0.6...1.6)
        .chartYAxis {
            // Invisible labels as wide as the wind chart's, so the columns line up.
            AxisMarks(position: .leading, values: [0.0]) { _ in
                AxisValueLabel { Text("30").frame(width: 24, alignment: .trailing).hidden() }
            }
        }
        .chartXAxis(.hidden)
        .chartXScale(domain: dayDomain)
    }

    private func waveColor(_ w: Double, _ c: RulesConfig) -> Color {
        if w >= c.limits.westWaveFrom { return .orange }
        if w >= c.planing.maxWaveExclusive * 0.6 { return .teal }
        return .cyan.opacity(0.7)
    }

    private var hourAxis: some AxisContent {
        AxisMarks(values: .stride(by: .hour, count: 1)) { v in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.secondary.opacity(0.15))
            if let d = v.as(Date.self), model.calendar.component(.hour, from: d) % 2 == 0 {
                AxisValueLabel { Text("\(model.calendar.component(.hour, from: d)) h") }
            }
        }
    }
}

struct HourTable: View {
    var evals: [HourEvaluation]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
            GridRow {
                Text("Heure"); Text("Vent / rafales"); Text("Direction"); Text("Vagues"); Text("Catégorie"); Text("Motif")
            }
            .font(.caption.bold())
            ForEach(evals, id: \.sample.time) { e in
                GridRow {
                    Text(Format.hour.string(from: e.sample.time))
                    Text("\(e.sample.wind.map(Format.knots) ?? "—") / \(e.sample.gust.map(Format.knots) ?? "—")")
                    if let d = e.sample.direction {
                        HStack(spacing: 4) { WindArrow(degrees: d); Text("\(Int(d))° \(Compass.name(d))") }
                    } else { Text("—") }
                    Text(Format.wave(e.sample.wave))
                    Text(e.category.label).foregroundStyle(e.category.color)
                    Text(((e.sample.isLongRange ? ["ECMWF (tendance)"] : []) + e.reasons + e.warnings.prefix(1)).joined(separator: " · "))
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                .font(.callout.monospacedDigit())
            }
        }
    }
}
