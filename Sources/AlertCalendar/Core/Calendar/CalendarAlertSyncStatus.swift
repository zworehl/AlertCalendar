enum CalendarAlertSyncStatus: Equatable {
    case progress(Int)
    case updated(Int)
    case waiting
    case failed

    var message: String {
        switch self {
        case .progress(let percent): L10n.text("Updating calendar alerts (\(percent)%)")
        case .updated(let count): L10n.text("Calendar alerts updated. Events changed: \(count).")
        case .waiting: L10n.text("Waiting for a writable calendar.")
        case .failed: L10n.text("Some calendar alerts could not be saved.")
        }
    }

    var symbol: String {
        switch self {
        case .progress: "arrow.triangle.2.circlepath"
        case .updated: "checkmark.circle"
        case .waiting: "clock"
        case .failed: "exclamationmark.triangle"
        }
    }
}
