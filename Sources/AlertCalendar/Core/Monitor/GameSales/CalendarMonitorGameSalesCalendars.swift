import EventKit
import Foundation

extension CalendarMonitor {
    func writableGameSaleTargetCalendars() -> [AvailableCalendar] {
        gameSaleTargetCalendars().map { calendar in
            AvailableCalendar(
                id: calendar.calendarIdentifier,
                title: calendar.title,
                color: color(from: calendar),
                kind: .event,
                accountTitle: normalizedAccountTitle(for: calendar),
                isSubscribed: calendar.type == .subscription
            )
        }
    }

    func gameSaleTargetCalendarID() -> String? {
        resolvedGameSaleTargetCalendar()?.calendarIdentifier
    }

    func gameSaleTargetCalendars() -> [EKCalendar] {
        eventStore.calendars(for: .event)
            .filter { calendar in
                calendar.type != .subscription
                    && calendar.type != .birthday
                    && calendar.allowsContentModifications
            }
            .sorted { lhs, rhs in
                lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
    }

    func resolvedGameSaleTargetCalendar() -> EKCalendar? {
        let writableCalendars = gameSaleTargetCalendars()
        guard !writableCalendars.isEmpty else { return nil }
        if let storedID = defaults.string(forKey: DefaultsKeys.gameSaleTargetCalendarID), !storedID.isEmpty {
            return writableCalendars.first { $0.calendarIdentifier == storedID }
        }

        if let namedGameSales = writableCalendars.first(where: {
            Self.isDedicatedGameSalesCalendarTitle($0.title)
        }) {
            defaults.set(namedGameSales.calendarIdentifier, forKey: DefaultsKeys.gameSaleTargetCalendarID)
            return namedGameSales
        }

        defaults.removeObject(forKey: DefaultsKeys.gameSaleTargetCalendarID)
        return nil
    }

    func ensureGameSaleTargetCalendarIsSelected(_ calendarIdentifier: String) {
        var selectedIDs = selectedCalendarIDs(for: .event)
        guard selectedIDs.insert(calendarIdentifier).inserted else { return }
        defaults.set(Array(selectedIDs).sorted(), forKey: DefaultsKeys.selectedEventCalendarIDs)
    }

    nonisolated static func isDedicatedGameSalesCalendarTitle(_ title: String) -> Bool {
        AppLanguage.allCases.contains { language in
            title.compare(
                L10n.lookup("Game Sales", language: language),
                options: [.caseInsensitive, .diacriticInsensitive]
            ) == .orderedSame
        }
    }
}
