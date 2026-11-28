import EventKit
import Foundation

extension CalendarMonitor {
    nonisolated static let currentGoogleHolidayIdentityVersion = 4
    nonisolated static let googleHolidayManagedMarker = "Managed by Alert Calendar • Google Holidays v3"
    nonisolated static let legacyGoogleHolidayManagedMarkers = [
        "Managed by Alert Calendar • Google Holidays v1",
        "Managed by Alert Calendar • Google Holidays v2",
    ]

    func persistManagedGoogleHolidayEventRecords(_ records: [ManagedGoogleHolidayEventRecord]) {
        var byHolidayID: [String: ManagedGoogleHolidayEventRecord] = [:]
        for record in records {
            let existing = byHolidayID[record.holiday.id]
            let candidateHasIdentifier = record.eventIdentifier != nil || record.eventUID != nil
            let existingHasIdentifier = existing?.eventIdentifier != nil || existing?.eventUID != nil
            if existing == nil || candidateHasIdentifier || !existingHasIdentifier {
                byHolidayID[record.holiday.id] = record
            }
        }

        let normalized = byHolidayID.values.sorted { lhs, rhs in
            if lhs.holiday.startDate != rhs.holiday.startDate {
                return lhs.holiday.startDate < rhs.holiday.startDate
            }
            return lhs.holiday.id < rhs.holiday.id
        }
        guard normalized != managedGoogleHolidayEventRecords else { return }
        managedGoogleHolidayEventRecords = normalized

        if normalized.isEmpty {
            defaults.removeObject(forKey: DefaultsKeys.managedGoogleHolidayEventRecords)
        } else if let data = try? JSONEncoder().encode(normalized) {
            defaults.set(data, forKey: DefaultsKeys.managedGoogleHolidayEventRecords)
        }
    }

    func reconcileGoogleHolidayEvents(
        _ desiredHolidays: [GoogleHolidayEvent],
        targetCalendar: EKCalendar,
        allowsDeletion: Bool = true,
        expectedSettings: AppSettings
    ) async throws {
        let calendar = holidayCalendar()
        var existingByHolidayID: [String: [ExistingGoogleHolidayEvent]] = [:]
        let recordsByHolidayID = Dictionary(
            managedGoogleHolidayEventRecords.map { ($0.holiday.id, $0.holiday) },
            uniquingKeysWith: { existing, _ in existing }
        )
        var seenEventIdentities: Set<String> = []
        let existingEvents = await managedGoogleHolidayEvents(
            records: managedGoogleHolidayEventRecords,
            including: [targetCalendar]
        )
        try ensureGoogleHolidayRequestIsCurrent(expectedSettings)
        for event in existingEvents {
            guard let holidayID = managedGoogleHolidayID(
                for: event,
                records: managedGoogleHolidayEventRecords,
                calendar: calendar
            ) else { continue }
            let identity = event.eventIdentifier ?? normalizedEventUID(for: event) ?? UUID().uuidString
            guard seenEventIdentities.insert(identity).inserted else { continue }
            existingByHolidayID[holidayID, default: []].append(
                ExistingGoogleHolidayEvent(
                    event: event,
                    recordedHoliday: recordsByHolidayID[holidayID]
                )
            )
        }

        var changes: [HolidayChange] = []
        for holiday in desiredHolidays {
            var candidates = existingByHolidayID.removeValue(forKey: holiday.id) ?? []
            let migrationKeys = existingByHolidayID.compactMap { key, existingEvents -> String? in
                existingEvents.contains {
                    googleHolidayMigrationCandidate(
                        $0,
                        matches: holiday,
                        calendar: calendar
                    )
                } ? key : nil
            }
            for migrationKey in migrationKeys {
                candidates.append(contentsOf: existingByHolidayID.removeValue(forKey: migrationKey) ?? [])
            }

            let preferred = candidates.first { $0.event.calendar?.calendarIdentifier == targetCalendar.calendarIdentifier }
                ?? candidates.first
            let event = preferred?.event ?? EKEvent(eventStore: eventStore)
            let needsSave = preferred == nil || googleHolidayEventNeedsUpdate(event, holiday: holiday, calendar: targetCalendar)
            let duplicates = allowsDeletion ? candidates.map(\.event).filter { $0 !== event } : []
            changes.append(.retain(holiday, event, targetCalendar, needsSave: needsSave,
                                   duplicates: duplicates, previousIDs: migrationKeys))
        }
        if allowsDeletion {
            for (id, stale) in existingByHolidayID {
                changes.append(.remove(id, stale.map(\.event)))
            }
        }
        try await commitHolidayChanges(changes, settings: expectedSettings)
    }

    private enum HolidayChange {
        case retain(GoogleHolidayEvent, EKEvent, EKCalendar, needsSave: Bool, duplicates: [EKEvent], previousIDs: [String])
        case remove(String, [EKEvent])
    }

    private func commitHolidayChanges(_ changes: [HolidayChange], settings: AppSettings) async throws {
        var records = Dictionary(managedGoogleHolidayEventRecords.map { ($0.holiday.id, $0) },
                                 uniquingKeysWith: { first, _ in first })
        for start in stride(from: 0, to: changes.count, by: 100) {
            try ensureGoogleHolidayRequestIsCurrent(settings)
            let chunk = changes[start..<min(start + 100, changes.count)]
            try calendarMutations.perform { batch in
                for change in chunk {
                    switch change {
                    case let .retain(holiday, event, calendar, needsSave, duplicates, _):
                        if needsSave {
                            applyGoogleHoliday(holiday, to: event, calendar: calendar)
                            try batch.save(event)
                        }
                        for duplicate in duplicates { try batch.remove(duplicate) }
                    case let .remove(_, events):
                        for event in events { try batch.remove(event) }
                    }
                }
            }
            for change in chunk {
                switch change {
                case let .retain(holiday, event, calendar, _, _, previousIDs):
                    for id in previousIDs { records.removeValue(forKey: id) }
                    records[holiday.id] = ManagedGoogleHolidayEventRecord(
                        holiday: holiday, calendarIdentifier: calendar.calendarIdentifier,
                        eventIdentifier: event.eventIdentifier, eventUID: normalizedEventUID(for: event)
                    )
                case let .remove(id, _):
                    records.removeValue(forKey: id)
                }
            }
            persistManagedGoogleHolidayEventRecords(Array(records.values))
            await Task.yield()
        }
        try ensureGoogleHolidayRequestIsCurrent(settings)
    }

    func removeAllManagedGoogleHolidayEvents(expectedSettings: AppSettings) async throws {
        let targetCalendars = resolvedGoogleHolidayTargetCalendar().map { [$0] } ?? []
        let records = managedGoogleHolidayEventRecords
        let events = await managedGoogleHolidayEvents(records: records, including: targetCalendars)
        let calendar = holidayCalendar()
        var byID: [String: [EKEvent]] = [:]
        var seen = Set<String>()
        for event in events where seen.insert(event.calendarItemIdentifier).inserted {
            if let id = managedGoogleHolidayID(for: event, records: records, calendar: calendar) {
                byID[id, default: []].append(event)
            }
        }
        try await commitHolidayChanges(byID.map { .remove($0.key, $0.value) }, settings: expectedSettings)
    }

    private func managedGoogleHolidayEvents(
        records: [ManagedGoogleHolidayEventRecord],
        including additionalCalendars: [EKCalendar]
    ) async -> [EKEvent] {
        let recordCalendarIDs = Set(records.map(\.calendarIdentifier))
        var calendarsByID = Dictionary(
            uniqueKeysWithValues: eventStore.calendars(for: .event)
                .filter { recordCalendarIDs.contains($0.calendarIdentifier) }
                .map { ($0.calendarIdentifier, $0) }
        )
        for calendar in additionalCalendars {
            calendarsByID[calendar.calendarIdentifier] = calendar
        }
        let calendars = Array(calendarsByID.values)
        guard !calendars.isEmpty else { return [] }

        let calendar = holidayCalendar()
        let now = fixedSecondNow()
        let year = calendar.component(.year, from: now)
        let defaultStart = calendar.date(from: DateComponents(year: year - 1, month: 1, day: 1))
            ?? now.addingTimeInterval(-366 * 86_400)
        let defaultEnd = calendar.date(from: DateComponents(year: year + 6, month: 1, day: 1))
            ?? now.addingTimeInterval(6 * 366 * 86_400)
        let earliestRecordDate = records.map(\.holiday.startDate).min() ?? defaultStart
        let latestRecordDate = records.map(\.holiday.endDateExclusive).max() ?? defaultEnd
        let searchStart = min(defaultStart, earliestRecordDate.addingTimeInterval(-86_400))
        let searchEnd = max(defaultEnd, latestRecordDate.addingTimeInterval(2 * 86_400))
        let predicates = googleHolidayEventSearchPredicates(
            start: searchStart,
            end: searchEnd,
            calendars: calendars,
            calendar: calendar
        )
        let request = GoogleHolidayEventSearchRequest(
            eventStore: eventStore,
            predicates: predicates
        )
        let result = await Task.detached(priority: .userInitiated) {
            request.execute()
        }.value
        return result.events.filter { event in
            managedGoogleHolidayID(
                for: event,
                records: records,
                calendar: calendar
            ) != nil
        }
    }

    private func googleHolidayEventSearchPredicates(
        start: Date,
        end: Date,
        calendars: [EKCalendar],
        calendar: Calendar
    ) -> [NSPredicate] {
        var predicates: [NSPredicate] = []
        var intervalStart = start
        while intervalStart < end {
            let proposedEnd = calendar.date(byAdding: .year, value: 3, to: intervalStart) ?? end
            let intervalEnd = min(proposedEnd, end)
            predicates.append(
                eventStore.predicateForEvents(
                    withStart: intervalStart,
                    end: intervalEnd,
                    calendars: calendars
                )
            )
            intervalStart = intervalEnd
        }
        return predicates
    }

    private func applyGoogleHoliday(
        _ holiday: GoogleHolidayEvent,
        to event: EKEvent,
        calendar: EKCalendar
    ) {
        event.calendar = calendar
        event.title = holiday.calendarTitle
        event.isAllDay = true
        event.startDate = holiday.startDate
        event.endDate = Self.googleHolidayCalendarEndDate(
            endDateExclusive: holiday.endDateExclusive
        )
        event.availability = .free
        event.url = nil
        event.notes = nil
        event.alarms = []
    }

    private func googleHolidayEventNeedsUpdate(
        _ event: EKEvent,
        holiday: GoogleHolidayEvent,
        calendar: EKCalendar
    ) -> Bool {
        let gregorian = holidayCalendar()
        let eventEndDateExclusive = Self.googleHolidayExclusiveEndDate(
            fromCalendarEndDate: event.endDate,
            calendar: gregorian
        )
        return event.calendar?.calendarIdentifier != calendar.calendarIdentifier
            || event.title != holiday.calendarTitle
            || !gregorian.isDate(event.startDate, inSameDayAs: holiday.startDate)
            || !gregorian.isDate(eventEndDateExclusive, inSameDayAs: holiday.endDateExclusive)
            || !event.isAllDay
            || event.availability != .free
            || Self.googleHolidayEventNeedsMetadataCleanup(
                notes: event.notes,
                url: event.url
            )
            || !(event.alarms ?? []).isEmpty
    }

    nonisolated static func googleHolidayCalendarEndDate(
        endDateExclusive: Date
    ) -> Date {
        endDateExclusive.addingTimeInterval(-1)
    }

    nonisolated static func googleHolidayExclusiveEndDate(
        fromCalendarEndDate rawEndDate: Date,
        calendar: Calendar = .current
    ) -> Date {
        let endDay = calendar.startOfDay(for: rawEndDate)
        if abs(rawEndDate.timeIntervalSince(endDay)) < 1 {
            return endDay
        }
        return calendar.date(byAdding: .day, value: 1, to: endDay)
            ?? endDay.addingTimeInterval(86_400)
    }

    func googleHolidaySyncWindowContains(
        _ event: GoogleHolidaySourceEvent,
        now: Date
    ) -> Bool {
        let calendar = holidayCalendar()
        let year = calendar.component(.year, from: now)
        let start = calendar.date(from: DateComponents(year: year - 1, month: 1, day: 1))
            ?? now.addingTimeInterval(-366 * 86_400)
        let end = calendar.date(from: DateComponents(year: year + 6, month: 1, day: 1))
            ?? now.addingTimeInterval(6 * 366 * 86_400)
        return event.endDateExclusive > start && event.startDate < end
    }

    func holidayCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

}

private struct GoogleHolidayEventSearchRequest: @unchecked Sendable {
    let eventStore: EKEventStore
    let predicates: [NSPredicate]

    func execute() -> GoogleHolidayEventSearchResult {
        var eventsByIdentity: [String: EKEvent] = [:]
        for predicate in predicates {
            for event in eventStore.events(matching: predicate) {
                let identity = event.eventIdentifier
                    ?? event.calendarItemExternalIdentifier
                    ?? "\(event.calendar?.calendarIdentifier ?? "")|\(event.startDate.timeIntervalSinceReferenceDate)|\(event.title ?? "")"
                eventsByIdentity[identity] = event
            }
        }
        return GoogleHolidayEventSearchResult(events: Array(eventsByIdentity.values))
    }
}

private struct GoogleHolidayEventSearchResult: @unchecked Sendable {
    let events: [EKEvent]
}
