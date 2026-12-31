import Carbon.HIToolbox
import Cocoa
import ImageIO

private final class TextExtFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private func textExtHotKeyHandler(
    nextHandler: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData = userData, let event = event else {
        return OSStatus(eventNotHandledErr)
    }
    var hotKeyID = EventHotKeyID()
    let err = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard err == noErr, hotKeyID.signature == TextExtModule.hotKeySignature else {
        return OSStatus(eventNotHandledErr)
    }
    let module = Unmanaged<TextExtModule>.fromOpaque(userData).takeUnretainedValue()
    DispatchQueue.main.async {
        module.handleHotKeyTriggered()
    }
    return noErr
}

// Isolated textext module: system-wide Carbon hotkey (default Shift+Cmd+2) ->
// interactive screencapture -> macOS Vision OCR -> NSPasteboard.general.
final class TextExtModule: NSObject, NSWindowDelegate, NSTextViewDelegate, AppModule {
    static let hotKeySignature: OSType = 0x5054_5854 // 'PTXT'
    private static let hotKeyId: UInt32 = 1
    private static let surfaceColor = NSColor(srgbRed: 0.125, green: 0.125, blue: 0.133, alpha: 1.0)
    private static let boxColor = NSColor(srgbRed: 0.095, green: 0.095, blue: 0.102, alpha: 1.0)

    let moduleId = "textext"
    let menuTitle = "textext"
    var onWindowStateChanged: (() -> Void)?

    private var window: NSWindow?
    private var loadingBarController: TitlebarLoadingController?
    private var shortcutButton: NSButton!
    private var resetButton: NSButton!
    private var statusLabel: NSTextField!
    private var captureButton: NSButton!
    private var copyPreviewButton: NSButton!
    private var previewTextView: NSTextView!
    private var previewPlaceholder: NSTextField!
    private var quitButton: NSButton!

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var isHotkeyRegistered = false
    private var isCapturing = false
    private var captureGeneration: UInt64 = 0
    private var isRecordingShortcut = false
    private var recordKeyMonitor: Any?
    private var recordMouseMonitor: Any?
    private let captureQueue = DispatchQueue(label: "com.gefaass.pathp.textext.capture", qos: .userInteractive)

    private var currentShortcut: TextExtShortcut = .defaultShortcut
    private var lastExtractedText = ""
    private var statusMessage = "Global shortcut active"
    private var statusIsError = false

    var isWindowVisible: Bool {
        window?.isVisible == true
    }

    var isModuleRunning: Bool {
        isHotkeyRegistered || isWindowVisible
    }

    deinit {
        stopRecordingShortcut(restorePrevious: false)
        unregisterHotKey()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    func start() {
        currentShortcut = TextExtLogic.loadShortcut()
        installHotKeyEventHandlerIfNeeded()
        _ = registerHotKey(currentShortcut)
        warmUpOCRInBackground()
    }

    func enableModule() {
        currentShortcut = TextExtLogic.loadShortcut()
        installHotKeyEventHandlerIfNeeded()
        _ = registerHotKey(currentShortcut)
        warmUpOCRInBackground()
        onWindowStateChanged?()
    }

    func disableModule() {
        captureGeneration &+= 1
        isCapturing = false
        loadingBarController?.cancelImmediate()
        stopRecordingShortcut(restorePrevious: false)
        unregisterHotKey()
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        currentShortcut = TextExtLogic.loadShortcut()
        installHotKeyEventHandlerIfNeeded()
        if !isHotkeyRegistered {
            _ = registerHotKey(currentShortcut)
        }
        warmUpOCRInBackground()
        if let existing = window {
            WindowPinHelper.sync(window: existing, moduleId: moduleId)
            syncUI()
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            onWindowStateChanged?()
            return
        }
        buildWindow()
        onWindowStateChanged?()
    }

    func stopForAppTermination(isSystemShutdown: Bool) {
        _ = isSystemShutdown
        captureGeneration &+= 1
        isCapturing = false
        loadingBarController?.cancelImmediate()
        stopRecordingShortcut(restorePrevious: false)
        unregisterHotKey()
    }

    func closeWindow() {
        stopRecordingShortcut(restorePrevious: false)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }
    func windowWillClose(_ notification: Notification) {
        stopRecordingShortcut(restorePrevious: false)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    // MARK: - Carbon Hotkey

    private func installHotKeyEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            textExtHotKeyHandler,
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
    }

    @discardableResult
    private func registerHotKey(_ shortcut: TextExtShortcut) -> OSStatus {
        unregisterHotKey()
        let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyId)
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &newRef
        )
        if status == noErr, let ref = newRef {
            hotKeyRef = ref
            isHotkeyRegistered = true
            statusMessage = "Global shortcut active (\(shortcut.displayString))"
            statusIsError = false
        } else {
            hotKeyRef = nil
            isHotkeyRegistered = false
            statusMessage = "Shortcut \(shortcut.displayString) unavailable (code \(status))"
            statusIsError = true
        }
        return status
    }

    private func unregisterHotKey() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        isHotkeyRegistered = false
    }

    fileprivate func handleHotKeyTriggered() {
        guard !isRecordingShortcut else { return }
        triggerCapture()
    }

    // MARK: - Window UI

    private func buildWindow() {
        let width: CGFloat = 252
        let height: CGFloat = 250

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = "textext"
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = Self.surfaceColor
        w.isReleasedWhenClosed = false
        w.delegate = self
        WindowPinHelper.attach(to: w, moduleId: moduleId)
        let barController = TitlebarLoadingController(trackWidth: 48, containerWidth: 56)
        w.addTitlebarAccessoryViewController(barController)
        self.loadingBarController = barController
        w.center()

        let root = TextExtFlippedView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        root.wantsLayer = true
        root.layer?.backgroundColor = Self.surfaceColor.cgColor
        w.contentView = root

        let shortcutLbl = NSTextField(labelWithString: "Shortcut")
        shortcutLbl.font = .systemFont(ofSize: 12, weight: .semibold)
        shortcutLbl.textColor = .labelColor
        shortcutLbl.frame = NSRect(x: 16, y: 18, width: 56, height: 18)
        root.addSubview(shortcutLbl)

        let scBtn = NSButton(frame: NSRect(x: 78, y: 14, width: 100, height: 24))
        scBtn.isBordered = false
        scBtn.bezelStyle = .regularSquare
        scBtn.setButtonType(.momentaryChange)
        scBtn.refusesFirstResponder = true
        scBtn.wantsLayer = true
        scBtn.layer?.cornerRadius = 0
        scBtn.layer?.borderWidth = 1
        scBtn.layer?.borderColor = NSColor.white.withAlphaComponent(0.32).cgColor
        scBtn.layer?.backgroundColor = Self.boxColor.cgColor
        scBtn.target = self
        scBtn.action = #selector(shortcutButtonClicked)
        scBtn.toolTip = "Click to record a global screenshot-to-text shortcut"
        root.addSubview(scBtn)
        self.shortcutButton = scBtn

        let rstBtn = NSButton(title: "Reset", target: self, action: #selector(resetShortcutClicked))
        rstBtn.bezelStyle = .rounded
        rstBtn.controlSize = .small
        rstBtn.frame = NSRect(x: 184, y: 15, width: 52, height: 22)
        rstBtn.toolTip = "Reset shortcut to Shift+Cmd+2"
        root.addSubview(rstBtn)
        self.resetButton = rstBtn

        let stLabel = NSTextField(labelWithString: statusMessage)
        stLabel.font = .systemFont(ofSize: 11)
        stLabel.textColor = .secondaryLabelColor
        stLabel.lineBreakMode = .byTruncatingTail
        stLabel.frame = NSRect(x: 16, y: 45, width: width - 32, height: 16)
        root.addSubview(stLabel)
        self.statusLabel = stLabel

        let capBtn = NSButton(title: "Capture region", target: self, action: #selector(captureClicked))
        capBtn.bezelStyle = .rounded
        capBtn.controlSize = .small
        capBtn.frame = NSRect(x: 16, y: 69, width: 108, height: 24)
        root.addSubview(capBtn)
        self.captureButton = capBtn

        let copyBtn = NSButton(title: "Copy text", target: self, action: #selector(copyPreviewClicked))
        copyBtn.bezelStyle = .rounded
        copyBtn.controlSize = .small
        copyBtn.frame = NSRect(x: 130, y: 69, width: 80, height: 24)
        root.addSubview(copyBtn)
        self.copyPreviewButton = copyBtn

        let previewBox = TextExtFlippedView(frame: NSRect(x: 16, y: 103, width: width - 32, height: 100))
        previewBox.wantsLayer = true
        previewBox.layer?.backgroundColor = Self.boxColor.cgColor
        previewBox.layer?.borderWidth = 1
        previewBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        root.addSubview(previewBox)

        let sv = NSScrollView(frame: previewBox.bounds.insetBy(dx: 1, dy: 1))
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        sv.scrollerStyle = .overlay
        sv.drawsBackground = true
        sv.backgroundColor = Self.boxColor
        sv.borderType = .noBorder

        let tv = NSTextView(frame: NSRect(origin: .zero, size: sv.bounds.size))
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsUndo = true
        tv.isRichText = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.insertionPointColor = .white
        tv.drawsBackground = true
        tv.backgroundColor = Self.boxColor
        tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        tv.textColor = NSColor(white: 0.90, alpha: 1)
        tv.textContainerInset = NSSize(width: 8, height: 7)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.textContainer?.widthTracksTextView = true
        tv.delegate = self
        sv.documentView = tv
        previewBox.addSubview(sv)
        self.previewTextView = tv

        let ph = NSTextField(labelWithString: "Extracted text appears here...")
        ph.font = .systemFont(ofSize: 11)
        ph.textColor = NSColor(white: 0.44, alpha: 1)
        ph.frame = NSRect(x: 11, y: 8, width: previewBox.bounds.width - 22, height: 16)
        previewBox.addSubview(ph)
        self.previewPlaceholder = ph

        let quitBtn = NSButton(title: "Quit module", target: self, action: #selector(quitModuleOnly))
        quitBtn.bezelStyle = .rounded
        quitBtn.controlSize = .small
        quitBtn.frame = NSRect(x: width - 108, y: 213, width: 92, height: 24)
        root.addSubview(quitBtn)
        self.quitButton = quitBtn

        self.window = w
        syncUI()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func syncUI() {
        guard window != nil else { return }

        if isRecordingShortcut {
            shortcutButton.attributedTitle = NSAttributedString(
                string: "Press shortcut...",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: NSColor.white
                ]
            )
            shortcutButton.layer?.borderColor = NSColor.white.withAlphaComponent(0.90).cgColor
        } else {
            shortcutButton.attributedTitle = NSAttributedString(
                string: currentShortcut.displayString,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold),
                    .foregroundColor: NSColor.white
                ]
            )
            shortcutButton.layer?.borderColor = NSColor.white.withAlphaComponent(0.32).cgColor
        }

        resetButton.isEnabled = (currentShortcut != .defaultShortcut) && !isCapturing
        captureButton.isEnabled = !isCapturing
        captureButton.title = isCapturing ? "Capturing..." : "Capture region"
        copyPreviewButton.isEnabled = !lastExtractedText.isEmpty

        statusLabel.stringValue = statusMessage
        statusLabel.textColor = statusIsError ? .systemOrange : .secondaryLabelColor

        if previewTextView.string != lastExtractedText {
            previewTextView.string = lastExtractedText
        }
        previewPlaceholder.isHidden = !lastExtractedText.isEmpty
    }

    func textDidChange(_ notification: Notification) {
        guard (notification.object as? NSTextView) === previewTextView else { return }
        lastExtractedText = previewTextView.string
        previewPlaceholder.isHidden = !lastExtractedText.isEmpty
        copyPreviewButton.isEnabled = !lastExtractedText.isEmpty
    }

    private func warmUpOCRInBackground() {
        DispatchQueue.global(qos: .userInitiated).async {
            TextExtOCR.warmUpIfNeeded()
        }
    }

    // MARK: - Shortcut Recording

    @objc private func shortcutButtonClicked() {
        if isRecordingShortcut {
            stopRecordingShortcut(restorePrevious: true)
            return
        }
        startRecordingShortcut()
    }

    private func startRecordingShortcut() {
        isRecordingShortcut = true
        unregisterHotKey()
        statusMessage = "Press combo + Cmd/Opt/Ctrl (Esc)"
        statusIsError = false
        syncUI()

        recordKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.isRecordingShortcut else { return event }
            self.handleRecordedKeyEvent(event)
            return nil
        }
        recordMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self, self.isRecordingShortcut else { return event }
            if let btn = self.shortcutButton,
               let win = btn.window,
               event.window === win {
                let pt = btn.convert(event.locationInWindow, from: nil)
                if btn.bounds.contains(pt) {
                    return event
                }
            }
            self.stopRecordingShortcut(restorePrevious: true)
            return event
        }
    }

    private func stopRecordingShortcut(restorePrevious: Bool) {
        if let mon = recordKeyMonitor {
            NSEvent.removeMonitor(mon)
            recordKeyMonitor = nil
        }
        if let mon = recordMouseMonitor {
            NSEvent.removeMonitor(mon)
            recordMouseMonitor = nil
        }
        guard isRecordingShortcut else { return }
        isRecordingShortcut = false
        if restorePrevious {
            _ = registerHotKey(currentShortcut)
            onWindowStateChanged?()
        }
        syncUI()
    }

    private func handleRecordedKeyEvent(_ event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape {
            stopRecordingShortcut(restorePrevious: true)
            return
        }

        let mods = carbonModifiers(from: event.modifierFlags)
        let candidate = TextExtShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: mods)

        if let err = TextExtLogic.validationError(for: candidate) {
            NSSound.beep()
            statusMessage = err
            statusIsError = true
            syncUI()
            return
        }

        if TextExtLogic.hasSystemSymbolicConflict(for: candidate) {
            NSSound.beep()
            statusMessage = "\(candidate.displayString) conflicts with a macOS shortcut"
            statusIsError = true
            syncUI()
            return
        }

        let previous = currentShortcut
        stopRecordingShortcut(restorePrevious: false)
        let regStatus = registerHotKey(candidate)
        if regStatus == noErr {
            currentShortcut = candidate
            TextExtLogic.saveShortcut(candidate)
            onWindowStateChanged?()
        } else {
            NSSound.beep()
            _ = registerHotKey(previous)
            currentShortcut = previous
            statusMessage = "\(candidate.displayString) is already in use"
            statusIsError = true
            onWindowStateChanged?()
        }
        syncUI()
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.command) { mask |= TextExtShortcut.cmdMask }
        if flags.contains(.shift) { mask |= TextExtShortcut.shiftMask }
        if flags.contains(.option) { mask |= TextExtShortcut.optionMask }
        if flags.contains(.control) { mask |= TextExtShortcut.controlMask }
        return mask
    }

    @objc private func resetShortcutClicked() {
        stopRecordingShortcut(restorePrevious: false)
        let def = TextExtShortcut.defaultShortcut
        if TextExtLogic.hasSystemSymbolicConflict(for: def) {
            NSSound.beep()
            _ = registerHotKey(currentShortcut)
            statusMessage = "\(def.displayString) conflicts with a macOS shortcut"
            statusIsError = true
            syncUI()
            return
        }
        let regStatus = registerHotKey(def)
        if regStatus == noErr {
            currentShortcut = def
            TextExtLogic.saveShortcut(def)
        } else {
            NSSound.beep()
            _ = registerHotKey(currentShortcut)
            statusMessage = "\(def.displayString) is already in use"
            statusIsError = true
        }
        onWindowStateChanged?()
        syncUI()
    }

    // MARK: - Capture & OCR

    @objc private func captureClicked() {
        triggerCapture()
    }

    func triggerCapture() {
        guard !isCapturing else { return }
        captureGeneration &+= 1
        let gen = captureGeneration
        isCapturing = true
        statusMessage = "Select a screen region..."
        statusIsError = false
        syncUI()

        let tempPath = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("pathp-textext-\(UUID().uuidString).png")
        let tempURL = URL(fileURLWithPath: tempPath)

        captureQueue.async { [weak self] in
            defer {
                try? FileManager.default.removeItem(at: tempURL)
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-i", "-x", tempPath]
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice

            do {
                try proc.run()
                proc.waitUntilExit()
            } catch {
                DispatchQueue.main.async {
                    guard let self = self, self.captureGeneration == gen else { return }
                    self.finishCapture(text: nil, status: "Failed to launch screencapture", isError: true)
                }
                return
            }

            guard proc.terminationStatus == 0,
                  FileManager.default.fileExists(atPath: tempPath) else {
                DispatchQueue.main.async {
                    guard let self = self, self.captureGeneration == gen else { return }
                    let idleMsg = self.isHotkeyRegistered
                        ? "Global shortcut active (\(self.currentShortcut.displayString))"
                        : "Capture cancelled"
                    self.finishCapture(text: nil, status: idleMsg, isError: false)
                }
                return
            }

            DispatchQueue.main.async {
                guard let self = self, self.captureGeneration == gen else { return }
                self.statusMessage = "Reading text..."
                self.statusIsError = false
                self.statusLabel?.stringValue = self.statusMessage
                self.statusLabel?.textColor = .secondaryLabelColor
                self.loadingBarController?.beginLoading()
            }

            guard let src = CGImageSourceCreateWithURL(tempURL as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                DispatchQueue.main.async {
                    self?.completeCapture(generation: gen, text: nil, status: "Unable to read captured image", isError: true)
                }
                return
            }

            do {
                let text = try TextExtOCR.recognizeText(in: cgImage)
                DispatchQueue.main.async {
                    if text.isEmpty {
                        self?.completeCapture(generation: gen, text: nil, status: "No text detected in selection", isError: false)
                    } else {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(text, forType: .string)
                        let lineCount = text.components(separatedBy: .newlines).count
                        let charCount = text.count
                        self?.completeCapture(
                            generation: gen,
                            text: text,
                            status: "Copied \(charCount) chars (\(lineCount) line\(lineCount == 1 ? "" : "s"))",
                            isError: false
                        )
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self?.completeCapture(generation: gen, text: nil, status: "OCR failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    private func completeCapture(generation gen: UInt64, text: String?, status: String, isError: Bool) {
        guard captureGeneration == gen else { return }
        let finish = { [weak self] in
            guard let self = self, self.captureGeneration == gen else { return }
            self.finishCapture(text: text, status: status, isError: isError)
        }
        if let bar = loadingBarController {
            bar.completeAndHide(completion: finish)
        } else {
            finish()
        }
    }

    private func finishCapture(text: String?, status: String, isError: Bool) {
        isCapturing = false
        if let text = text {
            lastExtractedText = text
        }
        statusMessage = status
        statusIsError = isError
        syncUI()
    }

    @objc private func copyPreviewClicked() {
        let text = previewTextView?.string ?? lastExtractedText
        lastExtractedText = text
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        statusMessage = "Copied \(text.count) chars to clipboard"
        statusIsError = false
        syncUI()
    }

    @objc private func quitModuleOnly() {
        captureGeneration &+= 1
        isCapturing = false
        loadingBarController?.cancelImmediate()
        stopRecordingShortcut(restorePrevious: false)
        unregisterHotKey()
        window?.orderOut(nil)
        onWindowStateChanged?()
    }
}
