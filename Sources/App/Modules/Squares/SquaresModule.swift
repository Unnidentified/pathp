import Cocoa

private final class SquaresFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class SquaresWindow: NSWindow {
    var onBeforeMouseDown: ((NSEvent) -> Bool)?
    var onEscapeKey: (() -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, let handler = onBeforeMouseDown, handler(event) {
            return
        }
        if event.type == .keyDown, event.keyCode == 53, let esc = onEscapeKey, esc() {
            return
        }
        super.sendEvent(event)
    }
}

private final class SquaresTileView: NSView {
    override var isFlipped: Bool { true }
    static let tileSize: CGFloat = 28

    let entryId: UUID
    private var slotIndex: Int
    private var isHovered = false
    private var flashGeneration = 0
    private var hoverArea: NSTrackingArea?

    private let numberLabel = NSTextField(labelWithString: "")

    var onTileClick: ((UUID) -> Void)?

    init(entry: SquaresEntry, slotNumber: Int) {
        self.entryId = entry.id
        self.slotIndex = slotNumber
        super.init(frame: NSRect(x: 0, y: 0, width: Self.tileSize, height: Self.tileSize))
        wantsLayer = true
        layer?.cornerRadius = 0
        layer?.backgroundColor = NSColor.white.cgColor
        layer?.masksToBounds = true

        numberLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        numberLabel.textColor = NSColor(srgbRed: 0x0b / 255.0, green: 0x0b / 255.0, blue: 0x0c / 255.0, alpha: 1)
        numberLabel.alignment = .center
        numberLabel.frame = NSRect(x: 1, y: 6, width: Self.tileSize - 2, height: 16)
        addSubview(numberLabel)

        update(entry: entry, slotNumber: slotNumber)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateTileFill()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateTileFill()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        onTileClick?(entryId)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool {
        onTileClick?(entryId)
        return true
    }

    func update(entry: SquaresEntry, slotNumber: Int) {
        self.slotIndex = slotNumber
        numberLabel.stringValue = "\(slotNumber)"
        numberLabel.font = .monospacedDigitSystemFont(ofSize: slotNumber >= 100 ? 9.5 : 11, weight: .bold)
        setAccessibilityLabel("Clipboard item \(slotNumber): \(entry.previewSnippet)")
        toolTip = entry.previewSnippet
    }

    func flashCopied() {
        flashGeneration += 1
        let gen = flashGeneration
        layer?.backgroundColor = NSColor(srgbRed: 0.78, green: 0.96, blue: 0.84, alpha: 1).cgColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            guard let self = self, self.flashGeneration == gen else { return }
            self.updateTileFill()
        }
    }

    private func updateTileFill() {
        if isHovered {
            layer?.backgroundColor = NSColor(white: 0.91, alpha: 1).cgColor
        } else {
            layer?.backgroundColor = NSColor.white.cgColor
        }
    }
}

private final class SquaresZoomOverlayView: NSView {
    override var isFlipped: Bool { true }

    let entryId: UUID
    private let targetSize: NSSize
    private var flashGeneration = 0

    private let heroNumberLabel = NSTextField(labelWithString: "")
    private let detailContainer: SquaresFlippedView
    private let slotLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let previewLabel = NSTextField(wrappingLabelWithString: "")
    private let copyButton = NSButton(title: "Copy", target: nil, action: nil)

    var onCopyClick: ((UUID) -> Void)?

    init(entry: SquaresEntry, slotNumber: Int, startFrame: NSRect, targetSize: NSSize) {
        self.entryId = entry.id
        self.targetSize = targetSize
        self.detailContainer = SquaresFlippedView(frame: NSRect(origin: .zero, size: targetSize))
        super.init(frame: startFrame)

        wantsLayer = true
        layer?.cornerRadius = 0
        layer?.backgroundColor = NSColor.white.cgColor
        layer?.masksToBounds = true

        heroNumberLabel.font = .monospacedDigitSystemFont(ofSize: slotNumber >= 100 ? 9.5 : 11, weight: .bold)
        heroNumberLabel.textColor = NSColor(srgbRed: 0x0b / 255.0, green: 0x0b / 255.0, blue: 0x0c / 255.0, alpha: 1)
        heroNumberLabel.alignment = .center
        heroNumberLabel.stringValue = "\(slotNumber)"
        heroNumberLabel.frame = NSRect(x: 1, y: max(0, (startFrame.height - 16) / 2), width: max(10, startFrame.width - 2), height: 16)
        heroNumberLabel.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        addSubview(heroNumberLabel)

        detailContainer.frame = NSRect(
            x: (startFrame.width - targetSize.width) / 2,
            y: (startFrame.height - targetSize.height) / 2,
            width: targetSize.width,
            height: targetSize.height
        )
        detailContainer.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        detailContainer.alphaValue = 0
        addSubview(detailContainer)

        slotLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        slotLabel.textColor = NSColor(srgbRed: 0x0b / 255.0, green: 0x0b / 255.0, blue: 0x0c / 255.0, alpha: 1)
        slotLabel.alignment = .left
        slotLabel.frame = NSRect(x: 10, y: 9, width: 46, height: 16)
        detailContainer.addSubview(slotLabel)

        timeLabel.font = .systemFont(ofSize: 10, weight: .medium)
        timeLabel.textColor = NSColor(srgbRed: 0x6e / 255.0, green: 0x6e / 255.0, blue: 0x73 / 255.0, alpha: 1)
        timeLabel.alignment = .right
        timeLabel.frame = NSRect(x: 58, y: 10, width: targetSize.width - 68, height: 14)
        detailContainer.addSubview(timeLabel)

        previewLabel.font = .systemFont(ofSize: 11, weight: .regular)
        previewLabel.textColor = NSColor(srgbRed: 0x11 / 255.0, green: 0x11 / 255.0, blue: 0x13 / 255.0, alpha: 1)
        previewLabel.usesSingleLineMode = false
        previewLabel.maximumNumberOfLines = 0
        previewLabel.lineBreakMode = .byWordWrapping
        (previewLabel.cell as? NSTextFieldCell)?.truncatesLastVisibleLine = true
        previewLabel.frame = NSRect(x: 10, y: 30, width: targetSize.width - 20, height: targetSize.height - 64)
        detailContainer.addSubview(previewLabel)

        copyButton.isBordered = false
        copyButton.wantsLayer = true
        copyButton.layer?.backgroundColor = NSColor(srgbRed: 0x0b / 255.0, green: 0x0b / 255.0, blue: 0x0c / 255.0, alpha: 1).cgColor
        copyButton.layer?.cornerRadius = 0
        copyButton.attributedTitle = NSAttributedString(
            string: "Copy",
            attributes: [
                .foregroundColor: NSColor.white,
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold)
            ]
        )
        copyButton.target = self
        copyButton.action = #selector(copyButtonPressed)
        copyButton.frame = NSRect(x: targetSize.width - 59, y: targetSize.height - 29, width: 49, height: 19)
        detailContainer.addSubview(copyButton)

        update(entry: entry, slotNumber: slotNumber)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func scrollWheel(with event: NSEvent) {
        // Absorb scroll wheel while zoomed so underlying grid stays aligned with unzoom target.
        _ = event
    }

    func update(entry: SquaresEntry, slotNumber: Int) {
        heroNumberLabel.stringValue = "\(slotNumber)"
        heroNumberLabel.font = .monospacedDigitSystemFont(ofSize: slotNumber >= 100 ? 9.5 : 11, weight: .bold)
        slotLabel.stringValue = "#\(slotNumber)"
        timeLabel.stringValue = Self.relativeTimeString(from: entry.copiedAt)
        previewLabel.stringValue = entry.previewSnippet
        copyButton.setAccessibilityLabel("Copy item \(slotNumber)")
    }

    func isCopyButtonHit(windowPoint: NSPoint) -> Bool {
        guard !copyButton.isHidden, copyButton.alphaValue > 0.05 else { return false }
        let pt = copyButton.convert(windowPoint, from: nil)
        return copyButton.bounds.contains(pt)
    }

    func setExpandedAppearance(expanded: Bool) {
        heroNumberLabel.alphaValue = expanded ? 0 : 1
        detailContainer.alphaValue = expanded ? 1 : 0
    }

    func fadeHeroNumber(alpha: CGFloat, duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            heroNumberLabel.animator().alphaValue = alpha
        }
    }

    func fadeDetails(alpha: CGFloat, duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            detailContainer.animator().alphaValue = alpha
        }
    }

    func flashCopied() {
        flashGeneration += 1
        let gen = flashGeneration
        layer?.backgroundColor = NSColor(srgbRed: 0.78, green: 0.96, blue: 0.84, alpha: 1).cgColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            guard let self = self, self.flashGeneration == gen else { return }
            self.layer?.backgroundColor = NSColor.white.cgColor
        }
    }

    @objc private func copyButtonPressed() {
        onCopyClick?(entryId)
    }

    private static func relativeTimeString(from date: Date) -> String {
        let elapsed = max(0, Int(Date().timeIntervalSince(date)))
        if elapsed < 60 { return "just now" }
        if elapsed < 3600 { return "\(elapsed / 60)m ago" }
        if elapsed < 86400 { return "\(elapsed / 3600)h ago" }
        return "\(elapsed / 86400)d ago"
    }
}

// Isolated squares module: minimal clipboard history with sunk square grid,
// zoom-to-fill expansion, configurable retention/copy settings, and 0600 persistence.
final class SquaresModule: NSObject, NSWindowDelegate, AppModule {
    let moduleId = "squares"
    let menuTitle = "squares"
    var onWindowStateChanged: (() -> Void)?

    private let store = SquaresStore()
    private var window: SquaresWindow?
    private var pollTimer: Timer?
    private var isPollingActive = false
    private var lastObservedChangeCount = NSPasteboard.general.changeCount
    private var ignoredSelfChangeCount: Int?

    private var headerStatusLabel: NSTextField!
    private var sunkContainer: NSView!
    private var scrollView: NSScrollView!
    private var documentView: SquaresFlippedView!
    private var emptyLabel: NSTextField!
    private var zoomedOverlay: SquaresZoomOverlayView?

    private var retentionPopup: NSPopUpButton!
    private var copyModePopup: NSPopUpButton!
    private var expandCheckbox: NSButton!
    private var clearButton: NSButton!
    private var pauseButton: NSButton!
    private var quitButton: NSButton!

    private var tilesById: [UUID: SquaresTileView] = [:]
    private var expandedEntryId: UUID?
    private var flashWorkItem: DispatchWorkItem?
    private var zoomGeneration = 0

    override init() {
        SquaresStore.migrateLegacyUserDefaults()
        super.init()
    }

    var isWindowVisible: Bool {
        window?.isVisible == true
    }

    var isModuleRunning: Bool {
        isPollingActive || isWindowVisible
    }

    func start() {
        store.load()
        lastObservedChangeCount = NSPasteboard.general.changeCount
        startPollingIfNeeded()
    }

    func enableModule() {
        store.load()
        lastObservedChangeCount = NSPasteboard.general.changeCount
        startPollingIfNeeded()
        onWindowStateChanged?()
    }

    func closeWindow() {
        unzoom(animated: false)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }
    func disableModule() {
        stopPolling()
        unzoom(animated: false)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        store.load()
        startPollingIfNeeded()
        pollPasteboardOnce()
        if let existing = window {
            WindowPinHelper.sync(window: existing, moduleId: moduleId)
            unzoom(animated: false)
            syncControls()
            rebuildTiles()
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
        stopPolling()
    }

    func windowWillClose(_ notification: Notification) {
        unzoom(animated: false)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    // MARK: - Pasteboard Polling

    private func startPollingIfNeeded() {
        guard !store.settings.isPaused else {
            stopPolling()
            return
        }
        guard pollTimer == nil else {
            isPollingActive = true
            return
        }
        isPollingActive = true
        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.pollPasteboardTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        isPollingActive = false
    }

    private func pollPasteboardTick() {
        let pruned = store.pruneExpired()
        let captured = pollPasteboardOnce()
        if pruned || captured {
            if let expId = expandedEntryId {
                if let idx = store.entries.firstIndex(where: { $0.id == expId }) {
                    zoomedOverlay?.update(entry: store.entries[idx], slotNumber: idx + 1)
                } else {
                    unzoom(animated: false)
                }
            }
            if isWindowVisible {
                syncControls()
                rebuildTiles()
            }
        }
    }

    @discardableResult
    private func pollPasteboardOnce() -> Bool {
        guard !store.settings.isPaused else { return false }
        let pb = NSPasteboard.general
        let cc = pb.changeCount
        guard cc != lastObservedChangeCount else { return false }
        lastObservedChangeCount = cc

        if let selfCC = ignoredSelfChangeCount, cc == selfCC {
            ignoredSelfChangeCount = nil
            return false
        }
        ignoredSelfChangeCount = nil

        let types = (pb.types ?? []).map { $0.rawValue }
        guard !SquaresStore.shouldIgnorePasteboard(types: types) else {
            return false
        }
        guard let text = pb.string(forType: .string) else {
            return false
        }
        return store.recordCopy(text)
    }

    // MARK: - Window & UI

    private static let innerSize: CGFloat = 188
    private static let marginX: CGFloat = 16
    private static let windowWidth: CGFloat = innerSize + 2 + marginX * 2 // 222
    private static let windowHeight: CGFloat = 342

    private func buildWindow() {
        let width = Self.windowWidth
        let height = Self.windowHeight
        let sunkSize = Self.innerSize + 2 // 190
        let x = Self.marginX
        let usableWidth = width - x * 2 // 190

        let w = SquaresWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = "squares"
        w.appearance = NSAppearance(named: .darkAqua)
        w.delegate = self
        w.isReleasedWhenClosed = false
        WindowPinHelper.attach(to: w, moduleId: moduleId)
        w.center()

        w.onBeforeMouseDown = { [weak self] event in
            self?.handleWindowMouseDown(event) ?? false
        }
        w.onEscapeKey = { [weak self] in
            guard let self = self, self.expandedEntryId != nil else { return false }
            self.unzoom(animated: true)
            return true
        }

        let cv = SquaresFlippedView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        w.contentView = cv

        let status = NSTextField(labelWithString: "")
        status.font = .systemFont(ofSize: 11, weight: .medium)
        status.textColor = .secondaryLabelColor
        status.frame = NSRect(x: x, y: 10, width: usableWidth, height: 15)
        cv.addSubview(status)
        self.headerStatusLabel = status

        // Sunk square scrollable container (#0b0b0c)
        let sunk = NSView(frame: NSRect(x: x, y: 29, width: sunkSize, height: sunkSize))
        sunk.wantsLayer = true
        sunk.layer?.backgroundColor = NSColor(srgbRed: 0x0b / 255.0, green: 0x0b / 255.0, blue: 0x0c / 255.0, alpha: 1).cgColor
        sunk.layer?.cornerRadius = 0
        sunk.layer?.borderWidth = 1
        sunk.layer?.borderColor = NSColor(white: 1.0, alpha: 0.11).cgColor
        sunk.layer?.masksToBounds = true
        cv.addSubview(sunk)
        self.sunkContainer = sunk

        let topShadow = NSView(frame: NSRect(x: 1, y: 1, width: Self.innerSize, height: 1))
        topShadow.wantsLayer = true
        topShadow.layer?.backgroundColor = NSColor(white: 0.0, alpha: 0.7).cgColor
        sunk.addSubview(topShadow)

        let sv = NSScrollView(frame: NSRect(x: 1, y: 1, width: Self.innerSize, height: Self.innerSize))
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        sv.scrollerStyle = .overlay
        sv.scrollerKnobStyle = .light
        sv.drawsBackground = false
        sv.borderType = .noBorder

        let doc = SquaresFlippedView(frame: NSRect(x: 0, y: 0, width: Self.innerSize, height: Self.innerSize))
        sv.documentView = doc
        sunk.addSubview(sv)
        self.scrollView = sv
        self.documentView = doc

        let empty = NSTextField(labelWithString: "Copy text anywhere")
        empty.font = .systemFont(ofSize: 11)
        empty.textColor = NSColor(white: 0.36, alpha: 1)
        empty.alignment = .center
        empty.frame = NSRect(x: 12, y: 85, width: usableWidth - 24, height: 18)
        sunk.addSubview(empty)
        self.emptyLabel = empty

        // Settings rows
        let labelW: CGFloat = 34
        let controlX = x + labelW + 4
        let controlW = usableWidth - labelW - 4 // 152

        let keepLabel = NSTextField(labelWithString: "Keep")
        keepLabel.font = .systemFont(ofSize: 11)
        keepLabel.textColor = .secondaryLabelColor
        keepLabel.frame = NSRect(x: x, y: 232, width: labelW, height: 15)
        cv.addSubview(keepLabel)

        let retPop = NSPopUpButton(frame: NSRect(x: controlX, y: 229, width: controlW, height: 20), pullsDown: false)
        retPop.controlSize = .small
        retPop.font = .systemFont(ofSize: 11)
        for item in SquaresRetention.allCases {
            retPop.addItem(withTitle: item.label)
            retPop.lastItem?.representedObject = item.rawValue
        }
        retPop.target = self
        retPop.action = #selector(retentionChanged(_:))
        cv.addSubview(retPop)
        self.retentionPopup = retPop

        let copyLabel = NSTextField(labelWithString: "Click")
        copyLabel.font = .systemFont(ofSize: 11)
        copyLabel.textColor = .secondaryLabelColor
        copyLabel.frame = NSRect(x: x, y: 258, width: labelW, height: 15)
        cv.addSubview(copyLabel)

        let copyPop = NSPopUpButton(frame: NSRect(x: controlX, y: 255, width: controlW, height: 20), pullsDown: false)
        copyPop.controlSize = .small
        copyPop.font = .systemFont(ofSize: 11)
        copyPop.addItem(withTitle: "Copy directly")
        copyPop.lastItem?.representedObject = SquaresCopyMode.onFirstClick.rawValue
        copyPop.addItem(withTitle: "Copy button only")
        copyPop.lastItem?.representedObject = SquaresCopyMode.expandedButtonOnly.rawValue
        copyPop.target = self
        copyPop.action = #selector(copyModeChanged(_:))
        cv.addSubview(copyPop)
        self.copyModePopup = copyPop

        let expCheck = NSButton(checkboxWithTitle: "Expand square on click", target: self, action: #selector(expandToggled(_:)))
        expCheck.controlSize = .small
        expCheck.font = .systemFont(ofSize: 11)
        expCheck.frame = NSRect(x: x, y: 282, width: usableWidth, height: 18)
        cv.addSubview(expCheck)
        self.expandCheckbox = expCheck

        // Bottom controls
        let clearBtn = NSButton(title: "Clear", target: self, action: #selector(clearClicked))
        clearBtn.bezelStyle = .rounded
        clearBtn.controlSize = .small
        clearBtn.font = .systemFont(ofSize: 11)
        clearBtn.frame = NSRect(x: x, y: 308, width: 48, height: 22)
        cv.addSubview(clearBtn)
        self.clearButton = clearBtn

        let pauseBtn = NSButton(title: "Pause", target: self, action: #selector(pauseToggled))
        pauseBtn.bezelStyle = .rounded
        pauseBtn.controlSize = .small
        pauseBtn.font = .systemFont(ofSize: 11)
        pauseBtn.frame = NSRect(x: x + 52, y: 308, width: 58, height: 22)
        cv.addSubview(pauseBtn)
        self.pauseButton = pauseBtn

        let quitBtn = NSButton(title: "Quit module", target: self, action: #selector(quitModuleOnly))
        quitBtn.bezelStyle = .rounded
        quitBtn.controlSize = .small
        quitBtn.font = .systemFont(ofSize: 11)
        quitBtn.frame = NSRect(x: x + usableWidth - 76, y: 308, width: 76, height: 22)
        cv.addSubview(quitBtn)
        self.quitButton = quitBtn

        self.window = w
        syncControls()
        rebuildTiles()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func handleWindowMouseDown(_ event: NSEvent) -> Bool {
        guard expandedEntryId != nil, let w = window, let cv = w.contentView else {
            return false
        }
        let ptInWindow = event.locationInWindow
        let ptInCV = cv.convert(ptInWindow, from: nil)
        // Allow titlebar controls (close, minimize, pin, window drag) to work normally.
        guard cv.bounds.contains(ptInCV) else {
            return false
        }
        // Allow clicking Copy button inside the zoomed card to trigger copy.
        if let overlay = zoomedOverlay, overlay.isCopyButtonHit(windowPoint: ptInWindow) {
            return false
        }
        // Allow bottom controls to still perform their actions (unzooming first if needed).
        let bottomControls: [NSView?] = [clearButton, pauseButton, quitButton, retentionPopup, copyModePopup, expandCheckbox]
        for control in bottomControls {
            if let control = control {
                let ptInCtrl = control.convert(ptInWindow, from: nil)
                if control.bounds.contains(ptInCtrl) {
                    if control !== clearButton && control !== quitButton {
                        unzoom(animated: true)
                    }
                    return false
                }
            }
        }
        // Clicking anywhere else in the window unzooms cleanly.
        unzoom(animated: true)
        return true
    }

    private func syncControls() {
        guard window != nil else { return }
        let s = store.settings
        if let idx = SquaresRetention.allCases.firstIndex(of: s.retention) {
            retentionPopup.selectItem(at: idx)
        }
        expandCheckbox.state = s.expandOnClick ? .on : .off
        copyModePopup.isEnabled = s.expandOnClick
        let effectiveCopyIdx = (s.copyMode == .expandedButtonOnly && s.expandOnClick) ? 1 : 0
        copyModePopup.selectItem(at: effectiveCopyIdx)
        pauseButton.title = s.isPaused ? "Resume" : "Pause"
        clearButton.isEnabled = !store.entries.isEmpty
        emptyLabel.isHidden = !store.entries.isEmpty
        if flashWorkItem == nil {
            updateDefaultHeaderStatus()
        }
    }

    private func updateDefaultHeaderStatus() {
        guard headerStatusLabel != nil else { return }
        headerStatusLabel.textColor = .secondaryLabelColor
        if store.settings.isPaused {
            let n = store.entries.count
            headerStatusLabel.stringValue = n == 0 ? "Paused" : "Paused  (\(n) \(n == 1 ? "item" : "items"))"
        } else if store.entries.isEmpty {
            headerStatusLabel.stringValue = "Empty"
        } else {
            let n = store.entries.count
            headerStatusLabel.stringValue = "\(n) \(n == 1 ? "item" : "items")"
        }
    }

    private func showCopyFlash(slotNumber: Int) {
        flashWorkItem?.cancel()
        headerStatusLabel.stringValue = "Copied #\(slotNumber)"
        headerStatusLabel.textColor = .white
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.flashWorkItem = nil
            self.updateDefaultHeaderStatus()
        }
        flashWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: item)
    }

    private func rebuildTiles() {
        guard documentView != nil else { return }
        let currentIds = Set(store.entries.map { $0.id })
        for (id, view) in tilesById where !currentIds.contains(id) {
            view.removeFromSuperview()
            tilesById.removeValue(forKey: id)
        }

        for (index, entry) in store.entries.enumerated() {
            let slot = index + 1
            if let existing = tilesById[entry.id] {
                existing.update(entry: entry, slotNumber: slot)
                existing.alphaValue = (entry.id == expandedEntryId) ? 0 : 1
            } else {
                let tile = SquaresTileView(entry: entry, slotNumber: slot)
                tile.onTileClick = { [weak self] id in
                    self?.handleTileClick(entryId: id)
                }
                documentView.addSubview(tile)
                tilesById[entry.id] = tile
                tile.alphaValue = (entry.id == expandedEntryId) ? 0 : 1
            }
        }

        layoutTiles()
    }

    private func layoutTiles() {
        guard documentView != nil else { return }
        let pad: CGFloat = 10
        let tileSize = SquaresTileView.tileSize
        let gap: CGFloat = 7
        let cols = 5

        var col = 0
        var y: CGFloat = pad
        for entry in store.entries {
            guard let tile = tilesById[entry.id] else { continue }
            let x = pad + CGFloat(col) * (tileSize + gap)
            tile.frame = NSRect(x: x, y: y, width: tileSize, height: tileSize)
            col += 1
            if col >= cols {
                col = 0
                y += tileSize + gap
            }
        }

        let usedHeight = col > 0 ? (y + tileSize + pad) : max(pad, y + 3)
        let docHeight = max(Self.innerSize, usedHeight)
        documentView.frame = NSRect(x: 0, y: 0, width: Self.innerSize, height: docHeight)
    }

    private func handleTileClick(entryId: UUID) {
        if !store.settings.expandOnClick {
            copyEntry(entryId: entryId)
            return
        }
        if expandedEntryId == entryId {
            unzoom(animated: true)
            return
        }
        if store.settings.copyMode == .onFirstClick {
            copyEntry(entryId: entryId)
        }
        zoomToTile(entryId: entryId, animated: true)
    }

    private func zoomToTile(entryId: UUID, animated: Bool) {
        guard sunkContainer != nil,
              let index = store.entries.firstIndex(where: { $0.id == entryId }),
              let tile = tilesById[entryId] else {
            return
        }

        // Reset any previous zoomed overlay cleanly before starting the new zoom.
        if let prevId = expandedEntryId {
            tilesById[prevId]?.alphaValue = 1
        }
        zoomedOverlay?.removeFromSuperview()
        zoomedOverlay = nil

        scrollView.contentView.scrollToVisible(tile.frame.insetBy(dx: 0, dy: -6))
        let startFrame = sunkContainer.convert(tile.bounds, from: tile)
        let targetFrame = scrollView.frame

        let overlay = SquaresZoomOverlayView(
            entry: store.entries[index],
            slotNumber: index + 1,
            startFrame: startFrame,
            targetSize: targetFrame.size
        )
        overlay.onCopyClick = { [weak self] id in
            self?.copyEntry(entryId: id)
        }
        sunkContainer.addSubview(overlay)
        self.zoomedOverlay = overlay
        self.expandedEntryId = entryId
        tile.alphaValue = 0

        zoomGeneration += 1
        let gen = zoomGeneration
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !animated || reduceMotion {
            overlay.frame = targetFrame
            overlay.setExpandedAppearance(expanded: true)
            return
        }

        sunkContainer.layoutSubtreeIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self = self,
                  self.zoomGeneration == gen,
                  self.zoomedOverlay === overlay else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                ctx.allowsImplicitAnimation = true
                overlay.animator().frame = targetFrame
            }
            overlay.fadeHeroNumber(alpha: 0, duration: 0.07)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self = self,
                      self.zoomGeneration == gen,
                      self.zoomedOverlay === overlay else { return }
                overlay.fadeDetails(alpha: 1, duration: 0.14)
            }
        }
    }

    private func unzoom(animated: Bool) {
        guard let expId = expandedEntryId, let overlay = zoomedOverlay else {
            expandedEntryId = nil
            zoomedOverlay?.removeFromSuperview()
            zoomedOverlay = nil
            return
        }

        expandedEntryId = nil
        zoomGeneration += 1
        let gen = zoomGeneration
        let tile = tilesById[expId]
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if !animated || reduceMotion {
            tile?.alphaValue = 1
            overlay.removeFromSuperview()
            zoomedOverlay = nil
            return
        }

        let endFrame = tile.map { sunkContainer.convert($0.bounds, from: $0) } ?? overlay.frame
        overlay.fadeDetails(alpha: 0, duration: 0.07)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self = self, self.zoomGeneration == gen else { return }
            overlay.fadeHeroNumber(alpha: 1, duration: 0.10)
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            ctx.allowsImplicitAnimation = true
            if tile != nil {
                overlay.animator().frame = endFrame
            } else {
                overlay.animator().alphaValue = 0
            }
        } completionHandler: { [weak self] in
            guard let self = self, self.zoomGeneration == gen else { return }
            tile?.alphaValue = 1
            overlay.removeFromSuperview()
            if self.zoomedOverlay === overlay {
                self.zoomedOverlay = nil
            }
        }
    }

    private func copyEntry(entryId: UUID) {
        guard let index = store.entries.firstIndex(where: { $0.id == entryId }) else { return }
        let entry = store.entries[index]
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(entry.text, forType: .string)
        let cc = pb.changeCount
        ignoredSelfChangeCount = cc
        lastObservedChangeCount = cc

        tilesById[entryId]?.flashCopied()
        if let overlay = zoomedOverlay, overlay.entryId == entryId {
            overlay.flashCopied()
        }
        showCopyFlash(slotNumber: index + 1)
    }

    // MARK: - Actions

    @objc private func retentionChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let retention = SquaresRetention(rawValue: raw) else { return }
        store.setRetention(retention)
        if let expId = expandedEntryId, !store.entries.contains(where: { $0.id == expId }) {
            unzoom(animated: false)
        }
        syncControls()
        rebuildTiles()
    }

    @objc private func copyModeChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let mode = SquaresCopyMode(rawValue: raw) else { return }
        store.setCopyMode(mode)
        syncControls()
    }

    @objc private func expandToggled(_ sender: NSButton) {
        let on = sender.state == .on
        store.setExpandOnClick(on)
        if !on {
            unzoom(animated: true)
        }
        syncControls()
    }

    @objc private func clearClicked() {
        unzoom(animated: false)
        store.clear()
        syncControls()
        rebuildTiles()
    }

    @objc private func pauseToggled() {
        let nextPaused = !store.settings.isPaused
        store.setPaused(nextPaused)
        if nextPaused {
            stopPolling()
        } else {
            lastObservedChangeCount = NSPasteboard.general.changeCount
            startPollingIfNeeded()
        }
        syncControls()
        onWindowStateChanged?()
    }

    @objc private func quitModuleOnly() {
        stopPolling()
        unzoom(animated: false)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }
}
