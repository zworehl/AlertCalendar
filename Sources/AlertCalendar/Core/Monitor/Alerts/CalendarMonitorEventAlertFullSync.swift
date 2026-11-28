import CryptoKit
import EventKit
import Foundation

struct CalendarAlertRuleScanWindow: Equatable {
    let start: Date
    let end: Date
}

extension CalendarMonitor {
    private static let historicalWindows = completeCalendarAlertRuleScanWindows()
    private static let calendarSyncIDsKey = "calendarAlertSyncIDs.v1"

    nonisolated static func completeCalendarAlertRuleScanWindows(
        start: Date = .distantPast,
        end: Date = .distantFuture
    ) -> [CalendarAlertRuleScanWindow] {
        guard start < end else { return [] }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        var windows: [CalendarAlertRuleScanWindow] = []
        var cursor = start

        while cursor < end {
            let proposedEnd = calendar.date(byAdding: .year, value: 4, to: cursor) ?? end
            let windowEnd = min(proposedEnd, end)
            guard windowEnd > cursor else { break }
            windows.append(CalendarAlertRuleScanWindow(start: cursor, end: windowEnd))
            cursor = windowEnd
        }

        return windows
    }

    nonisolated static func calendarAlertRuleFingerprint(
        _ rules: [CalendarAlertRule]
    ) -> String? {
        let sortedRules = rules.sorted { $0.calendarID < $1.calendarID }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(sortedRules) else { return nil }
        return SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    func updateCalendarAlertSyncScope(_ calendarIDs: Set<String>) {
        let previous = Set(defaults.stringArray(forKey: Self.calendarSyncIDsKey) ?? [])
        guard previous != calendarIDs else { return }
        for id in previous.subtracting(calendarIDs) {
            CalendarAlertFullSyncCoordinator(defaults: defaults, calendarID: id).clearProgress(includeCompletion: true)
        }
        defaults.set(calendarIDs.sorted(), forKey: Self.calendarSyncIDsKey)
    }

    func scheduleCompleteCalendarAlertRuleSync(rules: [CalendarAlertRule], writable: [EKCalendar]) {
        guard let fingerprint = Self.calendarAlertRuleFingerprint(rules) else { return }
        if calendarAlertFullSyncFingerprintInProgress == fingerprint, calendarAlertFullSyncTask != nil { return }
        cancelCompleteCalendarAlertRuleSync()
        let writableIDs = Set(writable.map(\.calendarIdentifier))
        let work = rules.compactMap { rule -> (CalendarAlertRule, String)? in
            guard writableIDs.contains(rule.calendarID),
                  let key = Self.calendarAlertRuleFingerprint([rule]),
                  CalendarAlertFullSyncCoordinator(defaults: defaults, calendarID: rule.calendarID)
                    .isRetryDue(fingerprint: key, windowCount: Self.historicalWindows.count, now: fixedSecondNow())
            else { return nil }
            return (rule, key)
        }
        let waiting = rules.contains { !writableIDs.contains($0.calendarID) }
        guard !work.isEmpty else {
            if waiting { calendarAlertRuleStatus = .waiting }
            return
        }

        calendarAlertFullSyncFingerprintInProgress = fingerprint
        calendarAlertFullSyncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if calendarAlertFullSyncFingerprintInProgress == fingerprint && !Task.isCancelled {
                    calendarAlertFullSyncTask = nil
                    calendarAlertFullSyncFingerprintInProgress = nil
                }
            }
            let windows = Self.historicalWindows
            let now = fixedSecondNow()
            let order = windows.indices.sorted {
                max(windows[$0].start.timeIntervalSince(now), now.timeIntervalSince(windows[$0].end))
                    < max(windows[$1].start.timeIntervalSince(now), now.timeIntervalSince(windows[$1].end))
            }
            var updated = 0
            var incomplete = false
            for (offset, entry) in work.enumerated() {
                let (rule, key) = entry
                var processed = Set<String>()
                let coordinator = CalendarAlertFullSyncCoordinator(defaults: defaults, calendarID: rule.calendarID)
                let outcome = await coordinator.run(
                    fingerprint: key, windowCount: windows.count, now: { self.fixedSecondNow() },
                    windowOrder: order,
                    isCurrent: {
                        self.hasEventsAccess && self.currentSettings.calendars.selectedEventCalendarIDs.contains(rule.calendarID)
                            && self.currentSettings.calendars.calendarAlertRules.contains(rule)
                    },
                    applyWindow: { index in
                        guard let calendar = self.eventStore.calendar(withIdentifier: rule.calendarID),
                              calendar.allowsContentModifications else {
                            return CalendarAlertRuleApplicationResult(failureCount: 1, sourceUnavailable: true)
                        }
                        return self.applyCalendarAlertRules(in: windows[index], rulesByCalendarID: [rule.calendarID: rule],
                            calendars: [calendar], processedEventKeys: &processed, includesRecurringSeries: false)
                    },
                    progress: { completed, total in
                        let percent = (offset * total + completed) * 100 / (work.count * total)
                        if self.calendarAlertRuleStatus != .progress(percent) { self.calendarAlertRuleStatus = .progress(percent) }
                    }
                )
                guard !outcome.isCancelled, !Task.isCancelled else { return }
                updated += outcome.changes.updatedCount
                incomplete = incomplete || !outcome.isComplete
            }
            let failed = incomplete || rules.contains { rule in
                guard writableIDs.contains(rule.calendarID), let key = Self.calendarAlertRuleFingerprint([rule]) else { return false }
                return !CalendarAlertFullSyncCoordinator(defaults: defaults, calendarID: rule.calendarID).isComplete(fingerprint: key)
            }
            calendarAlertRuleStatus = failed ? .failed : waiting ? .waiting : .updated(updated)
            await DataRefreshHealth.shared.record(source: "calendar.alert-sync", title: L10n.text("Calendar"),
                error: failed ? L10n.text("Calendar alert changes could not be completed. Failed date ranges will be retried automatically.") : nil,
                at: fixedSecondNow())
        }
    }

    func retryIncompleteCalendarAlertRuleSyncIfNeeded(now: Date) {
        guard hasEventsAccess, calendarAlertFullSyncTask == nil else { return }
        for rule in currentSettings.calendars.calendarAlertRules where rule.isEnabled && currentSettings.calendars.selectedEventCalendarIDs.contains(rule.calendarID) {
            let coordinator = CalendarAlertFullSyncCoordinator(defaults: defaults, calendarID: rule.calendarID)
            guard coordinator.hasPendingRetry(now: now) else { continue }
            guard eventStore.calendar(withIdentifier: rule.calendarID)?.allowsContentModifications == true else {
                coordinator.deferPendingRetry(now: now)
                continue
            }
            applyCalendarAlertRules(now: now, settings: currentSettings, reason: .periodic)
            return
        }
    }

    func cancelCompleteCalendarAlertRuleSync() {
        calendarAlertFullSyncTask?.cancel()
        calendarAlertFullSyncTask = nil
        calendarAlertFullSyncFingerprintInProgress = nil
    }
}
