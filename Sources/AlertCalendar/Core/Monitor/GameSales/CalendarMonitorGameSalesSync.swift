import EventKit
import Foundation

extension CalendarMonitor {
    func startGameSalesConnectivityRecovery() {
        guard gameSalesState.connectivityObserver == nil else { return }
        gameSalesState.connectivityObserver = NetworkRecoveryObserver { [weak self] in
            Task { @MainActor [weak self] in
                await self?.refreshGameSales(connectivityRestored: true)
            }
        }
    }

    nonisolated static func shouldRefreshGameSales(
        lastAttemptDate: Date?,
        lastAttemptFailed: Bool = false,
        now: Date,
        forceRefresh: Bool
    ) -> Bool {
        forceRefresh || CalendarMonitorTime.hasElapsed(
            since: lastAttemptDate,
            now: now,
            interval: lastAttemptFailed
                ? GameSalesFeedClient.failedRefreshRetryInterval
                : GameSalesFeedClient.monitorEvaluationInterval
        )
    }

    func refreshGameSales(
        forceRefresh: Bool = false,
        refreshCalendarState: Bool = false,
        connectivityRestored: Bool = false
    ) async {
        gameSalesState.refreshDemand.merge(GameSalesRefreshDemand(
            forceRefresh: forceRefresh,
            refreshCalendarState: refreshCalendarState,
            connectivityRestored: connectivityRestored
        ))
        guard !isRefreshingGameSales else { return }
        let demand = gameSalesState.refreshDemand.take()
        isRefreshingGameSales = true
        defer {
            isRefreshingGameSales = false
            // Coalesce manual requests and network recovery that arrive in flight.
            if gameSalesState.refreshDemand.isPending {
                Task { @MainActor [weak self] in await self?.refreshGameSales() }
            }
        }

        if demand.connectivityRestored {
            if await gameSalesClient.retryAfterConnectivityRecovery() {
                lastGameSalesRefreshAttemptDate = nil
            }
        }

        let now = fixedSecondNow()
        guard Self.shouldRefreshGameSales(
            lastAttemptDate: lastGameSalesRefreshAttemptDate,
            lastAttemptFailed: lastGameSalesRefreshAttemptFailed,
            now: now,
            forceRefresh: demand.forceRefresh
        ) else {
            if demand.refreshCalendarState {
                refreshGameSaleTrackingSnapshot(now: now)
            }
            return
        }

        lastGameSalesRefreshAttemptDate = now

        let calendarSnapshots = gameSaleCalendarSnapshots(now: now)
        do {
            try cleanupEndedGameSales(now: now, calendarSnapshots: calendarSnapshots)
        } catch {
            reportGameSaleMutationFailure(error)
            return
        }

        do {
            let fetched = try await gameSalesClient.fetchScheduledSales(
                now: now,
                forceRefresh: demand.forceRefresh
            )
            fetchedGameSales = fetched
            gameSalesErrorDescription = nil
            lastGameSalesRefreshAttemptFailed = await gameSalesClient.hasPendingRefreshFailures
            if let validatedAt = await gameSalesClient.lastSuccessfulRefreshDate {
                markGameSalesRefreshed(at: validatedAt)
            }
        } catch is CancellationError {
            return
        } catch {
            gameSalesErrorDescription = AlertCalendarLanguage.errorMessage(error)
            lastGameSalesRefreshAttemptFailed = true
        }

        guard !Task.isCancelled else { return }
        do {
            try reconcileManagedGameSalesWithFetchedSchedule()
        } catch {
            reportGameSaleMutationFailure(error)
            return
        }
        let currentSnapshots = gameSaleCalendarSnapshots(now: fixedSecondNow())
        refreshGameSaleTrackingSnapshot(now: now, calendarSnapshots: currentSnapshots)
        await autoAddGameSalesIfNeeded(now: now, existingSnapshots: currentSnapshots)
        if !lastGameSalesRefreshAttemptFailed {
            for store in ["steam", "xbox", "playStation", "nintendoSitemap"] {
                await ExternalFeedMetrics.shared.recordAppliedData(source: "game-sales.\(store)", at: now)
            }
        }
        // Publish recovery immediately, including a retry triggered by network changes.
        await updateDataRefreshHealth(now: fixedSecondNow())
    }

    func reportGameSaleMutationFailure(_ error: Error) {
        gameSalesErrorDescription = AlertCalendarLanguage.errorMessage(error)
        lastGameSalesRefreshAttemptFailed = true
    }

    func reconcileManagedGameSalesWithFetchedSchedule() throws {
        guard hasEventsAccess, let target = resolvedGameSaleTargetCalendar() else { return }
        let fetched = Dictionary(fetchedGameSales.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let records = try calendarMutations.perform { batch in
            try managedGameSaleEventRecords.map { record -> (ManagedGameSaleEventRecord, EKEvent?, GameSaleEvent) in
                guard let event = resolveManagedGameSaleEvent(for: record),
                      let currentCalendar = event.calendar else { return (record, nil, record.sale) }
                let sale = fetched[record.saleID] ?? fetchedGameSales.first {
                    Self.gameSalesCalendarAssociationMatches($0, record.sale)
                } ?? record.sale
                let destination = record.createdByAlertCalendar == true ? target : currentCalendar
                let matches = gameSaleSnapshot(for: event).map {
                    Self.gameSalesSemanticallyMatch($0.sale, sale)
                        && $0.sale.title == sale.title && $0.sale.officialURL == sale.officialURL
                } ?? false
                if !matches || currentCalendar.calendarIdentifier != destination.calendarIdentifier {
                    applyGameSale(sale, to: event, calendar: destination)
                    try batch.save(event)
                }
                return (record, event, sale)
            }
        }
        persistManagedGameSaleEventRecords(records.map { record, event, sale in
            guard let event, let calendarID = event.calendar?.calendarIdentifier else { return record }
            return ManagedGameSaleEventRecord(sale: sale, calendarIdentifier: calendarID,
                eventIdentifier: event.eventIdentifier, eventUID: normalizedEventUID(for: event),
                createdByAlertCalendar: record.createdByAlertCalendar)
        })
    }

    func cleanupEndedGameSales(now: Date, calendarSnapshots: [GameSaleCalendarSnapshot]) throws {
        guard hasEventsAccess else { return }
        let removeExternal = defaults.bool(forKey: DefaultsKeys.removeEndedGameSalesAutomatically)
            && resolvedGameSaleTargetCalendar().map { Self.isDedicatedGameSalesCalendarTitle($0.title) } == true
        let retained = try calendarMutations.perform { batch in
            var removed: Set<String> = []
            let retained = try managedGameSaleEventRecords.filter { record in
                guard record.sale.endDateExclusive <= now,
                      let event = resolveManagedGameSaleEvent(for: record) else { return true }
                try batch.remove(event)
                removed.insert(event.calendarItemIdentifier)
                return false
            }
            if removeExternal {
                for snapshot in calendarSnapshots where snapshot.sale.endDateExclusive <= now {
                    if removed.insert(snapshot.event.calendarItemIdentifier).inserted {
                        try batch.remove(snapshot.event)
                    }
                }
            }
            return retained
        }
        persistManagedGameSaleEventRecords(retained)
    }

    func gameSaleAutoAddStores() -> Set<GameStore> {
        let stored = defaults.stringArray(forKey: DefaultsKeys.gameSaleAutoAddStoreIDs) ?? []
        return Set(stored.compactMap(GameStore.init(rawValue:)))
    }

    func setGameSaleAutoAddEnabled(_ isEnabled: Bool, for store: GameStore) {
        var stores = gameSaleAutoAddStores()
        if isEnabled {
            stores.insert(store)
        } else {
            stores.remove(store)
        }
        defaults.set(stores.map(\.rawValue).sorted(), forKey: DefaultsKeys.gameSaleAutoAddStoreIDs)
        if isEnabled {
            Task { await refreshGameSales(forceRefresh: true) }
        }
    }

    func autoAddGameSalesIfNeeded(
        now: Date,
        existingSnapshots: [GameSaleCalendarSnapshot]? = nil
    ) async {
        guard hasEventsAccess, resolvedGameSaleTargetCalendar() != nil else { return }
        let enabledStores = gameSaleAutoAddStores()
        guard !enabledStores.isEmpty else { return }
        let dismissedIDs = dismissedGameSaleIDs()
        let existingSnapshots = existingSnapshots ?? gameSaleCalendarSnapshots(now: now)
        var addedSales: [GameSaleEvent] = []

        for sale in fetchedGameSales where sale.endDateExclusive > now {
            guard enabledStores.contains(sale.store),
                  !dismissedIDs.contains(sale.id) else {
                continue
            }

            if existingSnapshots.contains(where: {
                Self.gameSalesCalendarAssociationMatches($0.sale, sale)
            }) {
                continue
            }
            guard !isGameSalePresent(sale) else { continue }

            let didAdd = await addGameSaleToCalendar(sale)
            if didAdd {
                addedSales.append(sale)
            }
        }

        queueGameSaleAutoAddNotification(for: addedSales, now: now)
    }
}
