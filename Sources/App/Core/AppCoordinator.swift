import Cocoa

final class AppCoordinator: NSObject, NSApplicationDelegate, ModuleToggleHost {
    private static let mainStatusItemAutosaveName = "com.gefaass.pathp.main"
    private static let mainStatusItemVisibleCCKey = "NSStatusItem VisibleCC com.gefaass.pathp.main"
    private static let statusItemMigrationKey = "statusItem.autosaveMigrated.v1"

    private let primaryModules: [AppModule]
    private let utilityModules: [AppModule]
    private let defaultLaunchModuleId: String
    private var statusItem: NSStatusItem?
    private var statusMenuPopover: StatusMenuPopover?
    private var appMainMenu: NSMenu?
    private var standaloneStatusItems: [(moduleId: String, number: Int, item: NSStatusItem)] = []
    private var standaloneItemPool: [NSStatusItem] = []
    private var appActivationObservers: [NSObjectProtocol] = []
    private var lastPolicyWasAccessory = false
    private var isShuttingDown = false

    private var allModules: [AppModule] {
        primaryModules + utilityModules
    }

    private func enabledDefaultsKey(for moduleId: String) -> String {
        "module.\(moduleId).enabled"
    }

    private func isPrimaryModuleEnabled(_ moduleId: String) -> Bool {
        if let module = primaryModules.first(where: { $0.moduleId == moduleId }),
           !module.isSupportedOnCurrentHost {
            return false
        }
        let key = enabledDefaultsKey(for: moduleId)
        if UserDefaults.standard.object(forKey: key) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: key)
    }

    func primaryModuleDescriptors() -> [ModuleDescriptor] {
        primaryModules.map {
            ModuleDescriptor(
                id: $0.moduleId,
                title: $0.menuTitle,
                isEnabled: isPrimaryModuleEnabled($0.moduleId),
                isSupported: $0.isSupportedOnCurrentHost,
                statusNote: $0.statusNote,
                canOpen: isPrimaryModuleEnabled($0.moduleId) && $0.isSupportedOnCurrentHost && $0.canOpenFromConfig,
                isWindowOpen: $0.isWindowVisible,
                isHiddenInMenu: CoordinatorMenuLogic.isHiddenInMenu($0.moduleId),
                canHideInMenu: !$0.hasOwnStatusItem
            )
        }
    }

    func setPrimaryModule(_ id: String, enabled: Bool) -> Bool {
        guard let module = primaryModules.first(where: { $0.moduleId == id }) else {
            return false
        }
        if enabled && !module.isSupportedOnCurrentHost {
            return false
        }
        let currentlyEnabled = isPrimaryModuleEnabled(id)
        if currentlyEnabled == enabled {
            return true
        }

        if !enabled && module.hasActiveWork {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            let verifyingOnly = module.isVerifyingWork
            let warning = module.activeWorkQuitWarning
                ?? (verifyingOnly
                    ? "Disabling \(module.menuTitle) will stop SHA-256 verification. Continue?"
                    : "Disabling \(module.menuTitle) will cancel its active work. Continue?")
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Disable \(module.menuTitle)?"
            alert.informativeText = warning.replacingOccurrences(of: "Quitting now", with: "Disabling \(module.menuTitle)")
            alert.addButton(withTitle: verifyingOnly ? "Stop verification and disable" : "Cancel work and disable")
            alert.addButton(withTitle: "Keep enabled")
            alert.window.appearance = NSAppearance(named: .darkAqua)
            if alert.runModal() != .alertFirstButtonReturn {
                return false
            }
        }

        UserDefaults.standard.set(enabled, forKey: enabledDefaultsKey(for: id))
        if enabled {
            module.enableModule()
        } else {
            module.disableModule()
        }
        rebuildMenus()
        rebuildStandaloneMenubarIcons()
        syncActivationPolicy()
        refreshConfigModuleStates()
        return true
    }

    func openPrimaryModule(_ id: String) {
        openModule(id: id)
    }

    func closePrimaryModule(_ id: String) {
        guard let primary = primaryModules.first(where: { $0.moduleId == id }) else { return }
        primary.closeWindow()
    }

    func setPrimaryModule(_ id: String, hiddenInMenu: Bool) {
        guard primaryModules.contains(where: { $0.moduleId == id && !$0.hasOwnStatusItem }) else { return }
        CoordinatorMenuLogic.setHiddenInMenu(id, hidden: hiddenInMenu)
        rebuildMenus()
        refreshConfigModuleStates()
    }

    func menubarIconSettings() -> MenubarIconSettings {
        CoordinatorMenuLogic.loadMenubarIconSettings(eligibleIds: eligibleMenubarIconModuleIds())
    }

    func updateMenubarIconSettings(_ settings: MenubarIconSettings) {
        CoordinatorMenuLogic.saveMenubarIconSettings(settings, eligibleIds: eligibleMenubarIconModuleIds())
        rebuildStandaloneMenubarIcons()
        refreshConfigModuleStates()
    }

    private func eligibleMenubarIconModuleIds() -> [String] {
        primaryModules.filter { !$0.hasOwnStatusItem }.map { $0.moduleId }
    }

    private func enabledPrimaryModuleIdSet() -> Set<String> {
        Set(primaryModules.filter { isPrimaryModuleEnabled($0.moduleId) }.map { $0.moduleId })
    }

    private func refreshConfigModuleStates() {
        for utility in utilityModules {
            if let config = utility as? ConfigModule {
                config.refreshModuleStates()
            }
        }
    }

    func isCoordinatorStatusItemHit(at screenPoint: NSPoint) -> Bool {
        guard let button = statusItem?.button, let window = button.window else { return false }
        let frameInWindow = button.convert(button.bounds, to: nil)
        let screenFrame = window.convertToScreen(frameInWindow)
        return screenFrame.insetBy(dx: -4, dy: -2).contains(screenPoint)
    }

    func dismissCoordinatorPopoverImmediately() {
        statusMenuPopover?.close(immediate: true)
    }

    init(primaryModules: [AppModule], utilityModules: [AppModule], defaultLaunchModuleId: String) {
        self.primaryModules = primaryModules
        self.utilityModules = utilityModules
        self.defaultLaunchModuleId = defaultLaunchModuleId
        super.init()
        for module in allModules {
            if let hostAware = module as? ModuleToggleHostAware {
                hostAware.toggleHost = self
            } else if let config = module as? ConfigModule {
                config.toggleHost = self
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        migrateUnnamedStatusItemDefaults()
        NSApp.setActivationPolicy(.regular)
        buildMainMenu()

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.isShuttingDown = true
        }

        let nc = NotificationCenter.default
        let screenObs = nc.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.ensureMainStatusItemVisibleIfAllowed()
        }
        appActivationObservers.append(screenObs)
        for name in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self = self, NSApp.activationPolicy() == .regular else { return }
                self.reapplyConfigAppIcon(afterPolicyRestore: false)
            }
            appActivationObservers.append(obs)
        }

        for module in primaryModules {
            module.onWindowStateChanged = { [weak self] in
                self?.handleModuleStateChanged()
            }
            if isPrimaryModuleEnabled(module.moduleId) {
                module.start()
            } else {
                module.disableModule()
            }
        }
        for module in utilityModules {
            module.onWindowStateChanged = { [weak self] in
                self?.syncActivationPolicy()
            }
            module.start()
        }

        buildStatusBarMenu()
        rebuildStandaloneMenubarIcons()

        if wasLaunchedAsLoginItem() {
            syncActivationPolicy()
        } else if let initial = allModules.first(where: { $0.moduleId == defaultLaunchModuleId }) {
            initial.showWindow()
        }
    }

    private func wasLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication,
              let prop = event.paramDescriptor(forKeyword: keyAEPropData) else {
            return false
        }
        return prop.enumCodeValue == keyAELaunchedAsLogInItem
    }

    private func loadMenuBarIcon() -> NSImage? {
        let img = NSImage(size: NSSize(width: 18, height: 18))
        var loaded = false
        for name in ["MenuBarIcon", "MenuBarIcon@2x"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "png"),
               let data = try? Data(contentsOf: url),
               let rep = NSBitmapImageRep(data: data) {
                rep.size = NSSize(width: 18, height: 18)
                img.addRepresentation(rep)
                loaded = true
            }
        }
        guard loaded else {
            let fallback = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "pathp")
            fallback?.isTemplate = true
            return fallback
        }
        img.isTemplate = true
        img.accessibilityDescription = "pathp"
        return img
    }

    private func orderedVisibleMenuModules() -> [AppModule] {
        let orderedIds = CoordinatorMenuLogic.orderedModuleIds(allIds: primaryModules.map { $0.moduleId })
        let byId = Dictionary(uniqueKeysWithValues: primaryModules.map { ($0.moduleId, $0) })
        return orderedIds.compactMap { id -> AppModule? in
            guard let module = byId[id] else { return nil }
            guard isPrimaryModuleEnabled(id),
                  module.showInCoordinatorMenu,
                  !CoordinatorMenuLogic.isHiddenInMenu(id) else {
                return nil
            }
            return module
        }
    }

    private func populateModuleMenu(_ menu: NSMenu, quitKeyEquivalent: String) {
        menu.removeAllItems()
        let visiblePrimary = orderedVisibleMenuModules()
        for module in visiblePrimary {
            let item = NSMenuItem(title: module.menuTitle, action: #selector(openModuleFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = module.moduleId
            menu.addItem(item)
        }
        if !visiblePrimary.isEmpty {
            menu.addItem(.separator())
        }
        for module in utilityModules {
            let item = NSMenuItem(title: module.menuTitle, action: #selector(openModuleFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = module.moduleId
            menu.addItem(item)
        }
        let quitItem = NSMenuItem(title: "Quit all", action: #selector(quitAll), keyEquivalent: quitKeyEquivalent)
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func statusMenuPopoverItems() -> [StatusMenuPopoverItem] {
        var items: [StatusMenuPopoverItem] = []
        let visiblePrimary = orderedVisibleMenuModules()
        for module in visiblePrimary {
            let id = module.moduleId
            items.append(.module(id: id, module.menuTitle, isRunning: module.isModuleRunning) { [weak self] in
                self?.openModule(id: id)
            })
        }
        if !visiblePrimary.isEmpty {
            items.append(.separator)
        }
        for module in utilityModules {
            let id = module.moduleId
            items.append(.action(module.menuTitle) { [weak self] in
                self?.openModule(id: id)
            })
        }
        items.append(.action("Quit all") { [weak self] in
            self?.quitAll()
        })
        return items
    }

    private func handlePopoverReorder(_ newVisibleIds: [String]) {
        CoordinatorMenuLogic.saveReorderedVisibleIds(
            newVisibleIds,
            allIds: primaryModules.map { $0.moduleId }
        )
        if let appMenu = appMainMenu {
            populateModuleMenu(appMenu, quitKeyEquivalent: "q")
        }
    }

    private func handleModuleStateChanged() {
        syncActivationPolicy()
        rebuildMenus()
        rebuildStandaloneMenubarIcons()
        refreshConfigModuleStates()
    }
    private func rebuildMenus() {
        statusMenuPopover?.setItems(statusMenuPopoverItems())
        if let appMenu = appMainMenu {
            populateModuleMenu(appMenu, quitKeyEquivalent: "q")
        }
    }

    private func migrateUnnamedStatusItemDefaults() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.statusItemMigrationKey) else { return }
        let legacyPrefixes = [
            "NSStatusItem VisibleCC Item-",
            "NSStatusItem Visible Item-",
            "NSStatusItem Preferred Position Item-"
        ]
        for key in defaults.dictionaryRepresentation().keys {
            if legacyPrefixes.contains(where: { key.hasPrefix($0) }) {
                defaults.removeObject(forKey: key)
            }
        }
        defaults.set(true, forKey: Self.statusItemMigrationKey)
    }

    private func ensureMainStatusItemVisibleIfAllowed() {
        guard let item = statusItem else { return }
        let allowed = UserDefaults.standard.object(forKey: Self.mainStatusItemVisibleCCKey) as? Bool ?? true
        if allowed, !item.isVisible {
            item.isVisible = true
        }
    }

    private func buildStatusBarMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.mainStatusItemAutosaveName
        let allowed = UserDefaults.standard.object(forKey: Self.mainStatusItemVisibleCCKey) as? Bool ?? true
        if allowed {
            item.isVisible = true
        }
        statusItem = item
        let popover = StatusMenuPopover()
        popover.setItems(statusMenuPopoverItems())
        popover.onWillShow = { [weak self] in
            guard let self = self else { return }
            for module in self.primaryModules where module.hasOwnStatusItem {
                module.dismissOwnPopoverImmediately()
            }
        }
        popover.shouldDeferDismissOnMouseDown = { [weak self] _ in
            guard let self = self else { return false }
            let point = NSEvent.mouseLocation
            return self.primaryModules.contains { module in
                guard module.hasOwnStatusItem, let frame = module.statusItemScreenFrame else { return false }
                return frame.insetBy(dx: -4, dy: -2).contains(point)
            }
        }
        popover.onReorder = { [weak self] newOrder in
            self?.handlePopoverReorder(newOrder)
        }
        statusMenuPopover = popover

        if let btn = statusItem?.button {
            btn.image = loadMenuBarIcon()
            btn.image?.isTemplate = true
            btn.setAccessibilityLabel("pathp")
            btn.target = self
            btn.action = #selector(toggleStatusMenuPopover(_:))
            btn.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
    }

    private func rebuildStandaloneMenubarIcons() {
        let badges = CoordinatorMenuLogic.resolvedMenubarIconBadges(
            settings: menubarIconSettings(),
            eligibleIds: eligibleMenubarIconModuleIds(),
            enabledModuleIds: enabledPrimaryModuleIdSet()
        )
        let currentBadges = standaloneStatusItems.map {
            MenubarIconBadge(moduleId: $0.moduleId, number: $0.number)
        }
        if currentBadges == badges {
            return
        }

        let byId = Dictionary(uniqueKeysWithValues: primaryModules.map { ($0.moduleId, $0) })

        // Reuse pooled status items via isVisible instead of removeStatusItem so
        // toggling #N icons off and back on keeps their menu bar positions intact.
        if standaloneItemPool.count < badges.count {
            let needed = badges.count - standaloneItemPool.count
            let baseIndex = standaloneItemPool.count
            var added: [NSStatusItem] = []
            for i in 0..<needed {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.autosaveName = "com.gefaass.pathp.badge.\(baseIndex + i)"
                item.isVisible = true
                added.append(item)
            }
            // NSStatusBar inserts newly created items to the left of existing ones.
            standaloneItemPool = added.reversed() + standaloneItemPool
        }

        // Keep currently-visible items sorted left-to-right by their actual window X
        // while keeping hidden pool slots in their relative trailing order.
        let visiblePositioned = standaloneItemPool
            .filter { $0.isVisible && ($0.button?.window?.frame.minX ?? 0) > 0 }
            .sorted { ($0.button?.window?.frame.minX ?? 0) < ($1.button?.window?.frame.minX ?? 0) }
        let visibleSet = Set(visiblePositioned.map { ObjectIdentifier($0) })
        let remaining = standaloneItemPool.filter { !visibleSet.contains(ObjectIdentifier($0)) }
        let orderedPool = visiblePositioned + remaining
        standaloneItemPool = orderedPool

        var updated: [(moduleId: String, number: Int, item: NSStatusItem)] = []
        for (idx, item) in orderedPool.enumerated() {
            if idx < badges.count {
                let badge = badges[idx]
                item.isVisible = true
                if let btn = item.button {
                    let modTitle = byId[badge.moduleId]?.menuTitle ?? badge.moduleId
                    btn.image = makeStandaloneStatusImage(number: badge.number)
                    btn.image?.isTemplate = true
                    btn.identifier = NSUserInterfaceItemIdentifier(badge.moduleId)
                    btn.toolTip = "\(modTitle) (\(badge.label))"
                    btn.setAccessibilityLabel("\(modTitle) \(badge.label)")
                    btn.target = self
                    btn.action = #selector(standaloneStatusItemClicked(_:))
                }
                updated.append((moduleId: badge.moduleId, number: badge.number, item: item))
            } else {
                item.isVisible = false
                if let btn = item.button {
                    btn.image = nil
                    btn.identifier = nil
                    btn.toolTip = nil
                    btn.target = nil
                    btn.action = nil
                }
            }
        }
        standaloneStatusItems = updated
    }

    private func makeStandaloneStatusImage(number: Int) -> NSImage {
        let canvasSize = NSSize(width: 14, height: 18)
        let squareSide: CGFloat = 10
        let squareRect = CGRect(
            x: (canvasSize.width - squareSide) / 2.0,
            y: (canvasSize.height - squareSide) / 2.0,
            width: squareSide,
            height: squareSide
        )
        let text = "#\(number)"
        let fontSize: CGFloat = number >= 10 ? 5.6 : 6.8
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
        let attr = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: NSColor.black,
            .kern: -0.45
        ])
        let line = CTLineCreateWithAttributedString(attr)
        let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

        let img = NSImage(size: canvasSize)
        for scale in [1, 2] {
            let pxW = Int(canvasSize.width) * scale
            let pxH = Int(canvasSize.height) * scale
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pxW,
                pixelsHigh: pxH,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { continue }
            rep.size = canvasSize
            NSGraphicsContext.saveGraphicsState()
            if let nsCtx = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = nsCtx
                let cg = nsCtx.cgContext
                cg.setFillColor(NSColor.white.cgColor)
                cg.fill(squareRect)
                cg.setBlendMode(.destinationOut)
                cg.textMatrix = .identity
                let tx = squareRect.minX + (squareRect.width - glyphBounds.width) / 2.0 - glyphBounds.minX
                let ty = squareRect.minY + (squareRect.height - glyphBounds.height) / 2.0 - glyphBounds.minY
                cg.textPosition = CGPoint(x: tx, y: ty)
                CTLineDraw(line, cg)
            }
            NSGraphicsContext.restoreGraphicsState()
            img.addRepresentation(rep)
        }
        img.isTemplate = true
        return img
    }

    @objc private func standaloneStatusItemClicked(_ sender: NSStatusBarButton) {
        guard let id = sender.identifier?.rawValue,
              let module = primaryModules.first(where: { $0.moduleId == id }),
              isPrimaryModuleEnabled(id) else {
            return
        }
        dismissCoordinatorPopoverImmediately()
        for mod in primaryModules where mod.hasOwnStatusItem {
            mod.dismissOwnPopoverImmediately()
        }
        if module.isWindowVisible {
            module.closeWindow()
        } else {
            module.showWindow()
        }
    }

    @objc private func toggleStatusMenuPopover(_ sender: AnyObject?) {
        guard let btn = statusItem?.button, let popover = statusMenuPopover else { return }
        if !popover.isShown {
            popover.setItems(statusMenuPopoverItems())
        }
        popover.toggle(relativeTo: btn)
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        populateModuleMenu(appMenu, quitKeyEquivalent: "q")
        self.appMainMenu = appMenu
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    private func openModule(id: String) {
        if let primary = primaryModules.first(where: { $0.moduleId == id }) {
            guard isPrimaryModuleEnabled(id) else { return }
            primary.showWindow()
            return
        }
        if let utility = utilityModules.first(where: { $0.moduleId == id }) {
            utility.showWindow()
        }
    }

    @objc private func openModuleFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else {
            return
        }
        openModule(id: id)
    }

    @objc private func quitAll() {
        NSApp.terminate(nil)
    }

    private func syncActivationPolicy() {
        let anyVisible = allModules.contains { $0.isWindowVisible }
        if !anyVisible {
            lastPolicyWasAccessory = true
            AppActivationHelper.syncPolicy(hasVisibleWindow: false)
            return
        }
        let restoringFromAccessory = lastPolicyWasAccessory || (NSApp.activationPolicy() != .regular)
        lastPolicyWasAccessory = false
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        reapplyConfigAppIcon(afterPolicyRestore: restoringFromAccessory)
    }

    private func reapplyConfigAppIcon(afterPolicyRestore: Bool) {
        for utility in utilityModules {
            if let config = utility as? ConfigModule {
                config.applyAppIcon()
                if afterPolicyRestore {
                    DispatchQueue.main.async {
                        config.applyAppIcon()
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                        config.applyAppIcon()
                    }
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let activeVisible = allModules.first(where: { mod in
            let enabled = utilityModules.contains(where: { $0.moduleId == mod.moduleId }) || isPrimaryModuleEnabled(mod.moduleId)
            return enabled && mod.isWindowVisible
        })
        if let visible = activeVisible {
            visible.showWindow()
        } else if let fallback = allModules.first(where: { $0.moduleId == defaultLaunchModuleId }) {
            fallback.showWindow()
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let busyModules = allModules.filter { $0.hasActiveWork }
        if !isShuttingDown && !busyModules.isEmpty {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            let allVerifying = busyModules.allSatisfy { $0.isVerifyingWork }
            let warningLines = busyModules.compactMap { mod -> String? in
                guard let text = mod.activeWorkQuitWarning else { return nil }
                return busyModules.count > 1 ? "\(mod.menuTitle): \(text)" : text
            }
            let warning = warningLines.isEmpty
                ? (allVerifying
                    ? "Quitting now will stop SHA-256 verification. Continue?"
                    : "Quitting now will cancel active work. Continue?")
                : warningLines.joined(separator: "\n\n")
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = allVerifying ? "Verification in progress" : "Operation in progress"
            alert.informativeText = warning
            alert.addButton(withTitle: allVerifying ? "Stop verification and quit" : "Cancel work and quit")
            alert.addButton(withTitle: "Keep running")
            alert.window.appearance = NSAppearance(named: .darkAqua)
            if alert.runModal() == .alertFirstButtonReturn {
                for module in busyModules {
                    module.cancelActiveWork()
                }
                return .terminateNow
            }
            syncActivationPolicy()
            return .terminateCancel
        }
        for module in busyModules {
            module.cancelActiveWork()
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        for module in allModules {
            module.stopForAppTermination(isSystemShutdown: isShuttingDown)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
}
