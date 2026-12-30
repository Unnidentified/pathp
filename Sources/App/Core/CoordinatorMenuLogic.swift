import Foundation

enum MenubarNumberingMode: String, Codable, CaseIterable {
    case sequential
    case custom

    var label: String {
        switch self {
        case .sequential: return "Auto-number sequentially"
        case .custom: return "Custom numbering"
        }
    }
}

struct MenubarIconSettings: Codable, Equatable {
    var numberingMode: MenubarNumberingMode = .sequential
    var order: [String] = []
    var enabledIds: [String] = []
    var customNumbers: [String: Int] = [:]
}

struct MenubarIconBadge: Equatable {
    let moduleId: String
    let number: Int

    var label: String {
        "#\(number)"
    }
}

// Pure Foundation logic for popover row ordering, menu visibility, and
// standalone #N menubar icon numbering/order. Covered by Tests/run-tests.swift.
enum CoordinatorMenuLogic {
    static let menuOrderDefaultsKey = "menu.primaryModuleOrder"
    static let menubarIconsDefaultsKey = "menubarIcons.config"

    static func hiddenInMenuDefaultsKey(for moduleId: String) -> String {
        "module.\(moduleId).hiddenInMenu"
    }

    static func isHiddenInMenu(_ moduleId: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: hiddenInMenuDefaultsKey(for: moduleId))
    }

    static func setHiddenInMenu(_ moduleId: String, hidden: Bool, defaults: UserDefaults = .standard) {
        defaults.set(hidden, forKey: hiddenInMenuDefaultsKey(for: moduleId))
    }

    static func normalizedOrder(saved: [String], allIds: [String]) -> [String] {
        let validSet = Set(allIds)
        var seen = Set<String>()
        var result: [String] = []
        for id in saved where validSet.contains(id) && !seen.contains(id) {
            seen.insert(id)
            result.append(id)
        }
        for id in allIds where !seen.contains(id) {
            seen.insert(id)
            result.append(id)
        }
        return result
    }

    static func orderedModuleIds(allIds: [String], defaults: UserDefaults = .standard) -> [String] {
        let saved = defaults.stringArray(forKey: menuOrderDefaultsKey) ?? []
        return normalizedOrder(saved: saved, allIds: allIds)
    }

    @discardableResult
    static func saveReorderedVisibleIds(
        _ newVisibleOrder: [String],
        allIds: [String],
        defaults: UserDefaults = .standard
    ) -> [String] {
        var full = orderedModuleIds(allIds: allIds, defaults: defaults)
        let visibleSet = Set(newVisibleOrder)
        let targetIndices = full.indices.filter { visibleSet.contains(full[$0]) }
        guard targetIndices.count == newVisibleOrder.count else {
            return full
        }
        for (slotIdx, fullIdx) in targetIndices.enumerated() {
            full[fullIdx] = newVisibleOrder[slotIdx]
        }
        defaults.set(full, forKey: menuOrderDefaultsKey)
        return full
    }

    static func loadMenubarIconSettings(
        eligibleIds: [String],
        defaults: UserDefaults = .standard
    ) -> MenubarIconSettings {
        var settings: MenubarIconSettings
        if let data = defaults.data(forKey: menubarIconsDefaultsKey),
           let decoded = try? JSONDecoder().decode(MenubarIconSettings.self, from: data) {
            settings = decoded
        } else {
            settings = MenubarIconSettings()
        }
        return normalizeMenubarIconSettings(settings, eligibleIds: eligibleIds)
    }

    static func saveMenubarIconSettings(
        _ settings: MenubarIconSettings,
        eligibleIds: [String],
        defaults: UserDefaults = .standard
    ) {
        let normalized = normalizeMenubarIconSettings(settings, eligibleIds: eligibleIds)
        if let data = try? JSONEncoder().encode(normalized) {
            defaults.set(data, forKey: menubarIconsDefaultsKey)
        }
    }

    static func normalizeMenubarIconSettings(
        _ settings: MenubarIconSettings,
        eligibleIds: [String]
    ) -> MenubarIconSettings {
        let order = normalizedOrder(saved: settings.order, allIds: eligibleIds)
        let eligibleSet = Set(eligibleIds)

        var seenEnabled = Set<String>()
        var cleanEnabled: [String] = []
        for id in settings.enabledIds where eligibleSet.contains(id) && !seenEnabled.contains(id) {
            seenEnabled.insert(id)
            cleanEnabled.append(id)
        }

        var cleanNumbers: [String: Int] = [:]
        for (idx, id) in order.enumerated() {
            let raw = settings.customNumbers[id] ?? (idx + 1)
            cleanNumbers[id] = min(max(raw, 1), 99)
        }

        return MenubarIconSettings(
            numberingMode: settings.numberingMode,
            order: order,
            enabledIds: cleanEnabled,
            customNumbers: cleanNumbers
        )
    }

    static func resolvedMenubarIconBadges(
        settings: MenubarIconSettings,
        eligibleIds: [String],
        enabledModuleIds: Set<String>
    ) -> [MenubarIconBadge] {
        let normalized = normalizeMenubarIconSettings(settings, eligibleIds: eligibleIds)
        let iconEnabledSet = Set(normalized.enabledIds)
        let activeOrderedIds = normalized.order.filter {
            iconEnabledSet.contains($0) && enabledModuleIds.contains($0)
        }
        return activeOrderedIds.enumerated().map { idx, id in
            let number: Int
            switch normalized.numberingMode {
            case .sequential:
                number = idx + 1
            case .custom:
                number = normalized.customNumbers[id] ?? (idx + 1)
            }
            return MenubarIconBadge(moduleId: id, number: number)
        }
    }

    static func displayNumberMap(
        settings: MenubarIconSettings,
        eligibleIds: [String],
        enabledModuleIds: Set<String>
    ) -> [String: Int] {
        let normalized = normalizeMenubarIconSettings(settings, eligibleIds: eligibleIds)
        switch normalized.numberingMode {
        case .sequential:
            let badges = resolvedMenubarIconBadges(
                settings: normalized,
                eligibleIds: eligibleIds,
                enabledModuleIds: enabledModuleIds
            )
            return Dictionary(uniqueKeysWithValues: badges.map { ($0.moduleId, $0.number) })
        case .custom:
            var map: [String: Int] = [:]
            for (idx, id) in normalized.order.enumerated() {
                map[id] = normalized.customNumbers[id] ?? (idx + 1)
            }
            return map
        }
    }

    @discardableResult
    static func moveMenubarModule(
        id: String,
        direction: Int,
        in settings: inout MenubarIconSettings,
        eligibleIds: [String]
    ) -> Bool {
        settings = normalizeMenubarIconSettings(settings, eligibleIds: eligibleIds)
        guard let idx = settings.order.firstIndex(of: id) else { return false }
        let target = idx + direction
        guard target >= 0 && target < settings.order.count else { return false }
        settings.order.swapAt(idx, target)
        return true
    }

    static func setMenubarIconEnabled(
        _ enabled: Bool,
        for id: String,
        in settings: inout MenubarIconSettings,
        eligibleIds: [String]
    ) {
        settings = normalizeMenubarIconSettings(settings, eligibleIds: eligibleIds)
        guard eligibleIds.contains(id) else { return }
        if enabled {
            if !settings.enabledIds.contains(id) {
                settings.enabledIds.append(id)
            }
        } else {
            settings.enabledIds.removeAll { $0 == id }
        }
    }

    static func setCustomNumber(
        _ number: Int,
        for id: String,
        in settings: inout MenubarIconSettings,
        eligibleIds: [String]
    ) {
        settings = normalizeMenubarIconSettings(settings, eligibleIds: eligibleIds)
        guard eligibleIds.contains(id) else { return }
        settings.customNumbers[id] = min(max(number, 1), 99)
    }
}
