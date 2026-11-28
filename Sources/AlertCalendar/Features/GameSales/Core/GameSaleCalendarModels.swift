import Foundation

enum GameSaleCalendarAlertOption: String, CaseIterable, Identifiable, Sendable {
    case none
    case atTimeOfEvent
    case fifteenMinutesBefore
    case oneHourBefore
    case oneDayBefore

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none:
            return L10n.text("None")
        case .atTimeOfEvent:
            return L10n.text("At time of event")
        case .fifteenMinutesBefore:
            return L10n.text("15 minutes before")
        case .oneHourBefore:
            return L10n.text("1 hour before")
        case .oneDayBefore:
            return L10n.text("1 day before")
        }
    }

    func relativeOffset() -> TimeInterval? {
        switch self {
        case .none:
            return nil
        case .atTimeOfEvent:
            return 0
        case .fifteenMinutesBefore:
            return -15 * 60
        case .oneHourBefore:
            return -60 * 60
        case .oneDayBefore:
            return -24 * 60 * 60
        }
    }
}

struct ManagedGameSaleEventRecord: Codable, Equatable, Sendable {
    let sale: GameSaleEvent
    let calendarIdentifier: String
    let eventIdentifier: String?
    let eventUID: String?

    // Older versions also recorded matches they found in the user's calendar.
    var createdByAlertCalendar: Bool? = true

    func permitsAutomaticChanges(inDedicatedCalendar: Bool) -> Bool {
        createdByAlertCalendar == true || inDedicatedCalendar
    }

    var saleID: String { sale.id }
}

enum GameSalePresence: Equatable, Sendable {
    case absent
    case external
    case managed
}

struct GameSaleNotificationMessage: Equatable, Sendable {
    let title: String
    let body: String
}
