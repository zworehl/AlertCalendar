import AlertCalendarDomain
import XCTest
@testable import AlertCalendar

@MainActor
final class CalendarReliabilityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testSimultaneousAlertsCoalesceSoundAndSilencingRevealsNextItem() {
        let first = item("first"), second = item("second")
        var notified = Set<String>()
        let initial = AlertPolicy.evaluate([first, second], now: now, lead: 120, silenced: [], notified: &notified)
        XCTAssertEqual(initial.active?.id, "first")
        XCTAssertTrue(initial.playSound)
        XCTAssertEqual(notified, [first.notificationKey, second.notificationKey])
        let next = AlertPolicy.evaluate([first, second], now: now, lead: 120, silenced: [first.notificationKey], notified: &notified)
        XCTAssertEqual(next.active?.id, "second")
        XCTAssertFalse(next.playSound)
        XCTAssertTrue(AlertPolicy.isDue(first, now: first.date, lead: 120))
        XCTAssertFalse(AlertPolicy.isDue(first, now: first.date + AlertPolicy.startGracePeriod, lead: 120))
    }

    func testAstronomyUsesOriginEvenWhenTitlesMatch() {
        XCTAssertTrue(AlertPolicy.isDue(item("personal"), now: now, lead: 120))
        XCTAssertFalse(AlertPolicy.isDue(item("generated", astronomy: .sunrise), now: now, lead: 120))
    }

    func testOmissionsSurvivePartialSnapshotsAndExpireOnlyForTheirOwnScope() {
        let defaults = makeDefaults()
        let meeting = item("event"), reminder = item("todo", kind: .reminder)
        defaults.set([meeting.notificationKey], forKey: DefaultsKeys.skippedItemKeys)
        var state = CalendarOmissions(defaults: defaults)
        state.observe([meeting], now: now, defaults: defaults)
        state.insert(reminder, defaults: defaults)
        state = CalendarOmissions(defaults: defaults)
        state.observe([], now: now, defaults: defaults)
        state.confirmReminderFetch([], calendarIDs: ["other"], through: now + 100, defaults: defaults)
        state.confirmReminderFetch([], calendarIDs: ["home"], through: now, defaults: defaults)
        XCTAssertEqual(state.keys, [meeting.notificationKey, reminder.notificationKey])
        state.observe([], now: now + 500, defaults: defaults)
        XCTAssertEqual(state.keys, [reminder.notificationKey])
        state.confirmReminderFetch([reminder], calendarIDs: ["home"], through: now + 100, defaults: defaults)
        XCTAssertEqual(state.keys, [reminder.notificationKey])
        state.confirmReminderFetch([], calendarIDs: ["home"], through: now + 100, defaults: defaults)
        XCTAssertTrue(CalendarOmissions(defaults: defaults).keys.isEmpty)
    }

    func testCalendarInventoryPreservesSavedChoicesIncludingEmptySelection() {
        let defaults = makeDefaults()
        let monitor = CalendarMonitor(defaults: defaults, startServices: false)
        monitor.syncStoredSelection(for: .event, availableIDs: [])
        monitor.syncStoredSelection(for: .event, availableIDs: ["home", "work"])
        monitor.syncStoredSelection(for: .event, availableIDs: ["home"])
        XCTAssertEqual(monitor.selectedCalendarIDs(for: .event), ["work", "home"])
        defaults.set([String](), forKey: DefaultsKeys.selectedEventCalendarIDs)
        monitor.syncStoredSelection(for: .event, availableIDs: ["home", "work"])
        XCTAssertTrue(monitor.selectedCalendarIDs(for: .event).isEmpty)
        var settings = AppSettings.defaults
        settings.calendars.calendarAlertRules = [CalendarAlertRule(calendarID: "work")]
        var draft = SettingsDraft(settings: settings)
        draft.menuBarFontSize = 14
        let applied = draft.applied(to: settings, availableEventCalendarIDs: ["home"])
        XCTAssertEqual(applied.calendars.calendarAlertRules.map(\.calendarID), ["work"])
    }

    func testLocalCalendarRefreshCompletesWhileProviderQueueIsSuspended() async {
        let monitor = CalendarMonitor(defaults: makeDefaults(), startServices: false)
        var releaseProvider: CheckedContinuation<Void, Never>?
        let request = monitor.feedRefreshCoordinator.enqueue(reason: .manual, now: { self.now },
            publishDiagnostics: { _ in }, refresh: { _ in
                await withCheckedContinuation { releaseProvider = $0 }
                return .init()
            })
        await monitor.refreshUpcomingItems(reason: .focusFilterChanged)
        XCTAssertNotNil(monitor.lastRefreshDate)
        XCTAssertTrue(monitor.feedRefreshCoordinator.isRunning)
        while releaseProvider == nil { await Task.yield() }
        releaseProvider?.resume()
        await monitor.feedRefreshCoordinator.waitForRequest(request)
    }

    func testDeniedCalendarAccessDoesNotForceAOneSecondWakeup() {
        let monitor = CalendarMonitor(defaults: makeDefaults(), startServices: false)
        monitor.isInitialLoadInProgress = false
        monitor.lastAgendaSummaryAvailabilityCheckDate = now
        monitor.lastPeriodicRefreshDate = now
        monitor.hasEventsAccess = false
        monitor.hasRemindersAccess = false
        XCTAssertGreaterThan(monitor.nextHeartbeatInterval(now: now, settings: .defaults), 1)
        monitor.hasEventsAccess = true
        XCTAssertEqual(monitor.nextHeartbeatInterval(now: now, settings: .defaults), 1)
    }

    func testDuplicateLegacyFixtureParametersAreRejected() {
        let base = "alertcalendar-football://fixture?matchID=123&competition=league"
        XCTAssertEqual(ManagedFootballFixtureReference.parse(from: URL(string: base))?.matchID, "123")
        for suffix in ["&matchID=456", "&competition=other", "&matchID"] {
            XCTAssertNil(ManagedFootballFixtureReference.parse(from: URL(string: base + suffix)))
        }
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "CalendarReliabilityTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func item(_ id: String, kind: CalendarItemKind = .event, astronomy: AstronomyMoment? = nil) -> UpcomingItem {
        UpcomingItem(id: id, title: "Sunrise", date: now + 60, endDate: now + 180, isAllDay: false,
            showsMutedBackground: false, travelTimeMinutes: nil, locationText: nil, meetingURL: nil,
            calendarID: "home", calendarName: "Home", calendarColor: .systemBlue, kind: kind,
            astronomyMoment: astronomy, footballMatch: nil, footballMenuBarDisplay: nil)
    }
}
