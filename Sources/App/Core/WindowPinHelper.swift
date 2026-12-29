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

private final class WindowPinAccessoryController: NSTitlebarAccessoryViewController {
    private weak var targetWindow: NSWindow?
    private let moduleId: String
    private let pinButton = NSButton(frame: NSRect(x: 2, y: 2, width: 20, height: 18))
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
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 28, height: 22))
        pinButton.isBordered = false
        pinButton.bezelStyle = .regularSquare
        pinButton.title = ""
        pinButton.imagePosition = .imageOnly
        pinButton.refusesFirstResponder = true
        pinButton.wantsLayer = true
        pinButton.layer?.cornerRadius = 4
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
    }

    func sync() {
        let pinned = WindowPinHelper.isPinned(moduleId: moduleId)
        targetWindow?.level = pinned ? .floating : .normal
        pinButton.setAccessibilityValue(pinned ? "Pinned" : "Unpinned")
        pinButton.toolTip = pinned ? "Pinned on top (click to unpin)" : "Keep window on top"
        renderIcon(pinned: pinned)
    }

    private func renderIcon(pinned: Bool) {
        let symbolName = pinned ? "pin.fill" : "pin"
        let isLight = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        let tint: NSColor = pinned ? .white : NSColor(white: 0.56, alpha: 1.0)
        pinButton.layer?.backgroundColor = (pinned && isLight)
            ? NSColor(white: 0.18, alpha: 0.78).cgColor
            : NSColor.clear.cgColor
        pinButton.image = tintedSymbol(name: symbolName, color: tint)
    }

    private func tintedSymbol(name: String, color: NSColor) -> NSImage {
        let size = NSSize(width: 13, height: 13)
        let out = NSImage(size: size)
        out.lockFocus()
        if let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil) {
            let targetH = min(12.0, sym.size.height)
            let scale = targetH / max(sym.size.height, 0.01)
            let w = min(sym.size.width * scale, size.width)
            let h = targetH
            let origin = NSPoint(x: (size.width - w) / 2, y: (size.height - h) / 2)
            sym.draw(
                in: NSRect(origin: origin, size: NSSize(width: w, height: h)),
                from: NSRect(origin: .zero, size: sym.size),
                operation: .sourceOver,
                fraction: 1.0
            )
        } else {
            // Geometric fallback on systems without SF Symbol match
            let path = NSBezierPath(rect: NSRect(x: 5, y: 2, width: 3, height: 8))
            path.fill()
        }
        color.set()
        NSRect(origin: .zero, size: size).fill(using: .sourceAtop)
        out.unlockFocus()
        out.isTemplate = false
        return out
    }

    @objc private func togglePinned() {
        let next = !WindowPinHelper.isPinned(moduleId: moduleId)
        UserDefaults.standard.set(next, forKey: WindowPinHelper.defaultsKey(for: moduleId))
        sync()
    }
}
