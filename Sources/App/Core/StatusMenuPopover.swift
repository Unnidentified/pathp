import Cocoa

struct StatusMenuPopoverItem {
    let title: String
    let isSeparator: Bool
    let action: (() -> Void)?

    static func action(_ title: String, handler: @escaping () -> Void) -> StatusMenuPopoverItem {
        StatusMenuPopoverItem(title: title, isSeparator: false, action: handler)
    }

    static var separator: StatusMenuPopoverItem {
        StatusMenuPopoverItem(title: "", isSeparator: true, action: nil)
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
    private var keyMonitor: Any?
    private var appDeactivateObserver: NSObjectProtocol?
    private var lastClosedByStatusItemAt: CFAbsoluteTime = 0
    private var lastClosedEventTimestamp: TimeInterval?

    var isShown: Bool { panel.isVisible }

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
    }

    func setItems(_ items: [StatusMenuPopoverItem]) {
        menuView.setItems(items)
        let size = menuView.preferredSize
        containerView.frame = NSRect(origin: .zero, size: size)
        containerView.layoutMenuView(size: size)
        panel.setContentSize(size)
    }

    func toggle(relativeTo button: NSStatusBarButton) {
        if panel.isVisible {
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
            lastClosedByStatusItemAt = 0
            return
        }
        if CFAbsoluteTimeGetCurrent() - lastClosedByStatusItemAt < 0.25 {
            lastClosedEventTimestamp = nil
            lastClosedByStatusItemAt = 0
            return
        }
        lastClosedEventTimestamp = nil
        lastClosedByStatusItemAt = 0
        show(relativeTo: button)
    }

    func show(relativeTo button: NSStatusBarButton) {
        lastClosedByStatusItemAt = 0
        lastClosedEventTimestamp = nil
        anchorButton = button
        menuView.resetSelection()

        let size = menuView.preferredSize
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
        // Only take key status when no window in this app is already key, so
        // open windows (adbpull, adbpush, Config) keep active traffic lights and
        // default button styling while switching between menu bar items.
        if !NSApp.isActive || NSApp.keyWindow == nil {
            panel.makeKey()
            panel.makeFirstResponder(menuView)
        }
        installDismissMonitors()
    }

    func close() {
        let wasVisible = panel.isVisible || anchorPopover.isShown
        if wasVisible,
           let buttonWindow = anchorButton?.window,
           buttonWindow.frame.insetBy(dx: -4, dy: -2).contains(NSEvent.mouseLocation) {
            lastClosedByStatusItemAt = CFAbsoluteTimeGetCurrent()
            lastClosedEventTimestamp = NSApp.currentEvent?.timestamp
        }
        removeDismissMonitors()
        if panel.isVisible {
            panel.orderOut(nil)
        }
        if anchorPopover.isShown {
            anchorPopover.close()
        }
        menuView.resetSelection()
    }

    func windowDidResignKey(_ notification: Notification) {
        if panel.isVisible {
            close()
        }
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self, self.panel.isVisible else { return event }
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
            // Any other same-process click (for example the byper pill) closes
            // this panel immediately and lets the click proceed straight to the
            // target control in the same frame.
            self.close()
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, self.panel.isVisible else { return }
            self.close()
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.panel.isVisible else { return event }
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
            guard let self = self, self.panel.isVisible else { return }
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
    private var backdropView: NSView?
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
    private let font = NSFont.menuFont(ofSize: 13)

    private var items: [StatusMenuPopoverItem] = []
    private var rowViews: [NSView] = []
    private var highlightedIndex: Int?
    var onDismiss: (() -> Void)?

    private(set) var preferredSize = NSSize(width: 86, height: 141)

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    func setItems(_ newItems: [StatusMenuPopoverItem]) {
        items = newItems
        rebuild()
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
        var maxTextWidth: CGFloat = 0
        for item in items where !item.isSeparator {
            let w = (item.title as NSString).size(withAttributes: attrs).width
            if w > maxTextWidth { maxTextWidth = w }
        }
        let width = max(minWidth, ceil(maxTextWidth + outerPadX * 2 + rowPadX * 2))

        var y = outerPadY
        for (idx, item) in items.enumerated() {
            if item.isSeparator {
                let sep = NSView(frame: NSRect(x: outerPadX + rowPadX, y: y + floor(sepHeight / 2), width: width - (outerPadX + rowPadX) * 2, height: 1))
                sep.wantsLayer = true
                sep.layer?.backgroundColor = NSColor.separatorColor.cgColor
                addSubview(sep)
                rowViews.append(sep)
                y += sepHeight
            } else {
                let btn = StatusMenuRowButton(
                    title: item.title,
                    font: font,
                    padX: rowPadX,
                    frame: NSRect(x: outerPadX, y: y, width: width - outerPadX * 2, height: rowHeight)
                )
                btn.onHover = { [weak self] inside in
                    guard let self = self else { return }
                    if inside {
                        self.setHighlightedIndex(idx)
                    } else if self.highlightedIndex == idx {
                        self.setHighlightedIndex(nil)
                    }
                }
                btn.onPress = { [weak self] in
                    guard let self = self else { return }
                    self.triggerItem(at: idx)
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
    private let label = NSTextField(labelWithString: "")
    private let padX: CGFloat
    private var tracking: NSTrackingArea?
    private var isHighlighted = false

    var onHover: ((Bool) -> Void)?
    var onPress: (() -> Void)?

    init(title: String, font: NSFont, padX: CGFloat, frame: NSRect) {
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
        label.frame = NSRect(x: padX - 1, y: floor((frame.height - textH) / 2), width: frame.width - padX + 1, height: textH)
        addSubview(label)

        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(title)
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
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHover?(false)
    }

    override func mouseDown(with event: NSEvent) {
        setHighlighted(true)
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        if inside {
            onPress?()
        } else {
            setHighlighted(false)
        }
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
        if isHighlighted {
            layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            label.textColor = .white
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            label.textColor = .labelColor
        }
    }
}
