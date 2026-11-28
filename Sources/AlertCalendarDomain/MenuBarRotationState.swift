import Foundation

package struct MenuBarRotationState: Equatable {
    package let slot: Int?
    package let selectedKey: String?
    package let selectedIndex: Int?
    package let startedAt: Date?

    package init(slot: Int? = nil, selectedKey: String? = nil, selectedIndex: Int? = nil, startedAt: Date? = nil) {
        self.slot = slot
        self.selectedKey = selectedKey
        self.selectedIndex = selectedIndex
        self.startedAt = startedAt
    }

    package static func resolve(
        for poolKeys: [String],
        slot: Int,
        previousState: MenuBarRotationState
    ) -> MenuBarRotationState {
        guard !poolKeys.isEmpty else {
            return MenuBarRotationState()
        }

        let defaultIndex = abs(slot) % poolKeys.count
        let isSameSlot = previousState.slot == slot

        if isSameSlot {
            if let selectedKey = previousState.selectedKey,
               let currentIndex = poolKeys.firstIndex(of: selectedKey) {
                return MenuBarRotationState(slot: slot, selectedKey: selectedKey, selectedIndex: currentIndex)
            }

            if let previousIndex = previousState.selectedIndex,
               poolKeys.indices.contains(previousIndex) {
                let selectedKey = poolKeys[previousIndex]
                return MenuBarRotationState(slot: slot, selectedKey: selectedKey, selectedIndex: previousIndex)
            }

            let selectedKey = poolKeys[defaultIndex]
            return MenuBarRotationState(slot: slot, selectedKey: selectedKey, selectedIndex: defaultIndex)
        }

        if let selectedKey = previousState.selectedKey,
           let currentIndex = poolKeys.firstIndex(of: selectedKey) {
            let nextIndex = (currentIndex + 1) % poolKeys.count
            let nextKey = poolKeys[nextIndex]
            return MenuBarRotationState(slot: slot, selectedKey: nextKey, selectedIndex: nextIndex)
        }

        if let previousIndex = previousState.selectedIndex {
            let nextIndex = ((previousIndex % poolKeys.count) + 1) % poolKeys.count
            let nextKey = poolKeys[nextIndex]
            return MenuBarRotationState(slot: slot, selectedKey: nextKey, selectedIndex: nextIndex)
        }

        let selectedKey = poolKeys[defaultIndex]
        return MenuBarRotationState(slot: slot, selectedKey: selectedKey, selectedIndex: defaultIndex)
    }

    package static func resolve(
        for queueKeys: [String],
        now: Date,
        rotationInterval: TimeInterval,
        previousState: MenuBarRotationState,
        allowMissingSelectedKeyHold: Bool
    ) -> MenuBarRotationState {
        guard !queueKeys.isEmpty || (allowMissingSelectedKeyHold && previousState.selectedKey != nil) else {
            return MenuBarRotationState()
        }

        let normalizedInterval = max(1, rotationInterval)
        let shouldKeepCurrentSelection = previousState.selectedKey != nil
            && previousState.startedAt.map { now.timeIntervalSince($0) < normalizedInterval } == true

        if shouldKeepCurrentSelection {
            if let selectedKey = previousState.selectedKey,
               let currentIndex = queueKeys.firstIndex(of: selectedKey) {
                return MenuBarRotationState(
                    slot: previousState.slot ?? 0,
                    selectedKey: selectedKey,
                    selectedIndex: currentIndex,
                    startedAt: previousState.startedAt
                )
            }

            if allowMissingSelectedKeyHold,
               let selectedKey = previousState.selectedKey {
                return MenuBarRotationState(
                    slot: previousState.slot ?? 0,
                    selectedKey: selectedKey,
                    selectedIndex: previousState.selectedIndex,
                    startedAt: previousState.startedAt
                )
            }

            if !queueKeys.isEmpty {
                let preservedIndex = min(max(previousState.selectedIndex ?? 0, 0), queueKeys.count - 1)
                return MenuBarRotationState(
                    slot: previousState.slot ?? 0,
                    selectedKey: queueKeys[preservedIndex],
                    selectedIndex: preservedIndex,
                    startedAt: previousState.startedAt
                )
            }
        }

        guard !queueKeys.isEmpty else {
            return MenuBarRotationState()
        }

        let nextIndex: Int
        if let selectedKey = previousState.selectedKey,
           let currentIndex = queueKeys.firstIndex(of: selectedKey) {
            nextIndex = queueKeys.count == 1 ? 0 : (currentIndex + 1) % queueKeys.count
        } else if let previousIndex = previousState.selectedIndex {
            let normalizedPreviousIndex = min(max(previousIndex, -1), queueKeys.count - 1)
            nextIndex = queueKeys.count == 1 ? 0 : (normalizedPreviousIndex + 1 + queueKeys.count) % queueKeys.count
        } else {
            nextIndex = 0
        }

        return MenuBarRotationState(
            slot: (previousState.slot ?? -1) + 1,
            selectedKey: queueKeys[nextIndex],
            selectedIndex: nextIndex,
            startedAt: now
        )
    }

    package static func preservedKey(
        slot: Int,
        previousState: MenuBarRotationState,
        queueKeys: [String],
        preferredPoolKeys: [String],
        allowMissingSelectedKeyHold: Bool
    ) -> String? {
        guard previousState.slot == slot,
              let selectedKey = previousState.selectedKey
        else {
            return nil
        }

        guard !preferredPoolKeys.contains(selectedKey) else {
            return nil
        }

        if queueKeys.contains(selectedKey) {
            return selectedKey
        }

        return allowMissingSelectedKeyHold ? selectedKey : nil
    }
}
