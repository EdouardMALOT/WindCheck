import Foundation

/// Plain-text (Markdown) dump of every session, meant to be pasted into an AI chat:
/// the figures, how they were measured, and the rules the app applies.
public enum SessionAIExport {
    public static func text(_ sessions: [WindSession], config: RulesConfig, profile: String,
                            calorieFactor: Double, generatedAt: Date = Date()) -> String {
        let tz = TimeZone(identifier: "Europe/Paris")!
        func fmt(_ f: String) -> DateFormatter {
            let d = DateFormatter(); d.locale = Locale(identifier: "fr_FR"); d.timeZone = tz; d.dateFormat = f; return d
        }
        let dayF = fmt("EEEE d MMMM yyyy"), hm = fmt("HH:mm"), hms = fmt("HH:mm:ss"), stamp = fmt("yyyy-MM-dd HH:mm")
        func n(_ v: Double?, _ digits: Int = 1) -> String {
            guard let v else { return "—" }
            return String(format: "%.\(digits)f", v)
        }
        func dir(_ d: Double?) -> String { d.map { "\(Compass.name($0)) (\(Int($0.rounded()))°)" } ?? "—" }

        let ordered = sessions.sorted { $0.stats.start < $1.stats.start }
        var o: [String] = []
        o.append("# Sessions de windsurf – \(config.spot.name)")
        o.append("")
        o.append("Export de l'app WindCheck du \(stamp.string(from: generatedAt)), \(ordered.count) sessions, de la plus ancienne à la plus récente. Heures en heure de Paris, vitesses en nœuds.")
        o.append("")
        o.append("## Pratiquant")
        o.append(profile.isEmpty ? "Non renseigné." : profile)
        o.append("")
        o.append("## Comment lire les chiffres")
        o.append("""
        - Trace : GPX de la montre (Hoolan à 1 point/s, ou Waterspeed plus ancien à ~1 point/4 s). Session « journal » = notée à la main, sans trace.
        - Vmax 2 s / 10 s : meilleure vitesse moyenne sur 2 s / 10 s. Vmax montre : maximum affiché par la montre.
        - Planing : temps passé au-dessus du seuil de planing indiqué. Sur l'eau : temps à ≥ 2 nds.
        - Virage : passage d'un bord droit (≥ 15 s, ≥ 2 nds) à un autre dont le cap diffère d'au moins 100°.
          Réussi = nouveau bord tenu en ≤ 45 s sans arrêt de plus de 20 s. Sans arrêt = jamais sous 1 nd pendant 3 s.
          Virement / empannage : selon que la planche a pointé vers le vent ou sous le vent pendant le virage.
        - Chute ou arrêt : arrêt (< 0,8 nd pendant ≥ 8 s juste après avoir navigué) hors virage réussi et à plus de 100 m du point de départ/arrivée.
        - Vent prévu : prévision Open-Meteo (AROME HD, sinon ARPEGE/ECMWF), le modèle le plus fort l'emporte. Vent mesuré : balise winds-up de l'Almanarre (moyenne, rafale).
        - Kcal : valeur de la montre si saisie, sinon estimation à partir de la fréquence cardiaque (marquée « estimées »).
        - « L'app aurait dit » : règles actuelles de l'app rejouées sur la prévision du jour (catégories : À terre, Club uniquement, Seul – vent d'est, Seul – manœuvres, Seul – planing).
        """)
        o.append("")

        for s in ordered {
            let st = s.stats, w = s.weather
            let day = dayF.string(from: st.start), title = day.prefix(1).uppercased() + day.dropFirst()
            let time = s.hasTrack || s.timeKnown == true ? " \(hm.string(from: st.start))–\(hm.string(from: st.end))" : ""
            o.append("## \(title)\(time)")
            o.append("- Type : \(s.hasTrack ? "trace GPS (\(s.fileName))" : "journal, sans trace")\(s.activity.map { " · \($0)" } ?? "")")
            if st.durationMinutes > 0 { o.append("- Durée : \(n(st.durationMinutes, 0)) min") }
            o.append("- Contexte : \(s.context.label)")
            var gear = [s.board.isEmpty ? nil : "planche \(s.board)",
                        s.sailSize.map { "voile \(n($0)) m²" }, s.sailName.isEmpty ? nil : s.sailName].compactMap { $0 }
            if s.harness { gear.append("harnais") }
            if !gear.isEmpty { o.append("- Matériel : \(gear.joined(separator: ", "))") }
            if s.feeling > 0 { o.append("- Ressenti : \(s.feeling)/5") }
            if let r = s.reportedWind, !r.isEmpty { o.append("- Vent noté : \(r)\(s.reportedDirection.map { " \($0)" } ?? "")") }
            if let r = s.reportedSea, !r.isEmpty { o.append("- Mer notée : \(r)") }
            if !s.hasTrack, let v = s.reportedMaxSpeed { o.append("- Vmax notée : \(n(v)) nds") }
            if !s.notes.isEmpty { o.append("- Notes : \(s.notes.replacingOccurrences(of: "\n", with: " / "))") }

            if s.hasTrack {
                o.append("- Distance \(n(st.distanceKm, 2)) km · sur l'eau \(n(st.movingMinutes, 0)) min · planing \(n(st.planingMinutes, 1)) min (seuil \(n(st.planingThreshold)) nds\(st.planingRuns.map { ", \($0) glisses" } ?? ""))")
                o.append("- Vitesse : Vmax 2 s \(n(st.maxSpeed2s)) · Vmax 10 s \(n(st.maxSpeed10s)) · Vmax montre \(n(st.deviceMaxSpeed)) · moyenne en mouvement \(n(st.averageMovingSpeed)) nds")
                if st.heartRateAverage != nil { o.append("- Cardio : moyenne \(n(st.heartRateAverage, 0)) bpm, max \(n(st.heartRateMax, 0)) bpm") }
            }
            if let c = s.calories(factor: calorieFactor) {
                o.append("- Calories : \(n(c.kcal, 0)) kcal\(c.estimated ? " (estimées)" : " (montre)")")
            }

            if let w {
                o.append("- Vent prévu : moyen \(n(w.modelWindMean)) · max \(n(w.modelWindMax)) · rafales \(n(w.modelGustMax)) nds · \(dir(w.modelDirection)) · vagues max \(n(w.waveMax)) m")
                if w.observedWindMean != nil {
                    o.append("- Vent mesuré : moyen \(n(w.observedWindMean)) · max \(n(w.observedWindMax)) · rafales \(n(w.observedGustMax)) nds · \(dir(w.observedDirection))")
                }
            }
            if let v = SessionVerdict.evaluate(s, config: config) {
                var line = "- L'app aurait dit\(v.wholeDay ? " (meilleur créneau du jour)" : "") : \(v.category.label)"
                if v.limit { line += " (\(v.limitLevel.label))" }
                if let r = v.lessonRating { line += " · cours : \(r.label.lowercased())" }
                if !v.reason.isEmpty { line += " — \(v.reason)" }
                o.append(line)
            }

            let windFrom = w?.observedDirection ?? w?.modelDirection
            if let m = st.maneuvers {
                let (tk, tkOk) = m.count(.tack, windFrom: windFrom), (jb, jbOk) = m.count(.jibe, windFrom: windFrom)
                o.append("- Manœuvres : \(m.turns.count) virages, \(m.successful) réussis, \(m.nonStop) sans arrêt · virements \(tkOk)/\(tk) · empannages \(jbOk)/\(jb) · chutes ou arrêts : \(m.falls)")
                if !m.turns.isEmpty {
                    o.append("")
                    o.append("Virages (heure, type, durée, résultat, cap avant → après) :")
                    for t in m.turns {
                        let kind: String = switch windFrom.flatMap({ t.kind(windFrom: $0) }) {
                        case .tack: "virement"
                        case .jibe: "empannage"
                        case nil: "indéterminé"
                        }
                        o.append("- \(hms.string(from: t.time)) \(kind), \(n(t.seconds, 0)) s, \(t.success ? "réussi" : "raté")\(t.nonStop == true ? ", sans arrêt" : ""), \(Int(t.fromCourse.rounded()))° → \(Int(t.toCourse.rounded()))°")
                    }
                }
            }

            if let hours = w?.hours, s.hasTrack || s.timeKnown == true {
                let shown = hours.filter { $0.time >= st.start.addingTimeInterval(-3600) && $0.time <= st.end.addingTimeInterval(3600) }
                if !shown.isEmpty {
                    o.append("")
                    o.append("Prévision heure par heure (vent / rafales nds, direction, vagues m) :")
                    for h in shown {
                        o.append("- \(hm.string(from: h.time)) \(n(h.wind))/\(n(h.gust)) \(dir(h.directions.first)) \(n(h.wave)) m")
                    }
                }
            }
            if let obs = w?.observations, !obs.isEmpty {
                o.append("")
                o.append("Vent mesuré winds-up (heure, moyen / rafale nds, direction) :")
                for ob in obs { o.append("- \(hm.string(from: ob.time)) \(n(ob.wind))/\(n(ob.gust)) \(dir(ob.direction))") }
            }
            if !s.speeds.isEmpty {
                o.append("")
                o.append("Vitesse minute par minute (heure, moyenne / max des moyennes 10 s en nds, FC moyenne) :")
                let byMinute = Dictionary(grouping: s.speeds) { Int($0.time.timeIntervalSince1970 / 60) }
                for k in byMinute.keys.sorted() {
                    let g = byMinute[k]!
                    let hr = g.compactMap(\.heartRate)
                    let avg = g.map(\.knots).reduce(0, +) / Double(g.count)
                    o.append("- \(hm.string(from: Date(timeIntervalSince1970: Double(k * 60)))) \(n(avg))/\(n(g.map(\.knots).max()))\(hr.isEmpty ? "" : " FC \(n(hr.reduce(0, +) / Double(hr.count), 0))")")
                }
            }
            o.append("")
        }

        o.append("## Règles de l'app (réglages actuels, JSON)")
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(config), let json = String(data: data, encoding: .utf8) {
            o.append("```json"); o.append(json); o.append("```")
        }
        return o.joined(separator: "\n") + "\n"
    }
}
