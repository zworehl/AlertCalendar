import AlertCalendarDomain
import AppKit
import Combine
import EventKit
import Foundation

extension EKReminder: @retroactive @unchecked Sendable {}

@MainActor
final class CalendarMonitor: ObservableObject {
    @Published var isInitialLoadInProgress = true {
        didSet {
            menuBarPresentationModel.setInitialLoading(isInitialLoadInProgress)
        }
    }
    let menuBarPresentationModel = MenuBarPresentationModel()
    @Published var hasEventsAccess = false
    @Published var hasRemindersAccess = false
    @Published var availableEventCalendars: [AvailableCalendar] = []
    @Published var availableReminderCalendars: [AvailableCalendar] = []
    @Published var upcomingItems: [UpcomingItem] = []
    @Published var activeAlertItem: UpcomingItem?
    @Published var calendarAccessDescription = L10n.text("Requesting access...")
    @Published var astronomyLocationStatus = L10n.text("Manual coordinates")
    @Published var lastRefreshDate: Date?
    @Published var refreshDiagnostics = CalendarMonitorRefreshDiagnostics()
    @Published var externalFeedDiagnostics = ExternalFeedDiagnostics()
    @Published var dataRefreshIssues: [DataRefreshIssue] = []
    var dataRefreshHealthState = CalendarMonitorDataRefreshHealthState()
    @Published var footballMenuSections: [FootballMenuCompetitionSection] = []
    @Published var footballLiveAndNextDaySection = FootballMatchesOverviewSection.placeholder(title: L10n.text("Now & Next 24 Hours"))
    @Published var managedFootballMatchIDs: Set<String> = []
    @Published var managedFootballMatches: [FootballFixtureMatch] = []
    @Published var gameSales: [GameSaleEvent] = []
    @Published var isRefreshingGameSales = false
    @Published var gameSalesErrorDescription: String?
    @Published private(set) var lastGameSalesRefreshDate: Date?
    @Published var isSyncingGoogleHolidays = false
    @Published var googleHolidaySyncErrorDescription: String?
    @Published private(set) var googleHolidayLastRefreshDate: Date?
    @Published private(set) var lastFootballRefreshDate: Date?
    @Published private(set) var lastAstronomyLocationRefreshDate: Date?
    @Published var calendarAlertRuleStatus: CalendarAlertSyncStatus?
    @Published var slackStatusSyncErrorDescription: String?
    @Published var lastSlackStatusSyncDate: Date?
    @Published var slackConnectionStatusMessage: String?
    @Published var slackRuntimeStatusDescription: String?
    @Published var agendaSummaryState = AgendaSummaryState.idle
    @Published var agendaSummaryAvailability = AgendaSummaryAvailability.unsupportedSystem
    @Published var agendaSummaryGenerationErrorDescription: String?
    @Published var rewrittenEventTitlesByItemKey: [String: String] = [:]
    @Published private(set) var currentSettings = AppSettings.defaults

    let eventStore: EKEventStore
    let calendarMutations: CalendarMutationCoordinator
    let startsBackgroundServices: Bool
    let cacheRepository = CalendarCacheRepository()
    var persistentCacheRestoreTask: Task<CalendarPersistentCacheSnapshot, Never>?
    var didRestorePersistentCaches = false
    var persistentCacheLoadDuration: TimeInterval?
    let defaults: UserDefaults
    let footballClient: FootballDataAPIClient
    let footballImageStore: FootballImageStore
    let gameSalesClient: GameSalesFeedClient
    let googleHolidayClient: GoogleHolidayFeedClient
    let slackClient: SlackAPIClient
    let agendaSummaryClient: any AgendaSummaryGenerating
    let agendaSummaryAttachmentPreviewProvider: any AgendaSummaryAttachmentPreviewProviding
    let agendaSummaryLinkPreviewProvider: any AgendaSummaryLinkPreviewProviding
    let eventTitleRewriter: any EventTitleRewriting
    let eventMailContextProvider: any EventMailContextProviding
    let clock: AlertCalendarClockProviding
    let footballMatchCacheStore: FootballMatchCacheStore?
    let footballCompetitionAvailabilityStore: FootballCompetitionAvailabilityStore?
    let eventTitleRewriteCacheStore: EventTitleRewriteCacheStore?

    var settingsStore: AppSettingsStore {
        AppSettingsStore(defaults: defaults)
    }

    var heartbeatTask: Task<Void, Never>?
    var menuBarAnimationCancellable: AnyCancellable?
    @Published var activeFocusCalendarFilterState: FocusCalendarFilterState?
    var focusFilterRuntime = FocusFilterRuntimeState()
    var defaultsObserver: AnyCancellable?
    var eventStoreObserver: AnyCancellable?
    var appActivationObserver: AnyCancellable?
    var workspaceResumeObserver: AnyCancellable?
    var terminationObserver: AnyCancellable?
    let refreshCoordinator = CalendarMonitorRefreshCoordinator()
    let feedRefreshCoordinator = CalendarMonitorRefreshCoordinator()
    var lastCalendarStateRefreshDate: Date?
    var lastPeriodicRefreshDate: Date?
    var lastAgendaSummaryAvailabilityCheckDate: Date?
    var birthdayCalendarIDs: Set<String> = []
    var allDayEventItems: [UpcomingItem] = []
    var alertCacheExpirations: [String: Date] = [:]
    var alreadyNotified: Set<String> = []
    var silencedAlertKeys: Set<String> = []
    var omissions: CalendarOmissions
    var skippedItemKeys: Set<String> { omissions.keys }
    var locationRuntimeState = CalendarMonitorLocationRuntimeState()
    var footballState = CalendarMonitorFootballState()
    var gameSalesState = CalendarMonitorGameSalesState()
    var googleHolidayState = CalendarMonitorGoogleHolidayState()
    var menuBarRotationState = MenuBarRotationState()
    var pinnedFootballMenuBarRotationState = MenuBarRotationState()
    var slackRuntimeState = CalendarMonitorSlackRuntimeState()
    var calendarAlertFullSyncTask: Task<Void, Never>?
    var calendarAlertFullSyncFingerprintInProgress: String?
    var agendaSummaryTask: Task<Void, Never>?
    var agendaSummaryRetryTask: Task<Void, Never>?
    var agendaSummaryRetryAttempt = 0
    var agendaSummaryRequestFingerprint: Int?
    var eventTitleRewriteTask: Task<Void, Never>?
    var eventTitleRewriteRetryTask: Task<Void, Never>?
    var eventTitleRewriteRetryAttempt = 0
    var eventTitleRewriteFingerprint: Int?
    var notificationAuthorizationTask: Task<Void, Never>?
    var persistentEventTitleRewriteCache = EventTitleRewriteCacheSnapshot.empty
    var virtualLocationTextCache = AlertCalendarLRUCache<String, Bool>(capacity: 256)
    var lastSuccessfulReminderItems: [UpcomingItem] = []
    var reminderRefreshTask: Task<Void, Never>?
    var reminderRefreshToken: UUID?
    var reminderRefreshFingerprint: String?

    init(
        eventStore: EKEventStore = EKEventStore(),
        defaults: UserDefaults = .standard,
        footballClient: FootballDataAPIClient = FootballDataAPIClient(),
        footballImageStore: FootballImageStore = FootballImageStore(),
        gameSalesClient: GameSalesFeedClient = GameSalesFeedClient(),
        googleHolidayClient: GoogleHolidayFeedClient = GoogleHolidayFeedClient(),
        slackClient: SlackAPIClient = SlackAPIClient(),
        agendaSummaryClient: any AgendaSummaryGenerating = AppleIntelligenceAgendaSummaryClient(),
        agendaSummaryAttachmentPreviewProvider: any AgendaSummaryAttachmentPreviewProviding = AgendaSummaryAttachmentPreviewClient(),
        agendaSummaryLinkPreviewProvider: any AgendaSummaryLinkPreviewProviding = AgendaSummaryLinkPreviewClient(),
        eventTitleRewriter: any EventTitleRewriting = AppleIntelligenceEventTitleRewriter(),
        eventMailContextProvider: any EventMailContextProviding = AppleMailEventContextProvider(),
        clock: AlertCalendarClockProviding = SystemAlertCalendarClock(),
        footballMatchCacheStore: FootballMatchCacheStore? = nil,
        footballCompetitionAvailabilityStore: FootballCompetitionAvailabilityStore? = nil,
        eventTitleRewriteCacheStore: EventTitleRewriteCacheStore? = nil,
        calendarMutationStore: (any CalendarEventMutationStore)? = nil,
        startServices: Bool = true
    ) {
        self.eventStore = eventStore
        self.calendarMutations = CalendarMutationCoordinator(
            store: calendarMutationStore ?? EventKitCalendarMutationStore(eventStore: eventStore)
        )
        self.startsBackgroundServices = startServices
        self.defaults = defaults
        self.omissions = CalendarOmissions(defaults: defaults)
        self.footballClient = footballClient
        self.footballImageStore = footballImageStore
        self.gameSalesClient = gameSalesClient
        self.googleHolidayClient = googleHolidayClient
        self.slackClient = slackClient
        self.agendaSummaryClient = agendaSummaryClient
        self.agendaSummaryAttachmentPreviewProvider = agendaSummaryAttachmentPreviewProvider
        self.agendaSummaryLinkPreviewProvider = agendaSummaryLinkPreviewProvider
        self.eventTitleRewriter = eventTitleRewriter
        self.eventMailContextProvider = eventMailContextProvider
        self.clock = clock
        self.footballMatchCacheStore = footballMatchCacheStore
            ?? (defaults === UserDefaults.standard ? FootballMatchCacheStore.defaultStore() : nil)
        self.footballCompetitionAvailabilityStore = footballCompetitionAvailabilityStore
            ?? (defaults === UserDefaults.standard ? FootballCompetitionAvailabilityStore.defaultStore() : nil)
        self.eventTitleRewriteCacheStore = eventTitleRewriteCacheStore
            ?? (defaults === UserDefaults.standard ? EventTitleRewriteCacheStore.defaultStore() : nil)
        self.agendaSummaryAvailability = agendaSummaryClient.availability

        registerDefaultSettings()
        activeFocusCalendarFilterState = FocusCalendarFilterStateStore.load(defaults: defaults)
        currentSettings = settingsStore.load()
        if defaults === UserDefaults.standard { AlertCalendarLanguage.current = currentSettings.language }
        managedFootballEventRecords = Self.decodeManagedFootballEventRecords(
            from: defaults.data(forKey: DefaultsKeys.managedFootballEventRecords)
        )
        managedGameSaleEventRecords = Self.decodeManagedGameSaleEventRecords(
            from: defaults.data(forKey: DefaultsKeys.managedGameSaleEventRecords)
        )
        managedGoogleHolidayEventRecords = Self.decodeManagedGoogleHolidayEventRecords(
            from: defaults.data(forKey: DefaultsKeys.managedGoogleHolidayEventRecords)
        )
        self.googleHolidayLastRefreshDate = defaults.object(
            forKey: DefaultsKeys.googleHolidayLastRefreshDate
        ) as? Date
        if startServices {
            startObservers()
            startHeartbeat()
            Task {
                await bootstrap()
            }
        }
    }

    private static func decodeManagedFootballEventRecords(from data: Data?) -> [ManagedFootballEventRecord] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([ManagedFootballEventRecord].self, from: data)) ?? []
    }

    private static func decodeManagedGameSaleEventRecords(from data: Data?) -> [ManagedGameSaleEventRecord] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([ManagedGameSaleEventRecord].self, from: data)) ?? []
    }

    private static func decodeManagedGoogleHolidayEventRecords(
        from data: Data?
    ) -> [ManagedGoogleHolidayEventRecord] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([ManagedGoogleHolidayEventRecord].self, from: data)) ?? []
    }

    func refreshNow(reason: CalendarMonitorRefreshReason = .manual) {
        enqueueRefresh(reason: reason)
    }

    func silenceCurrentAlert() {
        guard let activeAlertItem else { return }
        silencedAlertKeys.insert(activeAlertItem.notificationKey)
        let now = fixedSecondNow()
        evaluateAlert(now: now, settings: currentSettings)
        updateMenuBarState(now: now, settings: currentSettings)
    }

    func subtitle(for item: UpcomingItem) -> String {
        let now = fixedSecondNow()
        let dateText: String
        if item.isDateOnlyReminder {
            dateText = Self.dayFormatter.string(from: item.date)
        } else if item.kind == .event, let endDate = item.endDate, item.date <= now, endDate > now {
            dateText = L10n.text("Started \(Self.dayFormatter.string(from: item.date)) at \(Self.timeFormatter.string(from: item.date))")
        } else {
            dateText = L10n.text("\(Self.dayFormatter.string(from: item.date)) at \(Self.timeFormatter.string(from: item.date))")
        }

        let settings = snapshotSettings()
        let tail: String
        if item.isDateOnlyReminder {
            tail = AlertCalendarRelativeTimeFormatter.calendarDayRelativeText(
                for: item.date,
                relativeTo: now
            )
        } else if item.kind == .event, let endDate = item.endDate, item.date <= now, endDate > now {
            switch settings.activeEventDisplayMode {
            case .remaining:
                tail = L10n.text("\(relativeCountdown(to: endDate, from: now, simplified: settings.useSimplifiedCountdown)) left")
            case .elapsed:
                tail = L10n.text("started \(elapsedCountdown(from: item.date, to: now, simplified: settings.useSimplifiedCountdown)) ago")
            }
        } else if item.kind == .reminder, item.date <= now {
            tail = L10n.text("\(elapsedCountdown(from: item.date, to: now, simplified: settings.useSimplifiedCountdown)) ago")
        } else {
            tail = L10n.text("in \(relativeCountdown(to: item.date, from: now, simplified: settings.useSimplifiedCountdown))")
        }
        return "\(L10n.lookup(item.kind.rawValue)) • \(item.calendarName) • \(dateText) • \(tail)"
    }

    var activeAlertDescription: String? {
        guard let activeAlertItem else { return nil }
        return Self.alertDescription(for: activeAlertItem, now: fixedSecondNow())
    }

    static var dayFormatter: DateFormatter {
        let formatter = cachedDayFormatter
        formatter.locale = AlertCalendarLanguage.locale
        return formatter
    }
    private static let cachedDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, MMM d"
        return formatter
    }()

    static var timeFormatter: DateFormatter {
        let formatter = cachedTimeFormatter
        formatter.locale = AlertCalendarLanguage.locale
        formatter.dateFormat = AlertCalendarLanguage.uses24HourTime() ? "HH:mm" : "h:mm a"
        return formatter
    }
    private static let cachedTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    static let dayKeyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        return formatter
    }()

    func fixedSecondNow() -> Date {
        clock.nowRoundedToSecond()
    }

    func markGameSalesRefreshed(at date: Date) {
        lastGameSalesRefreshDate = date
    }

    func markGoogleHolidaysRefreshed(at date: Date) {
        googleHolidayLastRefreshDate = date
    }

    func markFootballRefreshed(at date: Date) {
        lastFootballRefreshDate = date
    }

    func markAstronomyLocationRefreshed(at date: Date) {
        lastAstronomyLocationRefreshDate = date
    }

    func reloadCurrentSettings(_ loadedSettings: AppSettings? = nil) {
        let settings = loadedSettings ?? settingsStore.load()
        let shouldInvalidateAgendaSummary = currentSettings.language != settings.language
            || currentSettings.showAgendaSummary != settings.showAgendaSummary
            || currentSettings.agendaSummaryMaximumWords != settings.agendaSummaryMaximumWords
            || currentSettings.useLinkedPagePreviewsInAgendaSummary != settings.useLinkedPagePreviewsInAgendaSummary
        if defaults === UserDefaults.standard { AlertCalendarLanguage.current = settings.language }
        currentSettings = settings
        if shouldInvalidateAgendaSummary {
            cancelAgendaSummary()
        }
        if !isInitialLoadInProgress {
            prepareNotificationAuthorizationIfNeeded(settings: settings)
            updateWiFiNetworkMonitoring(isEnabled: settings.useAutomaticAstronomyLocation)
        }
    }

    func persistSettings(_ settings: AppSettings) {
        settingsStore.save(settings)
        reloadCurrentSettings()
    }

    @discardableResult
    func enqueueRefresh(reason: CalendarMonitorRefreshReason = .manual) -> (local: Int, feed: Int?) {
        guard !footballState.isShuttingDown else { return (0, nil) }
        let local = refreshCoordinator.enqueue(
            reason: reason,
            now: { [weak self] in self?.fixedSecondNow() ?? AlertCalendarClock.nowRoundedToSecond() },
            publishDiagnostics: { [weak self] _ in self?.publishRefreshDiagnostics() },
            refreshReasons: { [weak self] reasons in
                await self?.refreshUpcomingItemsImpl(reasons: reasons)
                    ?? CalendarMonitorRefreshExecutionReport()
            }
        )
        let needsFeeds = reason.triggersManagedFootballSync || reason.triggersFootballAutoAddSync
            || reason.evaluatesGameSales || reason.evaluatesGoogleHolidays
        guard needsFeeds else { return (local, nil) }
        let feed = feedRefreshCoordinator.enqueue(
            reason: reason, now: { [clock] in clock.nowRoundedToSecond() },
            publishDiagnostics: { [weak self] _ in self?.publishRefreshDiagnostics() },
            refreshReasons: { [weak self] reasons in
                await self?.refreshExternalFeeds(reasons: reasons) ?? CalendarMonitorRefreshExecutionReport()
            }
        )
        return (local, feed)
    }

    private func publishRefreshDiagnostics() {
        let local = refreshCoordinator.diagnostics
        let feeds = feedRefreshCoordinator.diagnostics
        let latest = (feeds.lastStartedAt ?? .distantPast) > (local.lastStartedAt ?? .distantPast) ? feeds : local
        var combined = local.isInProgress ? local : feeds.isInProgress ? feeds : latest
        combined.pendingReasons = local.pendingReasons.union(feeds.pendingReasons)
        combined.phaseDurations = local.phaseDurations.merging(feeds.phaseDurations) { _, feed in feed }
        setIfChanged(\.refreshDiagnostics, to: combined)
    }

    func enqueueRefreshAndWait(reason: CalendarMonitorRefreshReason = .manual) async {
        let requestID = enqueueRefresh(reason: reason)
        await refreshCoordinator.waitForRequest(requestID.local)
        if let feed = requestID.feed { await feedRefreshCoordinator.waitForRequest(feed) }
    }
}
