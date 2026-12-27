import Cocoa
import ServiceManagement

enum AppIconMode: String, CaseIterable {
    case auto
    case dark
    case light

    static let defaultsKey = "appIconMode"

    var segmentIndex: Int {
        switch self {
        case .auto: return 0
        case .dark: return 1
        case .light: return 2
        }
    }

    static func fromSegment(_ index: Int) -> AppIconMode {
        switch index {
        case 1: return .dark
        case 2: return .light
        default: return .auto
        }
    }
}

// Isolated Config module: manages adaptive dark/light app icon switching,
// app-wide login item registration, and the standalone Config window.
final class ConfigModule: NSObject, NSWindowDelegate, AppModule, ModuleToggleHostAware {
    let moduleId = "config"
    let menuTitle = "Config"
    var onWindowStateChanged: (() -> Void)?
    weak var toggleHost: ModuleToggleHost?

    private var window: NSWindow?
    private var iconModeControl: NSSegmentedControl?
    private var loginCheckbox: NSButton?
    private var moduleCheckboxes: [String: NSButton] = [:]
    private var moduleNoteLabels: [String: NSTextField] = [:]
    private var appearanceObservation: NSKeyValueObservation?
    private var cachedDarkIcon: NSImage?
    private var cachedLightIcon: NSImage?
    private var dockImageView: NSImageView?

    var isWindowVisible: Bool {
        window?.isVisible == true
    }

    private var currentIconMode: AppIconMode {
        let raw = UserDefaults.standard.string(forKey: AppIconMode.defaultsKey) ?? AppIconMode.auto.rawValue
        return AppIconMode(rawValue: raw) ?? .auto
    }

    func start() {
        setupAppIconObservers()
        applyAppIcon()
    }

    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        if let existing = window {
            iconModeControl?.selectedSegment = currentIconMode.segmentIndex
            loginCheckbox?.state = isLoginItem() ? .on : .off
            syncModuleCheckboxes()
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        buildWindow()
    }

    func refreshModuleStates() {
        syncModuleCheckboxes()
    }

    private func syncModuleCheckboxes() {
        guard let descriptors = toggleHost?.primaryModuleDescriptors() else { return }
        for desc in descriptors {
            if let cb = moduleCheckboxes[desc.id] {
                cb.isEnabled = desc.isSupported
                cb.state = (desc.isSupported && desc.isEnabled) ? .on : .off
            }
            if let noteLabel = moduleNoteLabels[desc.id] {
                let note = desc.statusNote ?? ""
                noteLabel.stringValue = note
                noteLabel.isHidden = note.isEmpty
                noteLabel.toolTip = note.isEmpty ? nil : note
                if let cb = moduleCheckboxes[desc.id] {
                    var frame = cb.frame
                    frame.size.width = note.isEmpty ? 280 : 108
                    cb.frame = frame
                }
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    private func buildWindow() {
        let descriptors = toggleHost?.primaryModuleDescriptors() ?? []
        let modulesHeight = descriptors.isEmpty ? 0 : (28 + descriptors.count * 22 + 12)
        let totalHeight = CGFloat(100 + modulesHeight)

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: totalHeight),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = "Config"
        w.delegate = self
        w.isReleasedWhenClosed = false
        w.center()

        let cv = w.contentView!

        var y = totalHeight - 36
        if !descriptors.isEmpty {
            let modTitle = NSTextField(labelWithString: "Modules")
            modTitle.font = .boldSystemFont(ofSize: 12)
            modTitle.frame = NSRect(x: 20, y: y, width: 280, height: 18)
            cv.addSubview(modTitle)
            y -= 24

            moduleCheckboxes.removeAll()
            moduleNoteLabels.removeAll()
            for desc in descriptors {
                let note = desc.statusNote ?? ""
                let cb = NSButton(checkboxWithTitle: desc.title, target: self, action: #selector(toggledModule(_:)))
                cb.frame = NSRect(x: 20, y: y, width: note.isEmpty ? 280 : 108, height: 20)
                cb.isEnabled = desc.isSupported
                cb.state = (desc.isSupported && desc.isEnabled) ? .on : .off
                cb.identifier = NSUserInterfaceItemIdentifier(desc.id)
                cv.addSubview(cb)
                moduleCheckboxes[desc.id] = cb

                let noteLabel = NSTextField(labelWithString: note)
                noteLabel.font = .systemFont(ofSize: 11)
                noteLabel.textColor = .secondaryLabelColor
                noteLabel.alignment = .right
                noteLabel.lineBreakMode = .byTruncatingTail
                noteLabel.frame = NSRect(x: 132, y: y + 1, width: 168, height: 17)
                noteLabel.isHidden = note.isEmpty
                noteLabel.toolTip = note.isEmpty ? nil : note
                cv.addSubview(noteLabel)
                moduleNoteLabels[desc.id] = noteLabel
                y -= 22
            }

            let sep = NSBox(frame: NSRect(x: 20, y: y + 4, width: 280, height: 1))
            sep.boxType = .separator
            cv.addSubview(sep)
        }

        let iconLbl = NSTextField(labelWithString: "App icon")
        iconLbl.font = .systemFont(ofSize: 12)
        iconLbl.frame = NSRect(x: 20, y: 59, width: 66, height: 18)
        cv.addSubview(iconLbl)

        let iconSeg = NSSegmentedControl(
            labels: ["Auto", "Dark", "Light"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(iconModeChanged(_:))
        )
        iconSeg.controlSize = .small
        iconSeg.frame = NSRect(x: 92, y: 56, width: 208, height: 24)
        iconSeg.selectedSegment = currentIconMode.segmentIndex
        cv.addSubview(iconSeg)
        self.iconModeControl = iconSeg

        let login = NSButton(checkboxWithTitle: "Start on login", target: self, action: #selector(toggledLogin(_:)))
        login.frame = NSRect(x: 20, y: 20, width: 280, height: 20)
        login.state = isLoginItem() ? .on : .off
        cv.addSubview(login)
        self.loginCheckbox = login

        self.window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func toggledModule(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let wantEnabled = (sender.state == .on)
        let applied = toggleHost?.setPrimaryModule(id, enabled: wantEnabled) ?? false
        if !applied {
            sender.state = wantEnabled ? .off : .on
        }
        syncModuleCheckboxes()
    }

    private func isLoginItem() -> Bool {
        if #available(macOS 13.0, *) {
            return modernLoginEnabled()
        } else {
            return legacyLoginItemEnabled()
        }
    }

    private func setLoginItem(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            modernSetLogin(enabled: enabled)
        } else {
            setLegacyLoginItem(enabled)
        }
    }

    @available(macOS 13.0, *)
    private func modernLoginEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    @available(macOS 13.0, *)
    private func modernSetLogin(enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSSound.beep()
        }
    }

    // macOS 11/12 fallback: LSSharedFileList login items.
    private func loginItemsList() -> LSSharedFileList? {
        LSSharedFileListCreate(nil, kLSSharedFileListSessionLoginItems.takeRetainedValue(), nil)?.takeRetainedValue()
    }

    private func legacyLoginItemEnabled() -> Bool {
        guard let list = loginItemsList() else { return false }
        let items = LSSharedFileListCopySnapshot(list, nil)?.takeRetainedValue() as? [LSSharedFileListItem] ?? []
        let appURL = Bundle.main.bundleURL as URL
        for item in items {
            var resolved: Unmanaged<CFURL>?
            if LSSharedFileListItemResolve(item, 0, &resolved, nil) == noErr,
               let url = resolved?.takeRetainedValue() as URL?,
               url == appURL {
                return true
            }
        }
        return false
    }

    private func setLegacyLoginItem(_ enabled: Bool) {
        guard let list = loginItemsList() else { NSSound.beep(); return }
        let appURL = Bundle.main.bundleURL as CFURL
        if enabled {
            LSSharedFileListInsertItemURL(list, kLSSharedFileListItemBeforeFirst.takeRetainedValue(), nil, nil, appURL, nil, nil)
        } else {
            let items = LSSharedFileListCopySnapshot(list, nil)?.takeRetainedValue() as? [LSSharedFileListItem] ?? []
            let target = Bundle.main.bundleURL
            for item in items {
                var resolved: Unmanaged<CFURL>?
                if LSSharedFileListItemResolve(item, 0, &resolved, nil) == noErr,
                   let url = resolved?.takeRetainedValue() as URL?,
                   url == target {
                    LSSharedFileListItemRemove(list, item)
                }
            }
        }
    }

    @objc private func toggledLogin(_ sender: NSButton) {
        setLoginItem(sender.state == .on)
        sender.state = isLoginItem() ? .on : .off
    }

    private func setupAppIconObservers() {
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.applyAppIcon()
            }
        }
        let distCenter = DistributedNotificationCenter.default()
        distCenter.addObserver(
            self,
            selector: #selector(systemThemeChanged),
            name: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
        distCenter.addObserver(
            self,
            selector: #selector(systemThemeChanged),
            name: Notification.Name("AppleIconAppearanceThemeChangedNotification"),
            object: nil
        )
    }

    @objc private func systemThemeChanged(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.applyAppIcon()
        }
    }

    private func isSystemDarkMode() -> Bool {
        if let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain) {
            if let iconTheme = global["AppleIconAppearanceTheme"] as? String {
                if iconTheme.localizedCaseInsensitiveContains("Dark") {
                    return true
                }
                if iconTheme.localizedCaseInsensitiveContains("Light") {
                    return false
                }
            }
            if let style = global["AppleInterfaceStyle"] as? String {
                return style.caseInsensitiveCompare("Dark") == .orderedSame
            }
            return false
        }
        return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func loadBundledIcon(dark: Bool) -> NSImage? {
        if dark {
            if let cached = cachedDarkIcon { return cached }
            let url = Bundle.main.url(forResource: "AppIconDark", withExtension: "icns")
                ?? Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
            if let url = url, let img = NSImage(contentsOf: url) {
                cachedDarkIcon = img
                return img
            }
        } else {
            if let cached = cachedLightIcon { return cached }
            if let url = Bundle.main.url(forResource: "AppIconLight", withExtension: "icns"),
               let img = NSImage(contentsOf: url) {
                cachedLightIcon = img
                return img
            }
        }
        return nil
    }

    func applyAppIcon() {
        let useDark: Bool
        switch currentIconMode {
        case .auto:
            useDark = isSystemDarkMode()
        case .dark:
            useDark = true
        case .light:
            useDark = false
        }
        guard let img = loadBundledIcon(dark: useDark) else { return }
        NSApp.applicationIconImage = img

        // Render directly into NSDockTile.contentView so macOS Dock force-dark-icons
        // does not re-shade our slate #3D5462 dark icon (or override an explicit Light
        // selection) into a near-black background.
        let tile = NSApp.dockTile
        let view: NSImageView
        if let existing = dockImageView {
            view = existing
        } else {
            let iv = NSImageView(frame: NSRect(origin: .zero, size: tile.size))
            iv.imageScaling = .scaleProportionallyUpOrDown
            dockImageView = iv
            view = iv
        }
        view.frame = NSRect(origin: .zero, size: tile.size)
        view.image = img
        tile.contentView = view
        tile.display()
    }

    @objc private func iconModeChanged(_ sender: NSSegmentedControl) {
        let mode = AppIconMode.fromSegment(sender.selectedSegment)
        UserDefaults.standard.set(mode.rawValue, forKey: AppIconMode.defaultsKey)
        applyAppIcon()
    }
}
