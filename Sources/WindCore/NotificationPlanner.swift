import Foundation

/// A slot the user has already been told about.
public struct NotifiedSlot: Codable, Equatable, Sendable {
    public var category: SessionCategory
    public var start: Date
    public var end: Date
    public init(category: SessionCategory, start: Date, end: Date) {
        self.category = category; self.start = start; self.end = end
    }
    func overlaps(_ s: Slot) -> Bool { s.category == category && s.start < end && start < s.end }
}

public enum NotificationEvent: Equatable, Sendable {
    case new(Slot)
    /// A notified slot is gone; `now` is the best category left over its hours.
    case downgraded(NotifiedSlot, now: SessionCategory)
}

/// Decides which notifications to send, without duplicates.
/// Slots are matched by overlap, so a slot that grows or shrinks by an hour is not "new".
public enum NotificationPlanner {
    public static func plan(slots: [Slot], evaluations: [HourEvaluation], notified: [NotifiedSlot],
                            categories: Set<SessionCategory>, horizonHours: Int, now: Date)
        -> (events: [NotificationEvent], notified: [NotifiedSlot]) {
        let limit = now.addingTimeInterval(Double(horizonHours) * 3600)
        let candidates = slots.filter { categories.contains($0.category) && $0.end > now && $0.start < limit }

        var events: [NotificationEvent] = []
        var kept: [NotifiedSlot] = []

        for n in notified where n.end > now && categories.contains(n.category) {
            if let match = candidates.first(where: n.overlaps) {
                kept.append(NotifiedSlot(category: match.category, start: match.start, end: match.end))
            } else {
                let left = evaluations
                    .filter { $0.sample.time < n.end && $0.sample.time.addingTimeInterval(3600) > n.start }
                    .map(\.category).max() ?? .ashore
                events.append(.downgraded(n, now: left))
            }
        }
        for s in candidates where !notified.contains(where: { $0.overlaps(s) }) {
            events.append(.new(s))
            kept.append(NotifiedSlot(category: s.category, start: s.start, end: s.end))
        }
        // Two notified slots may now overlap the same merged slot: keep one record.
        var unique: [NotifiedSlot] = []
        for k in kept where !unique.contains(k) { unique.append(k) }
        return (events, unique)
    }
}
