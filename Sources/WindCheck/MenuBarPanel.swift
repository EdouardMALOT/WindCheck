import AppKit
import SwiftUI
import WindCore

struct MenuBarPanel: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: model.best48h.symbol).foregroundStyle(model.best48h.color)
                Text(model.best48h == .ashore ? "Rien de navigable sous 48 h" : "Meilleur sous 48 h : \(model.best48h.label)")
                    .font(.headline)
            }

            if model.upcomingSlots.isEmpty {
                Text("Aucun créneau dans les 72 h.").foregroundStyle(.secondary)
            } else {
                ForEach(model.upcomingSlots.prefix(6)) { slot in
                    HStack(alignment: .top) {
                        Circle().fill(slot.category.color).frame(width: 9, height: 9).padding(.top, 4)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Format.slotTime(slot)).font(.callout.weight(.medium))
                            HStack(spacing: 4) {
                                Text("\(slot.category.label) · \(Format.knots(slot.maxWind))/\(Format.knots(slot.maxGust)) nds \(Compass.name(slot.direction))\(slot.sail.map { " (\($0))" } ?? "")")
                                    .foregroundStyle(.secondary)
                                if slot.limit {
                                    Image(systemName: slot.limitLevel.symbol).foregroundStyle(slot.limitLevel.color)
                                        .help(slot.limitLevel.label)
                                }
                            }
                            .font(.caption)
                        }
                    }
                }
            }

            if let advice = model.lessonAdvice {
                Divider()
                LessonSummary(advice: advice)
            }

            Divider()
            ObservationStrip()

            HStack(spacing: 10) {
                Button {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: { Image(systemName: "macwindow") }
                    .help("Ouvrir la fenêtre")
                WebcamButton()
                Button {
                    Task { await model.refresh() }
                } label: { Image(systemName: "arrow.clockwise") }
                    .help("Actualiser")
                    .disabled(model.isLoading)
                SettingsLink { Image(systemName: "gearshape") }
                    .help("Réglages")
                if model.isLoading { ProgressView().controlSize(.small) }
                if let f = model.forecast {
                    Label(Format.hour.string(from: f.fetchedAt), systemImage: "clock")
                        .font(.caption).foregroundStyle(.secondary)
                        .help("Prévision mise à jour \(Format.stamp.string(from: f.fetchedAt))")
                }
                if let err = model.lastError {
                    Image(systemName: "wifi.exclamationmark").foregroundStyle(.red).help(err)
                }
                Spacer()
                // Permanent notice, on hover; the main window shows it in full.
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .help("Aide à la décision. Vérifier sur place (vent réel, drapeaux, vigilance Météo-France). Téléphone en pochette étanche — urgence en mer : 196.")
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .help("Quitter")
            }
            .buttonStyle(.borderless)

        }
        .padding(14)
        .frame(width: 430)
    }
}

struct UpdateStatus: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: 6) {
            if model.isLoading { ProgressView().controlSize(.small) }
            if let f = model.forecast {
                Text("Mis à jour \(Format.stamp.string(from: f.fetchedAt))")
            } else {
                Text("Pas encore de prévision")
            }
            if let err = model.lastError {
                Text("· \(err)").foregroundStyle(.red).lineLimit(2)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Observed wind in one line: beach station (delayed) and airport (real time), plus the model warning.
struct ObservationStrip: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 14) {
                if let o = model.observations.last {
                    reading(o, icon: "beach.umbrella",
                            help: "Plage de l'Almanarre (winds-up, ~2 h de retard), mesure de \(Format.hour.string(from: o.time))")
                }
            }
            .font(.callout.monospacedDigit())
            if let c = model.modelCheck, abs(c.meanBias) >= 2 {
                Label(c.meanBias < 0 ? "Le modèle sous-estime de \(Int((-c.meanBias).rounded())) nds : prudence"
                                     : "Le modèle surestime de \(Int(c.meanBias.rounded())) nds",
                      systemImage: c.meanBias < 0 ? "exclamationmark.triangle.fill" : "arrow.down.right")
                    .font(.caption)
                    .foregroundStyle(c.meanBias < 0 ? .orange : .secondary)
            }
        }
    }

    private func waveText(direction: Double?) -> String {
        if let d = direction, RulesEngine(config: model.config).sector(for: d) == .east { return "–" }
        let now = Date()
        let wave = model.forecast?.hours.last { $0.time <= now }?.wave
        return wave.map { Format.one($0) + " m" } ?? "–"
    }

    private func reading(_ o: Observation, icon: String, help: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(.secondary)
            Text(o.gust > o.wind ? "\(Format.knots(o.wind))–\(Format.knots(o.gust))" : Format.knots(o.wind))
            Text("nds").foregroundStyle(.secondary)
            if let d = o.direction { WindArrow(degrees: d) } else { Text("var.").font(.caption).foregroundStyle(.secondary) }
            // Waves of the current hour; meaningless at the beach with an offshore wind.
            Image(systemName: "water.waves").foregroundStyle(.secondary).padding(.leading, 8)
            Text(waveText(direction: o.direction))
        }
        .help(help)
    }
}
