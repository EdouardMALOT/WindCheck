import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers
import WindCore

private let gpxType = UTType(filenameExtension: "gpx") ?? .xml
let riderProfileKey = "riderProfile"
let defaultRiderProfile = "80 kg. Pas encore de waterstart : départs à la tire-veille. Navigue seul sur Windsurfer LT, ou en cours collectif avec les planches du club (Funboard Center). Objectif : progresser en planing et en manœuvres en sécurité."
let boardPresets = ["Windsurfer LT", "148 L sans dérive", "Techno 160 D"]

/// Session log: list on the left, the selected session on the right.
struct SessionsView: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: Set<UUID> = []
    @State private var importing = false
    @State private var dropTargeted = false
    @AppStorage(riderProfileKey) private var riderProfile = defaultRiderProfile

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                if model.sessions.isEmpty {
                    ContentUnavailableView {
                        Label("Aucune session", systemImage: "figure.sailing")
                    } description: {
                        Text("Dans Waterspeed, exporte une session en GPX, puis glisse le fichier ici ou utilise « Importer ».")
                    } actions: {
                        Button("Importer un GPX…") { importing = true }
                    }
                } else {
                    Table(model.sessions, selection: $selection) {
                        TableColumn("Date") { s in Text(sessionDate(s)) }
                            .width(min: 110, ideal: 120)
                        TableColumn("") { s in
                            Image(systemName: s.hasTrack ? "applewatch" : "square.and.pencil")
                                .foregroundStyle(.secondary)
                                .help(s.hasTrack ? "Enregistrée (GPX)" : "Notée dans le journal")
                        }.width(18)
                        TableColumn("Planing") { s in Text(s.hasTrack ? planingTime(s.stats.planingMinutes) : "—") }.width(55)
                        TableColumn("Vmax") { s in Text(s.bestMaxSpeed.map { "\(Format.one($0)) nds" } ?? "—") }.width(60)
                        TableColumn("Vent") { s in
                            HStack(spacing: 6) {
                                Text(s.weather?.observedWindMean.map { "\(Format.knots($0)) nds" } ?? s.reportedWind ?? "—")
                                if let dir = s.weather?.observedDirection ?? s.weather?.modelDirection {
                                    WindArrow(degrees: dir)
                                    Text(Compass.name(dir))
                                } else if let text = s.reportedDirection, !text.isEmpty {
                                    Text(text)
                                }
                            }
                            .monospacedDigit()
                        }.width(min: 90, ideal: 120)
                        TableColumn("Kcal") { s in KcalText(session: s) }.width(45)
                        TableColumn("L'app") { s in VerdictDot(session: s) }.width(40)
                        TableColumn("Voile") { s in Text(s.sailSize.map(Format.one) ?? "—") }.width(40)
                        TableColumn("Ressenti") { s in Stars(value: s.feeling) }.width(70)
                    }
                    .contextMenu(forSelectionType: UUID.self) { ids in
                        Button("Supprimer", role: .destructive) { model.delete(ids) }
                    }
                }
                if let msg = model.importMessage {
                    Text(msg).font(.caption).foregroundStyle(.secondary).padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(minWidth: 360, idealWidth: 420)
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3).padding(4)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                Task { await model.importGPX(urls) }
                return true
            } isTargeted: { dropTargeted = $0 }

            Group {
                if selection.count == 1, let id = selection.first, model.sessions.contains(where: { $0.id == id }) {
                    SessionDetailView(id: id).id(id)
                } else if model.sessions.isEmpty {
                    Color.clear
                } else {
                    ProgressionView(sessions: model.sessions)
                }
            }
            .frame(minWidth: 460)
        }
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("Importer un GPX (Waterspeed, Hoolan)…", systemImage: "square.and.arrow.down") { importing = true }
                    Button("Saisir une session sans trace", systemImage: "square.and.pencil") {
                        selection = [model.addManualSession()]
                    }
                } label: { Label("Session", systemImage: "plus") }
                    .help("Ajouter une session")
            }
            ToolbarItem {
                Button { selection = [] } label: { Label("Progression", systemImage: "chart.line.uptrend.xyaxis") }
                    .help("Voir la progression sur toutes les sessions")
                    .disabled(model.sessions.isEmpty)
            }
            ToolbarItem {
                Menu {
                    Button("Enregistrer le fichier texte…", systemImage: "doc.text") { exportAI() }
                    Button("Copier dans le presse-papiers", systemImage: "doc.on.clipboard") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(aiText(), forType: .string)
                        model.importMessage = "Export IA copié : colle-le dans la conversation avec l'IA."
                    }
                } label: { Label("Export IA", systemImage: "sparkles") }
                    .help("Toutes les sessions en texte, à donner à une IA pour analyse")
                    .disabled(model.sessions.isEmpty)
            }
            ToolbarItem {
                Button { exportCSV() } label: { Label("Exporter en CSV", systemImage: "tablecells") }
                    .help("Exporter toutes les sessions pour Excel")
                    .disabled(model.sessions.isEmpty)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [gpxType], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { Task { await model.importGPX(urls) } }
        }
        .onAppear {
            if selection.isEmpty, let first = model.sessions.first { selection = [first.id] }
        }
    }

    private func aiText() -> String {
        SessionAIExport.text(model.sessions, config: model.config, profile: riderProfile,
                             calorieFactor: model.calorieFactor)
    }

    private func exportAI() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "sessions-windsurf-ia.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? Data(aiText().utf8).write(to: url)
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "sessions-windsurf.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? SessionCSV.export(model.sessions).write(to: url)
    }
}

func sessionDate(_ s: WindSession) -> String {
    s.hasTrack || s.timeKnown == true ? Format.stamp.string(from: s.stats.start) : Format.shortDate.string(from: s.stats.start)
}

func minutes(_ m: Double) -> String {
    if m > 0 && m < 1 { return "\(Int((m * 60).rounded())) s" }
    let total = Int(m.rounded())
    return total >= 60 ? "\(total / 60) h \(String(format: "%02d", total % 60))" : "\(total) min"
}

/// Planing time in seconds below 5 min, where minutes would hide the progress.
func planingTime(_ m: Double) -> String {
    m < 5 ? "\(Int((m * 60).rounded())) s" : minutes(m)
}

struct Stars: View {
    var value: Int
    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= value ? "star.fill" : "star")
                    .foregroundStyle(i <= value ? Color.yellow : Color.secondary.opacity(0.4))
            }
        }
        .font(.caption)
    }
}

struct StarPicker: View {
    @Binding var value: Int
    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= value ? "star.fill" : "star")
                    .foregroundStyle(i <= value ? Color.yellow : Color.secondary)
                    .onTapGesture { value = value == i ? 0 : i }
            }
        }
        .font(.title3)
    }
}

/// Edits the session in the base directly: no local copy that could go stale.
struct SessionDetailView: View {
    @EnvironmentObject var model: AppModel
    var id: UUID
    @State private var refreshing = false

    var body: some View {
        ScrollView {
            if let current = model.sessions.first(where: { $0.id == id }) {
                SessionDetailContent(session: Binding(get: { model.sessions.first { $0.id == id } ?? current },
                                                      set: { model.update($0) }),
                                     refreshing: $refreshing)
            }
        }
    }
}

/// Separate from the ScrollView so the dev snapshot can render it.
struct SessionDetailContent: View {
    @EnvironmentObject var model: AppModel
    @Binding var session: WindSession
    @Binding var refreshing: Bool

    var body: some View {
        let st = session.stats
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(session.hasTrack || session.timeKnown == true
                     ? "\(Format.dayTitle(st.start)), \(Format.hour.string(from: st.start))–\(Format.hour.string(from: st.end))"
                     : Format.dayTitle(st.start))
                    .font(.title2.bold())
                if !session.hasTrack {
                    Label("journal", systemImage: "square.and.pencil").font(.callout).foregroundStyle(.secondary)
                }
            }

            VerdictBlock(session: session)

            if !session.hasTrack { ManualFields(session: $session) }

            if session.hasTrack {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 4), spacing: 12) {
                Tile(icon: "clock", title: "Durée", value: minutes(st.durationMinutes))
                Tile(icon: "figure.sailing", title: "En mouvement", value: minutes(st.movingMinutes))
                Tile(icon: "bolt", title: "Planing (≥ \(Format.knots(st.planingThreshold ?? model.config.planingSpeed(for: session.board))) nds)",
                     value: planingTime(st.planingMinutes) + (st.planingRuns.map { " · \($0) passage\($0 > 1 ? "s" : "")" } ?? ""))
                Tile(icon: "point.topleft.down.to.point.bottomright.curvepath", title: "Distance", value: "\(Format.one(st.distanceKm)) km")
                Tile(icon: "gauge.with.dots.needle.67percent", title: "Vmax 2 s", value: "\(Format.one(st.maxSpeed2s)) nds")
                Tile(icon: "gauge.with.dots.needle.50percent", title: "Vmax 10 s", value: "\(Format.one(st.maxSpeed10s)) nds")
                Tile(icon: "speedometer", title: "Vitesse moyenne", value: "\(Format.one(st.averageMovingSpeed)) nds")
                if let v = st.deviceMaxSpeed {
                    Tile(icon: "applewatch", title: "Vmax montre", value: "\(Format.one(v)) nds")
                }
                if let m = st.maneuvers {
                    let wind = session.weather?.observedDirection ?? session.weather?.modelDirection
                    let tacks = m.count(.tack, windFrom: wind), jibes = m.count(.jibe, windFrom: wind)
                    Tile(icon: "arrow.triangle.swap", title: "Changements de direction", value: "\(m.turns.count)")
                    Tile(icon: "checkmark.circle", title: "Virages réussis",
                         value: m.successRate.map { "\(Int(($0 * 100).rounded())) % · \(m.successful)/\(m.turns.count)" } ?? "—")
                        .help("Réussi : nouveau cap tenu en moins de 45 s, sans arrêt de plus de 20 s")
                    Tile(icon: "figure.fall", title: "Chutes ou arrêts", value: "\(m.falls)")
                        .help("Arrêt de plus de 8 s juste après avoir navigué, hors virage réussi et à plus de 100 m du point de départ ou d'arrivée. Le GPS ne distingue pas une chute d'une pause.")
                    Tile(icon: "arrow.uturn.left", title: "Virements · empannages",
                         value: wind == nil ? "—" : "\(tacks.1)/\(tacks.0) · \(jibes.1)/\(jibes.0)")
                        .help("Réussis / tentés. Classés avec la direction du vent \(wind.map { "(\(Compass.name($0)))" } ?? "inconnue") : un virement passe face au vent, un empannage vent arrière.")
                }
                if let m = st.maneuvers, !m.turns.isEmpty {
                    Tile(icon: "forward.fill", title: "Virages sans arrêt",
                         value: "\(m.nonStop)/\(m.turns.count) · \(Int((Double(m.nonStop) / Double(m.turns.count) * 100).rounded())) %")
                        .help("Jamais sous 1 nd pendant 3 s : la « transition success » de Hoolan")
                }
                if let avg = st.heartRateAverage, let max = st.heartRateMax {
                    Tile(icon: "heart", title: "Cardio moy. / max", value: "\(Int(avg.rounded())) / \(Int(max.rounded()))")
                }
                if let c = session.calories(factor: model.calorieFactor) {
                    Tile(icon: "flame", title: c.estimated ? "Calories (estimées)" : "Calories (montre)",
                         value: "\(c.estimated ? "≈ " : "")\(Int(c.kcal.rounded())) kcal")
                        .help(c.estimated ? "Estimées d'après le cardio, calé sur les sessions où tu as noté les kcal de la montre. Saisis la valeur de la montre plus bas pour la remplacer." : "Valeur notée depuis la montre")
                }
            }

            weatherBlock

            Chart {
                ForEach(session.speeds, id: \.time) { p in
                    LineMark(x: .value("Heure", p.time), y: .value("Vitesse", p.knots))
                        .interpolationMethod(.monotone)
                }
                RuleMark(y: .value("Planing", st.planingThreshold ?? model.config.planingSpeed(for: session.board)))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.green)
                    .annotation(position: .top, alignment: .leading) { Text("planing").font(.caption2) }
            }
            .chartYAxisLabel("vitesse (nds, moy. 10 s)")
            .chartXScale(domain: sessionDomain)
            .frame(height: 180)

            SessionWindChart(session: session, domain: sessionDomain).frame(height: 170)
            SessionHeartChart(session: session, domain: sessionDomain).frame(height: 130)
            } else {
                weatherBlock
            }

            Form {
                Picker("Contexte", selection: $session.context) {
                    ForEach(SessionContext.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Planche", selection: $session.board) {
                    ForEach(boardPresets + (boardPresets.contains(session.board) ? [] : [session.board]), id: \.self) { Text($0).tag($0) }
                }
                LabeledContent("Voile") {
                    HStack {
                        TextField("", value: $session.sailSize, format: .number.precision(.fractionLength(1)), prompt: Text("5,4"))
                            .frame(width: 60).multilineTextAlignment(.trailing)
                        Text("m²").foregroundStyle(.secondary)
                        TextField("", text: $session.sailName, prompt: Text("modèle (facultatif)"))
                    }
                }
                Toggle("Harnais", isOn: $session.harness)
                LabeledContent("Kcal (montre)") {
                    TextField("", value: $session.calories, format: .number.precision(.fractionLength(0)), prompt: Text("ex. 449"))
                        .frame(width: 80).multilineTextAlignment(.trailing)
                }
                LabeledContent("Vent noté") {
                    HStack {
                        TextField("", text: Binding($session.reportedWind, ""), prompt: Text("nds, ex. 14-22"))
                        TextField("", text: Binding($session.reportedDirection, ""), prompt: Text("direction"))
                        TextField("", text: Binding($session.reportedSea, ""), prompt: Text("mer"))
                    }
                }
                LabeledContent("Ressenti") { StarPicker(value: $session.feeling) }
                LabeledContent("Notes") {
                    TextEditor(text: $session.notes).frame(minHeight: 70).font(.body)
                }
            }
            .formStyle(.grouped)

            Text("Fichier : \(session.fileName)").font(.caption).foregroundStyle(.tertiary)
        }
        .padding()
    }

    private var sessionDomain: ClosedRange<Date> { session.stats.start...session.stats.end }

    @ViewBuilder private var weatherBlock: some View {
        let w = session.weather
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label(session.hasTrack || session.timeKnown == true ? "Vent réel" : "Vent réel 9 h–18 h", systemImage: "beach.umbrella")
                    .fontWeight(.semibold).frame(width: 150, alignment: .leading)
                if let mean = w?.observedWindMean {
                    windLine(mean: mean, max: w?.observedWindMax, gust: w?.observedGustMax, dir: w?.observedDirection)
                } else {
                    Text("non disponible").foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    refreshing = true
                    Task { await model.refetchWeather(session.id); refreshing = false }
                } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Recharger la météo de cette session")
                    .disabled(refreshing)
            }
            HStack(alignment: .firstTextBaseline) {
                Label("Modèle", systemImage: "cloud.sun").fontWeight(.semibold).frame(width: 150, alignment: .leading)
                if let mean = w?.modelWindMean {
                    windLine(mean: mean, max: w?.modelWindMax, gust: w?.modelGustMax, dir: w?.modelDirection)
                } else {
                    Text("non disponible").foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Label("Vagues", systemImage: "water.waves").fontWeight(.semibold).frame(width: 150, alignment: .leading)
                Text(Format.wave(w?.waveMax))
            }
        }
        .font(.callout)
    }

    private func windLine(mean: Double, max: Double?, gust: Double?, dir: Double?) -> some View {
        HStack(spacing: 4) {
            Text("\(Format.knots(mean)) nds moy.")
            if let max { Text("· max \(Format.knots(max))") }
            if let gust { Text("· raf. \(Format.knots(gust))") }
            if let dir { WindArrow(degrees: dir); Text(Compass.name(dir)) }
        }
        .monospacedDigit()
        .fixedSize()
    }
}

private struct Tile: View {
    var icon: String
    var title: String
    var value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
        }
    }
}

extension Binding where Value == String {
    /// Edits an optional string as a plain one ("" ↔ nil).
    init(_ source: Binding<String?>, _ empty: String) {
        self.init(get: { source.wrappedValue ?? empty },
                  set: { source.wrappedValue = $0.isEmpty ? nil : $0 })
    }
}

/// Coloured dot for the list: what the app would have recommended.
struct VerdictDot: View {
    @EnvironmentObject var model: AppModel
    var session: WindSession
    var body: some View {
        if let v = SessionVerdict.evaluate(session, config: model.config) {
            Image(systemName: v.category.symbol)
                .foregroundStyle(v.category.color)
                .overlay(alignment: .topTrailing) {
                    if v.limit { Circle().fill(v.limitLevel.color).frame(width: 6, height: 6).offset(x: 3, y: -2) }
                }
                .help("L'app aurait dit : \(v.category.label)\(v.limit ? " (\(v.limitLevel.label))" : "")")
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }
}

/// What the app would have recommended, replayed with the current settings.
struct VerdictBlock: View {
    @EnvironmentObject var model: AppModel
    var session: WindSession

    var body: some View {
        if let v = SessionVerdict.evaluate(session, config: model.config) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(v.wholeDay ? "L'app aurait recommandé ce jour-là :" : "L'app aurait recommandé :")
                        .foregroundStyle(.secondary)
                    Label(v.category.label, systemImage: v.category.symbol)
                        .foregroundStyle(v.category.color).fontWeight(.semibold)
                    LimitBadge(level: v.limitLevel)
                    if let r = v.lessonRating {
                        Text("· cours : \(r.label.lowercased())").foregroundStyle(r.color)
                    }
                }
                if !v.reason.isEmpty { Text(v.reason).font(.caption).foregroundStyle(.secondary) }
                // One square per model hour, coloured by category.
                HStack(spacing: 2) {
                    ForEach(v.hours, id: \.sample.time) { e in
                        VStack(spacing: 1) {
                            RoundedRectangle(cornerRadius: 2).fill(e.category.color.opacity(e.category == .ashore ? 0.35 : 0.9))
                                .frame(width: 26, height: 12)
                                .overlay(RoundedRectangle(cornerRadius: 2).stroke(e.limitLevel.color, lineWidth: e.limit ? 2 : 0))
                            Text(Format.hour.string(from: e.sample.time).prefix(2)).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                        .help("\(Format.hour.string(from: e.sample.time)) · \(e.sample.wind.map(Format.knots) ?? "—")/\(e.sample.gust.map(Format.knots) ?? "—") nds \(e.sample.direction.map(Compass.name) ?? "") · \(e.category.label)\(e.reasons.first.map { " — \($0)" } ?? "")")
                    }
                }
                Text("Rejoué avec tes réglages actuels sur la prévision de ce jour-là.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
        } else {
            Label("Recommandation indisponible (météo de ce jour pas encore récupérée)", systemImage: "questionmark.circle")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// Date, hour and noted Vmax for a session without a track.
struct ManualFields: View {
    @EnvironmentObject var model: AppModel
    @Binding var session: WindSession

    var body: some View {
        Form {
            DatePicker("Date", selection: Binding(
                get: { session.stats.start },
                set: { new in
                    let d = session.stats.durationMinutes
                    session.stats.start = new
                    session.stats.end = new.addingTimeInterval(d * 60)
                }),
                displayedComponents: session.timeKnown == true ? [.date, .hourAndMinute] : [.date])
            Toggle("Heure connue", isOn: Binding(get: { session.timeKnown == true }, set: { session.timeKnown = $0 }))
            if session.timeKnown == true {
                LabeledContent("Durée") {
                    HStack {
                        TextField("", value: Binding(
                            get: { session.stats.durationMinutes },
                            set: { session.stats.end = session.stats.start.addingTimeInterval($0 * 60) }),
                                  format: .number).frame(width: 60).multilineTextAlignment(.trailing)
                        Text("min").foregroundStyle(.secondary)
                    }
                }
            }
            LabeledContent("Vmax notée") {
                HStack {
                    TextField("", value: $session.reportedMaxSpeed, format: .number.precision(.fractionLength(1)))
                        .frame(width: 60).multilineTextAlignment(.trailing)
                    Text("nds").foregroundStyle(.secondary)
                }
            }
            Text("Après un changement de date ou d'heure, recharger la météo (↻).").font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

extension LimitLevel {
    var color: Color { self == .limit ? .orange : .yellow }
    var symbol: String { self == .limit ? "exclamationmark.triangle.fill" : "arrow.up.circle.fill" }
}

/// Tag for solo conditions near the limits: yellow "limite haute", orange "conditions limites".
struct LimitBadge: View {
    var level: LimitLevel
    var body: some View {
        if level != .none {
            Label(level.label, systemImage: level.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(level.color)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(level.color.opacity(0.15)))
                .fixedSize()
        }
    }
}

/// Calories for the list: watch value, or "≈" estimate in grey.
struct KcalText: View {
    @EnvironmentObject var model: AppModel
    var session: WindSession
    var body: some View {
        if let c = session.calories(factor: model.calorieFactor) {
            Text("\(c.estimated ? "≈" : "")\(Int(c.kcal.rounded()))")
                .monospacedDigit()
                .foregroundStyle(c.estimated ? .secondary : .primary)
        } else {
            Text("—")
        }
    }
}

/// Wind during the session: model mean and gusts (hourly), winds-up readings.
struct SessionWindChart: View {
    var session: WindSession
    var domain: ClosedRange<Date>

    var body: some View {
        let w = session.weather
        // Model hours bracketing the session so the lines cross the whole span.
        let lo = domain.lowerBound.addingTimeInterval(-3600), hi = domain.upperBound.addingTimeInterval(3600)
        let hours = (w?.hours ?? []).filter { $0.time >= lo && $0.time <= hi }
        let obs = (w?.observations ?? []).filter { domain.contains($0.time) }
        if hours.isEmpty && obs.isEmpty {
            EmptyView()
        } else {
            Chart {
                ForEach(obs, id: \.time) { o in
                    AreaMark(x: .value("Heure", o.time), yStart: .value("Nœuds", o.wind), yEnd: .value("Nœuds", o.gust),
                             series: .value("", "Rafales mesurées"))
                        .foregroundStyle(Color.purple.opacity(0.15))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Heure", o.time), y: .value("Nœuds", o.wind), series: .value("", "Mesuré"))
                        .foregroundStyle(by: .value("Série", "Mesuré (winds-up)"))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.monotone)
                }
                ForEach(hours, id: \.time) { h in
                    if let g = h.gust {
                        LineMark(x: .value("Heure", h.time), y: .value("Nœuds", g), series: .value("", "Rafales"))
                            .foregroundStyle(by: .value("Série", "Rafales prévues"))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                            .interpolationMethod(.monotone)
                    }
                    if let v = h.wind {
                        LineMark(x: .value("Heure", h.time), y: .value("Nœuds", v), series: .value("", "Prévu"))
                            .foregroundStyle(by: .value("Série", "Vent prévu"))
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.monotone)
                    }
                }
            }
            .chartForegroundStyleScale(["Vent prévu": Color.primary.opacity(0.8), "Rafales prévues": Color.red.opacity(0.7),
                                        "Mesuré (winds-up)": Color.purple])
            .chartLegend(position: .top, alignment: .trailing)
            .chartXScale(domain: domain)
            .chartYScale(domain: 0...yTop(hours, obs))
            .chartYAxisLabel("vent (nds) · zone violette : rafales mesurées")
            .chartPlotStyle { $0.clipped() }   // model hours reach outside the session
        }
    }

    private func yTop(_ hours: [HourSample], _ obs: [Observation]) -> Double {
        let peak = (hours.compactMap(\.gust) + obs.map(\.gust)).max() ?? 10
        return (peak / 5).rounded(.up) * 5 + 2
    }
}

/// Heart rate from the watch, 10 s averages.
struct SessionHeartChart: View {
    var session: WindSession
    var domain: ClosedRange<Date>

    var body: some View {
        let points = session.speeds.compactMap { s in s.heartRate.map { (time: s.time, bpm: $0) } }
        if points.isEmpty {
            EmptyView()
        } else {
            let low = (points.map(\.bpm).min() ?? 60) - 5, high = (points.map(\.bpm).max() ?? 180) + 5
            Chart {
                ForEach(points, id: \.time) { p in
                    AreaMark(x: .value("Heure", p.time), yStart: .value("bpm", low), yEnd: .value("bpm", p.bpm))
                        .foregroundStyle(LinearGradient(colors: [Color.red.opacity(0.25), Color.red.opacity(0.03)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Heure", p.time), y: .value("bpm", p.bpm))
                        .foregroundStyle(Color.red)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.monotone)
                }
                if let avg = session.stats.heartRateAverage {
                    RuleMark(y: .value("Moyenne", avg))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.secondary)
                        .annotation(position: .top, alignment: .leading) { Text("moy. \(Int(avg.rounded()))").font(.caption2) }
                }
            }
            .chartXScale(domain: domain)
            .chartYScale(domain: low...high)
            .chartYAxisLabel("cardio (bpm)")
        }
    }
}
