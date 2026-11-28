import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications
import WindCore

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var draft: RulesConfig = .defaults
    @State private var loaded = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    private let d = RulesConfig.defaults
    @AppStorage(riderProfileKey) private var riderProfile = defaultRiderProfile

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Spot") {
                    TextField("Nom", text: $draft.spot.name)
                    NumberRow(title: "Latitude", value: $draft.spot.latitude, unit: "°N", format: .number.precision(.fractionLength(3)))
                    NumberRow(title: "Longitude", value: $draft.spot.longitude, unit: "°E", format: .number.precision(.fractionLength(3)))
                }
                Section("Secteurs (degrés, à vérifier sur place)") {
                    NumberRow(title: "Ouest/Sud-Ouest de", value: $draft.westSector.from, unit: "°")
                    NumberRow(title: "Ouest/Sud-Ouest à", value: $draft.westSector.to, unit: "°")
                    NumberRow(title: "Est de", value: $draft.eastSector.from, unit: "°")
                    NumberRow(title: "Est à", value: $draft.eastSector.to, unit: "°")
                }
                Section("Seul – planing (ouest)") {
                    NumberRow(title: "Vent moyen min (inclus)", value: $draft.planing.minWind, unit: "nds")
                    NumberRow(title: "Vent moyen max (inclus)", value: $draft.planing.maxWind, unit: "nds", ceiling: d.planing.maxWind)
                    NumberRow(title: "Rafales max (incluses)", value: $draft.planing.maxGust, unit: "nds", ceiling: d.planing.maxGust)
                    NumberRow(title: "Vagues (strictement <)", value: $draft.planing.maxWaveExclusive, unit: "m", ceiling: d.planing.maxWaveExclusive)
                }
                Section("Seul – manœuvres (ouest)") {
                    NumberRow(title: "Vent moyen min (inclus)", value: $draft.maneuvers.minWind, unit: "nds")
                    NumberRow(title: "Vent moyen (strictement <)", value: $draft.maneuvers.maxWindExclusive, unit: "nds", ceiling: d.maneuvers.maxWindExclusive)
                    NumberRow(title: "Rafales max (incluses)", value: $draft.maneuvers.maxGust, unit: "nds", ceiling: d.maneuvers.maxGust)
                    NumberRow(title: "Vagues (strictement <)", value: $draft.maneuvers.maxWaveExclusive, unit: "m", ceiling: d.maneuvers.maxWaveExclusive)
                }
                Section("Seul – vent d'est") {
                    NumberRow(title: "Vent moyen min (inclus)", value: $draft.east.minWind, unit: "nds")
                    NumberRow(title: "Vent moyen (strictement <)", value: $draft.east.maxWindExclusive, unit: "nds", ceiling: d.east.maxWindExclusive)
                    NumberRow(title: "Rafales max (incluses)", value: $draft.east.maxGust, unit: "nds", ceiling: d.east.maxGust)
                }
                Section("Club uniquement") {
                    NumberRow(title: "Est : à partir de", value: $draft.club.eastMinWind, unit: "nds")
                    NumberRow(title: "Est : ou rafales >", value: $draft.club.eastGustTrigger, unit: "nds")
                    NumberRow(title: "Ouest : à partir de", value: $draft.club.westMinWind, unit: "nds")
                    NumberRow(title: "Ouest : vagues (strictement <)", value: $draft.club.westMaxWaveExclusive, unit: "m", ceiling: d.club.westMaxWaveExclusive)
                    NumberRow(title: "Vent moyen max (inclus)", value: $draft.club.maxWind, unit: "nds", ceiling: d.club.maxWind)
                    NumberRow(title: "Rafales max (incluses)", value: $draft.club.maxGust, unit: "nds", ceiling: d.club.maxGust)
                }
                Section("Règles transverses") {
                    NumberRow(title: "Écart rafales − moyen max", value: $draft.maxGustSpread, unit: "nds", ceiling: d.maxGustSpread)
                    IntRow(title: "Durée min d'un créneau", value: $draft.minSlotMinutes, unit: "min")
                    IntRow(title: "Après le lever du soleil", value: $draft.minutesAfterSunrise, unit: "min")
                    IntRow(title: "Avant le coucher du soleil", value: $draft.minutesBeforeSunset, unit: "min")
                }
                Section("Cours collectif (Funboard Center)") {
                    ForEach(draft.lessons.indices, id: \.self) { i in
                        LessonWindowRow(window: $draft.lessons[i],
                                        setBooked: { for j in draft.lessons.indices { draft.lessons[j].booked = j == i } },
                                        remove: { draft.lessons.remove(at: i) })
                    }
                    Button("Ajouter un créneau") {
                        draft.lessons.append(.init(weekday: 7, startHour: 10, endHour: 12, booked: draft.lessons.isEmpty))
                    }
                    Toggle("Notifier quand il vaut mieux décaler", isOn: $draft.notifyLessonAdvice)
                }
                Section("Mes sessions") {
                    LabeledContent("Profil (export IA)") {
                        TextField("", text: $riderProfile, prompt: Text("poids, niveau, matériel…"), axis: .vertical)
                            .lineLimit(2...4)
                    }
                    NumberRow(title: "Planing à partir de", value: $draft.planingSpeedKnots, unit: "nds")
                    NumberRow(title: "… sur Windsurfer LT", value: Binding(
                        get: { draft.boardPlaningSpeeds["Windsurfer LT"] ?? draft.planingSpeedKnots },
                        set: { draft.boardPlaningSpeeds["Windsurfer LT"] = $0 }), unit: "nds")
                    LabeledContent("Dossier d'import GPX") {
                        HStack {
                            Text(draft.sessionImportFolder.isEmpty ? "aucun" : (draft.sessionImportFolder as NSString).abbreviatingWithTildeInPath)
                                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Button("Choisir…") {
                                let p = NSOpenPanel()
                                p.canChooseDirectories = true; p.canChooseFiles = false
                                if p.runModal() == .OK, let u = p.url { draft.sessionImportFolder = u.path }
                            }
                            if !draft.sessionImportFolder.isEmpty {
                                Button { draft.sessionImportFolder = "" } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                Section("Vent réel") {
                    TextField("Page winds-up du spot (vide = désactivé)", text: $draft.observationURL)
                    TextField("Station METAR temps réel (vide = désactivé)", text: $draft.airportICAO)
                }
                Section("Actualisation et notifications") {
                    NumberRow(title: "Actualiser toutes les", value: $draft.refreshIntervalHours, unit: "h")
                    IntRow(title: "Horizon des notifications", value: $draft.notificationHorizonHours, unit: "h")
                    ForEach(SessionCategory.allCases.filter { $0 != .ashore }, id: \.self) { c in
                        Toggle("Notifier : \(c.label)", isOn: Binding(
                            get: { draft.notifiedCategories.contains(c) },
                            set: { on in
                                draft.notifiedCategories.removeAll { $0 == c }
                                if on { draft.notifiedCategories.append(c) }
                            }))
                    }
                    NotificationStatusRow(notifier: model.notifier)
                    Toggle("Lancer à l'ouverture de session", isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { _, on in
                            do {
                                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            } catch {
                                launchAtLogin = SMAppService.mainApp.status == .enabled
                            }
                        }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("Restaurer les valeurs par défaut") { draft = .defaults }
                Button("Afficher le fichier JSON") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.configStore.url])
                }
                Spacer()
                Button("Annuler") { draft = model.config }
                    .disabled(draft == model.config)
                Button("Enregistrer") { model.apply(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft == model.config)
            }
            .padding(12)
        }
        .frame(width: 560, height: 680)
        .onAppear {
            if !loaded { draft = model.config; loaded = true }
        }
    }
}

/// Numeric field; flags a ceiling raised above its default value.
struct NumberRow: View {
    var title: String
    @Binding var value: Double
    var unit: String
    var ceiling: Double? = nil
    var format: FloatingPointFormatStyle<Double> = .number

    var body: some View {
        LabeledContent(title) {
            HStack {
                if let ceiling, value > ceiling {
                    Label("plus permissif que \(fmtDefault(ceiling))", systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(.titleAndIcon).font(.caption).foregroundStyle(.orange)
                }
                TextField("", value: $value, format: format)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                Text(unit).foregroundStyle(.secondary).frame(width: 32, alignment: .leading)
            }
        }
    }

    private func fmtDefault(_ v: Double) -> String { v.formatted(.number) }
}

struct IntRow: View {
    var title: String
    @Binding var value: Int
    var unit: String

    var body: some View {
        LabeledContent(title) {
            HStack {
                TextField("", value: $value, format: .number)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                Text(unit).foregroundStyle(.secondary).frame(width: 32, alignment: .leading)
            }
        }
    }
}

struct LessonWindowRow: View {
    @Binding var window: RulesConfig.LessonWindow
    var setBooked: () -> Void
    var remove: () -> Void

    private static let days = [(6, "Vendredi"), (7, "Samedi"), (1, "Dimanche"), (2, "Lundi"),
                               (3, "Mardi"), (4, "Mercredi"), (5, "Jeudi")]

    var body: some View {
        HStack {
            Picker("", selection: $window.weekday) {
                ForEach(Self.days, id: \.0) { Text($0.1).tag($0.0) }
            }
            .labelsHidden().frame(width: 110)
            Stepper("\(window.startHour) h", value: $window.startHour, in: 6...20)
            Text("→")
            Stepper("\(window.endHour) h", value: $window.endHour, in: (window.startHour + 1)...21)
            Spacer()
            Button(window.booked ? "Réservé" : "Réserver", action: setBooked)
                .disabled(window.booked)
            Button(role: .destructive, action: remove) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
        }
    }
}

/// Whether macOS lets the app notify, with the way to fix it and a test button.
struct NotificationStatusRow: View {
    var notifier: Notifier
    @State private var status: UNAuthorizationStatus?

    var body: some View {
        LabeledContent("Notifications macOS") {
            HStack {
                switch status {
                case .authorized, .provisional:
                    Label("autorisées", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                default:
                    // Ad hoc signed: macOS refuses, AppleScript shows them instead.
                    Label("via AppleScript (« Éditeur de script »)", systemImage: "applescript")
                        .foregroundStyle(.secondary)
                        .help("macOS refuse les notifications d'une app signée ad hoc : elles passent par AppleScript. Si rien ne s'affiche, autorise « Éditeur de script » dans Réglages Système › Notifications.")
                    Button("Réglages Système") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }
                }
                Button("Tester") {
                    notifier.requestAuthorization()
                    notifier.sendTest()
                    Task { try? await Task.sleep(for: .seconds(1)); status = await notifier.authorizationStatus() }
                }
            }
        }
        .task { status = await notifier.authorizationStatus() }
    }
}
