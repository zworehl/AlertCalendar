import EventKit
import XCTest
@testable import AlertCalendar

@MainActor
final class CalendarOwnershipIntegrationTests: XCTestCase {
    func testMatchingPersonalSaleStaysExternalThroughAutomaticAddAndCleanup() async throws {
        let store = MemoryEventStore()
        let mutations = MutationStore()
        let monitor = makeMonitor(store, mutations)
        let calendar = try XCTUnwrap(store.destination)
        let now = Date()
        let sale = makeSale(now: now)
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = sale.title
        event.startDate = sale.startDate
        event.endDate = sale.endDateExclusive
        event.isAllDay = true
        event.url = sale.officialURL
        event.notes = "Personal annotation"
        store.visibleEvents = [event]
        monitor.fetchedGameSales = [sale]
        monitor.defaults.set([GameStore.steam.rawValue], forKey: DefaultsKeys.gameSaleAutoAddStoreIDs)
        monitor.refreshGameSaleTrackingSnapshot(now: now)
        XCTAssertEqual(monitor.gameSalePresenceByID[sale.id], .external)
        await monitor.autoAddGameSalesIfNeeded(now: now)
        let added = await monitor.addGameSaleToCalendar(sale)
        XCTAssertFalse(added)
        try monitor.reconcileManagedGameSalesWithFetchedSchedule()
        try monitor.cleanupEndedGameSales(now: sale.endDateExclusive + 10, calendarSnapshots: monitor.gameSaleCalendarSnapshots(now: now))
        XCTAssertTrue(monitor.managedGameSaleEventRecords.isEmpty)
        XCTAssertEqual(mutations.stagedWrites, 0)
        XCTAssertEqual(event.notes, "Personal annotation")
    }

    func testGameSaleCommitFailureLeavesNoOwnershipAndCanBeRetried() async {
        let mutations = MutationStore()
        mutations.failCommit = 1
        let monitor = makeMonitor(MemoryEventStore(), mutations)
        let sale = makeSale(now: Date())
        let failed = await monitor.addGameSaleToCalendar(sale)
        XCTAssertFalse(failed)
        XCTAssertEqual(mutations.resets, 1)
        XCTAssertTrue(monitor.managedGameSaleEventRecords.isEmpty)
        XCTAssertTrue(monitor.lastGameSalesRefreshAttemptFailed)
        let retried = await monitor.addGameSaleToCalendar(sale)
        XCTAssertTrue(retried)
        XCTAssertEqual(monitor.managedGameSaleEventRecords.map(\.saleID), [sale.id])
        XCTAssertEqual(mutations.successfulWrites, 1)
    }

    func testHolidayOwnershipCheckpointsOnlyCommittedBatches() async throws {
        let store = MemoryEventStore()
        let mutations = MutationStore()
        mutations.failCommit = 2
        let monitor = makeMonitor(store, mutations)
        let calendar = try XCTUnwrap(store.destination)
        let now = Date()
        let holidays = (0..<101).map { index in
            GoogleHolidayEvent(id: "holiday-\(index)", title: "Holiday \(index)", startDate: now,
                endDateExclusive: now + 86_400, countryIDs: ["CR"], sourceUIDs: ["id-\(index)"])
        }
        do {
            try await monitor.reconcileGoogleHolidayEvents(holidays, targetCalendar: calendar, expectedSettings: monitor.snapshotSettings())
            XCTFail("The second batch should fail")
        } catch CalendarMutationCoordinator.TransactionError.commitFailed {
            XCTAssertEqual(mutations.successfulWrites, 100)
            XCTAssertEqual(mutations.resets, 1)
            XCTAssertEqual(Set(monitor.managedGoogleHolidayEventRecords.map(\.holiday.id)), Set(holidays.prefix(100).map(\.id)))
        }
    }

    private func makeSale(now: Date) -> GameSaleEvent {
        let start = Calendar.current.startOfDay(for: now)
        return GameSaleEvent(store: .steam, sourceID: "summer", title: "Summer Sale", startDate: start,
            endDateExclusive: start + 2 * 86_400, officialURL: URL(string: "https://store.steampowered.com/sale/summer")!)
    }

    private func makeMonitor(_ store: MemoryEventStore, _ mutations: MutationStore) -> CalendarMonitor {
        let suite = "CalendarOwnershipIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = "Personal"
        store.destination = calendar
        defaults.set(calendar.calendarIdentifier, forKey: DefaultsKeys.gameSaleTargetCalendarID)
        let monitor = CalendarMonitor(eventStore: store, defaults: defaults, calendarMutationStore: mutations, startServices: false)
        monitor.hasEventsAccess = true
        return monitor
    }

    private final class MemoryEventStore: EKEventStore {
        var destination: EKCalendar?
        var visibleEvents: [EKEvent] = []
        override func calendars(for entityType: EKEntityType) -> [EKCalendar] {
            entityType == .event ? [destination].compactMap { $0 } : []
        }
        override func calendar(withIdentifier identifier: String) -> EKCalendar? {
            destination?.calendarIdentifier == identifier ? destination : nil
        }
        override func events(matching predicate: NSPredicate) -> [EKEvent] { visibleEvents }
        override func predicateForEvents(withStart startDate: Date, end endDate: Date, calendars: [EKCalendar]?) -> NSPredicate {
            NSPredicate(value: true)
        }
    }

    private final class MutationStore: CalendarEventMutationStore {
        enum Failure: Error { case injected }
        var failCommit: Int?
        var stagedWrites = 0
        var successfulWrites = 0
        var resets = 0
        private var pending = 0
        private var commits = 0
        func save(_ event: EKEvent, span: EKSpan, commit: Bool) throws { pending += 1; stagedWrites += 1 }
        func remove(_ event: EKEvent, span: EKSpan, commit: Bool) throws { pending += 1; stagedWrites += 1 }
        func commit() throws {
            commits += 1
            if commits == failCommit { throw Failure.injected }
            successfulWrites += pending
            pending = 0
        }
        func reset() { resets += 1; pending = 0 }
    }
}
