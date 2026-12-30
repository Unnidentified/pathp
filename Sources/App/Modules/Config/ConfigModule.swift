import Cocoa
import ServiceManagement

private final class ConfigFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class ConfigOpenButton: NSButton {
    private var isHovered = false {
        didSet { updateTitleAppearance() }
    }
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        alignment = .left
        updateTitleAppearance()
    }

    override var title: String {
        didSet { updateTitleAppearance() }
    }

    override var isEnabled: Bool {
        didSet { updateTitleAppearance() }
    }

    private func updateTitleAppearance() {
        let color: NSColor = (isHovered && isEnabled) ? .secondaryLabelColor : .tertiaryLabelColor
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: color
        ]
        attributedTitle = NSAttributedString(string: title, attributes: attrs)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = tracking {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        if isEnabled && !isHidden {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }
}

enum AppIconMode: String, CaseIterable {
    case auto
    case dark
    case light

    static let defaultsKey = "appIconMode"

    var label: String {
        switch self {
        case .auto: return "Auto"
        case .dark: return "Dark"
        case .light: return "Light"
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
    private var iconModePopup: NSPopUpButton?
    private var loginCheckbox: NSButton?
    private var moduleOrder: [String] = []
    private var moduleCheckboxes: [String: NSButton] = [:]
    private var moduleOpenButtons: [String: ConfigOpenButton] = [:]
    private var moduleNoteLabels: [String: NSTextField] = [:]
    private var modulesHeaderLabel: NSTextField?
    private var separatorBox: NSBox?
    private var iconLabel: NSTextField?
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
            WindowPinHelper.sync(window: existing, moduleId: moduleId)
            selectCurrentIconMode()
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
            if let openBtn = moduleOpenButtons[desc.id] {
                openBtn.isHidden = !desc.canOpen
                openBtn.isEnabled = desc.canOpen
            }
            if let noteLabel = moduleNoteLabels[desc.id] {
                let note = desc.statusNote ?? ""
                noteLabel.stringValue = note
                noteLabel.isHidden = note.isEmpty
                noteLabel.toolTip = note.isEmpty ? nil : note
            }
        }
        relayout(descriptors: descriptors, recenter: false)
    }

    func windowWillClose(_ notification: Notification) {
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    private func buildWindow() {
        let descriptors = toggleHost?.primaryModuleDescriptors() ?? []
        let initialWidth: CGFloat = 232
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: 180),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = "Config"
        w.delegate = self
        w.isReleasedWhenClosed = false
        WindowPinHelper.attach(to: w, moduleId: moduleId)

        let cv = ConfigFlippedView(frame: NSRect(x: 0, y: 0, width: initialWidth, height: 180))
        w.contentView = cv

        moduleOrder.removeAll()
        moduleCheckboxes.removeAll()
        moduleOpenButtons.removeAll()
        moduleNoteLabels.removeAll()

        if !descriptors.isEmpty {
            let modTitle = NSTextField(labelWithString: "Modules")
            modTitle.font = .boldSystemFont(ofSize: 12)
            cv.addSubview(modTitle)
            self.modulesHeaderLabel = modTitle

            for desc in descriptors {
                moduleOrder.append(desc.id)
                let note = desc.statusNote ?? ""
                let cb = NSButton(checkboxWithTitle: desc.title, target: self, action: #selector(toggledModule(_:)))
                cb.isEnabled = desc.isSupported
                cb.state = (desc.isSupported && desc.isEnabled) ? .on : .off
                cb.identifier = NSUserInterfaceItemIdentifier(desc.id)
                cv.addSubview(cb)
                moduleCheckboxes[desc.id] = cb

                let openBtn = ConfigOpenButton(frame: .zero)
                openBtn.title = "open"
                openBtn.target = self
                openBtn.action = #selector(openedModule(_:))
                openBtn.identifier = NSUserInterfaceItemIdentifier(desc.id)
                openBtn.isHidden = !desc.canOpen
                openBtn.isEnabled = desc.canOpen
                openBtn.toolTip = "Open \(desc.title)"
                openBtn.setAccessibilityLabel("Open \(desc.title)")
                cv.addSubview(openBtn)
                moduleOpenButtons[desc.id] = openBtn

                let noteLabel = NSTextField(labelWithString: note)
                noteLabel.font = .systemFont(ofSize: 10.5)
                noteLabel.textColor = .secondaryLabelColor
                noteLabel.alignment = .right
                noteLabel.lineBreakMode = .byTruncatingTail
                noteLabel.isHidden = note.isEmpty
                noteLabel.toolTip = note.isEmpty ? nil : note
                cv.addSubview(noteLabel)
                moduleNoteLabels[desc.id] = noteLabel
            }

            let sep = NSBox(frame: NSRect(x: 18, y: 0, width: initialWidth - 36, height: 1))
            sep.boxType = .separator
            cv.addSubview(sep)
            self.separatorBox = sep
        }

        let iconLbl = NSTextField(labelWithString: "App icon")
        iconLbl.font = .systemFont(ofSize: 12)
        cv.addSubview(iconLbl)
        self.iconLabel = iconLbl

        let iconPop = NSPopUpButton(frame: NSRect(x: 82, y: 0, width: 84, height: 22), pullsDown: false)
        iconPop.controlSize = .small
        iconPop.font = .systemFont(ofSize: 11.5)
        for mode in AppIconMode.allCases {
            iconPop.addItem(withTitle: mode.label)
            iconPop.lastItem?.representedObject = mode.rawValue
        }
        iconPop.target = self
        iconPop.action = #selector(iconModeChanged(_:))
        cv.addSubview(iconPop)
        self.iconModePopup = iconPop
        selectCurrentIconMode()

        let login = NSButton(checkboxWithTitle: "Start on login", target: self, action: #selector(toggledLogin(_:)))
        login.state = isLoginItem() ? .on : .off
        cv.addSubview(login)
        self.loginCheckbox = login

        self.window = w
        relayout(descriptors: descriptors, recenter: true)
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func relayout(descriptors: [ModuleDescriptor], recenter: Bool) {
        guard let w = window else { return }
        let width: CGFloat = 232
        let leftMargin: CGFloat = 18
        let usableWidth = width - leftMargin * 2

        var y: CGFloat = 16
        if !descriptors.isEmpty {
            modulesHeaderLabel?.frame = NSRect(x: leftMargin, y: y, width: usableWidth, height: 18)
            y += 24

            let descById = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.id, $0) })
            for id in moduleOrder {
                let desc = descById[id]
                let note = desc?.statusNote ?? ""
                let canOpen = desc?.canOpen ?? false
                var cbWidth: CGFloat = 70
                if let cb = moduleCheckboxes[id] {
                    cbWidth = min(ceil(cb.fittingSize.width), usableWidth)
                    cb.frame = NSRect(x: leftMargin, y: y, width: cbWidth, height: 20)
                }
                var noteStartX = leftMargin + cbWidth + 6
                if let openBtn = moduleOpenButtons[id] {
                    let openX = leftMargin + cbWidth + 4
                    let openWidth = ceil(openBtn.fittingSize.width)
                    openBtn.frame = NSRect(x: openX, y: y + 2, width: openWidth, height: 16)
                    if canOpen {
                        noteStartX = openX + openWidth + 4
                    }
                }
                if let nl = moduleNoteLabels[id] {
                    let noteWidth = max(0, (leftMargin + usableWidth) - noteStartX)
                    nl.frame = NSRect(x: noteStartX, y: y + 3, width: noteWidth, height: 14)
                    if !note.isEmpty && noteWidth == 0 {
                        nl.isHidden = true
                    }
                }
                y += 23
            }

            y += 6
            separatorBox?.frame = NSRect(x: leftMargin, y: y, width: usableWidth, height: 1)
            y += 14
        }

        iconLabel?.frame = NSRect(x: leftMargin, y: y + 2, width: 58, height: 16)
        iconModePopup?.frame = NSRect(x: leftMargin + 64, y: y, width: 84, height: 21)
        y += 32

        loginCheckbox?.frame = NSRect(x: leftMargin, y: y, width: width - leftMargin * 2, height: 20)
        y += 38

        let oldFrame = w.frame
        let contentSize = NSSize(width: width, height: y)
        let frameSize = w.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize)).size
        if recenter {
            w.setContentSize(contentSize)
            w.center()
        } else {
            let newOriginY = oldFrame.maxY - frameSize.height
            w.setFrame(NSRect(x: oldFrame.origin.x, y: newOriginY, width: frameSize.width, height: frameSize.height), display: true)
        }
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

    @objc private func openedModule(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        toggleHost?.openPrimaryModule(id)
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

    private func selectCurrentIconMode() {
        guard let pop = iconModePopup else { return }
        if let idx = AppIconMode.allCases.firstIndex(of: currentIconMode) {
            pop.selectItem(at: idx)
        }
    }

    @objc private func iconModeChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let mode = AppIconMode(rawValue: raw) else { return }
        UserDefaults.standard.set(mode.rawValue, forKey: AppIconMode.defaultsKey)
        applyAppIcon()
    }
}
