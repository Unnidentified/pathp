import Cocoa
import UniformTypeIdentifiers

private enum AdbPullPrefKey {
    static let origin = "adbpull.originPath"
    static let destination = "adbpull.destinationPath"
    static let preserveTimestamps = "adbpull.preserveTimestamps"
    static let maintainFolderStructure = "adbpull.maintainFolderStructure"
    static let skipNomedia = "adbpull.skipNomedia"
    static let verifySha256 = "adbpull.verifySha256"
}

// Isolated adbpull module: owns the Android transfer window, Finder-style
// browser sheet, UserDefaults migration, and per-module quit/cancel lifecycle.
// Closing the window hides it without cancelling an active transfer.
final class AdbPullWindowController: NSObject, NSWindowDelegate, AppModule {
    let moduleId = "adbpull"
    let menuTitle = "adbpull"
    var onWindowStateChanged: (() -> Void)?

    private(set) var window: NSWindow?
    private var activeBrowser: RemoteBrowserSheet?

    private var deviceLabel: NSTextField!
    private var origTitleLabel: NSTextField!
    private var destTitleLabel: NSTextField!
    private var devicePopup: NSPopUpButton!
    private var refreshButton: NSButton!

    private var originField: NSTextField!
    private var browseButton: NSButton!
    private var destField: NSTextField!
    private var chooseButton: NSButton!

    private var preserveCheck: NSButton!
    private var maintainStructureCheck: NSButton!
    private var skipNomediaCheck: NSButton!
    private var verifyCheck: NSButton!

    private var progressBar: NSProgressIndicator!
    private var statusLabel: NSTextField!

    private var transferButton: NSButton!
    private var cancelButton: NSButton!
    private var quitButton: NSButton!

    private var adbPath: String?
    private var devices: [AdbDevice] = []
    private var selectedSerial: String?
    private var isRunning = false
    private var isVerifying = false
    private let tracker = ProcessTracker()
    private var suppressInitialAutofocus = false
    private var mouseDownMonitor: Any?

    private let idleWindowHeight: CGFloat = 276

    var isWindowVisible: Bool {
        window?.isVisible == true
    }

    var hasActiveWork: Bool {
        isRunning
    }

    var isVerifyingWork: Bool {
        isRunning && isVerifying
    }

    var activeWorkQuitWarning: String? {
        if isVerifying {
            return "Quitting now will stop SHA-256 verification and stop pathp. Copied files stay on the destination, just not verified. Source files on the phone remain untouched."
        }
        return "Quitting now will cancel the active Android transfer and stop pathp. Source files on the phone remain untouched."
    }

    func start() {
        migrateLegacyUserDefaultsIfNeeded()
    }

    private func migrateLegacyUserDefaultsIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: AdbPullPrefKey.origin) == nil,
              let old = defaults.persistentDomain(forName: "com.gefaass.pathcop") else {
            return
        }
        for (key, value) in old where key.hasPrefix("adbpull.") {
            defaults.set(value, forKey: key)
        }
    }

    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        if let existing = window {
            WindowPinHelper.sync(window: existing, moduleId: moduleId)
            clearInitialFocus(for: existing)
            existing.makeKeyAndOrderFront(nil)
            existing.makeFirstResponder(nil)
            NSApp.activate(ignoringOtherApps: true)
            installMouseDownMonitor()
            if !isRunning {
                refreshDevices()
            }
            onWindowStateChanged?()
            return
        }
        buildWindow()
        installMouseDownMonitor()
        refreshDevices()
        onWindowStateChanged?()
    }

    private func clearInitialFocus(for targetWindow: NSWindow) {
        suppressInitialAutofocus = true
        targetWindow.initialFirstResponder = nil
        targetWindow.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self, weak targetWindow] in
            targetWindow?.makeFirstResponder(nil)
            self?.suppressInitialAutofocus = false
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if suppressInitialAutofocus {
            window?.makeFirstResponder(nil)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if let w = window,
           (originField?.currentEditor() != nil || destField?.currentEditor() != nil) {
            w.makeFirstResponder(nil)
        }
    }

    deinit {
        removeMouseDownMonitor()
    }

    private func installMouseDownMonitor() {
        guard mouseDownMonitor == nil else { return }
        mouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self,
                  let w = self.window,
                  w.isVisible,
                  event.window === w,
                  let cv = w.contentView else {
                return event
            }
            let fr = w.firstResponder
            let editingOrigin = (self.originField?.currentEditor() != nil && fr === self.originField?.currentEditor())
            let editingDest = (self.destField?.currentEditor() != nil && fr === self.destField?.currentEditor())
            guard editingOrigin || editingDest else {
                return event
            }
            let ptInContent = cv.convert(event.locationInWindow, from: nil)
            let hitOrigin = self.originField?.frame.contains(ptInContent) == true
            let hitDest = self.destField?.frame.contains(ptInContent) == true
            if !hitOrigin && !hitDest {
                w.makeFirstResponder(nil)
            }
            return event
        }
    }

    private func removeMouseDownMonitor() {
        if let monitor = mouseDownMonitor {
            NSEvent.removeMonitor(monitor)
            mouseDownMonitor = nil
        }
    }

    func disableModule() {
        cancelActiveWork()
        isRunning = false
        isVerifying = false
        devices = []
        selectedSerial = nil
        if let bar = progressBar {
            bar.stopAnimation(nil)
            bar.isHidden = true
        }
        if statusLabel != nil {
            setStatus("", isError: false)
        }
        if window != nil {
            updateControls()
            window?.orderOut(nil)
        }
        onWindowStateChanged?()
    }

    func cancelActiveWork() {
        if isRunning {
            tracker.cancelAll()
        }
    }

    func stopForAppTermination(isSystemShutdown: Bool) {
        cancelActiveWork()
    }

    func closeWindow() {
        removeMouseDownMonitor()
        window?.makeFirstResponder(nil)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }
    func windowWillClose(_ notification: Notification) {
        removeMouseDownMonitor()
        window?.makeFirstResponder(nil)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    private func buildWindow() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            AdbPullPrefKey.origin: "/storage/emulated/0",
            AdbPullPrefKey.destination: "",
            AdbPullPrefKey.preserveTimestamps: true,
            AdbPullPrefKey.maintainFolderStructure: CoreLogic.defaultMaintainFolderStructure,
            AdbPullPrefKey.skipNomedia: true,
            AdbPullPrefKey.verifySha256: true
        ])

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: idleWindowHeight),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = "adbpull"
        // Intentional dark palette matching the Android transfer UI.
        w.appearance = NSAppearance(named: .darkAqua)
        w.delegate = self
        w.isReleasedWhenClosed = false
        WindowPinHelper.attach(to: w, moduleId: moduleId)
        w.center()

        let cv = w.contentView!

        let devLbl = NSTextField(labelWithString: "Checking for Android device...")
        devLbl.font = .systemFont(ofSize: 11, weight: .medium)
        devLbl.textColor = .secondaryLabelColor
        devLbl.lineBreakMode = .byTruncatingTail
        devLbl.frame = NSRect(x: 18, y: 244, width: 230, height: 16)
        cv.addSubview(devLbl)
        self.deviceLabel = devLbl

        let devPop = NSPopUpButton(frame: NSRect(x: 16, y: 241, width: 232, height: 22), pullsDown: false)
        devPop.controlSize = .small
        devPop.font = .systemFont(ofSize: 11)
        devPop.target = self
        devPop.action = #selector(deviceSelectionChanged)
        devPop.isHidden = true
        cv.addSubview(devPop)
        self.devicePopup = devPop

        let refresh = NSButton(title: "Refresh", target: self, action: #selector(refreshDevices))
        refresh.frame = NSRect(x: 256, y: 241, width: 66, height: 22)
        refresh.bezelStyle = .rounded
        refresh.controlSize = .small
        cv.addSubview(refresh)
        self.refreshButton = refresh

        let origTitle = NSTextField(labelWithString: "Origin (Android)")
        origTitle.font = .systemFont(ofSize: 11)
        origTitle.textColor = .secondaryLabelColor
        origTitle.frame = NSRect(x: 18, y: 216, width: 304, height: 14)
        cv.addSubview(origTitle)
        self.origTitleLabel = origTitle

        let origField = NSTextField(frame: NSRect(x: 18, y: 190, width: 224, height: 22))
        origField.font = .systemFont(ofSize: 12)
        origField.placeholderString = "/storage/emulated/0/Documents/..."
        origField.stringValue = defaults.string(forKey: AdbPullPrefKey.origin) ?? "/storage/emulated/0"
        origField.lineBreakMode = .byTruncatingHead
        cv.addSubview(origField)
        self.originField = origField

        let browse = NSButton(title: "Browse...", target: self, action: #selector(browseOrigin))
        browse.frame = NSRect(x: 248, y: 189, width: 74, height: 24)
        browse.bezelStyle = .rounded
        browse.controlSize = .small
        cv.addSubview(browse)
        self.browseButton = browse

        let destTitle = NSTextField(labelWithString: "Destination (Mac or drive)")
        destTitle.font = .systemFont(ofSize: 11)
        destTitle.textColor = .secondaryLabelColor
        destTitle.frame = NSRect(x: 18, y: 166, width: 304, height: 14)
        cv.addSubview(destTitle)
        self.destTitleLabel = destTitle

        let dstField = NSTextField(frame: NSRect(x: 18, y: 140, width: 224, height: 22))
        dstField.font = .systemFont(ofSize: 12)
        dstField.placeholderString = "/Volumes/..."
        dstField.stringValue = defaults.string(forKey: AdbPullPrefKey.destination) ?? ""
        dstField.lineBreakMode = .byTruncatingHead
        cv.addSubview(dstField)
        self.destField = dstField

        let choose = NSButton(title: "Choose...", target: self, action: #selector(chooseDestination))
        choose.frame = NSRect(x: 248, y: 139, width: 74, height: 24)
        choose.bezelStyle = .rounded
        choose.controlSize = .small
        cv.addSubview(choose)
        self.chooseButton = choose

        let preserve = NSButton(checkboxWithTitle: "Preserve timestamps (adb pull -a)", target: self, action: #selector(saveOptions))
        preserve.frame = NSRect(x: 18, y: 112, width: 304, height: 18)
        preserve.state = defaults.bool(forKey: AdbPullPrefKey.preserveTimestamps) ? .on : .off
        cv.addSubview(preserve)
        self.preserveCheck = preserve

        let maintain = NSButton(checkboxWithTitle: "Maintain folder-structure", target: self, action: #selector(maintainStructureChanged))
        maintain.frame = NSRect(x: 18, y: 92, width: 304, height: 18)
        maintain.state = defaults.bool(forKey: AdbPullPrefKey.maintainFolderStructure) ? .on : .off
        cv.addSubview(maintain)
        self.maintainStructureCheck = maintain

        let skipNm = NSButton(checkboxWithTitle: "Skip .nomedia", target: self, action: #selector(saveOptions))
        skipNm.frame = NSRect(x: 18, y: 72, width: 304, height: 18)
        skipNm.state = defaults.bool(forKey: AdbPullPrefKey.skipNomedia) ? .on : .off
        cv.addSubview(skipNm)
        self.skipNomediaCheck = skipNm

        let verify = NSButton(checkboxWithTitle: "Verify SHA-256 after transfer", target: self, action: #selector(saveOptions))
        verify.frame = NSRect(x: 18, y: 52, width: 304, height: 18)
        verify.state = defaults.bool(forKey: AdbPullPrefKey.verifySha256) ? .on : .off
        cv.addSubview(verify)
        self.verifyCheck = verify

        let bar = NSProgressIndicator(frame: NSRect(x: 18, y: 52, width: 304, height: 14))
        bar.style = .bar
        bar.controlSize = .small
        bar.isIndeterminate = true
        bar.minValue = 0.0
        bar.maxValue = 1.0
        bar.isHidden = true
        cv.addSubview(bar)
        self.progressBar = bar

        let status = NSTextField(wrappingLabelWithString: "")
        status.frame = NSRect(x: 18, y: 48, width: 304, height: 30)
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 3
        status.cell?.truncatesLastVisibleLine = true
        status.isHidden = true
        status.setAccessibilityLabel("Transfer status")
        status.setAccessibilityValue("")
        cv.addSubview(status)
        self.statusLabel = status

        let transfer = NSButton(title: "Transfer", target: self, action: #selector(startTransfer))
        transfer.frame = NSRect(x: 18, y: 14, width: 82, height: 26)
        transfer.bezelStyle = .rounded
        transfer.keyEquivalent = "\r"
        cv.addSubview(transfer)
        self.transferButton = transfer

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelTransfer))
        cancel.frame = NSRect(x: 106, y: 14, width: 68, height: 26)
        cancel.bezelStyle = .rounded
        cancel.isEnabled = false
        cv.addSubview(cancel)
        self.cancelButton = cancel

        let quit = NSButton(title: "Quit adbpull", target: self, action: #selector(quitAdbPullOnly))
        quit.frame = NSRect(x: 218, y: 14, width: 104, height: 26)
        quit.bezelStyle = .rounded
        cv.addSubview(quit)
        self.quitButton = quit

        self.window = w
        clearInitialFocus(for: w)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quitAdbPullOnly() {
        if isRunning {
            let alert = NSAlert()
            alert.alertStyle = .warning
            if isVerifying {
                alert.messageText = "Verification in progress"
                alert.informativeText = "Quitting adbpull will stop SHA-256 verification. Copied files stay on the destination, just not verified. Source files on the phone remain untouched."
                alert.addButton(withTitle: "Stop verification and quit")
                alert.addButton(withTitle: "Keep verifying")
            } else {
                alert.messageText = "Transfer in progress"
                alert.informativeText = "Quitting adbpull will cancel the active Android transfer. Source files on the phone remain untouched."
                alert.addButton(withTitle: "Cancel transfer and quit")
                alert.addButton(withTitle: "Keep running")
            }
            alert.window.appearance = NSAppearance(named: .darkAqua)
            if alert.runModal() != .alertFirstButtonReturn {
                return
            }
            tracker.cancelAll()
        }
        isRunning = false
        isVerifying = false
        progressBar.stopAnimation(nil)
        progressBar.isHidden = true
        setStatus("", isError: false)
        devices = []
        selectedSerial = nil
        updateControls()
        removeMouseDownMonitor()
        window?.makeFirstResponder(nil)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    @objc private func maintainStructureChanged() {
        saveOptions()
    }

    @objc private func saveOptions() {
        let defaults = UserDefaults.standard
        defaults.set(originField.stringValue, forKey: AdbPullPrefKey.origin)
        defaults.set(destField.stringValue, forKey: AdbPullPrefKey.destination)
        defaults.set(preserveCheck.state == .on, forKey: AdbPullPrefKey.preserveTimestamps)
        defaults.set(maintainStructureCheck.state == .on, forKey: AdbPullPrefKey.maintainFolderStructure)
        defaults.set(skipNomediaCheck.state == .on, forKey: AdbPullPrefKey.skipNomedia)
        defaults.set(verifyCheck.state == .on, forKey: AdbPullPrefKey.verifySha256)
    }

    @objc private func refreshDevices() {
        if isRunning { return }
        refreshButton.isEnabled = false
        deviceLabel.isHidden = false
        devicePopup.isHidden = true
        deviceLabel.textColor = .secondaryLabelColor
        deviceLabel.stringValue = "Checking for Android device..."

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let path = AdbClient.findAdbPath() else {
                DispatchQueue.main.async {
                    self?.applyDeviceState(adbPath: nil, devices: [], error: AdbError.adbNotFound.localizedDescription)
                }
                return
            }
            do {
                let devs = try AdbClient.listDevices(adbPath: path)
                DispatchQueue.main.async {
                    self?.applyDeviceState(adbPath: path, devices: devs, error: nil)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.applyDeviceState(adbPath: path, devices: [], error: error.localizedDescription)
                }
            }
        }
    }

    private func applyDeviceState(adbPath: String?, devices: [AdbDevice], error: String?) {
        self.adbPath = adbPath
        self.devices = devices
        refreshButton.isEnabled = !isRunning

        if let error = error {
            selectedSerial = nil
            devicePopup.isHidden = true
            deviceLabel.isHidden = false
            deviceLabel.textColor = .systemOrange
            deviceLabel.stringValue = error
            updateControls()
            return
        }

        let ready = devices.filter { $0.isReady }
        if ready.isEmpty {
            selectedSerial = nil
            devicePopup.isHidden = true
            deviceLabel.isHidden = false
            deviceLabel.textColor = .systemOrange
            if let unauth = devices.first(where: { $0.state == "unauthorized" }) {
                deviceLabel.stringValue = AdbError.deviceUnauthorized(unauth.serial).localizedDescription
            } else if let offline = devices.first(where: { $0.state == "offline" }) {
                deviceLabel.stringValue = AdbError.deviceOffline(offline.serial).localizedDescription
            } else {
                deviceLabel.stringValue = AdbError.noDeviceConnected.localizedDescription
            }
            updateControls()
            return
        }

        if ready.count == 1 {
            selectedSerial = ready[0].serial
            devicePopup.isHidden = true
            deviceLabel.isHidden = false
            deviceLabel.textColor = .secondaryLabelColor
            deviceLabel.stringValue = "Connected: \(ready[0].shortName)"
        } else {
            deviceLabel.isHidden = true
            devicePopup.isHidden = false
            devicePopup.removeAllItems()
            for dev in ready {
                devicePopup.addItem(withTitle: dev.displayName)
            }
            if let prev = selectedSerial, let idx = ready.firstIndex(where: { $0.serial == prev }) {
                devicePopup.selectItem(at: idx)
            } else {
                devicePopup.selectItem(at: 0)
                selectedSerial = ready[0].serial
            }
        }
        updateControls()
    }

    @objc private func deviceSelectionChanged() {
        let ready = devices.filter { $0.isReady }
        let idx = devicePopup.indexOfSelectedItem
        if idx >= 0 && idx < ready.count {
            selectedSerial = ready[idx].serial
        }
    }

    private func updateControls() {
        let hasDevice = (adbPath != nil && selectedSerial != nil)
        originField.isEnabled = !isRunning
        destField.isEnabled = !isRunning
        browseButton.isEnabled = !isRunning && hasDevice
        chooseButton.isEnabled = !isRunning
        preserveCheck.isEnabled = !isRunning
        maintainStructureCheck.isEnabled = !isRunning
        skipNomediaCheck.isEnabled = !isRunning
        verifyCheck.isEnabled = !isRunning
        refreshButton.isEnabled = !isRunning
        devicePopup.isEnabled = !isRunning
        transferButton.isEnabled = !isRunning && hasDevice
        cancelButton.isEnabled = isRunning
        if isRunning && isVerifying {
            transferButton.frame = NSRect(x: 18, y: 14, width: 68, height: 26)
            cancelButton.title = "Stop verification"
            cancelButton.frame = NSRect(x: 92, y: 14, width: 146, height: 26)
            quitButton.title = "Quit"
            quitButton.frame = NSRect(x: 244, y: 14, width: 78, height: 26)
        } else {
            transferButton.frame = NSRect(x: 18, y: 14, width: 82, height: 26)
            cancelButton.title = "Cancel"
            cancelButton.frame = NSRect(x: 106, y: 14, width: 68, height: 26)
            quitButton.title = "Quit adbpull"
            quitButton.frame = NSRect(x: 218, y: 14, width: 104, height: 26)
        }
    }

    @objc private func browseOrigin() {
        guard let window = window, let adb = adbPath, let serial = selectedSerial else { return }
        let initial = originField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let browser = RemoteBrowserSheet(adbPath: adb, serial: serial, initialPath: initial) { [weak self] picked in
            self?.originField.stringValue = picked
            self?.saveOptions()
            self?.activeBrowser = nil
        }
        self.activeBrowser = browser
        window.beginSheet(browser.panel) { [weak self] _ in
            self?.activeBrowser = nil
        }
    }

    @objc private func chooseDestination() {
        guard let window = window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select"

        let current = destField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty, FileManager.default.fileExists(atPath: current) {
            panel.directoryURL = URL(fileURLWithPath: current)
        }

        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.destField.stringValue = url.path
            self?.saveOptions()
        }
    }

    @objc private func startTransfer() {
        guard !isRunning else { return }
        guard let adb = adbPath, let serial = selectedSerial else {
            setStatus("Connect and authorize an Android device first.", isError: true)
            return
        }

        let origin = originField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let destination = destField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if origin.isEmpty {
            setStatus("Pick or enter an Origin folder or file on the Android device.", isError: true)
            return
        }
        if destination.isEmpty {
            setStatus("Choose a Destination folder on your Mac or drive.", isError: true)
            return
        }
        if let pathError = CoreLogic.validatePullPaths(origin: origin, destination: destination) {
            setStatus(pathError, isError: true)
            return
        }

        saveOptions()
        let options = TransferOptions(
            preserveTimestamps: preserveCheck.state == .on,
            maintainFolderStructure: maintainStructureCheck.state == .on,
            skipNomedia: skipNomediaCheck.state == .on,
            verifySha256: verifyCheck.state == .on
        )

        isRunning = true
        tracker.reset()
        onWindowStateChanged?()
        updateControls()
        showProgress(fraction: nil)
        setStatus("Scanning source and checking free space...", isError: false)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let preflight = try TransferEngine.preflight(
                    adbPath: adb,
                    serial: serial,
                    originPath: origin,
                    destinationPath: destination,
                    options: options,
                    tracker: self.tracker
                )

                if !preflight.ntfsIssues.isEmpty {
                    let proceed = self.confirmNtfsWarning(preflight: preflight)
                    if !proceed {
                        DispatchQueue.main.async {
                            self.finishTransfer(message: "Transfer cancelled before copying.", isError: false)
                        }
                        return
                    }
                }

                let outcome = try TransferEngine.execute(
                    adbPath: adb,
                    serial: serial,
                    originPath: origin,
                    destinationPath: destination,
                    preflight: preflight,
                    options: options,
                    tracker: self.tracker
                ) { progress in
                    DispatchQueue.main.async {
                        let enteringVerify = (progress.phase == "Verifying" && !self.isVerifying)
                        if enteringVerify {
                            self.isVerifying = true
                            self.updateControls()
                        }
                        self.showProgress(fraction: progress.fraction)
                        self.setStatus(progress.detail, isError: false)
                    }
                }

                DispatchQueue.main.async {
                    switch outcome {
                    case .completed(let summary):
                        self.finishTransfer(message: summary, isError: false)
                    case .verificationStopped(let report):
                        self.finishTransfer(message: report, isError: false)
                    }
                }
            } catch AdbError.cancelled {
                DispatchQueue.main.async {
                    self.finishTransfer(message: "Cancelled. Source files on the phone were not modified.", isError: false)
                }
            } catch {
                DispatchQueue.main.async {
                    self.finishTransfer(message: error.localizedDescription, isError: true)
                }
            }
        }
    }

    private func confirmNtfsWarning(preflight: PreflightResult) -> Bool {
        var accepted = false
        let sema = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            let count = preflight.ntfsIssues.count
            let sample = preflight.ntfsIssues.prefix(4).map {
                "\($0.relPath) (\($0.reasons.joined(separator: ", ")))"
            }.joined(separator: "\n")
            let extra = count > 4 ? "\n...and \(count - 4) more." : ""

            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "NTFS-unfriendly filenames found"
            alert.informativeText = "Found \(count) path(s) with characters or trailing dots/spaces that Windows NTFS rejects (destination fs: \(preflight.destinationFsType)). Nothing will be renamed.\n\n\(sample)\(extra)"
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
            alert.window.appearance = NSAppearance(named: .darkAqua)
            accepted = (alert.runModal() == .alertFirstButtonReturn)
            sema.signal()
        }
        sema.wait()
        return accepted
    }

    @objc private func cancelTransfer() {
        guard isRunning else { return }
        cancelButton.isEnabled = false
        setStatus(isVerifying ? "Stopping verification..." : "Cancelling...", isError: false)
        tracker.cancelAll()
    }

    private func showProgress(fraction: Double?) {
        let wasHidden = progressBar.isHidden
        progressBar.isHidden = false
        if let f = fraction {
            if progressBar.isIndeterminate {
                progressBar.stopAnimation(nil)
                progressBar.isIndeterminate = false
            }
            progressBar.doubleValue = f
            progressBar.startAnimation(nil)
        } else {
            if !progressBar.isIndeterminate {
                progressBar.stopAnimation(nil)
                progressBar.isIndeterminate = true
            }
            progressBar.startAnimation(nil)
        }
        if wasHidden {
            relayoutForStatus()
        }
    }

    private func relayoutForStatus() {
        guard let w = window else { return }
        let barVisible = !progressBar.isHidden
        let text = statusLabel.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let statusVisible = !text.isEmpty
        statusLabel.isHidden = !statusVisible

        var statusH: CGFloat = 0
        if statusVisible {
            let measured = (text as NSString).boundingRect(
                with: NSSize(width: 304, height: 60),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: statusLabel.font ?? NSFont.systemFont(ofSize: 11)]
            ).height
            statusH = min(44, max(16, ceil(measured)))
            statusLabel.frame = NSRect(x: 18, y: 48, width: 304, height: statusH)
        }

        if barVisible {
            let barY: CGFloat = statusVisible ? (48 + statusH + 6) : 50
            progressBar.frame = NSRect(x: 18, y: barY, width: 304, height: 14)
        }

        let extra: CGFloat
        switch (barVisible, statusVisible) {
        case (false, false): extra = 0
        case (false, true): extra = statusH + 10
        case (true, false): extra = 24
        case (true, true): extra = statusH + 30
        }

        verifyCheck.frame.origin.y = 52 + extra
        skipNomediaCheck.frame.origin.y = 72 + extra
        maintainStructureCheck.frame.origin.y = 92 + extra
        preserveCheck.frame.origin.y = 112 + extra
        destField.frame.origin.y = 140 + extra
        chooseButton.frame.origin.y = 139 + extra
        destTitleLabel.frame.origin.y = 166 + extra
        originField.frame.origin.y = 190 + extra
        browseButton.frame.origin.y = 189 + extra
        origTitleLabel.frame.origin.y = 216 + extra
        deviceLabel.frame.origin.y = 244 + extra
        devicePopup.frame.origin.y = 241 + extra
        refreshButton.frame.origin.y = 241 + extra

        let targetContentH = idleWindowHeight + extra
        let curContentH = w.contentLayoutRect.height
        if abs(curContentH - targetContentH) > 0.5 {
            var frame = w.frame
            let delta = targetContentH - curContentH
            frame.origin.y -= delta
            frame.size.height += delta
            w.setFrame(frame, display: true)
        }
    }

    private func setStatus(_ text: String, isError: Bool) {
        statusLabel.stringValue = text
        statusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
        statusLabel.setAccessibilityValue(CoreLogic.accessibleStatusText(text))
        relayoutForStatus()
    }

    private func finishTransfer(message: String, isError: Bool) {
        isRunning = false
        isVerifying = false
        progressBar.stopAnimation(nil)
        progressBar.isHidden = true
        setStatus(message, isError: isError)
        updateControls()
        onWindowStateChanged?()
    }
}
