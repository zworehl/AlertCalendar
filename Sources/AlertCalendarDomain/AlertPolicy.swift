import Foundation

package protocol AlertOccurrence {
    var notificationKey: String { get }
    var date: Date { get }
    var endDate: Date? { get }
    var canAlert: Bool { get }
    var isTimedCalendarEvent: Bool { get }
}

package enum AlertPolicy {
    package static let startGracePeriod: TimeInterval = 60

    package static func isDue(_ item: some AlertOccurrence, now: Date, lead: TimeInterval) -> Bool {
        guard item.canAlert else { return false }
        let remaining = item.date.timeIntervalSince(now)
        if remaining > 0 { return remaining <= lead }
        return item.isTimedCalendarEvent && remaining > -startGracePeriod && (item.endDate ?? item.date) > now
    }

    package static func evaluate<Item: AlertOccurrence>(
        _ items: [Item], now: Date, lead: TimeInterval,
        silenced: Set<String>, notified: inout Set<String>
    ) -> (active: Item?, playSound: Bool) {
        var active: Item?
        var playSound = false
        for item in items where isDue(item, now: now, lead: lead) && !silenced.contains(item.notificationKey) {
            if active == nil { active = item }
            if item.date > now && notified.insert(item.notificationKey).inserted { playSound = true }
        }
        return (active, playSound)
    }
}
