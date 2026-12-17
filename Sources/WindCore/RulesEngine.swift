import Foundation

/// Pure decision engine: one forecast hour in, one category out. No I/O.
public struct RulesEngine: Sendable {
    public var config: RulesConfig

    public init(config: RulesConfig) { self.config = config }

    public func sector(for degrees: Double) -> WindSector {
        if config.westSector.contains(degrees) { return .west }
        if config.eastSector.contains(degrees) { return .east }
        return .unassessed
    }

    public func evaluate(_ s: HourSample) -> HourEvaluation {
        guard let wind = s.wind, let gust = s.gust, !s.directions.isEmpty else {
            return ashore(s, sector: .unassessed, reason: "Données de vent manquantes")
        }
        guard let wave = s.wave else {
            return ashore(s, sector: s.direction.map(sector(for:)) ?? .unassessed,
                          reason: "Hauteur de vagues manquante")
        }

        // The first direction is AROME's when it covers the hour: at 1.3 km it sees the
        // local east flow that ARPEGE often misses. Another model disagreeing on the
        // sector does not discard the hour, it flags it.
        let main = sector(for: s.directions[0])
        var e = evaluate(s, wind: wind, gust: gust, wave: wave, sector: main)
        if e.category != .ashore, let other = s.directions.dropFirst().first(where: { sector(for: $0) != main }) {
            if e.category != .clubOnly { e.limitLevel = max(e.limitLevel, .high) }
            e.warnings.insert("Direction incertaine : un autre modèle donne \(Compass.name(other)) (\(Int(other))°)", at: 0)
        }
        return e
    }

    private func evaluate(_ s: HourSample, wind: Double, gust: Double, wave: Double,
                          sector: WindSector) -> HourEvaluation {
        var e = classify(s, wind: wind, gust: gust, wave: wave, sector: sector)
        let spread = gust - wind
        if spread > config.maxGustSpread && e.category != .ashore {
            let lower = e.category.downgraded
            e = lower == .clubOnly ? club(s, sector: sector) : ashore(s, sector: sector, reason: "")
            e.reasons = ["Vent instable : rafales − moyen = \(fmt(spread)) nds > \(fmt(config.maxGustSpread))"]
            e.warnings.insert("Vent instable (écart rafales \(fmt(spread)) nds) : catégorie déclassée", at: 0)
        }
        flagLimits(&e, wind: wind, gust: gust, wave: wave)
        if e.category != .ashore {
            let chart = e.category == .clubOnly ? config.clubSailChart : config.sailChart
            if let i = config.sailStep(in: chart, wind: wind, gust: gust, wave: wave, sector: sector) {
                e.sailStep = i
                e.sail = chart[i].sail
            }
        }
        return e
    }

    private func classify(_ s: HourSample, wind: Double, gust: Double, wave: Double,
                          sector: WindSector) -> HourEvaluation {
        let c = config
        switch sector {
        case .unassessed:
            return ashore(s, sector: sector, reason: "Secteur non évalué")

        case .west:
            let p = c.planing
            if wind >= p.minWind && wind <= p.maxWind && gust <= p.maxGust && wave < p.maxWaveExclusive {
                return HourEvaluation(sample: s, category: .soloPlaning, sector: sector,
                                      sail: nil, board: p.board, warnings: [], reasons: [])
            }
            let m = c.maneuvers
            if wind >= m.minWind && wind < m.maxWindExclusive && gust <= m.maxGust && wave < m.maxWaveExclusive {
                return HourEvaluation(sample: s, category: .soloManeuvers, sector: sector,
                                      sail: nil, board: m.board, warnings: [], reasons: [])
            }
            let k = c.club
            if wind >= k.westMinWind && wind <= k.maxWind && gust <= k.maxGust && wave < k.westMaxWaveExclusive {
                return club(s, sector: sector)
            }
            return ashore(s, sector: sector, reason: westReason(wind: wind, gust: gust, wave: wave))

        case .east:
            let e = c.east
            if wind >= e.minWind && wind < e.maxWindExclusive && gust <= e.maxGust {
                return HourEvaluation(sample: s, category: .soloEast, sector: sector,
                                      sail: nil, board: e.board, warnings: [e.warning], reasons: [])
            }
            let k = c.club
            if (wind >= k.eastMinWind || gust > k.eastGustTrigger) && wind <= k.maxWind && gust <= k.maxGust {
                return club(s, sector: sector)
            }
            if wind < e.minWind { return ashore(s, sector: sector, reason: "Vent d'est trop faible (< \(fmt(e.minWind)) nds)") }
            return ashore(s, sector: sector, reason: "Vent d'est trop fort (> \(fmt(k.maxWind)) nds ou rafales > \(fmt(k.maxGust)))")
        }
    }

    private func flagLimits(_ e: inout HourEvaluation, wind: Double, gust: Double, wave: Double) {
        guard [.soloPlaning, .soloManeuvers, .soloEast].contains(e.category) else { return }
        let l = config.limits
        let kn = { (v: Double) in fmt(v.rounded()) }
        if e.sector == .east {
            if wind >= l.eastWindLimitFrom {
                e.limitLevel = .limit
                e.warnings.insert("Conditions limites : vent de terre \(kn(wind)) nds, rafales \(kn(gust)) nds, sans waterstart, ne pas s'éloigner du bord", at: 0)
            } else if wind >= l.eastWindFrom || gust > l.eastGustAbove {
                e.limitLevel = .high
                e.warnings.insert("Limite haute : vent de terre \(kn(wind)) nds, rafales \(kn(gust)) nds", at: 0)
            }
        } else if e.sector == .west && wave >= l.westWaveFrom {
            e.limitLevel = .limit
            e.warnings.insert("Conditions limites : vagues \(String(format: "%.1f", wave).replacingOccurrences(of: ".", with: ",")) m", at: 0)
        }
    }

    private func westReason(wind: Double, gust: Double, wave: Double) -> String {
        let c = config
        if wind < c.maneuvers.minWind { return "Vent trop faible (< \(fmt(c.maneuvers.minWind)) nds)" }
        if wind > c.club.maxWind || gust > c.club.maxGust { return "Vent trop fort, même pour le club" }
        if wave >= c.club.westMaxWaveExclusive { return "Vagues ≥ \(fmt(c.club.westMaxWaveExclusive)) m" }
        if wave >= c.maneuvers.maxWaveExclusive && wind < c.planing.minWind { return "Vagues trop fortes pour les manœuvres" }
        return "Rafales trop fortes pour sortir seul"
    }

    private func club(_ s: HourSample, sector: WindSector) -> HourEvaluation {
        HourEvaluation(sample: s, category: .clubOnly, sector: sector, sail: nil,
                       board: config.club.board, warnings: [config.club.message], reasons: [])
    }

    private func ashore(_ s: HourSample, sector: WindSector, reason: String) -> HourEvaluation {
        HourEvaluation(sample: s, category: .ashore, sector: sector, sail: nil, board: nil,
                       warnings: [], reasons: reason.isEmpty ? [] : [reason])
    }
}

func fmt(_ v: Double) -> String {
    v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
}
