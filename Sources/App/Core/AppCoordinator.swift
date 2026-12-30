import Cocoa

final class AppCoordinator: NSObject, NSApplicationDelegate, ModuleToggleHost {
    private let primaryModules: [AppModule]
    private let utilityModules: [AppModule]
    private let defaultLaunchModuleId: String
    private var statusItem: NSStatusItem?
    private var statusMenuPopover: StatusMenuPopover?
    private var appMainMenu: NSMenu?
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
                canOpen: isPrimaryModuleEnabled($0.moduleId) && $0.isSupportedOnCurrentHost && $0.canOpenFromConfig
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
        syncActivationPolicy()
        for utility in utilityModules {
            if let config = utility as? ConfigModule {
                config.refreshModuleStates()
            }
        }
        return true
    }

    func openPrimaryModule(_ id: String) {
        openModule(id: id)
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
        NSApp.setActivationPolicy(.regular)
        buildMainMenu()

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.isShuttingDown = true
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

    private func populateModuleMenu(_ menu: NSMenu, quitKeyEquivalent: String) {
        menu.removeAllItems()
        let enabledPrimary = primaryModules.filter {
            isPrimaryModuleEnabled($0.moduleId) && $0.showInCoordinatorMenu
        }
        for module in enabledPrimary {
            let item = NSMenuItem(title: module.menuTitle, action: #selector(openModuleFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = module.moduleId
            menu.addItem(item)
        }
        if !enabledPrimary.isEmpty {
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
        let enabledPrimary = primaryModules.filter {
            isPrimaryModuleEnabled($0.moduleId) && $0.showInCoordinatorMenu
        }
        for module in enabledPrimary {
            let id = module.moduleId
            items.append(.module(module.menuTitle, isRunning: module.isModuleRunning) { [weak self] in
                self?.openModule(id: id)
            })
        }
        if !enabledPrimary.isEmpty {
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

    private func handleModuleStateChanged() {
        syncActivationPolicy()
        rebuildMenus()
    }
    private func rebuildMenus() {
        statusMenuPopover?.setItems(statusMenuPopoverItems())
        if let appMenu = appMainMenu {
            populateModuleMenu(appMenu, quitKeyEquivalent: "q")
        }
    }

    private func buildStatusBarMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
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
        AppActivationHelper.syncPolicy(hasVisibleWindow: anyVisible)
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
