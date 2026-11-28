import EventKit
import Foundation

extension CalendarMonitor {
    func gameSaleCalendarAlertOption() -> GameSaleCalendarAlertOption {
        GameSaleCalendarAlertOption(
            rawValue: defaults.string(forKey: DefaultsKeys.gameSaleCalendarAlertOption) ?? ""
        ) ?? .fifteenMinutesBefore
    }

    func applyGameSaleAlertConfiguration(to event: EKEvent) {
        if let relativeOffset = gameSaleCalendarAlertOption().relativeOffset() {
            event.alarms = [EKAlarm(relativeOffset: relativeOffset)]
        } else {
            event.alarms = nil
        }
    }

    func applyManagedGameSaleAlertConfiguration() {
        guard hasEventsAccess else { return }
        do {
            try calendarMutations.perform { batch in
                for record in managedGameSaleEventRecords {
                    guard let event = resolveManagedGameSaleEvent(for: record) else { continue }
                    let previous = event.alarms ?? []
                    applyGameSaleAlertConfiguration(to: event)
                    if !Self.calendarAlarmsAreEquivalent(previous, event.alarms ?? []) {
                        try batch.save(event)
                    }
                }
            }
        } catch {
            reportGameSaleMutationFailure(error)
        }
    }
}
