import Cocoa

struct StatusMenuPopoverItem {
    let moduleId: String?
    let title: String
    let isSeparator: Bool
    let hasStatusSlot: Bool
    let isRunning: Bool
    let action: (() -> Void)?

    static func module(id: String, _ title: String, isRunning: Bool, handler: @escaping () -> Void) -> StatusMenuPopoverItem {
        StatusMenuPopoverItem(moduleId: id, title: title, isSeparator: false, hasStatusSlot: true, isRunning: isRunning, action: handler)
    }

    static func action(_ title: String, handler: @escaping () -> Void) -> StatusMenuPopoverItem {
        StatusMenuPopoverItem(moduleId: nil, title: title, isSeparator: false, hasStatusSlot: false, isRunning: false, action: handler)
    }

    static var separator: StatusMenuPopoverItem {
        StatusMenuPopoverItem(moduleId: nil, title: "", isSeparator: true, hasStatusSlot: false, isRunning: false, action: nil)
    }
}

private final class StatusMenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// Borderless floating menu panel matching macOS NSMenu dimensions, position,
// and corner radius (86x141 pt, 10 pt radius, arrowless), paired with a
// transparent 1x1 NSPopover anchor so AppKit renders the native menu bar
// selection capsule while avoiding NSMenu's modal 240 ms fade-out loop.
final class StatusMenuPopover: NSObject, NSWindowDelegate {
    private let panel: StatusMenuPanel
    private let anchorPopover = NSPopover()
    private let anchorVC = NSViewController()
    private let containerView = StatusMenuContainerView()
    private let menuView = StatusMenuListView()
    private weak var anchorButton: NSStatusBarButton?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var deferredMouseUpLocalMonitor: Any?
    private var deferredMouseUpGlobalMonitor: Any?
    private var keyMonitor: Any?
    private var appDeactivateObserver: NSObjectProtocol?
    private var lastClosedByStatusItemAt: CFAbsoluteTime = 0
    private var lastClosedEventTimestamp: TimeInterval?
    private var isClosing = false
    private var closeGeneration: UInt64 = 0

    private var fadeOutDuration: TimeInterval {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
    }

    var isShown: Bool { panel.isVisible && !isClosing }

    var onWillShow: (() -> Void)?
    var onReorder: (([String]) -> Void)?
    var shouldDeferDismissOnMouseDown: ((NSEvent) -> Bool)?

    override init() {
        panel = StatusMenuPanel(
            contentRect: NSRect(x: 0, y: 0, width: 86, height: 141),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self

        let anchorView = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        anchorVC.view = anchorView
        anchorPopover.behavior = .applicationDefined
        anchorPopover.animates = false
        anchorPopover.contentSize = NSSize(width: 1, height: 1)
        anchorPopover.contentViewController = anchorVC

        containerView.setMenuView(menuView)
        panel.contentView = containerView
        menuView.onDismiss = { [weak self] in
            self?.close()
        }
        menuView.onReorder = { [weak self] ids in
            self?.onReorder?(ids)
        }
    }

    func setItems(_ items: [StatusMenuPopoverItem]) {
        if menuView.isDraggingRow {
            menuView.deferSetItems(items)
            return
        }
        let oldMaxY = panel.frame.maxY
        let wasVisible = panel.isVisible && !isClosing
        menuView.setItems(items)
        let size = menuView.preferredSize
        containerView.frame = NSRect(origin: .zero, size: size)
        containerView.layoutMenuView(size: size)
        panel.setContentSize(size)
        if wasVisible {
            panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: oldMaxY))
        }
    }

    func toggle(relativeTo button: NSStatusBarButton) {
        if panel.isVisible && !isClosing {
            close()
            return
        }
        // When clicking the status item while the panel is open,
        // windowDidResignKey or the local event monitor can close the panel
        // before the button action fires. Swallow that trailing toggle so the
        // menu closes cleanly instead of reopening.
        if let ts = lastClosedEventTimestamp,
           let curTs = NSApp.currentEvent?.timestamp,
           abs(curTs - ts) < 0.0001 {
            lastClosedEventTimestamp = nil
            return
        }
        if CFAbsoluteTimeGetCurrent() - lastClosedByStatusItemAt < 0.25 {
            return
        }
        lastClosedEventTimestamp = nil
        lastClosedByStatusItemAt = 0
        show(relativeTo: button)
    }

    func show(relativeTo button: NSStatusBarButton) {
        onWillShow?()
        removeDismissMonitors()
        closeGeneration &+= 1
        isClosing = false
        lastClosedByStatusItemAt = 0
        lastClosedEventTimestamp = nil
        anchorButton = button
        menuView.resetSelection()

        let size = menuView.preferredSize
        withNoAnimation {
            panel.animator().alphaValue = 1
            panel.alphaValue = 1
            panel.ignoresMouseEvents = false
            containerView.frame = NSRect(origin: .zero, size: size)
            containerView.layoutMenuView(size: size)
            panel.setContentSize(size)

            // Show an invisible 1x1 popover anchored to the status button so AppKit
            // draws the native menu bar selection pill without clipping our panel.
            if !anchorPopover.isShown {
                anchorPopover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                if let anchorWindow = anchorVC.view.window {
                    anchorWindow.alphaValue = 0
                    anchorWindow.ignoresMouseEvents = true
                    anchorWindow.hasShadow = false
                }
            }

            // Match exact macOS NSMenu placement relative to the status item window.
            if let buttonWindow = button.window {
                let topGap: CGFloat = 1
                var desiredX = round(buttonWindow.frame.minX - 5.5)
                if let screen = buttonWindow.screen ?? NSScreen.main {
                    let vis = screen.visibleFrame
                    let margin: CGFloat = 8
                    let minX = vis.minX + margin
                    let maxX = vis.maxX - margin - size.width
                    if maxX >= minX {
                        desiredX = min(max(desiredX, minX), maxX)
                    }
                }
                let desiredY = round(buttonWindow.frame.minY - topGap - size.height)
                panel.setFrameOrigin(NSPoint(x: desiredX, y: desiredY))
            }

            menuView.refreshAppearance()
            panel.orderFrontRegardless()
        }
        // Only take key status when no window in this app is already key, so
        // open windows (adbpull, adbpush, Config) keep active traffic lights and
        // default button styling while switching between menu bar items.
        if !NSApp.isActive || NSApp.keyWindow == nil {
            panel.makeKey()
            panel.makeFirstResponder(menuView)
        }
        installDismissMonitors()
    }

    func close(immediate: Bool = false) {
        let wasVisible = (panel.isVisible && !isClosing) || anchorPopover.isShown
        if wasVisible,
           let buttonWindow = anchorButton?.window,
           buttonWindow.frame.insetBy(dx: -4, dy: -2).contains(NSEvent.mouseLocation) {
            lastClosedByStatusItemAt = CFAbsoluteTimeGetCurrent()
            lastClosedEventTimestamp = NSApp.currentEvent?.timestamp
        }
        removeDismissMonitors()
        if anchorPopover.isShown {
            anchorPopover.close()
        }
        menuView.cancelActiveDrag()
        menuView.resetSelection()
        if immediate || fadeOutDuration == 0 {
            closeGeneration &+= 1
            isClosing = false
            withNoAnimation {
                if panel.isVisible {
                    panel.orderOut(nil)
                }
                panel.animator().alphaValue = 1
                panel.alphaValue = 1
                panel.ignoresMouseEvents = false
            }
            return
        }
        guard panel.isVisible && !isClosing else { return }
        isClosing = true
        closeGeneration &+= 1
        let gen = closeGeneration
        let duration = fadeOutDuration
        panel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.closeGeneration == gen else { return }
                self.isClosing = false
                if self.panel.isVisible {
                    self.panel.orderOut(nil)
                }
                self.panel.alphaValue = 1
                self.panel.ignoresMouseEvents = false
            }
        })
    }

    func windowDidResignKey(_ notification: Notification) {
        if let event = NSApp.currentEvent,
           (event.type == .leftMouseDown || event.type == .rightMouseDown),
           shouldDeferDismissOnMouseDown?(event) == true {
            armDeferredMouseUpDismiss()
            return
        }
        if panel.isVisible && !isClosing {
            close()
        }
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self, self.panel.isVisible && !self.isClosing else { return event }
            if event.window === self.panel {
                return event
            }
            // Clicking the anchor status item toggles the menu closed without
            // immediately re-opening it on the button action.
            if let buttonWindow = self.anchorButton?.window,
               buttonWindow.frame.insetBy(dx: -4, dy: -2).contains(NSEvent.mouseLocation) {
                self.lastClosedByStatusItemAt = CFAbsoluteTimeGetCurrent()
                self.lastClosedEventTimestamp = event.timestamp
                self.close()
                return nil
            }
            if self.shouldDeferDismissOnMouseDown?(event) == true {
                self.armDeferredMouseUpDismiss()
                return event
            }
            // Any other same-process click (for example the byper pill) closes
            // this panel immediately and lets the click proceed straight to the
            // target control in the same frame.
            self.close()
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self, self.panel.isVisible && !self.isClosing else { return }
            if self.shouldDeferDismissOnMouseDown?(event) == true {
                self.armDeferredMouseUpDismiss()
                return
            }
            self.close()
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.panel.isVisible && !self.isClosing else { return event }
            if self.menuView.handleKeyDown(event) {
                return nil
            }
            return event
        }
        appDeactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, self.panel.isVisible && !self.isClosing else { return }
            if let event = NSApp.currentEvent,
               (event.type == .leftMouseDown || event.type == .rightMouseDown),
               self.shouldDeferDismissOnMouseDown?(event) == true {
                self.armDeferredMouseUpDismiss()
                return
            }
            self.close()
        }
    }

    private func removeDismissMonitors() {
        if let mon = localMonitor {
            NSEvent.removeMonitor(mon)
            localMonitor = nil
        }
        if let mon = globalMonitor {
            NSEvent.removeMonitor(mon)
            globalMonitor = nil
        }
        if let mon = keyMonitor {
            NSEvent.removeMonitor(mon)
            keyMonitor = nil
        }
        if let obs = appDeactivateObserver {
            NotificationCenter.default.removeObserver(obs)
            appDeactivateObserver = nil
        }
        clearDeferredMouseUpMonitors()
    }

    private func withNoAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        body()
        NSAnimationContext.endGrouping()
        CATransaction.commit()
    }

    private func armDeferredMouseUpDismiss() {
        clearDeferredMouseUpMonitors()
        deferredMouseUpLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] event in
            self?.handleDeferredMouseUp()
            return event
        }
        deferredMouseUpGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] _ in
            self?.handleDeferredMouseUp()
        }
    }

    private func handleDeferredMouseUp() {
        clearDeferredMouseUpMonitors()
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isShown else { return }
            self.close()
        }
    }

    private func clearDeferredMouseUpMonitors() {
        if let mon = deferredMouseUpLocalMonitor {
            NSEvent.removeMonitor(mon)
            deferredMouseUpLocalMonitor = nil
        }
        if let mon = deferredMouseUpGlobalMonitor {
            NSEvent.removeMonitor(mon)
            deferredMouseUpGlobalMonitor = nil
        }
    }

    deinit {
        removeDismissMonitors()
    }
}

// Hosts the menu rows inside macOS 26 NSGlassEffectView (looked up dynamically
// so macOS 15 Intel SDK builds stay clean) or NSVisualEffectView(.menu) on
// macOS 11 to 25.
private final class StatusMenuContainerView: NSView {
    private let cornerRadius: CGFloat = 10
    private let shellTintColor = NSColor(srgbRed: 0.204, green: 0.208, blue: 0.200, alpha: 0.48)
    private let fallbackTintColor = NSColor(srgbRed: 0.204, green: 0.208, blue: 0.200, alpha: 0.42)
    private var backdropView: NSView?
    private var fallbackTintView: NSView?
    private weak var menuView: NSView?
    private var usesGlass = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupBackdrop()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupBackdrop() {
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init(frame: bounds)
            glass.autoresizingMask = [.width, .height]
            if glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
                glass.setValue(cornerRadius, forKey: "cornerRadius")
            }
            if glass.responds(to: NSSelectorFromString("setStyle:")) {
                glass.setValue(0, forKey: "style")
            }
            if glass.responds(to: NSSelectorFromString("setTintColor:")) {
                glass.setValue(shellTintColor, forKey: "tintColor")
            }
            addSubview(glass)
            backdropView = glass
            usesGlass = true
            return
        }

        let visual = NSVisualEffectView(frame: bounds)
        visual.autoresizingMask = [.width, .height]
        visual.material = .menu
        visual.blendingMode = .behindWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = cornerRadius
        if #available(macOS 10.15, *) {
            visual.layer?.cornerCurve = .continuous
        }
        visual.layer?.masksToBounds = true
        visual.layer?.borderWidth = 0.5
        visual.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        let tintOverlay = NSView(frame: bounds)
        tintOverlay.autoresizingMask = [.width, .height]
        tintOverlay.wantsLayer = true
        tintOverlay.layer?.backgroundColor = fallbackTintColor.cgColor
        visual.addSubview(tintOverlay)
        fallbackTintView = tintOverlay
        addSubview(visual)
        backdropView = visual
    }

    func setMenuView(_ view: NSView) {
        menuView = view
        if usesGlass, let glass = backdropView, glass.responds(to: NSSelectorFromString("setContentView:")) {
            glass.setValue(view, forKey: "contentView")
        } else if let backdrop = backdropView {
            backdrop.addSubview(view)
        } else {
            addSubview(view)
        }
    }

    func layoutMenuView(size: NSSize) {
        let rect = NSRect(origin: .zero, size: size)
        backdropView?.frame = rect
        fallbackTintView?.frame = rect
        menuView?.frame = rect
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if !usesGlass, let visual = backdropView as? NSVisualEffectView {
            visual.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        }
    }
}

private final class StatusMenuListView: NSView {
    private let outerPadX: CGFloat = 5
    private let outerPadY: CGFloat = 5
    private let rowPadX: CGFloat = 11
    private let rowHeight: CGFloat = 24
    private let sepHeight: CGFloat = 11
    private let minWidth: CGFloat = 86
    private let statusIconSize: CGFloat = StatusMenuRowButton.statusIconSize
    private let statusIconGap: CGFloat = 9
    private let statusIconRightPad: CGFloat = 8
    private let font = NSFont.menuFont(ofSize: 13)

    private var items: [StatusMenuPopoverItem] = []
    private var pendingItems: [StatusMenuPopoverItem]?
    private var rowViews: [NSView] = []
    private var highlightedIndex: Int?
    private(set) var isDraggingRow = false
    private var reorderableButtons: [StatusMenuRowButton] = []
    private var reorderableSlotYs: [CGFloat] = []
    private var dragInitialOriginY: CGFloat = 0
    var onDismiss: (() -> Void)?
    var onReorder: (([String]) -> Void)?

    private(set) var preferredSize = NSSize(width: 86, height: 141)

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    func setItems(_ newItems: [StatusMenuPopoverItem]) {
        let prevHighlight = highlightedIndex
        let sameStructure = (items.count == newItems.count) && zip(items, newItems).allSatisfy {
            $0.moduleId == $1.moduleId && $0.isSeparator == $1.isSeparator && $0.title == $1.title && $0.hasStatusSlot == $1.hasStatusSlot
        }
        items = newItems
        rebuild()
        if sameStructure, let prev = prevHighlight {
            setHighlightedIndex(prev)
        }
    }

    func deferSetItems(_ newItems: [StatusMenuPopoverItem]) {
        pendingItems = newItems
    }

    func cancelActiveDrag() {
        guard isDraggingRow else { return }
        isDraggingRow = false
        for (idx, btn) in reorderableButtons.enumerated() where idx < reorderableSlotYs.count {
            btn.setDragActive(false)
            btn.frame.origin.y = reorderableSlotYs[idx]
        }
        reorderableButtons.removeAll()
        reorderableSlotYs.removeAll()
        if let pending = pendingItems {
            pendingItems = nil
            setItems(pending)
        }
    }
    func resetSelection() {
        setHighlightedIndex(nil)
    }

    func refreshAppearance() {
        for (idx, view) in rowViews.enumerated() {
            if items[idx].isSeparator {
                view.layer?.backgroundColor = NSColor.separatorColor.cgColor
            } else if let btn = view as? StatusMenuRowButton {
                btn.refreshColors()
            }
        }
    }

    private func rebuild() {
        for sub in subviews {
            sub.removeFromSuperview()
        }
        rowViews.removeAll()
        highlightedIndex = nil

        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        var maxRowInnerWidth: CGFloat = 0
        for item in items where !item.isSeparator {
            let textW = (item.title as NSString).size(withAttributes: attrs).width
            let rightPart = item.hasStatusSlot
                ? (statusIconGap + statusIconSize + statusIconRightPad)
                : rowPadX
            let rowNeeded = rowPadX + textW + rightPart
            if rowNeeded > maxRowInnerWidth { maxRowInnerWidth = rowNeeded }
        }
        let width = max(minWidth, ceil(maxRowInnerWidth + outerPadX * 2))

        var y = outerPadY
        for item in items {
            if item.isSeparator {
                let sep = NSView(frame: NSRect(x: outerPadX + rowPadX, y: y + floor(sepHeight / 2), width: width - (outerPadX + rowPadX) * 2, height: 1))
                sep.wantsLayer = true
                sep.layer?.backgroundColor = NSColor.separatorColor.cgColor
                addSubview(sep)
                rowViews.append(sep)
                y += sepHeight
            } else {
                let btn = StatusMenuRowButton(
                    moduleId: item.moduleId,
                    title: item.title,
                    font: font,
                    padX: rowPadX,
                    hasStatusSlot: item.hasStatusSlot,
                    isRunning: item.isRunning,
                    iconRightPad: statusIconRightPad,
                    frame: NSRect(x: outerPadX, y: y, width: width - outerPadX * 2, height: rowHeight)
                )
                btn.isHoverSuppressed = { [weak self] in
                    self?.isDraggingRow ?? false
                }
                btn.canBeginDrag = { [weak self] in
                    guard let self = self, item.moduleId != nil else { return false }
                    return self.items.filter { $0.moduleId != nil }.count > 1
                }
                btn.onHover = { [weak self, weak btn] inside in
                    guard let self = self, let btn = btn, !self.isDraggingRow else { return }
                    guard let curIdx = self.rowViews.firstIndex(where: { $0 === btn }) else { return }
                    if inside {
                        self.setHighlightedIndex(curIdx)
                    } else if self.highlightedIndex == curIdx {
                        self.setHighlightedIndex(nil)
                    }
                }
                btn.onPress = { [weak self, weak btn] in
                    guard let self = self, let btn = btn else { return }
                    guard let curIdx = self.rowViews.firstIndex(where: { $0 === btn }) else { return }
                    self.triggerItem(at: curIdx)
                }
                btn.onDragBegin = { [weak self, weak btn] in
                    guard let self = self, let btn = btn else { return }
                    self.beginRowDrag(btn)
                }
                btn.onDragMove = { [weak self, weak btn] deltaY in
                    guard let self = self, let btn = btn else { return }
                    self.moveRowDrag(btn, deltaY: deltaY)
                }
                btn.onDragEnd = { [weak self, weak btn] in
                    guard let self = self, let btn = btn else { return }
                    self.endRowDrag(btn)
                }
                addSubview(btn)
                rowViews.append(btn)
                y += rowHeight
            }
        }
        y += outerPadY
        preferredSize = NSSize(width: width, height: y)
        frame = NSRect(origin: .zero, size: preferredSize)
    }

    private func beginRowDrag(_ row: StatusMenuRowButton) {
        let primaryRows = rowViews.compactMap { view -> StatusMenuRowButton? in
            guard let btn = view as? StatusMenuRowButton, btn.moduleId != nil else { return nil }
            return btn
        }
        guard primaryRows.count > 1 else { return }
        isDraggingRow = true
        reorderableButtons = primaryRows
        reorderableSlotYs = primaryRows.map { $0.frame.origin.y }
        dragInitialOriginY = row.frame.origin.y
        addSubview(row, positioned: .above, relativeTo: nil)
        row.setDragActive(true)
        if let rowIdx = rowViews.firstIndex(where: { $0 === row }) {
            setHighlightedIndex(rowIdx)
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func moveRowDrag(_ row: StatusMenuRowButton, deltaY: CGFloat) {
        guard isDraggingRow,
              let minY = reorderableSlotYs.first,
              let maxY = reorderableSlotYs.last else { return }
        let clampedY = min(max(dragInitialOriginY + deltaY, minY), maxY)
        row.frame.origin.y = clampedY

        let midY = clampedY + rowHeight / 2
        var targetSlot = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (idx, slotY) in reorderableSlotYs.enumerated() {
            let d = abs((slotY + rowHeight / 2) - midY)
            if d < bestDist {
                bestDist = d
                targetSlot = idx
            }
        }

        guard let currentSlot = reorderableButtons.firstIndex(where: { $0 === row }),
              currentSlot != targetSlot else { return }

        reorderableButtons.remove(at: currentSlot)
        reorderableButtons.insert(row, at: targetSlot)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration: TimeInterval = reduceMotion ? 0 : 0.12
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            for (idx, btn) in reorderableButtons.enumerated() where btn !== row {
                btn.animator().frame.origin.y = reorderableSlotYs[idx]
            }
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func endRowDrag(_ row: StatusMenuRowButton) {
        guard isDraggingRow else { return }
        isDraggingRow = false
        row.setDragActive(false)

        let finalSlot = reorderableButtons.firstIndex(where: { $0 === row }) ?? 0
        let finalY = finalSlot < reorderableSlotYs.count ? reorderableSlotYs[finalSlot] : row.frame.origin.y
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration: TimeInterval = reduceMotion ? 0 : 0.10
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            row.animator().frame.origin.y = finalY
        }

        let slotIndices = rowViews.indices.filter {
            (rowViews[$0] as? StatusMenuRowButton)?.moduleId != nil
        }
        if slotIndices.count == reorderableButtons.count {
            var reorderedItems = items
            var reorderedViews = rowViews
            let oldItemsById = Dictionary(uniqueKeysWithValues: slotIndices.compactMap { idx -> (String, StatusMenuPopoverItem)? in
                guard let id = items[idx].moduleId else { return nil }
                return (id, items[idx])
            })
            for (pos, rowIdx) in slotIndices.enumerated() {
                let btn = reorderableButtons[pos]
                reorderedViews[rowIdx] = btn
                if let id = btn.moduleId, let item = oldItemsById[id] {
                    reorderedItems[rowIdx] = item
                }
            }
            items = reorderedItems
            rowViews = reorderedViews
        }

        let newOrder = reorderableButtons.compactMap { $0.moduleId }
        reorderableButtons.removeAll()
        reorderableSlotYs.removeAll()
        if let rowIdx = rowViews.firstIndex(where: { $0 === row }) {
            setHighlightedIndex(rowIdx)
        }
        onReorder?(newOrder)
        if let pending = pendingItems {
            pendingItems = nil
            setItems(pending)
        }
    }
    private func setHighlightedIndex(_ index: Int?) {
        highlightedIndex = index
        for (idx, view) in rowViews.enumerated() {
            if let btn = view as? StatusMenuRowButton {
                btn.setHighlighted(idx == index)
            }
        }
    }

    private func selectableIndices() -> [Int] {
        items.enumerated().compactMap { $0.element.isSeparator ? nil : $0.offset }
    }

    private func triggerItem(at idx: Int) {
        guard idx >= 0 && idx < items.count, let action = items[idx].action else { return }
        onDismiss?()
        action()
    }

    @discardableResult
    func handleKeyDown(_ event: NSEvent) -> Bool {
        let valid = selectableIndices()
        switch event.keyCode {
        case 53: // Escape
            onDismiss?()
            return true
        case 125: // Down arrow
            guard !valid.isEmpty else { return true }
            if let cur = highlightedIndex, let pos = valid.firstIndex(of: cur) {
                setHighlightedIndex(valid[(pos + 1) % valid.count])
            } else {
                setHighlightedIndex(valid[0])
            }
            return true
        case 126: // Up arrow
            guard !valid.isEmpty else { return true }
            if let cur = highlightedIndex, let pos = valid.firstIndex(of: cur) {
                setHighlightedIndex(valid[(pos - 1 + valid.count) % valid.count])
            } else {
                setHighlightedIndex(valid[valid.count - 1])
            }
            return true
        case 36, 76, 49: // Return, Enter, Space
            if let cur = highlightedIndex {
                triggerItem(at: cur)
                return true
            }
            return false
        default:
            return false
        }
    }

    override func keyDown(with event: NSEvent) {
        if !handleKeyDown(event) {
            super.keyDown(with: event)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }
}

private final class StatusMenuRowButton: NSView {
    static let statusIconSize: CGFloat = 14
    private static let runningCheckmarkImage: NSImage? = {
        let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        guard let sym = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg) else {
            return nil
        }
        let img = NSImage(size: sym.size, flipped: false) { rect in
            sym.draw(in: rect)
            NSColor.white.setFill()
            rect.fill(using: .sourceIn)
            return true
        }
        img.isTemplate = false
        return img
    }()

    let moduleId: String?
    private let label = NSTextField(labelWithString: "")
    private var statusImageView: NSImageView?
    private let padX: CGFloat
    private var tracking: NSTrackingArea?
    private var isHighlighted = false
    private var isDragActive = false
    private var dragHoldWorkItem: DispatchWorkItem?
    private var dragDidActivate = false
    private var dragStartInSuperview: NSPoint = .zero

    var isHoverSuppressed: (() -> Bool)?
    var canBeginDrag: (() -> Bool)?
    var onHover: ((Bool) -> Void)?
    var onPress: (() -> Void)?
    var onDragBegin: (() -> Void)?
    var onDragMove: ((CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?

    init(
        moduleId: String?,
        title: String,
        font: NSFont,
        padX: CGFloat,
        hasStatusSlot: Bool,
        isRunning: Bool,
        iconRightPad: CGFloat,
        frame: NSRect
    ) {
        self.moduleId = moduleId
        self.padX = padX
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        if #available(macOS 10.15, *) {
            layer?.cornerCurve = .continuous
        }
        layer?.masksToBounds = true

        label.stringValue = title
        label.font = font
        label.usesSingleLineMode = true
        label.lineBreakMode = .byClipping
        label.alignment = .left
        let textH = ceil(font.ascender - font.descender + font.leading)
        let rightReserved = hasStatusSlot ? (iconRightPad + Self.statusIconSize + 4) : 0
        let labelX = padX - 1
        label.frame = NSRect(
            x: labelX,
            y: floor((frame.height - textH) / 2),
            width: max(0, frame.width - labelX - rightReserved),
            height: textH
        )
        addSubview(label)

        if hasStatusSlot {
            let iconSize = Self.statusIconSize
            let iv = NSImageView(frame: NSRect(
                x: frame.width - iconRightPad - iconSize,
                y: floor((frame.height - iconSize) / 2),
                width: iconSize,
                height: iconSize
            ))
            iv.imageScaling = .scaleProportionallyDown
            iv.image = Self.runningCheckmarkImage
            iv.isHidden = !isRunning
            addSubview(iv)
            self.statusImageView = iv
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(title)
        if hasStatusSlot {
            setAccessibilityValue(isRunning ? "running" : "stopped")
        }
        refreshColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking = tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        if isHoverSuppressed?() == true { return }
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        if isHoverSuppressed?() == true { return }
        onHover?(false)
    }

    override func mouseDown(with event: NSEvent) {
        setHighlighted(true)
        dragHoldWorkItem?.cancel()
        dragHoldWorkItem = nil
        dragDidActivate = false
        guard canBeginDrag?() == true, let sup = superview else { return }
        dragStartInSuperview = sup.convert(event.locationInWindow, from: nil)
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.dragHoldWorkItem = nil
            self.dragDidActivate = true
            self.onDragBegin?()
        }
        dragHoldWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: work)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let sup = superview else { return }
        let pt = sup.convert(event.locationInWindow, from: nil)
        if dragDidActivate {
            onDragMove?(pt.y - dragStartInSuperview.y)
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragHoldWorkItem?.cancel()
        dragHoldWorkItem = nil
        if dragDidActivate {
            dragDidActivate = false
            onDragEnd?()
            return
        }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        if inside {
            onPress?()
        } else {
            setHighlighted(false)
        }
    }

    func setDragActive(_ active: Bool) {
        isDragActive = active
        if active {
            layer?.borderWidth = 1
            layer?.borderColor = NSColor.white.withAlphaComponent(0.32).cgColor
            alphaValue = 0.96
        } else {
            layer?.borderWidth = 0
            layer?.borderColor = nil
            alphaValue = 1
        }
        refreshColors()
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    func setHighlighted(_ flag: Bool) {
        isHighlighted = flag
        refreshColors()
    }

    func refreshColors() {
        if isHighlighted || isDragActive {
            layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            label.textColor = .white
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            label.textColor = .labelColor
        }
    }
}
