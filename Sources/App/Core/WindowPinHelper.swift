import Cocoa
import ObjectiveC

private var windowPinControllerAssocKey: UInt8 = 0

enum WindowPinHelper {
    static func defaultsKey(for moduleId: String) -> String {
        "module.\(moduleId).pinned"
    }

    static func isPinned(moduleId: String) -> Bool {
        UserDefaults.standard.bool(forKey: defaultsKey(for: moduleId))
    }

    static func attach(to window: NSWindow, moduleId: String) {
        if let existing = objc_getAssociatedObject(window, &windowPinControllerAssocKey) as? WindowPinAccessoryController {
            existing.sync()
            return
        }
        let controller = WindowPinAccessoryController(window: window, moduleId: moduleId)
        objc_setAssociatedObject(
            window,
            &windowPinControllerAssocKey,
            controller,
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        window.addTitlebarAccessoryViewController(controller)
        controller.sync()
    }

    static func sync(window: NSWindow, moduleId: String) {
        if let existing = objc_getAssociatedObject(window, &windowPinControllerAssocKey) as? WindowPinAccessoryController {
            existing.sync()
        } else {
            attach(to: window, moduleId: moduleId)
        }
    }
}

private final class WindowPinContainerView: NSView {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }
}

private final class WindowPinAccessoryController: NSTitlebarAccessoryViewController {
    private weak var targetWindow: NSWindow?
    private let moduleId: String
    private let pinButton = NSButton(frame: NSRect(x: 6, y: 6, width: 20, height: 20))
    private var appearanceObservation: NSKeyValueObservation?

    init(window: NSWindow, moduleId: String) {
        self.targetWindow = window
        self.moduleId = moduleId
        super.init(nibName: nil, bundle: nil)
        self.layoutAttribute = .right
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let container = WindowPinContainerView(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
        container.onLayout = { [weak self] in
            self?.layoutPinButton()
        }
        pinButton.isBordered = false
        pinButton.bezelStyle = .regularSquare
        pinButton.title = ""
        pinButton.imagePosition = .imageOnly
        pinButton.refusesFirstResponder = true
        pinButton.wantsLayer = true
        pinButton.layer?.cornerRadius = 5
        pinButton.target = self
        pinButton.action = #selector(togglePinned)
        pinButton.setAccessibilityLabel("Stay on top")
        container.addSubview(pinButton)
        self.view = container

        appearanceObservation = container.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.sync()
            }
        }
        sync()
        layoutPinButton()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        layoutPinButton()
    }

    func sync() {
        let pinned = WindowPinHelper.isPinned(moduleId: moduleId)
        targetWindow?.level = pinned ? .floating : .normal
        pinButton.setAccessibilityValue(pinned ? "Pinned" : "Unpinned")
        pinButton.toolTip = pinned ? "Pinned on top (click to unpin)" : "Keep window on top"
        renderIcon(pinned: pinned)
        layoutPinButton()
    }

    private func layoutPinButton() {
        let buttonSize: CGFloat = 20
        let containerBounds = view.bounds
        guard containerBounds.width > 0, containerBounds.height > 0 else { return }

        var centerX = containerBounds.width - 16
        var centerY = containerBounds.height - 16

        if let win = targetWindow ?? view.window,
           let closeBtn = win.standardWindowButton(.closeButton) {
            let winSize = win.frame.size
            let closeRect = closeBtn.convert(closeBtn.bounds, to: nil)
            let containerRect = view.convert(containerBounds, to: nil)
            if winSize.width > 0, winSize.height > 0, containerRect.width > 0, containerRect.height > 0 {
                let topCenterOffset = winSize.height - closeRect.midY
                let sideCenterOffset = closeRect.midX
                let topGap = winSize.height - containerRect.maxY
                let rightGap = winSize.width - containerRect.maxX
                centerX = containerBounds.width - (sideCenterOffset - rightGap)
                centerY = containerBounds.height - (topCenterOffset - topGap)
            }
        }

        let originX = round(centerX - buttonSize / 2)
        let originY = round(centerY - buttonSize / 2)
        let clampedX = max(0, min(originX, containerBounds.width - buttonSize))
        let clampedY = max(0, min(originY, containerBounds.height - buttonSize))
        pinButton.frame = NSRect(x: clampedX, y: clampedY, width: buttonSize, height: buttonSize)
    }

    private func renderIcon(pinned: Bool) {
        let isLight = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        let tint: NSColor
        if pinned {
            tint = isLight ? NSColor(white: 0.14, alpha: 0.96) : .white
        } else {
            tint = isLight ? NSColor(white: 0.42, alpha: 1.0) : NSColor(white: 0.58, alpha: 1.0)
        }
        pinButton.layer?.backgroundColor = NSColor.clear.cgColor
        pinButton.image = drawMinimalPinIcon(pinned: pinned, color: tint)
    }

    private func drawMinimalPinIcon(pinned: Bool, color: NSColor) -> NSImage {
        let size = NSSize(width: 14, height: 14)
        let img = NSImage(size: size, flipped: false) { rect in
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            // Minimal exterior-only pushpin silhouette (no inner divider lines),
            // proportioned to match a 10.5 pt (21 px at 2x) titlebar icon height.
            transform.translateX(by: rect.midX, yBy: rect.midY + 0.35)
            // Tilt clockwise slightly so the head leans to the right.
            transform.rotate(byDegrees: -22)
            transform.scale(by: 0.91)
            transform.concat()

            let body = NSBezierPath()
            body.move(to: NSPoint(x: -2.4, y: 4.5))
            body.line(to: NSPoint(x: 2.4, y: 4.5))
            body.line(to: NSPoint(x: 2.4, y: 3.4))
            body.line(to: NSPoint(x: 1.5, y: 2.7))
            body.line(to: NSPoint(x: 1.5, y: 0.4))
            body.curve(
                to: NSPoint(x: 3.3, y: -1.4),
                controlPoint1: NSPoint(x: 2.6, y: -0.1),
                controlPoint2: NSPoint(x: 3.3, y: -0.7)
            )
            body.line(to: NSPoint(x: 3.3, y: -1.7))
            body.line(to: NSPoint(x: -3.3, y: -1.7))
            body.line(to: NSPoint(x: -3.3, y: -1.4))
            body.curve(
                to: NSPoint(x: -1.5, y: 0.4),
                controlPoint1: NSPoint(x: -3.3, y: -0.7),
                controlPoint2: NSPoint(x: -2.6, y: -0.1)
            )
            body.line(to: NSPoint(x: -1.5, y: 2.7))
            body.line(to: NSPoint(x: -2.4, y: 3.4))
            body.close()

            body.lineWidth = 1.25
            body.lineJoinStyle = .round
            body.lineCapStyle = .round

            color.setStroke()
            color.setFill()
            if pinned {
                body.fill()
            }
            body.stroke()

            let needle = NSBezierPath()
            needle.move(to: NSPoint(x: 0, y: -1.7))
            needle.line(to: NSPoint(x: 0, y: -5.2))
            needle.lineWidth = 1.25
            needle.lineCapStyle = .round
            needle.stroke()

            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        img.isTemplate = false
        return img
    }

    @objc private func togglePinned() {
        let next = !WindowPinHelper.isPinned(moduleId: moduleId)
        UserDefaults.standard.set(next, forKey: WindowPinHelper.defaultsKey(for: moduleId))
        sync()
    }
}
