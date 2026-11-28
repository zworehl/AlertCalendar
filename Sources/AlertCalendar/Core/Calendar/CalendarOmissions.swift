import Foundation

/// A filtered or not-yet-loaded snapshot is never evidence that an occurrence disappeared.
struct CalendarOmissions {
    struct Record: Codable, Equatable {
        let expiresAt: Date?
        let reminderCalendarID: String?
        let due: Date?

        init(item: UpcomingItem? = nil) {
            expiresAt = item?.kind == .event ? item.flatMap { $0.endDate ?? $0.date } : nil
            reminderCalendarID = item?.kind == .reminder ? item?.calendarID : nil
            due = item?.date
        }
    }

    private static let storageKey = "calendarOmissions.v1"
    private var records: [String: Record]
    private(set) var keys: Set<String>

    init(defaults: UserDefaults) {
        if let data = defaults.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = saved
        } else {
            let legacy = Set(defaults.stringArray(forKey: DefaultsKeys.skippedItemKeys) ?? [])
            records = Dictionary(uniqueKeysWithValues: legacy.map { ($0, Record()) })
        }
        keys = Set(records.keys)
    }

    mutating func insert(_ item: UpcomingItem, defaults: UserDefaults) {
        records[item.notificationKey] = Record(item: item)
        save(defaults)
    }

    mutating func observe(_ items: [UpcomingItem], now: Date, defaults: UserDefaults) {
        guard !records.isEmpty else { return }
        let old = records
        for item in items where records[item.notificationKey] != nil {
            records[item.notificationKey] = Record(item: item)
        }
        records = records.filter { $0.value.expiresAt.map { $0 > now } ?? true }
        if records != old { save(defaults) }
    }

    mutating func confirmReminderFetch(_ items: [UpcomingItem], calendarIDs: Set<String>, through end: Date, defaults: UserDefaults) {
        guard !records.isEmpty else { return }
        let present = Set(items.map(\.notificationKey))
        let oldCount = records.count
        records = records.filter { key, record in
            guard let id = record.reminderCalendarID, calendarIDs.contains(id),
                  let due = record.due, due <= end else { return true }
            return present.contains(key)
        }
        if oldCount != records.count { save(defaults) }
    }

    mutating func restoreAll(defaults: UserDefaults) {
        records.removeAll()
        save(defaults)
    }

    private mutating func save(_ defaults: UserDefaults) {
        keys = Set(records.keys)
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: Self.storageKey)
            defaults.removeObject(forKey: DefaultsKeys.skippedItemKeys)
        }
    }
}
