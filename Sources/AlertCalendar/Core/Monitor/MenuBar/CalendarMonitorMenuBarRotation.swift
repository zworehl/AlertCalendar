import Foundation

extension CalendarMonitor {
    nonisolated static func updatedFootballGoalHighlight(
        _ highlight: FootballGoalHighlight?,
        queueMatchIDs: Set<String>,
        selectedMatchID: String?,
        now: Date,
        rotationInterval: TimeInterval
    ) -> FootballGoalHighlight? {
        guard var highlight else { return nil }
        guard queueMatchIDs.contains(highlight.matchID) else { return nil }

        if let firstShownAt = highlight.firstShownInMenuBarAt {
            // Active-event focus can keep the same match selected across rotation intervals.
            guard selectedMatchID == highlight.matchID,
                  now.timeIntervalSince(firstShownAt) < max(1, rotationInterval)
            else { return nil }
        } else if selectedMatchID == highlight.matchID {
            highlight.firstShownInMenuBarAt = now
        }

        return highlight
    }

    nonisolated static func isActiveTimedEvent(_ item: UpcomingItem, now: Date) -> Bool {
        guard item.kind == .event,
              !item.isAllDay,
              item.date <= now,
              let endDate = item.endDate
        else {
            return false
        }

        return endDate > now
    }

    nonisolated static func menuBarRotationCandidates(
        from items: [UpcomingItem],
        now: Date,
        focusOnActiveEvents: Bool
    ) -> [UpcomingItem] {
        guard focusOnActiveEvents else { return items }

        let activeTimedEvents = items.filter { isActiveTimedEvent($0, now: now) }
        return activeTimedEvents.isEmpty ? items : activeTimedEvents
    }

    nonisolated static func shouldIncludeUpcomingItemInMenuBarRotation(
        _ item: UpcomingItem,
        now: Date,
        futureWindowSeconds: TimeInterval
    ) -> Bool {
        guard !item.isAllDay else { return false }

        if item.kind == .reminder, item.date <= now {
            return true
        }

        if isActiveTimedEvent(item, now: now) {
            return true
        }

        if item.kind == .event,
           item.date > now,
           let travelStartDate = travelStartDate(for: item) {
            if travelStartDate <= now {
                return true
            }
            return travelStartDate.timeIntervalSince(now) <= futureWindowSeconds
        }

        return item.date >= now && item.date.timeIntervalSince(now) <= futureWindowSeconds
    }

    nonisolated static func shouldHoldElapsedPointInTimeMenuBarItem(_ item: UpcomingItem, now: Date) -> Bool {
        guard item.kind == .event,
              !item.isAllDay,
              item.endDate == nil,
              item.date <= now
        else {
            return false
        }

        return true
    }
}
