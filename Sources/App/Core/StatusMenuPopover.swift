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

// Native NSPopover menu for the coordinator status item. Using NSPopover
// instead of a modal NSMenu avoids AppKit's modal tracking loop and 240 ms
// fade-out when switching to sibling NSPopover status items (like byper),
// so selection pills hand off in a single frame with zero flicker.
final class StatusMenuPopover: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let contentVC = StatusMenuPopoverViewController()
    private weak var anchorButton: NSStatusBarButton?
    private var lastClosedByStatusItemAt: CFAbsoluteTime = 0
    private var lastClosedEventTimestamp: TimeInterval?

    var isShown: Bool { popover.isShown }

    override init() {
        super.init()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = contentVC
        contentVC.onDismiss = { [weak self] in
            self?.close()
        }
    }

    func setItems(_ items: [StatusMenuPopoverItem]) {
        contentVC.updateItems(items)
        popover.contentSize = contentVC.preferredSize
    }

    func toggle(relativeTo button: NSStatusBarButton) {
        if popover.isShown {
            close()
            return
        }
        // AppKit's .transient monitor dismisses on leftMouseDown before the
        // button action fires for the same click. Swallow that trailing
        // toggle so clicking the icon closes cleanly without reopening.
        if let ts = lastClosedEventTimestamp,
           let curTs = NSApp.currentEvent?.timestamp,
           abs(curTs - ts) < 0.0001 {
            lastClosedEventTimestamp = nil
            lastClosedByStatusItemAt = 0
            return
        }
        if CFAbsoluteTimeGetCurrent() - lastClosedByStatusItemAt < 0.20 {
            lastClosedEventTimestamp = nil
            lastClosedByStatusItemAt = 0
            return
        }
        lastClosedEventTimestamp = nil
        lastClosedByStatusItemAt = 0
        show(relativeTo: button)
    }

    func show(relativeTo button: NSStatusBarButton) {
        anchorButton = button
        contentVC.resetSelection()
        let size = contentVC.preferredSize
        popover.contentSize = size
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Making the popover window key without activating the app enables
        // Escape, arrow keys, and .transient dismissal on clicks inside the
        // already-active app.
        popover.contentViewController?.view.window?.makeKey()
        popover.contentViewController?.view.window?.makeFirstResponder(contentVC.view)
    }

    func close() {
        guard popover.isShown else { return }
        popover.performClose(nil)
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        if let buttonWindow = anchorButton?.window {
            let hitRect = buttonWindow.frame.insetBy(dx: -4, dy: -2)
            if hitRect.contains(NSEvent.mouseLocation) {
                lastClosedByStatusItemAt = CFAbsoluteTimeGetCurrent()
                lastClosedEventTimestamp = NSApp.currentEvent?.timestamp
            }
        }
        return true
    }

    func popoverDidClose(_ notification: Notification) {
        contentVC.resetSelection()
    }
}

private final class StatusMenuPopoverViewController: NSViewController {
    private var items: [StatusMenuPopoverItem] = []
    private let menuView = StatusMenuListView()
    var onDismiss: (() -> Void)? {
        didSet { menuView.onDismiss = onDismiss }
    }
    var preferredSize: NSSize { menuView.preferredSize }

    override func loadView() {
        view = menuView
    }

    func updateItems(_ newItems: [StatusMenuPopoverItem]) {
        items = newItems
        menuView.setItems(newItems)
    }

    func resetSelection() {
        menuView.resetSelection()
    }
}

private final class StatusMenuListView: NSView {
    private let outerPadX: CGFloat = 6
    private let outerPadY: CGFloat = 6
    private let rowPadX: CGFloat = 10
    private let rowHeight: CGFloat = 24
    private let sepHeight: CGFloat = 11
    private let minWidth: CGFloat = 136
    private let font = NSFont.menuFont(ofSize: 13)

    private var items: [StatusMenuPopoverItem] = []
    private var rowViews: [NSView] = []
    private var highlightedIndex: Int?
    var onDismiss: (() -> Void)?

    private(set) var preferredSize = NSSize(width: 136, height: 100)

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    func setItems(_ newItems: [StatusMenuPopoverItem]) {
        items = newItems
        rebuild()
    }

    func resetSelection() {
        setHighlightedIndex(nil)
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
        let width = max(minWidth, ceil(maxTextWidth + outerPadX * 2 + rowPadX * 2 + 8))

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

    override func keyDown(with event: NSEvent) {
        let valid = selectableIndices()
        switch event.keyCode {
        case 53: // Escape
            onDismiss?()
        case 125: // Down arrow
            guard !valid.isEmpty else { return }
            if let cur = highlightedIndex, let pos = valid.firstIndex(of: cur) {
                setHighlightedIndex(valid[(pos + 1) % valid.count])
            } else {
                setHighlightedIndex(valid[0])
            }
        case 126: // Up arrow
            guard !valid.isEmpty else { return }
            if let cur = highlightedIndex, let pos = valid.firstIndex(of: cur) {
                setHighlightedIndex(valid[(pos - 1 + valid.count) % valid.count])
            } else {
                setHighlightedIndex(valid[valid.count - 1])
            }
        case 36, 76, 49: // Return, Enter, Space
            if let cur = highlightedIndex {
                triggerItem(at: cur)
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        for (idx, view) in rowViews.enumerated() {
            if items[idx].isSeparator {
                view.layer?.backgroundColor = NSColor.separatorColor.cgColor
            } else if let btn = view as? StatusMenuRowButton {
                btn.refreshColors()
            }
        }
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
        layer?.masksToBounds = true

        label.stringValue = title
        label.font = font
        label.lineBreakMode = .byTruncatingTail
        label.alignment = .left
        let textH = ceil(font.ascender - font.descender + font.leading)
        label.frame = NSRect(x: padX, y: floor((frame.height - textH) / 2), width: frame.width - padX * 2, height: textH)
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
