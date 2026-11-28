import Foundation
import UserNotifications
import WindCore

/// Sends local notifications and remembers what was already sent (JSON in Application Support).
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let stateURL = AppPaths.directory.appendingPathComponent("notified-slots.json")
    /// What macOS answered, kept so a missing notification can be explained.
    private let logURL = AppPaths.directory.appendingPathComponent("notifications.log")

    /// UNUserNotificationCenter crashes outside an .app bundle (e.g. `swift run`).
    private var available: Bool { Bundle.main.bundleIdentifier != nil }
    /// macOS refuses notifications to an ad hoc signed app: AppleScript then shows them
    /// (under "Script Editor"). nil until macOS has answered.
    private(set) var authorized: Bool?

    func requestAuthorization() {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            Task { @MainActor in
                self.authorized = granted
                self.log("autorisation : \(granted ? "accordée" : "refusée")\(error.map { " — \($0.localizedDescription)" } ?? "")")
            }
        }
    }

    /// "Autorisées", "Refusées"… as shown in the settings.
    func authorizationStatus() async -> UNAuthorizationStatus? {
        guard available else { return nil }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Show banners even while the panel or the window is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    private func log(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let old = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        let kept = old.split(separator: "\n").suffix(200).joined(separator: "\n")
        try? FileManager.default.createDirectory(at: AppPaths.directory, withIntermediateDirectories: true)
        try? (kept + (kept.isEmpty ? "" : "\n") + "\(stamp) \(line)\n").write(to: logURL, atomically: true, encoding: .utf8)
    }

    func process(slots: [Slot], evaluations: [HourEvaluation], config: RulesConfig) {
        let result = NotificationPlanner.plan(
            slots: slots, evaluations: evaluations, notified: load(),
            categories: Set(config.notifiedCategories), horizonHours: config.notificationHorizonHours, now: Date())
        save(result.notified)
        for event in result.events { send(event) }
    }

    private let lessonURL = AppPaths.directory.appendingPathComponent("lesson-advice.txt")

    /// Notifies when the advice for the booked lesson changes to or from "move".
    func process(_ advice: LessonAdvice, config: RulesConfig) {
        guard config.notifyLessonAdvice else { return }
        let previous = (try? String(contentsOf: lessonURL, encoding: .utf8)) ?? ""
        guard advice.key != previous else { return }
        try? FileManager.default.createDirectory(at: AppPaths.directory, withIntermediateDirectories: true)
        try? advice.key.write(to: lessonURL, atomically: true, encoding: .utf8)

        let booked = Format.lessonTime(advice.booked)
        switch advice.verdict {
        case let .move(to):
            send(title: "Cours collectif : mieux vaut décaler",
                 body: "\(booked) : \(advice.booked.rating.label). \(Format.lessonTime(to)) : \(to.rating.label).",
                 id: "lesson-\(advice.key)")
        case .keep where previous.contains("-move-"):
            send(title: "Cours collectif : garder le créneau prévu",
                 body: "\(booked) : \(advice.booked.rating.label).", id: "lesson-\(advice.key)")
        case .allBad where !previous.hasSuffix("-bad"):
            send(title: "Cours collectif : conditions mauvaises partout",
                 body: "\(booked) : \(advice.booked.rating.label). Aucune alternative meilleure.", id: "lesson-\(advice.key)")
        default:
            break
        }
    }

    func sendTest() {
        send(title: "Test WindCheck", body: "Les notifications fonctionnent.", id: "test-\(Date().timeIntervalSince1970)")
    }

    private func send(_ event: NotificationEvent) {
        switch event {
        case let .new(slot):
            var body = "\(Format.slotTime(slot)) · \(Format.knots(slot.maxWind))/\(Format.knots(slot.maxGust)) nds \(Compass.name(slot.direction))"
            if let sail = slot.sail { body += " · voile \(sail)" }
            if slot.limit, let w = slot.warnings.first(where: { $0.hasPrefix("Conditions limites") || $0.hasPrefix("Limite haute") }) {
                body += "\n" + (slot.limitLevel == .limit ? "⚠️ " : "↑ ") + w
            }
            send(title: "🟢 \(slot.category.label)", body: body, id: "new-\(slot.id)")
        case let .downgraded(n, now):
            let range = Format.range(n.start, n.end)
            let what = now >= n.category ? "trop court désormais" : "maintenant : \(now.label)"
            send(title: "Créneau annulé ou déclassé", body: "\(n.category.label) \(range) — \(what)",
                 id: "down-\(n.category.rawValue)-\(Int(n.start.timeIntervalSince1970))")
        }
    }

    private func send(title: String, body: String, id: String) {
        guard available else { print("[notification] \(title) — \(body)"); return }
        guard authorized == true else { sendWithAppleScript(title: title, body: body); return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
            Task { @MainActor in
                self.log("\(error == nil ? "envoyée" : "refusée par macOS (\(error!.localizedDescription))") : \(title) — \(body.replacingOccurrences(of: "\n", with: " / "))")
            }
        }
    }

    private func sendWithAppleScript(title: String, body: String) {
        func quoted(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: " — ") + "\""
        }
        let script = "display notification \(quoted(body)) with title \"WindCheck\" subtitle \(quoted(title)) sound name \"default\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let err = Pipe(); p.standardError = err
        p.terminationHandler = { proc in
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            Task { @MainActor in
                self.log("\(proc.terminationStatus == 0 ? "envoyée via AppleScript" : "échec AppleScript (\(msg.trimmingCharacters(in: .whitespacesAndNewlines)))") : \(title) — \(body.replacingOccurrences(of: "\n", with: " / "))")
            }
        }
        do { try p.run() } catch { log("osascript introuvable : \(error.localizedDescription)") }
    }

    private func load() -> [NotifiedSlot] {
        guard let data = try? Data(contentsOf: stateURL) else { return [] }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return (try? d.decode([NotifiedSlot].self, from: data)) ?? []
    }

    private func save(_ slots: [NotifiedSlot]) {
        try? FileManager.default.createDirectory(at: AppPaths.directory, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = .prettyPrinted
        try? e.encode(slots).write(to: stateURL, options: .atomic)
    }
}
