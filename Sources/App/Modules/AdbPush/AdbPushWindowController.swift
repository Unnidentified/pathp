import Cocoa

private enum AdbPushPrefKey {
    static let origin = "adbpush.originPath"
    static let destination = "adbpush.destinationPath"
    static let maintainFolderStructure = "adbpush.maintainFolderStructure"
    static let verifySha256 = "adbpush.verifySha256"
}

// Isolated adbpush module: pushes local files or folders to a connected Android
// device over adb with mandatory preflight free-space, overwrite, and filename
// compatibility checks, optional reverse SHA-256 verification, and exact cancel
// state reporting. Never deletes anything on the device.
final class AdbPushWindowController: NSObject, NSWindowDelegate, AppModule {
    let moduleId = "adbpush"
    let menuTitle = "adbpush"
    var onWindowStateChanged: (() -> Void)?

    private(set) var window: NSWindow?
    private var activeBrowser: RemoteBrowserSheet?

    private var deviceLabel: NSTextField!
    private var origTitleLabel: NSTextField!
    private var destTitleLabel: NSTextField!
    private var devicePopup: NSPopUpButton!
    private var refreshButton: NSButton!

    private var originField: NSTextField!
    private var chooseButton: NSButton!
    private var destField: NSTextField!
    private var browseButton: NSButton!

    private var maintainStructureCheck: NSButton!
    private var verifyCheck: NSButton!

    private var progressBar: NSProgressIndicator!
    private var statusLabel: NSTextField!

    private var pushButton: NSButton!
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

    private let idleWindowHeight: CGFloat = 236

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
            return "Quitting now will stop SHA-256 verification. All pushed files are already on the device, just not verified."
        }
        return "Quitting now will cancel the active Android push. Any files already written will remain on the device."
    }

    func start() {}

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
            AdbPushPrefKey.origin: "",
            AdbPushPrefKey.destination: "/storage/emulated/0",
            AdbPushPrefKey.maintainFolderStructure: CoreLogic.defaultMaintainFolderStructure,
            AdbPushPrefKey.verifySha256: true
        ])

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 296, height: idleWindowHeight),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = "adbpush"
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
        devLbl.frame = NSRect(x: 16, y: 204, width: 194, height: 16)
        cv.addSubview(devLbl)
        self.deviceLabel = devLbl

        let devPop = NSPopUpButton(frame: NSRect(x: 14, y: 201, width: 196, height: 22), pullsDown: false)
        devPop.controlSize = .small
        devPop.font = .systemFont(ofSize: 11)
        devPop.target = self
        devPop.action = #selector(deviceSelectionChanged)
        devPop.isHidden = true
        cv.addSubview(devPop)
        self.devicePopup = devPop

        let refresh = NSButton(title: "Refresh", target: self, action: #selector(refreshDevices))
        refresh.frame = NSRect(x: 216, y: 201, width: 64, height: 22)
        refresh.bezelStyle = .rounded
        refresh.controlSize = .small
        cv.addSubview(refresh)
        self.refreshButton = refresh

        let origTitle = NSTextField(labelWithString: "Origin (Mac or drive)")
        origTitle.font = .systemFont(ofSize: 11)
        origTitle.textColor = .secondaryLabelColor
        origTitle.frame = NSRect(x: 16, y: 176, width: 264, height: 14)
        cv.addSubview(origTitle)
        self.origTitleLabel = origTitle

        let origField = NSTextField(frame: NSRect(x: 16, y: 150, width: 186, height: 22))
        origField.font = .systemFont(ofSize: 12)
        origField.placeholderString = "/Users/..."
        origField.stringValue = defaults.string(forKey: AdbPushPrefKey.origin) ?? ""
        origField.lineBreakMode = .byTruncatingHead
        cv.addSubview(origField)
        self.originField = origField

        let choose = NSButton(title: "Choose...", target: self, action: #selector(chooseOrigin))
        choose.frame = NSRect(x: 208, y: 149, width: 72, height: 24)
        choose.bezelStyle = .rounded
        choose.controlSize = .small
        cv.addSubview(choose)
        self.chooseButton = choose

        let destTitle = NSTextField(labelWithString: "Destination (Android)")
        destTitle.font = .systemFont(ofSize: 11)
        destTitle.textColor = .secondaryLabelColor
        destTitle.frame = NSRect(x: 16, y: 126, width: 264, height: 14)
        cv.addSubview(destTitle)
        self.destTitleLabel = destTitle

        let dstField = NSTextField(frame: NSRect(x: 16, y: 100, width: 186, height: 22))
        dstField.font = .systemFont(ofSize: 12)
        dstField.placeholderString = "/storage/emulated/0/..."
        dstField.stringValue = defaults.string(forKey: AdbPushPrefKey.destination) ?? "/storage/emulated/0"
        dstField.lineBreakMode = .byTruncatingHead
        cv.addSubview(dstField)
        self.destField = dstField

        let browse = NSButton(title: "Browse...", target: self, action: #selector(browseDestination))
        browse.frame = NSRect(x: 208, y: 99, width: 72, height: 24)
        browse.bezelStyle = .rounded
        browse.controlSize = .small
        cv.addSubview(browse)
        self.browseButton = browse

        let maintain = NSButton(checkboxWithTitle: "Maintain folder-structure", target: self, action: #selector(maintainStructureChanged))
        maintain.frame = NSRect(x: 16, y: 72, width: 264, height: 18)
        maintain.state = defaults.bool(forKey: AdbPushPrefKey.maintainFolderStructure) ? .on : .off
        cv.addSubview(maintain)
        self.maintainStructureCheck = maintain

        let verify = NSButton(checkboxWithTitle: "Verify SHA-256 after transfer", target: self, action: #selector(saveOptions))
        verify.frame = NSRect(x: 16, y: 52, width: 264, height: 18)
        verify.state = defaults.bool(forKey: AdbPushPrefKey.verifySha256) ? .on : .off
        cv.addSubview(verify)
        self.verifyCheck = verify

        let bar = NSProgressIndicator(frame: NSRect(x: 16, y: 52, width: 264, height: 14))
        bar.style = .bar
        bar.controlSize = .small
        bar.isIndeterminate = true
        bar.minValue = 0.0
        bar.maxValue = 1.0
        bar.isHidden = true
        cv.addSubview(bar)
        self.progressBar = bar

        let status = NSTextField(wrappingLabelWithString: "")
        status.frame = NSRect(x: 16, y: 48, width: 264, height: 30)
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 3
        status.cell?.truncatesLastVisibleLine = true
        status.isHidden = true
        status.setAccessibilityLabel("Transfer status")
        status.setAccessibilityValue("")
        cv.addSubview(status)
        self.statusLabel = status

        let push = NSButton(title: "Push", target: self, action: #selector(startPush))
        push.frame = NSRect(x: 16, y: 14, width: 78, height: 26)
        push.bezelStyle = .rounded
        push.keyEquivalent = "\r"
        cv.addSubview(push)
        self.pushButton = push

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPush))
        cancel.frame = NSRect(x: 100, y: 14, width: 66, height: 26)
        cancel.bezelStyle = .rounded
        cancel.isEnabled = false
        cv.addSubview(cancel)
        self.cancelButton = cancel

        let quit = NSButton(title: "Quit adbpush", target: self, action: #selector(quitAdbPushOnly))
        quit.frame = NSRect(x: 178, y: 14, width: 102, height: 26)
        quit.bezelStyle = .rounded
        cv.addSubview(quit)
        self.quitButton = quit

        self.window = w
        clearInitialFocus(for: w)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quitAdbPushOnly() {
        if isRunning {
            let alert = NSAlert()
            alert.alertStyle = .warning
            if isVerifying {
                alert.messageText = "Verification in progress"
                alert.informativeText = "Quitting adbpush will stop SHA-256 verification. All pushed files are already on the device, just not verified."
                alert.addButton(withTitle: "Stop verification and quit")
                alert.addButton(withTitle: "Keep verifying")
            } else {
                alert.messageText = "Push in progress"
                alert.informativeText = "Quitting adbpush will cancel the active Android push. Any files already written will remain on the device."
                alert.addButton(withTitle: "Cancel push and quit")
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
        defaults.set(originField.stringValue, forKey: AdbPushPrefKey.origin)
        defaults.set(destField.stringValue, forKey: AdbPushPrefKey.destination)
        defaults.set(maintainStructureCheck.state == .on, forKey: AdbPushPrefKey.maintainFolderStructure)
        defaults.set(verifyCheck.state == .on, forKey: AdbPushPrefKey.verifySha256)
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
        chooseButton.isEnabled = !isRunning
        destField.isEnabled = !isRunning
        browseButton.isEnabled = !isRunning && hasDevice
        maintainStructureCheck.isEnabled = !isRunning
        verifyCheck.isEnabled = !isRunning
        refreshButton.isEnabled = !isRunning
        devicePopup.isEnabled = !isRunning
        pushButton.isEnabled = !isRunning && hasDevice
        cancelButton.isEnabled = isRunning
        if isRunning && isVerifying {
            pushButton.frame = NSRect(x: 16, y: 14, width: 66, height: 26)
            cancelButton.title = "Stop verification"
            cancelButton.frame = NSRect(x: 88, y: 14, width: 128, height: 26)
            quitButton.title = "Quit"
            quitButton.frame = NSRect(x: 222, y: 14, width: 58, height: 26)
        } else {
            pushButton.frame = NSRect(x: 16, y: 14, width: 78, height: 26)
            cancelButton.title = "Cancel"
            cancelButton.frame = NSRect(x: 100, y: 14, width: 66, height: 26)
            quitButton.title = "Quit adbpush"
            quitButton.frame = NSRect(x: 178, y: 14, width: 102, height: 26)
        }
    }

    @objc private func chooseOrigin() {
        guard let window = window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select"

        let current = originField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty, FileManager.default.fileExists(atPath: current) {
            panel.directoryURL = URL(fileURLWithPath: current)
        }

        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.originField.stringValue = url.path
            self?.saveOptions()
        }
    }

    @objc private func browseDestination() {
        guard let window = window, let adb = adbPath, let serial = selectedSerial else { return }
        let initial = destField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let browser = RemoteBrowserSheet(
            adbPath: adb,
            serial: serial,
            initialPath: initial,
            title: "Select Android destination folder",
            directoriesOnly: true
        ) { [weak self] picked in
            self?.destField.stringValue = picked
            self?.saveOptions()
            self?.activeBrowser = nil
        }
        self.activeBrowser = browser
        window.beginSheet(browser.panel) { [weak self] _ in
            self?.activeBrowser = nil
        }
    }

    @objc private func startPush() {
        guard !isRunning else { return }
        guard let adb = adbPath, let serial = selectedSerial else {
            setStatus("Connect and authorize an Android device first.", isError: true)
            return
        }

        let origin = originField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let destination = destField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if origin.isEmpty {
            setStatus("Choose an Origin file or folder on your Mac or drive.", isError: true)
            return
        }
        if destination.isEmpty {
            setStatus("Pick or enter a Destination folder on the Android device.", isError: true)
            return
        }
        if let pathError = CoreLogic.validatePushPaths(origin: origin, destination: destination) {
            setStatus(pathError, isError: true)
            return
        }

        saveOptions()
        let options = PushOptions(
            maintainFolderStructure: maintainStructureCheck.state == .on,
            verifySha256: verifyCheck.state == .on
        )

        isRunning = true
        tracker.reset()
        onWindowStateChanged?()
        updateControls()
        showProgress(fraction: nil)
        setStatus("Scanning origin, free space, and existing files...", isError: false)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let preflight = try PushEngine.preflight(
                    adbPath: adb,
                    serial: serial,
                    originPath: origin,
                    destinationPath: destination,
                    options: options,
                    tracker: self.tracker
                )

                if !preflight.unsafeFilenameIssues.isEmpty {
                    let proceed = self.confirmUnsafeFilenames(preflight: preflight)
                    if !proceed {
                        DispatchQueue.main.async {
                            self.finishPush(message: "Push cancelled before writing.", isError: false)
                        }
                        return
                    }
                }

                if !preflight.overwritePaths.isEmpty {
                    let proceed = self.confirmOverwrite(preflight: preflight)
                    if !proceed {
                        DispatchQueue.main.async {
                            self.finishPush(message: "Push cancelled before overwriting any files.", isError: false)
                        }
                        return
                    }
                }

                let outcome = try PushEngine.execute(
                    adbPath: adb,
                    serial: serial,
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
                        self.finishPush(message: summary, isError: false)
                    case .cancelled(let report):
                        self.finishPush(message: report, isError: false)
                    }
                }
            } catch AdbError.cancelled {
                DispatchQueue.main.async {
                    self.finishPush(message: "Cancelled before writing. Nothing was modified on the device.", isError: false)
                }
            } catch {
                DispatchQueue.main.async {
                    self.finishPush(message: error.localizedDescription, isError: true)
                }
            }
        }
    }

    private func confirmUnsafeFilenames(preflight: PushPreflightResult) -> Bool {
        var accepted = false
        let sema = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            let count = preflight.unsafeFilenameIssues.count
            let sample = preflight.unsafeFilenameIssues.prefix(4).map {
                "\($0.relPath) (\($0.reasons.joined(separator: ", ")))"
            }.joined(separator: "\n")
            let extra = count > 4 ? "\n...and \(count - 4) more." : ""

            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Destination-unfriendly filenames found"
            alert.informativeText = "Found \(count) path(s) with characters or trailing dots/spaces that Android storage may reject. Nothing will be renamed.\n\n\(sample)\(extra)"
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
            alert.window.appearance = NSAppearance(named: .darkAqua)
            accepted = (alert.runModal() == .alertFirstButtonReturn)
            sema.signal()
        }
        sema.wait()
        return accepted
    }

    private func confirmOverwrite(preflight: PushPreflightResult) -> Bool {
        var accepted = false
        let sema = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            let count = preflight.overwritePaths.count
            let sample = preflight.overwritePaths.prefix(8).joined(separator: "\n")
            let extra = count > 8 ? "\n...and \(count - 8) more." : ""

            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Overwrite existing files on device?"
            alert.informativeText = "\(count) file(s) already exist at \(preflight.remoteRootPath) and will be replaced. Nothing else on the device will be deleted.\n\n\(sample)\(extra)"
            alert.addButton(withTitle: "Overwrite and push")
            alert.addButton(withTitle: "Cancel")
            alert.window.appearance = NSAppearance(named: .darkAqua)
            accepted = (alert.runModal() == .alertFirstButtonReturn)
            sema.signal()
        }
        sema.wait()
        return accepted
    }

    @objc private func cancelPush() {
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
                with: NSSize(width: 264, height: 60),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: statusLabel.font ?? NSFont.systemFont(ofSize: 11)]
            ).height
            statusH = min(44, max(16, ceil(measured)))
            statusLabel.frame = NSRect(x: 16, y: 48, width: 264, height: statusH)
        }

        if barVisible {
            let barY: CGFloat = statusVisible ? (48 + statusH + 6) : 50
            progressBar.frame = NSRect(x: 16, y: barY, width: 264, height: 14)
        }

        let extra: CGFloat
        switch (barVisible, statusVisible) {
        case (false, false): extra = 0
        case (false, true): extra = statusH + 10
        case (true, false): extra = 24
        case (true, true): extra = statusH + 30
        }

        verifyCheck.frame.origin.y = 52 + extra
        maintainStructureCheck.frame.origin.y = 72 + extra
        destField.frame.origin.y = 100 + extra
        browseButton.frame.origin.y = 99 + extra
        destTitleLabel.frame.origin.y = 126 + extra
        originField.frame.origin.y = 150 + extra
        chooseButton.frame.origin.y = 149 + extra
        origTitleLabel.frame.origin.y = 176 + extra
        deviceLabel.frame.origin.y = 204 + extra
        devicePopup.frame.origin.y = 201 + extra
        refreshButton.frame.origin.y = 201 + extra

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

    private func finishPush(message: String, isError: Bool) {
        isRunning = false
        isVerifying = false
        progressBar.stopAnimation(nil)
        progressBar.isHidden = true
        setStatus(message, isError: isError)
        updateControls()
        onWindowStateChanged?()
    }
}
