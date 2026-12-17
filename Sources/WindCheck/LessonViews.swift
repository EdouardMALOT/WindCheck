import SwiftUI
import WindCore

/// One-line verdict for the booked lesson.
struct LessonVerdictLabel: View {
    var advice: LessonAdvice

    var body: some View {
        switch advice.verdict {
        case .keep:
            Label("Garder \(Format.lessonTime(advice.booked))", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case let .move(to):
            Label("Décaler sur \(Format.lessonTime(to))", systemImage: "arrow.right.circle.fill")
                .foregroundStyle(.orange)
        case .waitForForecast:
            Label("Prévision pas encore disponible pour \(Format.lessonTime(advice.booked))", systemImage: "clock")
                .foregroundStyle(.secondary)
        case .waitForAlternatives:
            Label("\(Format.lessonTime(advice.booked)) s'annonce mauvais ; week-end pas encore prévu", systemImage: "hourglass")
                .foregroundStyle(.orange)
        case .allBad:
            Label("Mauvais partout : le club annulera probablement", systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
        }
    }
}

struct LessonOptionLine: View {
    var option: LessonOption
    var highlighted = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(option.rating.color).frame(width: 9, height: 9)
            Text(Format.lessonTime(option))
                .font(.callout.monospacedDigit().weight(highlighted ? .bold : .regular))
                .fixedSize()
            Text(option.rating.label).foregroundStyle(option.rating.color)
            if let w = option.minWind, let m = option.maxWind, let g = option.maxGust {
                Text("\(Format.knots(w))–\(Format.knots(m)) nds, raf. \(Format.knots(g))")
                    .foregroundStyle(.secondary)
            }
            if let d = option.direction {
                WindArrow(degrees: d).foregroundStyle(.secondary)
                Text(Compass.name(d)).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}

/// Compact block for the menu bar panel.
struct LessonSummary: View {
    var advice: LessonAdvice

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Cours collectif").font(.subheadline.bold())
            LessonVerdictLabel(advice: advice).font(.callout.weight(.medium))
            LessonOptionLine(option: advice.booked, highlighted: true)
            if case let .move(to) = advice.verdict { LessonOptionLine(option: to) }
            if advice.booked.longRange {
                Text("Tendance ECMWF seulement : à reconfirmer").font(.caption).foregroundStyle(.secondary)
            } else if advice.booked.lowConfidence, advice.booked.rating != .unavailable {
                Text("Au-delà de 48 h (ARPEGE seul) : à reconfirmer").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Full view in the main window: booked lesson and all alternatives.
struct LessonView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let advice = model.lessonAdvice {
            List {
                Section {
                    LessonVerdictLabel(advice: advice).font(.title3.weight(.semibold))
                    Text(explanation(advice)).foregroundStyle(.secondary)
                }
                Section("Créneau réservé") { OptionRow(option: advice.booked) }
                Section("Alternatives") {
                    ForEach(advice.alternatives) { o in
                        OptionRow(option: o, recommended: advice.verdict == .move(to: o))
                    }
                }
                Section {
                    Text(lessonLegend(model.config))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } else {
            ContentUnavailableView("Aucun cours réservé", systemImage: "calendar",
                                   description: Text("Ajouter un créneau réservé dans les Réglages."))
        }
    }

    private func explanation(_ a: LessonAdvice) -> String {
        switch a.verdict {
        case .keep: return "Aucune alternative n'est meilleure que le créneau réservé (\(a.booked.rating.label.lowercased()))."
        case let .move(to):
            return "Réservé : \(a.booked.rating.label.lowercased())\(a.booked.reason.isEmpty ? "" : " — \(a.booked.reason)"). \(Format.lessonTime(to)) : \(to.rating.label.lowercased())."
        case .waitForForecast: return "Le créneau réservé est au-delà de la prévision disponible."
        case .waitForAlternatives:
            return "Réservé : \(a.booked.rating.label.lowercased())\(a.booked.reason.isEmpty ? "" : " — \(a.booked.reason)"). Les alternatives ne sont pas encore prévues : l'app notifiera si l'une devient meilleure."
        case .allBad: return "Ni le créneau réservé ni les alternatives n'ont de conditions correctes."
        }
    }
}

private struct OptionRow: View {
    var option: LessonOption
    var recommended = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                LessonOptionLine(option: option, highlighted: recommended)
                if recommended { Text("recommandé").font(.caption.bold()).foregroundStyle(.orange) }
            }
            HStack(spacing: 12) {
                if !option.reason.isEmpty { Text(option.reason) }
                if option.maxWave != nil { Text("Vagues \(Format.wave(option.maxWave))") }
                if option.longRange { Text("Tendance ECMWF, à reconfirmer") }
                else if option.lowConfidence && option.rating != .unavailable { Text("ARPEGE seul, à reconfirmer") }
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.leading, 17)
        }
    }
}

/// Last observed wind and how far the model was over the last hours.
struct ModelCheckLine: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let check = model.modelCheck {
            let o = check.lastObservation
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text("Réel \(Format.hour.string(from: o.time)) (winds-up, différé) :")
                    Text("\(Format.knots(o.wind)) nds, raf. \(Format.knots(o.gust))")
                    if let d = o.direction { WindArrow(degrees: d); Text(Compass.name(d)) }
                }
                Text(biasText(check)).foregroundStyle(abs(check.meanBias) >= 4 ? .orange : .secondary)
            }
            .font(.caption)
        } else if let err = model.observationError {
            Text("Vent réel indisponible : \(err)").font(.caption).foregroundStyle(.secondary)
        }
        if let a = model.airport.last {
            HStack(spacing: 4) {
                Text("Aéroport \(Format.hour.string(from: a.time)) (temps réel) :")
                Text("\(Format.knots(a.wind)) nds\(a.gust > a.wind ? ", raf. \(Format.knots(a.gust))" : "")")
                if let d = a.direction { WindArrow(degrees: d); Text(Compass.name(d)) } else { Text("variable") }
            }
            .font(.caption)
            .help("Hyères-Le Palyvestre (METAR LFTH), dans les terres : souvent plus faible que la plage, surtout par mistral.")
        }
    }

    private func biasText(_ c: ModelCheck) -> String {
        let b = c.meanBias
        let span = c.hours > 1 ? "sur \(c.hours) h" : "sur 1 h"
        if abs(b) < 2 { return "Modèle fidèle au réel \(span) (écart \(String(format: "%+.0f", b)) nds)" }
        return b > 0 ? "Le modèle surestime de \(Int(b.rounded())) nds \(span)"
                     : "Le modèle sous-estime de \(Int((-b).rounded())) nds \(span) : prudence"
    }
}

private func lessonLegend(_ c: RulesConfig) -> String {
    let n = { (v: Double) in Format.knots(v) }
    var limits = "≤ \(n(c.club.maxWind)) nds, rafales ≤ \(n(c.club.maxGust)), vagues < \(Format.one(c.club.westMaxWaveExclusive)) m par ouest"
    if !c.clubIgnoresGustSpread { limits += ", écart rafales ≤ \(n(c.maxGustSpread))" }
    return "Chaque créneau est noté sur sa plus mauvaise heure. À note égale, le créneau réservé est gardé. Les limites sont celles du club ("
        + limits + ")" + (c.clubIgnoresSector ? "." : " ; nord et sud sont jugés non navigables.")
}
