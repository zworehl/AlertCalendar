import AlertCalendarDomain
import AppKit
import EventKit
import Foundation

extension CalendarMonitor {
    nonisolated static func formattedAllDayRange(
        startDay: Date,
        lastInclusiveDay: Date,
        calendar: Calendar = .current,
        locale: Locale? = nil
    ) -> String {
        AlertCalendarDateRangeFormatter.compactAllDayRange(
            startDay: startDay,
            lastInclusiveDay: lastInclusiveDay,
            calendar: calendar,
            locale: locale ?? .autoupdatingCurrent
        )
    }

    func setIfChanged<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<CalendarMonitor, T>, to newValue: T) {
        if self[keyPath: keyPath] != newValue {
            self[keyPath: keyPath] = newValue
        }
    }

    func applyMenuBarPresentationState(_ state: MenuBarPresentationState) {
        let previous = menuBarPresentationModel.state
        let animate = state.alertedSegmentIndex != nil && currentSettings.enableBlinkAlert
        var next = state
        if animate, menuBarAnimationCancellable != nil, previous.alertedSegmentIndex == state.alertedSegmentIndex {
            next.alertTextOpacity = previous.alertTextOpacity
        }
        menuBarPresentationModel.apply(next)
        setMenuBarAlertAnimationEnabled(animate)
    }

    nonisolated static let alertBlinkPeriod: TimeInterval = 2

    nonisolated static func alertBlinkTextOpacity(now: Date) -> CGFloat {
        let remainder = now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: alertBlinkPeriod)
        let normalizedRemainder = remainder < 0 ? remainder + alertBlinkPeriod : remainder
        let phase = normalizedRemainder / alertBlinkPeriod
        return CGFloat((cos(phase * 2 * .pi) + 1) / 2)
    }

    nonisolated static func shouldAlertForItem(_ item: UpcomingItem, now: Date, leadSeconds: TimeInterval) -> Bool {
        AlertPolicy.isDue(item, now: now, lead: leadSeconds)
    }

    nonisolated static func shouldBlinkForItem(_ item: UpcomingItem, now: Date, settings: AppSettings) -> Bool {
        guard settings.enableBlinkAlert, item.date > now else { return false }
        return shouldAlertForItem(item, now: now, settings: settings)
    }

    nonisolated static func shouldAlertForItem(_ item: UpcomingItem, now: Date, settings: AppSettings) -> Bool {
        let leadSeconds = TimeInterval(max(1, settings.alertLeadMinutes) * 60)
        return shouldAlertForItem(item, now: now, leadSeconds: leadSeconds)
    }

    nonisolated static func alertDescription(for item: UpcomingItem, now: Date) -> String {
        if shouldShowTimedEventNowState(for: item, now: now) {
            return L10n.text("\(item.title) starts now.")
        }

        if item.kind == .reminder {
            return AlertCalendarRelativeTimeFormatter.dueTimeDescription(
                for: item.title,
                targetDate: item.date,
                now: now
            )
        }

        return AlertCalendarRelativeTimeFormatter.leadTimeDescription(
            for: item.title,
            targetDate: item.date,
            now: now
        )
    }

    func evaluateAlert(now: Date, settings: AppSettings) {
        for (key, expiresAt) in alertCacheExpirations where expiresAt <= now {
            alreadyNotified.remove(key)
            silencedAlertKeys.remove(key)
            alertCacheExpirations.removeValue(forKey: key)
        }
        let result = AlertPolicy.evaluate(
            upcomingItems, now: now, lead: TimeInterval(max(1, settings.alertLeadMinutes) * 60),
            silenced: silencedAlertKeys, notified: &alreadyNotified
        )
        for item in upcomingItems where alreadyNotified.contains(item.notificationKey) || silencedAlertKeys.contains(item.notificationKey) {
            alertCacheExpirations[item.notificationKey] = item.date.addingTimeInterval(AlertPolicy.startGracePeriod)
        }
        setIfChanged(\.activeAlertItem, to: result.active)
        if result.playSound { triggerLocalBeep() }
    }

    func triggerLocalBeep() {
        AlertCalendarSoundPlayer.beep()
    }

    func updateMenuBarState(now: Date, settings: AppSettings) {
        if isInitialLoadInProgress {
            applyMenuBarLoadingState()
            return
        }

        let pinnedScores = pinnedFootballMenuBarScores(now: now, settings: settings)
        let selectedPinnedScore = Self.rotatingPinnedFootballMenuBarScore(
            from: pinnedScores,
            now: now,
            rotationInterval: TimeInterval(max(5, settings.concurrentEventRotationSeconds)),
            rotationState: &pinnedFootballMenuBarRotationState
        )
        let menuBarQueue = unifiedMenuBarQueue(now: now, settings: settings)
        let previewItems = displayedItemsForMenuBar(in: menuBarQueue, now: now, settings: settings)
        let queueMatchIDs = Set(menuBarQueue.compactMap { $0.footballMatch?.id } + pinnedScores.map(\.id))
        activeFootballGoalHighlight = Self.updatedFootballGoalHighlight(
            activeFootballGoalHighlight,
            queueMatchIDs: queueMatchIDs,
            selectedMatchID: activeFootballGoalHighlight.flatMap { highlight in
                selectedPinnedScore?.id == highlight.matchID ? highlight.matchID : nil
            } ?? previewItems.first?.footballMatch?.id,
            now: now,
            rotationInterval: TimeInterval(max(5, settings.concurrentEventRotationSeconds))
        )
        let displayedPinnedScores = pinnedFootballMenuBarScores(now: now, settings: settings)
            .filter { $0.id == selectedPinnedScore?.id }
        if previewItems.isEmpty {
            let emptyStateText = Self.menuBarEmptyStateText(
                menuBarRotationWindowMinutes: settings.menuBarRotationWindowMinutes,
                hasLaterItemsInDropdownWindow: hasUpcomingItemsOutsideMenuBarWindow(now: now, settings: settings)
            )
            var emptyState = MenuBarPresentationState.empty(text: emptyStateText)
            emptyState.pinnedFootballScores = displayedPinnedScores
            applyMenuBarPresentationState(emptyState)
        } else {
            let segmentBackgrounds = previewItems.map { segmentBackgroundVisual(for: $0, now: now, settings: settings) }
            let segments = previewItems.map {
                menuSegment(
                    for: $0,
                    now: now,
                    simplified: settings.useSimplifiedCountdown,
                    activeEventDisplayMode: settings.activeEventDisplayMode,
                    useEventTitleEllipsis: settings.useEventTitleEllipsis,
                    eventTitleMaxCharacters: settings.eventTitleMaxCharacters,
                    titlePresentation: eventTitlePresentation(for: $0, settings: settings)
                )
            }
            let alertedSegmentIndex: Int?
            let alertTextOpacity: CGFloat
            let blinkingIndex = previewItems.firstIndex(where: {
                !silencedAlertKeys.contains($0.notificationKey)
                    && Self.shouldBlinkForItem($0, now: now, settings: settings)
            })
            if let blinkingIndex {
                alertedSegmentIndex = blinkingIndex
                alertTextOpacity = Self.alertBlinkTextOpacity(now: now)
            } else {
                alertedSegmentIndex = nil
                alertTextOpacity = 0
            }
            let selectedItem = previewItems.first
            let showsFootballMenuBarDetails = Self.shouldShowFootballMenuBarDetails(
                for: selectedItem,
                in: menuBarQueue
            )
            let footballStatusText = Self.shouldShowFootballMenuBarStatus(for: selectedItem)
                ? selectedItem.flatMap { footballMenuBarStatusText(for: $0, now: now) }
                : nil
            let footballStatusColor = footballStatusText.map(Self.footballStatusTintColor(for:)) ?? .systemGreen

            let footballGoalHighlightSide: FootballScoreSide?
            let footballGoalHighlightTextOpacity: CGFloat
            if showsFootballMenuBarDetails,
               let highlight = activeFootballGoalHighlight,
               selectedItem?.footballMatch?.id == highlight.matchID {
                footballGoalHighlightSide = highlight.scoringSide
                footballGoalHighlightTextOpacity = Int(now.timeIntervalSinceReferenceDate).isMultiple(of: 2)
                    ? 1.0
                    : 0.0
            } else {
                footballGoalHighlightSide = nil
                footballGoalHighlightTextOpacity = 0
            }

            applyMenuBarPresentationState(
                MenuBarPresentationState(
                    label: segments.joined(separator: "  "),
                    color: previewItems[0].calendarColor.nsColor,
                    alertedSegmentIndex: alertedSegmentIndex,
                    alertTextOpacity: alertTextOpacity,
                    dotColors: previewItems.map { $0.calendarColor.nsColor },
                    markerStyles: previewItems.map { markerStyle(for: $0, now: now) },
                    segments: segments,
                    segmentBackgroundColors: segmentBackgrounds.map(\.color),
                    segmentBackgroundProgresses: segmentBackgrounds.map(\.progress),
                    segmentParticipationStatuses: previewItems.map(\.eventParticipationStatus),
                    segmentTextureStatuses: previewItems.map {
                        participationTextureStatus(for: $0)
                    },
                    segmentAccessorySymbolNames: previewItems.map(menuBarAccessorySymbolNames(for:)),
                    footballDisplay: showsFootballMenuBarDetails ? selectedItem?.footballMenuBarDisplay : nil,
                    footballTrailingText: showsFootballMenuBarDetails
                        ? selectedItem.flatMap {
                            footballMenuBarTrailingText(
                                for: $0,
                                now: now,
                                simplified: settings.useSimplifiedCountdown
                            )
                        }
                        : nil,
                    footballStatusText: footballStatusText,
                    footballStatusColor: footballStatusColor,
                    footballGoalHighlightSide: footballGoalHighlightSide,
                    footballGoalHighlightTextOpacity: footballGoalHighlightTextOpacity,
                    fullTitleText: previewItems.map(\.title).joined(separator: "\n"),
                    pinnedFootballScores: displayedPinnedScores
                )
            )
        }

    }

    func applyMenuBarLoadingState() {
        applyMenuBarPresentationState(.loading)
    }


}
