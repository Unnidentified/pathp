import Cocoa

private final class PaperFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class PaperTileView: NSView {
    override var isFlipped: Bool { true }
    let entryId: UUID
    private var slotIndex: Int
    private var isExpanded = false
    private var isHovered = false
    private var flashGeneration = 0
    private var hoverArea: NSTrackingArea?

    private let numberLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let previewLabel = NSTextField(wrappingLabelWithString: "")
    private let copyButton = NSButton(title: "Copy", target: nil, action: nil)

    var onTileClick: ((UUID) -> Void)?
    var onCopyClick: ((UUID) -> Void)?

    init(entry: PaperEntry, slotNumber: Int) {
        self.entryId = entry.id
        self.slotIndex = slotNumber
        super.init(frame: NSRect(x: 0, y: 0, width: 44, height: 44))
        wantsLayer = true
        layer?.cornerRadius = 0
        layer?.backgroundColor = NSColor.white.cgColor
        layer?.masksToBounds = true

        numberLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .bold)
        numberLabel.textColor = NSColor(srgbRed: 0x0b / 255.0, green: 0x0b / 255.0, blue: 0x0c / 255.0, alpha: 1)
        numberLabel.alignment = .center
        addSubview(numberLabel)

        timeLabel.font = .systemFont(ofSize: 10, weight: .medium)
        timeLabel.textColor = NSColor(srgbRed: 0x6e / 255.0, green: 0x6e / 255.0, blue: 0x73 / 255.0, alpha: 1)
        timeLabel.alignment = .right
        timeLabel.alphaValue = 0
        timeLabel.isHidden = true
        addSubview(timeLabel)

        previewLabel.font = .systemFont(ofSize: 11, weight: .regular)
        previewLabel.textColor = NSColor(srgbRed: 0x11 / 255.0, green: 0x11 / 255.0, blue: 0x13 / 255.0, alpha: 1)
        previewLabel.usesSingleLineMode = false
        previewLabel.maximumNumberOfLines = 2
        previewLabel.lineBreakMode = .byWordWrapping
        (previewLabel.cell as? NSTextFieldCell)?.truncatesLastVisibleLine = true
        previewLabel.alphaValue = 0
        previewLabel.isHidden = true
        addSubview(previewLabel)

        copyButton.isBordered = false
        copyButton.wantsLayer = true
        copyButton.layer?.backgroundColor = NSColor(srgbRed: 0x0b / 255.0, green: 0x0b / 255.0, blue: 0x0c / 255.0, alpha: 1).cgColor
        copyButton.layer?.cornerRadius = 0
        copyButton.font = .systemFont(ofSize: 10, weight: .semibold)
        copyButton.attributedTitle = NSAttributedString(
            string: "Copy",
            attributes: [
                .foregroundColor: NSColor.white,
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold)
            ]
        )
        copyButton.target = self
        copyButton.action = #selector(copyButtonPressed)
        copyButton.alphaValue = 0
        copyButton.isHidden = true
        copyButton.setAccessibilityLabel("Copy item \(slotNumber)")
        addSubview(copyButton)

        update(entry: entry, slotNumber: slotNumber, expanded: false, animateDetails: false)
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
        let pt = convert(event.locationInWindow, from: nil)
        if !copyButton.isHidden && copyButton.alphaValue > 0.05 && copyButton.frame.contains(pt) {
            copyButtonPressed()
            return
        }
        onTileClick?(entryId)
    }

    @objc private func copyButtonPressed() {
        onCopyClick?(entryId)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool {
        onTileClick?(entryId)
        return true
    }
    override func accessibilityChildren() -> [Any]? {
        isExpanded ? [copyButton] : nil
    }

    func update(entry: PaperEntry, slotNumber: Int, expanded: Bool, animateDetails: Bool) {
        self.slotIndex = slotNumber
        let wasExpanded = self.isExpanded
        self.isExpanded = expanded

        numberLabel.stringValue = "\(slotNumber)"
        numberLabel.font = .monospacedDigitSystemFont(ofSize: slotNumber >= 100 ? 11 : 14, weight: .bold)
        timeLabel.stringValue = Self.relativeTimeString(from: entry.copiedAt)
        previewLabel.stringValue = entry.previewSnippet
        copyButton.setAccessibilityLabel("Copy item \(slotNumber)")
        setAccessibilityLabel("Clipboard item \(slotNumber): \(entry.previewSnippet)")
        toolTip = expanded ? nil : entry.previewSnippet

        if expanded {
            numberLabel.alignment = .left
            numberLabel.frame = NSRect(x: 9, y: 6, width: 42, height: 18)
            timeLabel.frame = NSRect(x: 130, y: 7, width: 110, height: 15)
            previewLabel.frame = NSRect(x: 9, y: 24, width: 232, height: 28)
            copyButton.frame = NSRect(x: 192, y: 53, width: 49, height: 19)
        } else {
            numberLabel.alignment = .center
            numberLabel.frame = NSRect(x: 2, y: 12, width: 40, height: 20)
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if expanded && !wasExpanded {
            timeLabel.isHidden = false
            previewLabel.isHidden = false
            copyButton.isHidden = false
            if animateDetails && !reduceMotion {
                timeLabel.alphaValue = 0
                previewLabel.alphaValue = 0
                copyButton.alphaValue = 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self = self, self.isExpanded else { return }
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.12
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        self.timeLabel.animator().alphaValue = 1
                        self.previewLabel.animator().alphaValue = 1
                        self.copyButton.animator().alphaValue = 1
                    }
                }
            } else {
                timeLabel.alphaValue = 1
                previewLabel.alphaValue = 1
                copyButton.alphaValue = 1
            }
        } else if !expanded && wasExpanded {
            if animateDetails && !reduceMotion {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.055
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.timeLabel.animator().alphaValue = 0
                    self.previewLabel.animator().alphaValue = 0
                    self.copyButton.animator().alphaValue = 0
                } completionHandler: { [weak self] in
                    guard let self = self, !self.isExpanded else { return }
                    self.timeLabel.isHidden = true
                    self.previewLabel.isHidden = true
                    self.copyButton.isHidden = true
                }
            } else {
                timeLabel.alphaValue = 0
                previewLabel.alphaValue = 0
                copyButton.alphaValue = 0
                timeLabel.isHidden = true
                previewLabel.isHidden = true
                copyButton.isHidden = true
            }
        } else if expanded {
            timeLabel.isHidden = false
            previewLabel.isHidden = false
            copyButton.isHidden = false
            timeLabel.alphaValue = 1
            previewLabel.alphaValue = 1
            copyButton.alphaValue = 1
        }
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

    private static func relativeTimeString(from date: Date) -> String {
        let elapsed = max(0, Int(Date().timeIntervalSince(date)))
        if elapsed < 60 { return "just now" }
        if elapsed < 3600 { return "\(elapsed / 60)m ago" }
        if elapsed < 86400 { return "\(elapsed / 3600)h ago" }
        return "\(elapsed / 86400)d ago"
    }
}

// Isolated paper module: minimal clipboard history with sunk square grid,
// inline expansion, configurable retention/copy settings, and 0600 persistence.
final class PaperModule: NSObject, NSWindowDelegate, AppModule {
    let moduleId = "paper"
    let menuTitle = "paper"
    var onWindowStateChanged: (() -> Void)?

    private let store = PaperStore()
    private var window: NSWindow?
    private var pollTimer: Timer?
    private var isPollingActive = false
    private var lastObservedChangeCount = NSPasteboard.general.changeCount
    private var ignoredSelfChangeCount: Int?

    private var headerStatusLabel: NSTextField!
    private var sunkContainer: NSView!
    private var scrollView: NSScrollView!
    private var documentView: PaperFlippedView!
    private var emptyLabel: NSTextField!

    private var retentionPopup: NSPopUpButton!
    private var copyModeControl: NSSegmentedControl!
    private var expandCheckbox: NSButton!
    private var clearButton: NSButton!
    private var pauseButton: NSButton!
    private var quitButton: NSButton!

    private var tilesById: [UUID: PaperTileView] = [:]
    private var expandedEntryId: UUID?
    private var flashWorkItem: DispatchWorkItem?
    private var layoutGeneration = 0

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

    func disableModule() {
        stopPolling()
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
            syncControls()
            rebuildTiles(animated: false)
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
        expandedEntryId = nil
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
            if let expId = expandedEntryId, !store.entries.contains(where: { $0.id == expId }) {
                expandedEntryId = nil
            }
            if isWindowVisible {
                syncControls()
                rebuildTiles(animated: true)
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
        guard !PaperStore.shouldIgnorePasteboard(types: types) else {
            return false
        }
        guard let text = pb.string(forType: .string) else {
            return false
        }
        return store.recordCopy(text)
    }

    // MARK: - Window & UI

    private func buildWindow() {
        let width: CGFloat = 312
        let height: CGFloat = 446

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = "paper"
        w.appearance = NSAppearance(named: .darkAqua)
        w.delegate = self
        w.isReleasedWhenClosed = false
        WindowPinHelper.attach(to: w, moduleId: moduleId)
        w.center()

        let cv = PaperFlippedView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        w.contentView = cv

        let status = NSTextField(labelWithString: "")
        status.font = .systemFont(ofSize: 11, weight: .medium)
        status.textColor = .secondaryLabelColor
        status.frame = NSRect(x: 20, y: 14, width: 272, height: 16)
        cv.addSubview(status)
        self.headerStatusLabel = status

        // Sunk square scrollable container (#0b0b0c)
        let sunk = NSView(frame: NSRect(x: 20, y: 36, width: 272, height: 272))
        sunk.wantsLayer = true
        sunk.layer?.backgroundColor = NSColor(srgbRed: 0x0b / 255.0, green: 0x0b / 255.0, blue: 0x0c / 255.0, alpha: 1).cgColor
        sunk.layer?.cornerRadius = 0
        sunk.layer?.borderWidth = 1
        sunk.layer?.borderColor = NSColor(white: 1.0, alpha: 0.11).cgColor
        sunk.layer?.masksToBounds = true
        cv.addSubview(sunk)
        self.sunkContainer = sunk

        let topShadow = NSView(frame: NSRect(x: 1, y: 1, width: 270, height: 1))
        topShadow.wantsLayer = true
        topShadow.layer?.backgroundColor = NSColor(white: 0.0, alpha: 0.7).cgColor
        sunk.addSubview(topShadow)

        let sv = NSScrollView(frame: NSRect(x: 1, y: 1, width: 270, height: 270))
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        sv.scrollerStyle = .overlay
        sv.scrollerKnobStyle = .light
        sv.drawsBackground = false
        sv.borderType = .noBorder

        let doc = PaperFlippedView(frame: NSRect(x: 0, y: 0, width: 270, height: 270))
        sv.documentView = doc
        sunk.addSubview(sv)
        self.scrollView = sv
        self.documentView = doc

        let empty = NSTextField(labelWithString: "Copy text anywhere")
        empty.font = .systemFont(ofSize: 11)
        empty.textColor = NSColor(white: 0.36, alpha: 1)
        empty.alignment = .center
        empty.frame = NSRect(x: 20, y: 126, width: 232, height: 18)
        sunk.addSubview(empty)
        self.emptyLabel = empty

        // Settings rows
        let keepLabel = NSTextField(labelWithString: "Keep")
        keepLabel.font = .systemFont(ofSize: 11)
        keepLabel.textColor = .secondaryLabelColor
        keepLabel.frame = NSRect(x: 20, y: 322, width: 42, height: 16)
        cv.addSubview(keepLabel)

        let retPop = NSPopUpButton(frame: NSRect(x: 68, y: 318, width: 224, height: 22), pullsDown: false)
        retPop.controlSize = .small
        retPop.font = .systemFont(ofSize: 11)
        for item in PaperRetention.allCases {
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
        copyLabel.frame = NSRect(x: 20, y: 350, width: 42, height: 16)
        cv.addSubview(copyLabel)

        let copySeg = NSSegmentedControl(
            labels: ["Copy directly", "Copy button only"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(copyModeChanged(_:))
        )
        copySeg.controlSize = .small
        copySeg.font = .systemFont(ofSize: 11)
        copySeg.frame = NSRect(x: 68, y: 347, width: 224, height: 22)
        cv.addSubview(copySeg)
        self.copyModeControl = copySeg

        let expCheck = NSButton(checkboxWithTitle: "Expand square on click", target: self, action: #selector(expandToggled(_:)))
        expCheck.controlSize = .small
        expCheck.font = .systemFont(ofSize: 11)
        expCheck.frame = NSRect(x: 20, y: 377, width: 272, height: 18)
        cv.addSubview(expCheck)
        self.expandCheckbox = expCheck

        // Bottom controls
        let clearBtn = NSButton(title: "Clear", target: self, action: #selector(clearClicked))
        clearBtn.bezelStyle = .rounded
        clearBtn.controlSize = .small
        clearBtn.frame = NSRect(x: 20, y: 406, width: 62, height: 24)
        cv.addSubview(clearBtn)
        self.clearButton = clearBtn

        let pauseBtn = NSButton(title: "Pause", target: self, action: #selector(pauseToggled))
        pauseBtn.bezelStyle = .rounded
        pauseBtn.controlSize = .small
        pauseBtn.frame = NSRect(x: 88, y: 406, width: 74, height: 24)
        cv.addSubview(pauseBtn)
        self.pauseButton = pauseBtn

        let quitBtn = NSButton(title: "Quit module", target: self, action: #selector(quitModuleOnly))
        quitBtn.bezelStyle = .rounded
        quitBtn.controlSize = .small
        quitBtn.frame = NSRect(x: 202, y: 406, width: 90, height: 24)
        cv.addSubview(quitBtn)
        self.quitButton = quitBtn

        self.window = w
        syncControls()
        rebuildTiles(animated: false)
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func syncControls() {
        guard window != nil else { return }
        let s = store.settings
        if let idx = PaperRetention.allCases.firstIndex(of: s.retention) {
            retentionPopup.selectItem(at: idx)
        }
        expandCheckbox.state = s.expandOnClick ? .on : .off
        copyModeControl.setEnabled(s.expandOnClick, forSegment: 1)
        copyModeControl.selectedSegment = (s.copyMode == .expandedButtonOnly && s.expandOnClick) ? 1 : 0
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

    private func rebuildTiles(animated: Bool) {
        guard documentView != nil else { return }
        let currentIds = Set(store.entries.map { $0.id })
        for (id, view) in tilesById where !currentIds.contains(id) {
            view.removeFromSuperview()
            tilesById.removeValue(forKey: id)
        }

        for (index, entry) in store.entries.enumerated() {
            let slot = index + 1
            let expanded = store.settings.expandOnClick && (entry.id == expandedEntryId)
            if let existing = tilesById[entry.id] {
                existing.update(entry: entry, slotNumber: slot, expanded: expanded, animateDetails: animated)
            } else {
                let tile = PaperTileView(entry: entry, slotNumber: slot)
                tile.onTileClick = { [weak self] id in
                    self?.handleTileClick(entryId: id)
                }
                tile.onCopyClick = { [weak self] id in
                    self?.copyEntry(entryId: id)
                }
                documentView.addSubview(tile)
                tilesById[entry.id] = tile
                tile.update(entry: entry, slotNumber: slot, expanded: expanded, animateDetails: false)
            }
        }

        layoutTiles(animated: animated)
    }

    private func layoutTiles(animated: Bool) {
        guard documentView != nil else { return }
        let pad: CGFloat = 10
        let tileSize: CGFloat = 44
        let gap: CGFloat = 8
        let cols = 5
        let fullWidth: CGFloat = 250
        let expandedHeight: CGFloat = 78

        var col = 0
        var y: CGFloat = pad
        var frames: [(PaperTileView, NSRect, Bool)] = []
        var expandedTargetRect: NSRect?

        for entry in store.entries {
            guard let tile = tilesById[entry.id] else { continue }
            let isExp = store.settings.expandOnClick && (entry.id == expandedEntryId)
            if isExp {
                if col > 0 {
                    col = 0
                    y += tileSize + gap
                }
                let rect = NSRect(x: pad, y: y, width: fullWidth, height: expandedHeight)
                frames.append((tile, rect, true))
                expandedTargetRect = rect
                y += expandedHeight + gap
                col = 0
            } else {
                let x = pad + CGFloat(col) * (tileSize + gap)
                let rect = NSRect(x: x, y: y, width: tileSize, height: tileSize)
                frames.append((tile, rect, false))
                col += 1
                if col >= cols {
                    col = 0
                    y += tileSize + gap
                }
            }
        }

        let usedHeight = col > 0 ? (y + tileSize + pad) : max(pad, y + 2)
        let docHeight = max(270, usedHeight)
        documentView.frame = NSRect(x: 0, y: 0, width: 270, height: docHeight)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !animated || reduceMotion {
            for (tile, rect, _) in frames {
                tile.frame = rect
            }
            if let expRect = expandedTargetRect {
                scrollView.contentView.scrollToVisible(expRect.insetBy(dx: 0, dy: -8))
            }
            return
        }

        layoutGeneration += 1
        let gen = layoutGeneration
        let hasCollapseOnly = (expandedEntryId == nil)
        let delay: TimeInterval = hasCollapseOnly ? 0.045 : 0.0

        let runLayout: () -> Void = { [weak self] in
            guard let self = self, self.layoutGeneration == gen else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.17
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ctx.allowsImplicitAnimation = true
                for (tile, rect, _) in frames {
                    tile.animator().frame = rect
                }
            } completionHandler: { [weak self] in
                guard let self = self, self.layoutGeneration == gen else { return }
                if let expRect = expandedTargetRect {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.16
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        self.scrollView.contentView.animator().scrollToVisible(expRect.insetBy(dx: 0, dy: -8))
                    }
                }
            }
        }

        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: runLayout)
        } else {
            runLayout()
        }
    }

    private func handleTileClick(entryId: UUID) {
        if !store.settings.expandOnClick {
            copyEntry(entryId: entryId)
            return
        }

        let wasExpanded = (expandedEntryId == entryId)
        if store.settings.copyMode == .onFirstClick && !wasExpanded {
            copyEntry(entryId: entryId)
        }
        expandedEntryId = wasExpanded ? nil : entryId
        rebuildTiles(animated: true)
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
        showCopyFlash(slotNumber: index + 1)
    }

    // MARK: - Actions

    @objc private func retentionChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let retention = PaperRetention(rawValue: raw) else { return }
        store.setRetention(retention)
        if let expId = expandedEntryId, !store.entries.contains(where: { $0.id == expId }) {
            expandedEntryId = nil
        }
        syncControls()
        rebuildTiles(animated: true)
    }

    @objc private func copyModeChanged(_ sender: NSSegmentedControl) {
        let mode: PaperCopyMode = (sender.selectedSegment == 1) ? .expandedButtonOnly : .onFirstClick
        store.setCopyMode(mode)
        syncControls()
    }

    @objc private func expandToggled(_ sender: NSButton) {
        let on = sender.state == .on
        store.setExpandOnClick(on)
        if !on {
            expandedEntryId = nil
        }
        syncControls()
        rebuildTiles(animated: true)
    }

    @objc private func clearClicked() {
        expandedEntryId = nil
        store.clear()
        syncControls()
        rebuildTiles(animated: false)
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
        expandedEntryId = nil
        window?.orderOut(nil)
        onWindowStateChanged?()
    }
}
