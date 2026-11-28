import AlertCalendarDomain
import AppKit
import EventKit
import Foundation

extension CalendarMonitor {
    nonisolated static let timedEventStartAlertDuration = AlertPolicy.startGracePeriod

    nonisolated static func shouldShowTimedEventNowState(for item: UpcomingItem, now: Date) -> Bool {
        isActiveTimedEvent(item, now: now)
            && now.timeIntervalSince(item.date) < timedEventStartAlertDuration
    }

    nonisolated static func timedEventNowMenuSegment(
        for item: UpcomingItem,
        compactTitle: String,
        now: Date
    ) -> String? {
        guard shouldShowTimedEventNowState(for: item, now: now) else { return nil }
        return L10n.text("\(compactTitle) now")
    }

    nonisolated static func travelDepartureMenuSegment(
        for item: UpcomingItem,
        compactTitle: String,
        now: Date,
        simplified: Bool
    ) -> String? {
        guard let travelStartDate = travelStartDate(for: item),
              now < item.date
        else {
            return nil
        }

        if travelStartDate > now {
            let countdownText = formattedRelativeCountdown(
                to: travelStartDate,
                from: now,
                simplified: simplified
            )
            return L10n.text("\(compactTitle) leave in \(countdownText)")
        }

        return L10n.text("Leave now for \(compactTitle)")
    }

    func menuLabel(
        for item: UpcomingItem?,
        now: Date,
        simplified: Bool,
        activeEventDisplayMode: ActiveEventDisplayMode,
        useEventTitleEllipsis: Bool,
        eventTitleMaxCharacters: Int,
        titlePresentation: EventTitlePresentation? = nil,
        fallback: String
    ) -> String {
        guard let item else { return fallback }
        return menuSegment(
            for: item,
            now: now,
            simplified: simplified,
            activeEventDisplayMode: activeEventDisplayMode,
            useEventTitleEllipsis: useEventTitleEllipsis,
            eventTitleMaxCharacters: eventTitleMaxCharacters,
            titlePresentation: titlePresentation
        )
    }

    func menuSegment(
        for item: UpcomingItem,
        now: Date,
        simplified: Bool,
        activeEventDisplayMode: ActiveEventDisplayMode,
        useEventTitleEllipsis: Bool,
        eventTitleMaxCharacters: Int,
        titlePresentation: EventTitlePresentation? = nil
    ) -> String {
        let usesResolvedTitle = titlePresentation?.usesResolvedTitle == true
        let baseTitle = usesResolvedTitle
            ? titlePresentation?.title ?? item.title
            : item.footballMatch.map(FootballFixtureFormatter.calendarTitle(for:)) ?? item.title
        let compactTitle: String
        if usesResolvedTitle {
            compactTitle = baseTitle
        } else if useEventTitleEllipsis {
            compactTitle = trimmedTitle(baseTitle, maxLength: max(1, eventTitleMaxCharacters))
        } else {
            compactTitle = baseTitle
        }

        if let footballMatch = item.footballMatch,
           footballMatch.statusState != .scheduled || item.date <= now {
            return compactTitle
        }

        if Self.isActiveTimedEvent(item, now: now),
           FootballFixtureFormatter.looksLikeFootballCalendarTitle(item.title) {
            return compactTitle
        }

        if let travelSegment = Self.travelDepartureMenuSegment(
            for: item,
            compactTitle: compactTitle,
            now: now,
            simplified: simplified
        ) {
            return travelSegment
        }

        if let nowSegment = Self.timedEventNowMenuSegment(for: item, compactTitle: compactTitle, now: now) {
            return nowSegment
        }
        if item.kind == .event,
           item.endDate == nil,
           item.date <= now {
            return compactTitle
        }
        if item.isAllDay {
            let allDayDetail = allDayLabel(for: item, now: now, simplified: simplified) ?? L10n.text("all-day")
            return Self.allDayMenuSegment(
                compactTitle: compactTitle,
                detail: allDayDetail,
                isBirthday: isBirthdayItem(item)
            )
        }
        if item.isDateOnlyReminder {
            let detail = AlertCalendarRelativeTimeFormatter.calendarDayRelativeText(for: item.date, relativeTo: now)
            return "\(compactTitle) \(detail)"
        }
        if item.kind == .reminder, item.date <= now {
            return "\(compactTitle) \(L10n.text("\(elapsedCountdown(from: item.date, to: now, simplified: simplified)) ago"))"
        }
        if Self.isActiveTimedEvent(item, now: now), let endDate = item.endDate {
            switch activeEventDisplayMode {
            case .remaining:
                return L10n.text("\(compactTitle) \(relativeCountdown(to: endDate, from: now, simplified: simplified)) left")
            case .elapsed:
                return L10n.text("\(compactTitle) started \(elapsedCountdown(from: item.date, to: now, simplified: simplified)) ago")
            }
        }
        return L10n.text("\(compactTitle) in \(relativeCountdown(to: item.date, from: now, simplified: simplified))")
    }

    nonisolated static func allDayMenuSegment(
        compactTitle: String,
        detail: String,
        isBirthday: Bool
    ) -> String {
        if isBirthday, detail == L10n.text("all-day") {
            return compactTitle
        }
        return "\(compactTitle) \(detail)"
    }

    func footballMenuBarTrailingText(
        for item: UpcomingItem,
        now: Date,
        simplified: Bool
    ) -> String? {
        guard let footballMatch = item.footballMatch else { return nil }
        let aggregateText = FootballFixtureFormatter.menuBarAggregateText(for: footballMatch)

        if footballMatch.statusState == .scheduled, item.date > now {
            let countdownText = L10n.text("in \(relativeCountdown(to: item.date, from: now, simplified: simplified))")
            if let aggregateText, !aggregateText.isEmpty {
                return "\(aggregateText) \(countdownText)"
            }
            return countdownText
        }

        return aggregateText
    }

    func footballMenuBarStatusText(
        for item: UpcomingItem,
        now: Date
    ) -> String? {
        guard let footballMatch = item.footballMatch else { return nil }
        return Self.resolvedFootballMenuBarStatusText(for: footballMatch, now: now)
    }

    nonisolated static func resolvedFootballMenuBarStatusText(
        for footballMatch: FootballFixtureMatch,
        now: Date
    ) -> String? {
        guard let badgeText = Self.footballStatusBadgeText(for: footballMatch, now: now) else { return nil }

        if footballMatch.statusState != .scheduled || footballMatch.statusReliability != .reported {
            return Self.compactFootballStatusBadgeText(badgeText, for: footballMatch, now: now)
        }

        return nil
    }

    nonisolated static func shouldShowFootballMenuBarStatus(for item: UpcomingItem?) -> Bool {
        item?.footballMatch != nil
    }

    nonisolated static func compactFootballMenuBarStatusText(_ badgeText: String) -> String {
        compactFootballStatusBadgeText(badgeText)
    }

    nonisolated static func shouldShowFootballMenuBarDetails(
        for item: UpcomingItem?,
        in _: [UpcomingItem],
        calendar _: Calendar = .current
    ) -> Bool {
        guard let item,
              item.footballMenuBarDisplay != nil
        else {
            return false
        }

        return true
    }

    nonisolated static func menuBarItemsAreConcurrentEvents(
        _ left: UpcomingItem,
        _ right: UpcomingItem,
        calendar: Calendar = .current
    ) -> Bool {
        guard left.kind == .event,
              right.kind == .event,
              !left.isAllDay,
              !right.isAllDay
        else {
            return false
        }

        guard let leftEndDate = left.endDate,
              let rightEndDate = right.endDate,
              leftEndDate > left.date,
              rightEndDate > right.date
        else {
            return calendar.isDate(left.date, equalTo: right.date, toGranularity: .minute)
        }

        return left.date < rightEndDate && right.date < leftEndDate
    }

    func isBirthdayItem(_ item: UpcomingItem) -> Bool {
        guard item.kind == .event, let calendarID = item.calendarID else { return false }
        return birthdayCalendarIDs.contains(calendarID)
    }

    func displayedItemsForMenuBar(now: Date, settings: AppSettings) -> [UpcomingItem] {
        displayedItemsForMenuBar(in: unifiedMenuBarQueue(now: now, settings: settings), now: now, settings: settings)
    }

    func displayedItemsForMenuBar(in queue: [UpcomingItem], now: Date, settings: AppSettings) -> [UpcomingItem] {
        guard !queue.isEmpty else {
            menuBarRotationState = MenuBarRotationState()
            return []
        }

        let previousState = menuBarRotationState
        let allCandidates = allMenuBarCandidateItems()
        let fallbackHeldItem = previousState.selectedKey.flatMap { selectedKey in
            allCandidates.first(where: { $0.notificationKey == selectedKey })
        }
        let allowMissingSelectedKeyHold = fallbackHeldItem.map {
            Self.shouldHoldElapsedPointInTimeMenuBarItem($0, now: now)
        } ?? false

        menuBarRotationState = MenuBarRotationState.resolve(
            for: queue.map(\.notificationKey),
            now: now,
            rotationInterval: TimeInterval(max(5, settings.concurrentEventRotationSeconds)),
            previousState: previousState,
            allowMissingSelectedKeyHold: allowMissingSelectedKeyHold
        )

        if let selectedKey = menuBarRotationState.selectedKey,
           let selectedItem = queue.first(where: { $0.notificationKey == selectedKey })
            ?? fallbackHeldItem.flatMap({ $0.notificationKey == selectedKey ? $0 : nil }) {
            return [selectedItem]
        }

        let fallbackIndex = min(max(menuBarRotationState.selectedIndex ?? 0, 0), queue.count - 1)
        return [queue[fallbackIndex]]
    }


}
