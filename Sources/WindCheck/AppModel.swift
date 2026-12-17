import Foundation
import SwiftUI
import WindCore

struct DaySummary: Identifiable, Hashable {
    var day: Date            // start of day, Paris
    var best: SessionCategory
    var id: Date { day }
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var config: RulesConfig
    @Published private(set) var forecast: Forecast?
    @Published private(set) var evaluations: [HourEvaluation] = []
    @Published private(set) var slots: [Slot] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?
    @Published private(set) var observations: [Observation] = []
    @Published private(set) var observationError: String?
    private var pastObservations: [Date: [Observation]] = [:]
    @Published private(set) var airport: [Observation] = []
    @Published private(set) var sessions: [WindSession] = []
    @Published var importMessage: String?
    let sessionStore = SessionStore()
    private let sessionWeather = SessionWeatherService()

    let configStore = ConfigStore()
    private let cache = ForecastCache()
    private let service = ForecastService()
    private let observationService = ObservationService()
    private let metarService = MetarService()
    private var airportTimer: Task<Void, Never>?
    let notifier = Notifier()
    private var timer: Task<Void, Never>?
    let calendar = Calendar.paris

    init() {
        config = configStore.load()
        sessions = sessionStore.load()
        if let cached = cache.load() {
            forecast = cached
            recompute()
        }
        notifier.requestAuthorization()
        Task { await refreshObservations() }
        Task {
            await maintainSessions()
            await scanImportFolder()
        }
        // METARs come every 30 min: poll them on their own, more often than the forecast.
        airportTimer = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshAirport()
                try? await Task.sleep(for: .seconds(15 * 60))
            }
        }
        startTimer()
    }

    /// Best category in the next 48 h, for the menu bar icon.
    var best48h: SessionCategory { SlotBuilder.best(slots, now: Date(), withinHours: 48) }

    var upcomingSlots: [Slot] {
        let now = Date()
        return slots.filter { $0.end > now && $0.start < now.addingTimeInterval(72 * 3600) }
    }

    func isPast(_ day: Date) -> Bool { day < calendar.startOfDay(for: Date()) }

    var days: [DaySummary] {
        let grouped = Dictionary(grouping: evaluations) { calendar.startOfDay(for: $0.sample.time) }
        return grouped.keys.sorted().map { day in
            let best = slots.filter { calendar.isDate($0.start, inSameDayAs: day) }.map(\.category).max() ?? .ashore
            return DaySummary(day: day, best: best)
        }
    }

    var lessonAdvice: LessonAdvice? {
        LessonPlanner(config: config, calendar: calendar).advice(evaluations: evaluations, now: Date())
    }

    var modelCheck: ModelCheck? {
        guard let forecast else { return nil }
        return ModelCheck.compute(observations: observations, forecast: forecast.hours)
    }

    func observations(on day: Date) -> [Observation] {
        observations.filter { calendar.isDate($0.time, inSameDayAs: day) }
    }

    func airport(on day: Date) -> [Observation] {
        airport.filter { calendar.isDate($0.time, inSameDayAs: day) }
    }

    func refreshAirport() async {
        if let a = try? await metarService.fetch(icao: config.airportICAO) { airport = a }
    }

    func slots(on day: Date) -> [Slot] { slots.filter { calendar.isDate($0.start, inSameDayAs: day) } }
    func evaluations(on day: Date) -> [HourEvaluation] {
        evaluations.filter { calendar.isDate($0.sample.time, inSameDayAs: day) }
    }
    func daylight(on day: Date) -> Daylight? {
        forecast?.daylight.first { calendar.isDate($0.sunrise, inSameDayAs: day) }
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let f = try await service.fetch(config: config)
            forecast = f
            cache.save(f)
            lastError = nil
            recompute()
            notifier.process(slots: slots, evaluations: evaluations, config: config)
            if let advice = lessonAdvice { notifier.process(advice, config: config) }
        } catch {
            lastError = error.localizedDescription
        }
        await refreshObservations()
        await refreshAirport()
        await scanImportFolder()
    }

    // MARK: sessions

    /// Imports GPX files; a file already imported (same name or same start time) is skipped.
    func importGPX(_ urls: [URL]) async {
        var added = 0, skipped = 0, failed: [String] = []
        for url in urls where url.pathExtension.lowercased() == "gpx" {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard !sessions.contains(where: { $0.fileName == url.lastPathComponent }) else { skipped += 1; continue }
            do {
                guard var s = try sessionStore.makeSession(from: url, planingSpeed: config.planingSpeed(for: "Windsurfer LT")) else {
                    failed.append(url.lastPathComponent); continue
                }
                guard !sessions.contains(where: { abs($0.stats.start.timeIntervalSince(s.stats.start)) < 60 }) else {
                    skipped += 1; continue
                }
                s.weather = await sessionWeather.fetch(for: s, config: config)
                sessions.append(s)
                added += 1
            } catch {
                failed.append(url.lastPathComponent)
            }
        }
        sessions.sort { $0.stats.start > $1.stats.start }
        try? sessionStore.save(sessions)
        var parts: [String] = []
        if added > 0 { parts.append("\(added) session\(added > 1 ? "s" : "") importée\(added > 1 ? "s" : "")") }
        if skipped > 0 { parts.append("\(skipped) déjà présente\(skipped > 1 ? "s" : "")") }
        if !failed.isEmpty { parts.append("illisible : \(failed.joined(separator: ", "))") }
        importMessage = parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// At launch: recompute recorded sessions if the planing threshold changed, merge a pending
    /// journal file, and fetch the hourly weather the recommendation replay needs.
    func maintainSessions() async {
        reanalyzeSessions()

        let journal = AppPaths.directory.appendingPathComponent("journal-import.json")
        if let data = try? Data(contentsOf: journal),
           let entries = try? JSONDecoder().decode([JournalEntry].self, from: data) {
            let r = SessionJournal.merge(entries, into: sessions)
            sessions = r.sessions
            try? sessionStore.save(sessions)
            let done = journal.deletingPathExtension().appendingPathExtension("imported.json")
            try? FileManager.default.removeItem(at: done)
            try? FileManager.default.moveItem(at: journal, to: done)
            importMessage = "Journal : \(r.added) session(s) ajoutée(s), \(r.completed) complétée(s)"
        }

        // Also journal entries fetched before sunrise/sunset were requested, tracks fetched before
        // readings were kept, and sessions fetched on their own day: winds-up masks the last
        // 2 hours until the next day, when the whole day is readable.
        let cal = calendar
        for s in sessions where s.weather?.hours == nil || (!s.hasTrack && s.weather?.daylight == nil)
            || (s.hasTrack && s.weather?.observations == nil)
            || (s.weather.map { cal.isDate($0.fetchedAt, inSameDayAs: s.stats.start) } == true
                && !cal.isDate(Date(), inSameDayAs: s.stats.start)) {
            await refetchWeather(s.id)
        }
    }

    /// kcal per minute per beat above rest, fitted on the sessions with watch calories.
    var calorieFactor: Double { WindSession.calorieFactor(sessions) }

    /// Recorded sessions keep their stats until the planing threshold changes.
    func reanalyzeSessions() {
        var changed = false
        for i in sessions.indices {
            guard let (stats, speeds) = reanalyzed(sessions[i]) else { continue }
            sessions[i].stats = stats
            sessions[i].speeds = speeds
            changed = true
        }
        if changed { try? sessionStore.save(sessions) }
    }

    func addManualSession() -> UUID {
        let cal = calendar
        let start = cal.date(bySettingHour: 14, minute: 0, second: 0, of: Date())!
        var s = WindSession.manual(start: start, durationMinutes: 90, timeKnown: true)
        s.activity = "Windsurf"
        sessions.append(s)
        sessions.sort { $0.stats.start > $1.stats.start }
        try? sessionStore.save(sessions)
        Task { await refetchWeather(s.id) }
        return s.id
    }

    func scanImportFolder() async {
        guard !config.sessionImportFolder.isEmpty else { return }
        let dir = URL(fileURLWithPath: (config.sessionImportFolder as NSString).expandingTildeInPath)
        // Subfolders too: Waterspeed puts its exports in Documents/Waterspeed-sync.
        let files = (FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil,
                                                    options: [.skipsHiddenFiles])?.allObjects as? [URL]) ?? []
        let new = files.filter { f in f.pathExtension.lowercased() == "gpx" && !sessions.contains { $0.fileName == f.lastPathComponent } }
        if !new.isEmpty { await importGPX(new) }
    }

    /// New stats when the planing threshold of the session's board differs from the one used,
    /// or when the track predates the current track, turn and fall analysis.
    private func reanalyzed(_ s: WindSession) -> (SessionStats, [SpeedSample])? {
        let threshold = config.planingSpeed(for: s.board)
        guard s.hasTrack, s.stats.planingThreshold != threshold
                || (s.stats.version ?? 1) < TrackAnalyzer.version
                || (s.stats.maneuvers?.version ?? 0) < ManeuverAnalyzer.version,
              let data = try? Data(contentsOf: sessionStore.tracks.appendingPathComponent(s.fileName)) else { return nil }
        return TrackAnalyzer(planingSpeed: threshold).analyze(GPXParser.parse(data))
    }

    func update(_ session: WindSession) {
        guard let i = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        var session = session
        if let (stats, speeds) = reanalyzed(session) { session.stats = stats; session.speeds = speeds }
        sessions[i] = session
        try? sessionStore.save(sessions)
    }

    func delete(_ ids: Set<UUID>) {
        sessions.removeAll { ids.contains($0.id) }
        try? sessionStore.save(sessions)
    }

    func refetchWeather(_ id: UUID) async {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[i].weather = await sessionWeather.fetch(for: sessions[i], config: config)
        try? sessionStore.save(sessions)
    }

    /// Optional: a failure here never blocks the forecast.
    func refreshObservations() async {
        do {
            let today = try await observationService.fetch(urlString: config.observationURL)
            await fetchPastObservations()
            observations = (pastObservations.values.flatMap { $0 } + today).sorted { $0.time < $1.time }
            observationError = nil
        } catch {
            observationError = error.localizedDescription
        }
    }

    /// Past days do not change: each one is fetched once.
    private func fetchPastObservations() async {
        let today = calendar.startOfDay(for: Date())
        let wanted = (1...ForecastService.pastDays).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        pastObservations = pastObservations.filter { wanted.contains($0.key) }
        for day in wanted where pastObservations[day] == nil {
            if let obs = try? await observationService.fetch(urlString: config.observationURL, day: day) {
                pastObservations[day] = obs.filter { calendar.isDate($0.time, inSameDayAs: day) }
            }
        }
    }

    func apply(_ newConfig: RulesConfig) {
        let spotChanged = newConfig.spot != config.spot
        config = newConfig
        try? configStore.save(newConfig)
        reanalyzeSessions()
        recompute()
        startTimer()
        if spotChanged { Task { await refresh() } }
    }

    private func recompute() {
        guard let forecast else { return }
        let engine = RulesEngine(config: config)
        evaluations = forecast.hours.map(engine.evaluate)
        slots = SlotBuilder(config: config, calendar: calendar).slots(from: evaluations, daylight: forecast.daylight)
    }

    /// A cache saved before the past days were requested must be refetched at once.
    private var cacheHasPastDays: Bool {
        guard let first = forecast?.hours.first?.time,
              let from = calendar.date(byAdding: .day, value: -ForecastService.pastDays, to: calendar.startOfDay(for: Date()))
        else { return false }
        return first <= from
    }

    private func startTimer() {
        timer?.cancel()
        let interval = max(config.refreshIntervalHours, 0.5) * 3600
        timer = Task { [weak self] in
            // First run right away unless the cache is recent.
            if let fetched = self?.forecast?.fetchedAt, Date().timeIntervalSince(fetched) < interval,
               self?.cacheHasPastDays == true {
                try? await Task.sleep(for: .seconds(interval - Date().timeIntervalSince(fetched)))
            }
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }
}
