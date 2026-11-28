import Foundation
import XCTest
@testable import AlertCalendar

@MainActor
final class CalendarAlertFullSyncCoordinatorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testPerEventFailureCheckpointsOtherWindowsAndRetriesOnlyFailedWindowAfterRelaunch() async {
        let defaults = makeDefaults()
        let first = CalendarAlertFullSyncCoordinator(defaults: defaults, calendarID: "work")
        var attempted: [Int] = []
        let initial = await first.run(fingerprint: "rules", windowCount: 3, now: { now }) { index in
            attempted.append(index)
            return index == 1 ? .init(failureCount: 1) : .init(updatedCount: 1)
        }

        XCTAssertFalse(initial.isComplete)
        XCTAssertEqual(attempted, [0, 1, 2])
        XCTAssertFalse(first.isComplete(fingerprint: "rules"))
        XCTAssertEqual(first.checkpoint(fingerprint: "rules", windowCount: 3).completedWindows, [0, 2])
        XCTAssertEqual(initial.nextRetryAt, now.addingTimeInterval(60))

        let restored = CalendarAlertFullSyncCoordinator(defaults: defaults, calendarID: "work")
        attempted = []
        let recovered = await restored.run(fingerprint: "rules", windowCount: 3, now: { now.addingTimeInterval(60) }) {
            attempted.append($0)
            return .init(updatedCount: 1)
        }
        XCTAssertEqual(attempted, [1])
        XCTAssertTrue(recovered.isComplete)
        XCTAssertTrue(restored.isComplete(fingerprint: "rules"))
        XCTAssertNil(defaults.data(forKey: first.checkpointStorageKey))
    }

    func testCommitFailureStopsPassWithoutCompletingFailedOrUnvisitedWindows() async {
        let coordinator = CalendarAlertFullSyncCoordinator(defaults: makeDefaults(), calendarID: "work")
        var attempted: [Int] = []
        let initial = await coordinator.run(fingerprint: "rules", windowCount: 3, now: { now }) { index in
            attempted.append(index)
            return index == 1 ? .init(failureCount: 1, commitFailed: true) : .init()
        }
        XCTAssertEqual(attempted, [0, 1])
        XCTAssertTrue(initial.changes.commitFailed)
        XCTAssertEqual(coordinator.checkpoint(fingerprint: "rules", windowCount: 3).completedWindows, [0])

        attempted = []
        _ = await coordinator.run(fingerprint: "rules", windowCount: 3, now: { now.addingTimeInterval(60) }) {
            attempted.append($0)
            return .init()
        }
        XCTAssertEqual(attempted, [1, 2])
    }

    func testRetryBackoffIsRespectedAndCappedAtOneHour() async {
        let coordinator = CalendarAlertFullSyncCoordinator(defaults: makeDefaults(), calendarID: "work")
        var time = now
        var requests = 0
        for expectedDelay in [60.0, 120, 240, 480, 960, 1_920, 3_600, 3_600] {
            let result = await coordinator.run(fingerprint: "rules", windowCount: 1, now: { time }) { _ in
                requests += 1
                return .init(failureCount: 1)
            }
            XCTAssertEqual(result.nextRetryAt, time.addingTimeInterval(expectedDelay))
            let count = requests
            _ = await coordinator.run(fingerprint: "rules", windowCount: 1, now: { time.addingTimeInterval(expectedDelay - 1) }) { _ in
                requests += 1
                return .init()
            }
            XCTAssertEqual(requests, count)
            time += expectedDelay
        }
    }

    func testCancellationRetainsCompletedWindowWithoutSettingSuccessMarker() async {
        let defaults = makeDefaults()
        let coordinator = CalendarAlertFullSyncCoordinator(defaults: defaults, calendarID: "work")
        let task = Task {
            await coordinator.run(
                fingerprint: "rules", windowCount: 3, now: { self.now },
                applyWindow: { _ in .init() },
                progress: { completed, _ in
                    if completed == 1 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            )
        }
        let cancelled = await task.value
        XCTAssertTrue(cancelled.isCancelled)
        XCTAssertFalse(coordinator.isComplete(fingerprint: "rules"))
        XCTAssertEqual(coordinator.checkpoint(fingerprint: "rules", windowCount: 3).completedWindows, [0])
        var attempted: [Int] = []
        let resumed = await coordinator.run(fingerprint: "rules", windowCount: 3, now: { now }) {
            attempted.append($0)
            return .init()
        }
        XCTAssertEqual(attempted, [1, 2])
        XCTAssertTrue(resumed.isComplete)
    }

    func testPartiallyAppliedNewConfigurationInvalidatesPreviousSuccessWhenReverted() async {
        let coordinator = CalendarAlertFullSyncCoordinator(defaults: makeDefaults(), calendarID: "work")
        _ = await coordinator.run(fingerprint: "old", windowCount: 2, now: { now }) { _ in .init() }
        XCTAssertTrue(coordinator.isComplete(fingerprint: "old"))
        _ = await coordinator.run(fingerprint: "new", windowCount: 2, now: { now }) { index in
            .init(failureCount: index == 0 ? 1 : 0)
        }
        XCTAssertFalse(coordinator.isComplete(fingerprint: "old"))
        var attempted: [Int] = []
        _ = await coordinator.run(fingerprint: "old", windowCount: 2, now: { now }) {
            attempted.append($0)
            return .init()
        }
        XCTAssertEqual(attempted, [0, 1])
    }

    func testPriorityOrderAndCalendarIsolationAcrossRelaunch() async {
        let defaults = makeDefaults()
        let work = CalendarAlertFullSyncCoordinator(defaults: defaults, calendarID: "work")
        let home = CalendarAlertFullSyncCoordinator(defaults: defaults, calendarID: "home")
        var attempted: [Int] = []
        let partial = await work.run(fingerprint: "rules", windowCount: 3, now: { now }, windowOrder: [2, 1, 0]) {
            attempted.append($0)
            return $0 == 1 ? .init(sourceUnavailable: true) : .init()
        }
        XCTAssertEqual(attempted, [2, 1])
        XCTAssertFalse(partial.isComplete)
        XCTAssertEqual(work.checkpoint(fingerprint: "rules", windowCount: 3).completedWindows, [2])
        _ = await home.run(fingerprint: "rules", windowCount: 3, now: { now }) { _ in .init() }
        XCTAssertTrue(home.isComplete(fingerprint: "rules"))
        XCTAssertFalse(work.isComplete(fingerprint: "rules"))
        XCTAssertFalse(work.hasPendingRetry(now: now))
        XCTAssertTrue(work.hasPendingRetry(now: now + 60))
        work.deferPendingRetry(now: now + 60)
        XCTAssertFalse(work.isRetryDue(fingerprint: "rules", windowCount: 3, now: now + 61))
        let obsolete = await work.run(fingerprint: "new", windowCount: 3, now: { now }, isCurrent: { false }) { _ in
            XCTFail("An obsolete rule must never stage an EventKit write")
            return .init()
        }
        XCTAssertTrue(obsolete.isCancelled)
        work.clearProgress(includeCompletion: true)
        XCTAssertNil(defaults.object(forKey: work.checkpointStorageKey))
        XCTAssertTrue(home.isComplete(fingerprint: "rules"))
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "CalendarAlertFullSyncCoordinatorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }
}
