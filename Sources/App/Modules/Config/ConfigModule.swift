import Cocoa
import ServiceManagement

private final class ConfigFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class ConfigTitlebarContainerView: NSView {
    var onLayout: (() -> Void)?
    var onAppearanceChanged: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

private final class ConfigTitlebarIconButton: NSView {
    static let rectSize = NSSize(width: 15.0, height: 10.5)
    static let visualInset = NSPoint(x: 2.0, y: 5.0)

    private static let outerBorderWidth: CGFloat = 1.0
    private static let settledGap: CGFloat = 1.5
    private static let maxHoldGap: CGFloat = 2.5
    private static let holdShrinkRate: CGFloat = 4.2
    private static let pressedScale: CGFloat = 0.94

    private let rectContainerLayer = CALayer()
    private let borderLayer = CALayer()
    private let innerLayer = CALayer()

    private var isActiveState = false
    private var isPressedInside = false
    private var animTimer: Timer?
    private var lastTickTime: CFTimeInterval = 0

    // Animated visual state
    private var currentGap: CGFloat = 0
    private var currentColorT: CGFloat = 0
    private var currentScale: CGFloat = 1.0

    // Settled transition state
    private var animatingToTarget = false
    private var transStartTime: CFTimeInterval = 0
    private var transDuration: CFTimeInterval = 0.22
    private var transStartGap: CGFloat = 0
    private var transTargetGap: CGFloat = 0
    private var transStartColorT: CGFloat = 0
    private var transTargetColorT: CGFloat = 0
    private var transStartScale: CGFloat = 1.0
    private var transTargetScale: CGFloat = 1.0

    var onActivated: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        rectContainerLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        rectContainerLayer.bounds = CGRect(origin: .zero, size: Self.rectSize)

        borderLayer.cornerRadius = 0
        borderLayer.borderWidth = Self.outerBorderWidth
        borderLayer.backgroundColor = NSColor.clear.cgColor
        borderLayer.frame = rectContainerLayer.bounds

        innerLayer.cornerRadius = 0
        innerLayer.frame = rectContainerLayer.bounds

        rectContainerLayer.addSublayer(borderLayer)
        rectContainerLayer.addSublayer(innerLayer)
        layer?.addSublayer(rectContainerLayer)

        setAccessibilityRole(.button)
        setAccessibilityLabel("Menubar icons")
        toolTip = "Configure standalone menubar icons"
        renderLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopTimer()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        renderLayers()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rectContainerLayer.position = CGPoint(
            x: Self.visualInset.x + Self.rectSize.width / 2.0,
            y: Self.visualInset.y + Self.rectSize.height / 2.0
        )
        CATransaction.commit()
    }

    func setActive(_ active: Bool, animated: Bool = false) {
        if animated && isActiveState == active && (animatingToTarget || animTimer == nil) {
            return
        }
        isActiveState = active
        setAccessibilityValue(active ? "Menubar icons open" : "Config open")
        let targetGap: CGFloat = active ? Self.settledGap : 0.0
        let targetColorT: CGFloat = active ? 1.0 : 0.0

        if !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stopTimer()
            animatingToTarget = false
            isPressedInside = false
            currentGap = targetGap
            currentColorT = targetColorT
            currentScale = 1.0
            renderLayers()
            return
        }

        beginEaseTransition(
            targetGap: targetGap,
            targetColorT: targetColorT,
            targetScale: 1.0,
            duration: 0.22
        )
    }

    override func mouseDown(with event: NSEvent) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        isPressedInside = true

        if !reduceMotion {
            if !isActiveState {
                // Start progressive hold-shrink + stiff sink + grey-to-white ramp.
                animatingToTarget = false
                transStartTime = CACurrentMediaTime()
                transStartScale = currentScale
                transTargetScale = Self.pressedScale
                transStartColorT = currentColorT
                transTargetColorT = 1.0
                transDuration = 0.16
                startTimer()
            } else {
                // Tactile sink before second-click close transition.
                beginEaseTransition(
                    targetGap: currentGap,
                    targetColorT: currentColorT,
                    targetScale: Self.pressedScale,
                    duration: 0.08
                )
            }
        }

        guard let window = window else { return }
        while true {
            guard let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { break }
            let pt = convert(next.locationInWindow, from: nil)
            let inside = bounds.contains(pt)

            if next.type == .leftMouseDragged {
                if inside != isPressedInside {
                    isPressedInside = inside
                    if !reduceMotion {
                        if inside {
                            if !isActiveState {
                                animatingToTarget = false
                                transStartTime = CACurrentMediaTime()
                                transStartScale = currentScale
                                transTargetScale = Self.pressedScale
                                transStartColorT = currentColorT
                                transTargetColorT = 1.0
                                transDuration = 0.14
                                startTimer()
                            } else {
                                beginEaseTransition(targetGap: currentGap, targetColorT: 1.0, targetScale: Self.pressedScale, duration: 0.08)
                            }
                        } else {
                            // Dragged out while pressed: smoothly restore current active/idle state.
                            beginEaseTransition(
                                targetGap: isActiveState ? Self.settledGap : 0.0,
                                targetColorT: isActiveState ? 1.0 : 0.0,
                                targetScale: 1.0,
                                duration: 0.18
                            )
                        }
                    }
                }
            } else if next.type == .leftMouseUp {
                let shouldActivate = inside
                isPressedInside = false
                if shouldActivate {
                    let nextActive = !isActiveState
                    isActiveState = nextActive
                    setAccessibilityValue(nextActive ? "Menubar icons open" : "Config open")
                    if reduceMotion {
                        stopTimer()
                        animatingToTarget = false
                        currentGap = nextActive ? Self.settledGap : 0.0
                        currentColorT = nextActive ? 1.0 : 0.0
                        currentScale = 1.0
                        renderLayers()
                    } else if nextActive {
                        // Interrupt hold-shrink and ease out cleanly to midway settled active rect.
                        beginEaseTransition(
                            targetGap: Self.settledGap,
                            targetColorT: 1.0,
                            targetScale: 1.0,
                            duration: 0.24
                        )
                    } else {
                        // Second click closes: smooth transition back to solid pin-grey rectangle.
                        beginEaseTransition(
                            targetGap: 0.0,
                            targetColorT: 0.0,
                            targetScale: 1.0,
                            duration: 0.22
                        )
                    }
                    onActivated?()
                } else {
                    setActive(isActiveState, animated: true)
                }
                break
            }
        }
    }

    private func beginEaseTransition(
        targetGap: CGFloat,
        targetColorT: CGFloat,
        targetScale: CGFloat,
        duration: CFTimeInterval
    ) {
        animatingToTarget = true
        transStartTime = CACurrentMediaTime()
        transDuration = duration
        transStartGap = currentGap
        transTargetGap = targetGap
        transStartColorT = currentColorT
        transTargetColorT = targetColorT
        transStartScale = currentScale
        transTargetScale = targetScale
        startTimer()
    }

    private func startTimer() {
        lastTickTime = CACurrentMediaTime()
        if animTimer != nil { return }
        let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            self?.tickAnimation()
        }
        RunLoop.current.add(t, forMode: .common)
        animTimer = t
    }

    private func stopTimer() {
        animTimer?.invalidate()
        animTimer = nil
    }

    private func tickAnimation() {
        let now = CACurrentMediaTime()
        let dt = max(0, min(now - lastTickTime, 0.05))
        lastTickTime = now

        if animatingToTarget {
            let p = min(1.0, max(0.0, (now - transStartTime) / max(transDuration, 0.001)))
            let inv = 1.0 - p
            // Smooth cubic ease-out, zero spring/overshoot.
            let ease = 1.0 - inv * inv * inv
            currentGap = transStartGap + (transTargetGap - transStartGap) * ease
            currentColorT = transStartColorT + (transTargetColorT - transStartColorT) * ease
            currentScale = transStartScale + (transTargetScale - transStartScale) * ease
            renderLayers()
            if p >= 1.0 {
                currentGap = transTargetGap
                currentColorT = transTargetColorT
                currentScale = transTargetScale
                renderLayers()
                stopTimer()
            }
            return
        }

        if isPressedInside && !isActiveState {
            let elapsed = now - transStartTime
            let scaleP = min(1.0, elapsed / 0.08)
            let scaleInv = 1.0 - scaleP
            let scaleEase = 1.0 - scaleInv * scaleInv * scaleInv
            currentScale = transStartScale + (transTargetScale - transStartScale) * scaleEase

            let colorP = min(1.0, elapsed / max(transDuration, 0.001))
            let colorInv = 1.0 - colorP
            let colorEase = 1.0 - colorInv * colorInv * colorInv
            currentColorT = transStartColorT + (transTargetColorT - transStartColorT) * colorEase

            currentGap = min(Self.maxHoldGap, currentGap + Self.holdShrinkRate * CGFloat(dt))
            renderLayers()
        } else {
            stopTimer()
        }
    }

    private func renderLayers() {
        let isLight = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        let idleWhite: CGFloat = isLight ? 0.42 : 0.58
        let activeWhite: CGFloat = isLight ? 0.14 : 1.0
        let activeAlpha: CGFloat = isLight ? 0.96 : 1.0
        let t = max(0, min(1, currentColorT))
        let blendedWhite = idleWhite + (activeWhite - idleWhite) * t
        let blendedAlpha = 1.0 + (activeAlpha - 1.0) * t
        let color = NSColor(white: blendedWhite, alpha: blendedAlpha)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rectContainerLayer.position = CGPoint(
            x: Self.visualInset.x + Self.rectSize.width / 2.0,
            y: Self.visualInset.y + Self.rectSize.height / 2.0
        )
        rectContainerLayer.transform = CATransform3DMakeScale(currentScale, currentScale, 1.0)
        borderLayer.borderColor = color.cgColor
        innerLayer.backgroundColor = color.cgColor

        let bounds = rectContainerLayer.bounds
        if currentGap <= 0.02 {
            innerLayer.frame = bounds
        } else {
            let inset = Self.outerBorderWidth + currentGap
            let maxXInset = (bounds.width - 4.0) / 2.0
            let maxYInset = (bounds.height - 2.5) / 2.0
            innerLayer.frame = bounds.insetBy(dx: min(inset, maxXInset), dy: min(inset, maxYInset))
        }
        CATransaction.commit()
    }
}

// Sharp empty/solid 15x10.5 rectangle button placed directly to the left of WindowPinHelper
// in Config's titlebar to swap between general Config and Menubar icons.
private final class ConfigTitlebarIconsController: NSTitlebarAccessoryViewController {
    private weak var targetWindow: NSWindow?
    private let toggleButton = ConfigTitlebarIconButton(frame: .zero)
    private var isActive = false

    var onToggled: (() -> Void)?

    init(window: NSWindow) {
        self.targetWindow = window
        super.init(nibName: nil, bundle: nil)
        self.layoutAttribute = .right
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let container = ConfigTitlebarContainerView(frame: NSRect(x: 0, y: 0, width: 21, height: 32))
        container.onLayout = { [weak self] in
            self?.layoutButton()
        }
        container.onAppearanceChanged = { [weak self] in
            self?.toggleButton.viewDidChangeEffectiveAppearance()
        }

        toggleButton.onActivated = { [weak self] in
            self?.onToggled?()
        }

        container.addSubview(toggleButton)
        self.view = container
        layoutButton()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        layoutButton()
    }

    func setActive(_ active: Bool, animated: Bool = false) {
        isActive = active
        toggleButton.setActive(active, animated: animated)
    }

    private func layoutButton() {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        var centerY = bounds.height - 16
        if let win = targetWindow ?? view.window,
           let closeBtn = win.standardWindowButton(.closeButton) {
            let winSize = win.frame.size
            let closeRect = closeBtn.convert(closeBtn.bounds, to: nil)
            let containerRect = view.convert(bounds, to: nil)
            if winSize.width > 0, winSize.height > 0, containerRect.height > 0 {
                let topCenterOffset = winSize.height - closeRect.midY
                let topGap = winSize.height - containerRect.maxY
                centerY = bounds.height - (topCenterOffset - topGap)
            }
        }

        let rectSize = ConfigTitlebarIconButton.rectSize
        let hitW = rectSize.width + ConfigTitlebarIconButton.visualInset.x * 2.0
        let hitH = rectSize.height + ConfigTitlebarIconButton.visualInset.y * 2.0
        let visualX = round(bounds.width - 2.0 - rectSize.width)
        // Snap bottom edge on half-point (1 px at 2x) so the 15x10.5 rect lands on exact pixels.
        let visualY = round((centerY - rectSize.height / 2.0) * 2.0) / 2.0
        toggleButton.frame = NSRect(
            x: visualX - ConfigTitlebarIconButton.visualInset.x,
            y: visualY - ConfigTitlebarIconButton.visualInset.y,
            width: hitW,
            height: hitH
        )
    }
}

private final class ConfigActionButton: NSButton {
    private var isHovered = false {
        didSet { updateTitleAppearance() }
    }
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        alignment = .left
        updateTitleAppearance()
    }

    override var title: String {
        didSet { updateTitleAppearance() }
    }

    override var isEnabled: Bool {
        didSet { updateTitleAppearance() }
    }

    private func updateTitleAppearance() {
        let color: NSColor = (isHovered && isEnabled) ? .secondaryLabelColor : .tertiaryLabelColor
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: color
        ]
        attributedTitle = NSAttributedString(string: title, attributes: attrs)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = tracking {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        if isEnabled && !isHidden {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }
}

// Interactive sharp square slot for configuring standalone #N menubar icons.
// In sequential mode, clicking toggles ON/OFF directly. In custom mode, clicking
// opens a #1..#9 / Off selector menu without adding an extra row column.
private final class ConfigMenubarBadgeSlotButton: NSView {
    private var moduleId: String = ""
    private var moduleTitle: String = ""
    private var isChecked = false
    private var isModuleEnabled = false
    private var isSupported = true
    private var isCustomMode = false
    private var displayNumber = 1
    private var badgeNumber: Int?
    private var isHovered = false {
        didSet { needsDisplay = true }
    }
    private var tracking: NSTrackingArea?

    var onToggle: ((String, Bool) -> Void)?
    var onSelectCustomNumber: ((String, Int?) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func configure(
        moduleId: String,
        title: String,
        isChecked: Bool,
        isModuleEnabled: Bool,
        isSupported: Bool,
        isCustomMode: Bool,
        displayNumber: Int,
        activeNumber: Int?
    ) {
        self.moduleId = moduleId
        self.moduleTitle = title
        self.isChecked = isChecked
        self.isModuleEnabled = isModuleEnabled
        self.isSupported = isSupported
        self.isCustomMode = isCustomMode
        self.displayNumber = displayNumber
        self.badgeNumber = activeNumber

        setAccessibilityLabel("\(title) menubar icon")
        if let active = activeNumber {
            setAccessibilityValue("Active #\(active)")
        } else if isChecked {
            setAccessibilityValue("Enabled (module disabled)")
        } else {
            setAccessibilityValue("Off")
        }

        if !isSupported {
            toolTip = nil
        } else if isCustomMode {
            toolTip = "Click to pick #1 to #9 or turn off for \(title)"
        } else if isChecked {
            toolTip = "Turn off #N menubar icon for \(title)"
        } else {
            toolTip = "Turn on #N menubar icon for \(title)"
        }

        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = tracking {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        if isSupported && !isHidden {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func mouseDown(with event: NSEvent) {
        guard isSupported else { return }
        if isCustomMode && !event.modifierFlags.contains(.option) {
            showCustomNumberMenu()
            return
        }
        onToggle?(moduleId, !isChecked)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard isSupported, isCustomMode else {
            super.rightMouseDown(with: event)
            return
        }
        showCustomNumberMenu()
    }

    private func showCustomNumberMenu() {
        let menu = NSMenu()
        let offItem = NSMenuItem(title: "Off", action: #selector(menuPickedOff(_:)), keyEquivalent: "")
        offItem.target = self
        offItem.state = isChecked ? .off : .on
        menu.addItem(offItem)
        menu.addItem(.separator())

        for n in 1...9 {
            let item = NSMenuItem(title: "#\(n)", action: #selector(menuPickedNumber(_:)), keyEquivalent: "")
            item.target = self
            item.tag = n
            item.state = (isChecked && displayNumber == n) ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 2), in: self)
    }

    @objc private func menuPickedOff(_ sender: NSMenuItem) {
        onSelectCustomNumber?(moduleId, nil)
    }

    @objc private func menuPickedNumber(_ sender: NSMenuItem) {
        onSelectCustomNumber?(moduleId, sender.tag)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let side: CGFloat = 14
        let square = CGRect(
            x: floor((bounds.width - side) / 2),
            y: floor((bounds.height - side) / 2),
            width: side,
            height: side
        )

        let isLight = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        let fillColor = isLight ? NSColor(white: 0.14, alpha: 1.0) : NSColor.white

        if let num = badgeNumber, isChecked && isModuleEnabled {
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setFillColor(fillColor.cgColor)
            ctx.fill(square)

            let text = "#\(num)"
            let fontSize: CGFloat = num >= 10 ? 6.8 : 8.2
            let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
            let attr = NSAttributedString(string: text, attributes: [
                .font: font,
                .foregroundColor: NSColor.black,
                .kern: -0.45
            ])
            let line = CTLineCreateWithAttributedString(attr)
            let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            ctx.setBlendMode(.destinationOut)
            let tx = square.minX + (square.width - glyphBounds.width) / 2.0 - glyphBounds.minX
            let ty = square.minY + (square.height - glyphBounds.height) / 2.0 - glyphBounds.minY
            ctx.textPosition = CGPoint(x: tx, y: ty)
            CTLineDraw(line, ctx)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        } else if isChecked && !isModuleEnabled {
            let dimmed = fillColor.withAlphaComponent(isHovered ? 0.65 : 0.45)
            ctx.setStrokeColor(dimmed.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(square.insetBy(dx: 0.5, dy: 0.5))

            let text = isCustomMode ? "#\(displayNumber)" : "#"
            let font = NSFont.monospacedDigitSystemFont(ofSize: 7.8, weight: .medium)
            let attr = NSAttributedString(string: text, attributes: [
                .font: font,
                .foregroundColor: dimmed,
                .kern: -0.4
            ])
            let line = CTLineCreateWithAttributedString(attr)
            let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            let tx = square.minX + (square.width - glyphBounds.width) / 2.0 - glyphBounds.minX
            let ty = square.minY + (square.height - glyphBounds.height) / 2.0 - glyphBounds.minY
            ctx.textPosition = CGPoint(x: tx, y: ty)
            CTLineDraw(line, ctx)
        } else {
            let strokeAlpha: CGFloat = isHovered ? 0.55 : 0.28
            ctx.setStrokeColor(fillColor.withAlphaComponent(strokeAlpha).cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(square.insetBy(dx: 0.5, dy: 0.5))
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

enum AppIconMode: String, CaseIterable {
    case auto
    case dark
    case light

    static let defaultsKey = "appIconMode"

    var label: String {
        switch self {
        case .auto: return "Auto"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

// Isolated Config module: manages adaptive dark/light app icon switching,
// app-wide login item registration, narrow 1-column Modules selector with
// open/close and menu hide/show toggles, and the Menubar icons configurator.
final class ConfigModule: NSObject, NSWindowDelegate, AppModule, ModuleToggleHostAware {
    let moduleId = "config"
    let menuTitle = "Config"
    var onWindowStateChanged: (() -> Void)?
    weak var toggleHost: ModuleToggleHost?

    private struct ModuleCellUI {
        let checkbox: NSButton
        let openButton: ConfigActionButton
        let slashLabel: NSTextField
        let hideButton: ConfigActionButton
        let noteLabel: NSTextField
    }

    private struct MenubarRowUI {
        let id: String
        let nameLabel: NSTextField
        let disabledLabel: NSTextField
        let badgeSlot: ConfigMenubarBadgeSlotButton
        let upButton: NSButton
        let downButton: NSButton
    }

    private static let windowWidth: CGFloat = 272

    private var window: NSWindow?
    private var titlebarToggle: ConfigTitlebarIconsController?
    private var rootContainer: ConfigFlippedView?
    private var mainContainer: ConfigFlippedView?
    private var menubarIconsContainer: ConfigFlippedView?

    private var iconModePopup: NSPopUpButton?
    private var loginCheckbox: NSButton?
    private var moduleOrder: [String] = []
    private var moduleCells: [String: ModuleCellUI] = [:]
    private var modulesHeaderLabel: NSTextField?
    private var separatorBox: NSBox?
    private var iconLabel: NSTextField?

    private var menubarHeaderLabel: NSTextField?
    private var numberingModePopup: NSPopUpButton?
    private var menubarRowsById: [String: MenubarRowUI] = [:]
    private var menubarFooterLabel: NSTextField?
    private var isShowingMenubarIcons = false

    private var appearanceObservation: NSKeyValueObservation?
    private var cachedDarkIcon: NSImage?
    private var cachedLightIcon: NSImage?
    private var dockImageView: NSImageView?

    var isWindowVisible: Bool {
        window?.isVisible == true
    }

    private var currentIconMode: AppIconMode {
        let raw = UserDefaults.standard.string(forKey: AppIconMode.defaultsKey) ?? AppIconMode.light.rawValue
        return AppIconMode(rawValue: raw) ?? .light
    }

    func start() {
        UserDefaults.standard.register(defaults: [
            AppIconMode.defaultsKey: AppIconMode.light.rawValue
        ])
        setupAppIconObservers()
        applyAppIcon()
    }

    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        if let existing = window {
            WindowPinHelper.sync(window: existing, moduleId: moduleId)
            selectCurrentIconMode()
            loginCheckbox?.state = isLoginItem() ? .on : .off
            syncModuleCheckboxes()
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            applyAppIcon()
            onWindowStateChanged?()
            return
        }
        buildWindow()
        applyAppIcon()
        onWindowStateChanged?()
    }

    func refreshModuleStates() {
        syncModuleCheckboxes()
    }

    private func syncModuleCheckboxes() {
        guard let descriptors = toggleHost?.primaryModuleDescriptors() else { return }
        for desc in descriptors {
            guard let cell = moduleCells[desc.id] else { continue }
            cell.checkbox.isEnabled = desc.isSupported
            cell.checkbox.state = (desc.isSupported && desc.isEnabled) ? .on : .off

            cell.openButton.isHidden = !desc.canOpen
            cell.openButton.isEnabled = desc.canOpen
            cell.openButton.title = desc.isWindowOpen ? "close" : "open"
            cell.openButton.toolTip = desc.isWindowOpen ? "Close \(desc.title)" : "Open \(desc.title)"
            cell.openButton.setAccessibilityLabel(desc.isWindowOpen ? "Close \(desc.title)" : "Open \(desc.title)")

            let showMenuToggle = desc.canHideInMenu && desc.canOpen
            cell.slashLabel.isHidden = !showMenuToggle
            cell.hideButton.isHidden = !showMenuToggle
            cell.hideButton.isEnabled = showMenuToggle
            cell.hideButton.title = desc.isHiddenInMenu ? "show" : "hide"
            cell.hideButton.toolTip = desc.isHiddenInMenu
                ? "Show \(desc.title) in menu"
                : "Hide \(desc.title) from menu"
            cell.hideButton.setAccessibilityLabel(desc.isHiddenInMenu ? "Show \(desc.title) in menu" : "Hide \(desc.title) from menu")

            let note = desc.statusNote ?? ""
            cell.noteLabel.stringValue = note
            cell.noteLabel.isHidden = note.isEmpty
            cell.noteLabel.toolTip = note.isEmpty ? nil : note
        }

        syncMenubarIconsView(descriptors: descriptors)

        if window != nil, isWindowVisible {
            relayout(descriptors: descriptors, recenter: false)
        }
    }

    private func syncMenubarIconsView(descriptors: [ModuleDescriptor]) {
        guard let host = toggleHost else { return }
        let eligible = descriptors.filter { $0.canHideInMenu }
        let eligibleIds = eligible.map { $0.id }
        let enabledModuleIds = Set(eligible.filter { $0.isEnabled && $0.isSupported }.map { $0.id })
        let settings = host.menubarIconSettings()
        let normalized = CoordinatorMenuLogic.normalizeMenubarIconSettings(settings, eligibleIds: eligibleIds)
        let badges = CoordinatorMenuLogic.resolvedMenubarIconBadges(
            settings: normalized,
            eligibleIds: eligibleIds,
            enabledModuleIds: enabledModuleIds
        )
        let activeNumberById = Dictionary(uniqueKeysWithValues: badges.map { ($0.moduleId, $0.number) })
        let numberMap = CoordinatorMenuLogic.displayNumberMap(
            settings: normalized,
            eligibleIds: eligibleIds,
            enabledModuleIds: enabledModuleIds
        )
        let descById = Dictionary(uniqueKeysWithValues: eligible.map { ($0.id, $0) })

        if let modePop = numberingModePopup,
           let modeIdx = MenubarNumberingMode.allCases.firstIndex(of: normalized.numberingMode) {
            modePop.selectItem(at: modeIdx)
        }

        let iconEnabledSet = Set(normalized.enabledIds)
        let isCustomMode = (normalized.numberingMode == .custom)
        let orderedIds = normalized.order

        for (idx, id) in orderedIds.enumerated() {
            guard let row = menubarRowsById[id], let desc = descById[id] else { continue }
            let isChecked = iconEnabledSet.contains(id)
            let modEnabled = desc.isEnabled && desc.isSupported
            let activeNumber = activeNumberById[id]
            let customNum = min(max(normalized.customNumbers[id] ?? (idx + 1), 1), 9)
            let shownNum = isCustomMode ? customNum : (activeNumber ?? numberMap[id] ?? (idx + 1))

            row.disabledLabel.isHidden = modEnabled
            row.badgeSlot.configure(
                moduleId: id,
                title: desc.title,
                isChecked: isChecked,
                isModuleEnabled: modEnabled,
                isSupported: desc.isSupported,
                isCustomMode: isCustomMode,
                displayNumber: shownNum,
                activeNumber: activeNumber
            )

            row.upButton.isEnabled = idx > 0
            row.downButton.isEnabled = idx < orderedIds.count - 1
        }
    }

    func windowWillClose(_ notification: Notification) {
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    private func buildWindow() {
        let descriptors = toggleHost?.primaryModuleDescriptors() ?? []
        let initialWidth = Self.windowWidth
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = "Config"
        w.delegate = self
        w.isReleasedWhenClosed = false
        WindowPinHelper.attach(to: w, moduleId: moduleId)

        let titleToggle = ConfigTitlebarIconsController(window: w)
        titleToggle.onToggled = { [weak self] in
            self?.toggleMenubarIconsView()
        }
        w.addTitlebarAccessoryViewController(titleToggle)
        self.titlebarToggle = titleToggle

        let root = ConfigFlippedView(frame: NSRect(x: 0, y: 0, width: initialWidth, height: 220))
        w.contentView = root
        self.rootContainer = root

        // Main Config view
        let mainView = ConfigFlippedView(frame: root.bounds)
        root.addSubview(mainView)
        self.mainContainer = mainView

        moduleOrder.removeAll()
        moduleCells.removeAll()

        if !descriptors.isEmpty {
            let modTitle = NSTextField(labelWithString: "Modules")
            modTitle.font = .boldSystemFont(ofSize: 12)
            mainView.addSubview(modTitle)
            self.modulesHeaderLabel = modTitle

            for desc in descriptors {
                moduleOrder.append(desc.id)
                let note = desc.statusNote ?? ""

                let cb = NSButton(checkboxWithTitle: desc.title, target: self, action: #selector(toggledModule(_:)))
                cb.isEnabled = desc.isSupported
                cb.state = (desc.isSupported && desc.isEnabled) ? .on : .off
                cb.identifier = NSUserInterfaceItemIdentifier(desc.id)
                mainView.addSubview(cb)

                let openBtn = ConfigActionButton(frame: .zero)
                openBtn.title = desc.isWindowOpen ? "close" : "open"
                openBtn.target = self
                openBtn.action = #selector(openedOrClosedModule(_:))
                openBtn.identifier = NSUserInterfaceItemIdentifier(desc.id)
                openBtn.isHidden = !desc.canOpen
                openBtn.isEnabled = desc.canOpen
                mainView.addSubview(openBtn)

                let slash = NSTextField(labelWithString: "/")
                slash.font = .systemFont(ofSize: 11)
                slash.textColor = .tertiaryLabelColor
                slash.isHidden = !(desc.canHideInMenu && desc.canOpen)
                mainView.addSubview(slash)

                let hideBtn = ConfigActionButton(frame: .zero)
                hideBtn.title = desc.isHiddenInMenu ? "show" : "hide"
                hideBtn.target = self
                hideBtn.action = #selector(toggledHideInMenu(_:))
                hideBtn.identifier = NSUserInterfaceItemIdentifier(desc.id)
                hideBtn.isHidden = !(desc.canHideInMenu && desc.canOpen)
                hideBtn.isEnabled = desc.canHideInMenu && desc.canOpen
                mainView.addSubview(hideBtn)

                let noteLabel = NSTextField(labelWithString: note)
                noteLabel.font = .systemFont(ofSize: 10.5)
                noteLabel.textColor = .secondaryLabelColor
                noteLabel.alignment = .right
                noteLabel.lineBreakMode = .byTruncatingTail
                noteLabel.isHidden = note.isEmpty
                noteLabel.toolTip = note.isEmpty ? nil : note
                mainView.addSubview(noteLabel)

                moduleCells[desc.id] = ModuleCellUI(
                    checkbox: cb,
                    openButton: openBtn,
                    slashLabel: slash,
                    hideButton: hideBtn,
                    noteLabel: noteLabel
                )
            }

            let sep = NSBox(frame: NSRect(x: 18, y: 0, width: initialWidth - 36, height: 1))
            sep.boxType = .separator
            mainView.addSubview(sep)
            self.separatorBox = sep
        }

        let iconLbl = NSTextField(labelWithString: "App icon")
        iconLbl.font = .systemFont(ofSize: 12)
        mainView.addSubview(iconLbl)
        self.iconLabel = iconLbl

        let iconPop = NSPopUpButton(frame: NSRect(x: 82, y: 0, width: 84, height: 22), pullsDown: false)
        iconPop.controlSize = .small
        iconPop.font = .systemFont(ofSize: 11.5)
        for mode in AppIconMode.allCases {
            iconPop.addItem(withTitle: mode.label)
            iconPop.lastItem?.representedObject = mode.rawValue
        }
        iconPop.target = self
        iconPop.action = #selector(iconModeChanged(_:))
        mainView.addSubview(iconPop)
        self.iconModePopup = iconPop
        selectCurrentIconMode()

        let login = NSButton(checkboxWithTitle: "Start on login", target: self, action: #selector(toggledLogin(_:)))
        login.state = isLoginItem() ? .on : .off
        mainView.addSubview(login)
        self.loginCheckbox = login

        // Menubar icons view (toggled via titlebar rectangle button)
        let iconsView = ConfigFlippedView(frame: root.bounds)
        iconsView.isHidden = true
        root.addSubview(iconsView)
        self.menubarIconsContainer = iconsView

        let mbHeader = NSTextField(labelWithString: "Menubar icons")
        mbHeader.font = .boldSystemFont(ofSize: 12)
        iconsView.addSubview(mbHeader)
        self.menubarHeaderLabel = mbHeader

        let modePop = NSPopUpButton(frame: .zero, pullsDown: false)
        modePop.controlSize = .small
        modePop.font = .systemFont(ofSize: 11.5)
        for mode in MenubarNumberingMode.allCases {
            modePop.addItem(withTitle: mode.label)
            modePop.lastItem?.representedObject = mode.rawValue
        }
        modePop.target = self
        modePop.action = #selector(menubarNumberingModeChanged(_:))
        iconsView.addSubview(modePop)
        self.numberingModePopup = modePop

        menubarRowsById.removeAll()
        for desc in descriptors where desc.canHideInMenu {
            let nameLbl = NSTextField(labelWithString: desc.title)
            nameLbl.font = .systemFont(ofSize: 13)
            nameLbl.textColor = .labelColor
            iconsView.addSubview(nameLbl)

            let disLbl = NSTextField(labelWithString: "(disabled)")
            disLbl.font = .systemFont(ofSize: 10.5)
            disLbl.textColor = .tertiaryLabelColor
            disLbl.isHidden = true
            iconsView.addSubview(disLbl)

            let slotBtn = ConfigMenubarBadgeSlotButton(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
            slotBtn.onToggle = { [weak self] moduleId, enabled in
                self?.setMenubarIconEnabled(enabled, for: moduleId)
            }
            slotBtn.onSelectCustomNumber = { [weak self] moduleId, number in
                self?.setMenubarIconCustomSelection(number, for: moduleId)
            }
            iconsView.addSubview(slotBtn)

            let upBtn = makeReorderButton(symbolName: "chevron.up", fallbackTitle: "^", id: desc.id, action: #selector(moveMenubarRowUp(_:)))
            upBtn.toolTip = "Move \(desc.title) up"
            iconsView.addSubview(upBtn)

            let downBtn = makeReorderButton(symbolName: "chevron.down", fallbackTitle: "v", id: desc.id, action: #selector(moveMenubarRowDown(_:)))
            downBtn.toolTip = "Move \(desc.title) down"
            iconsView.addSubview(downBtn)

            menubarRowsById[desc.id] = MenubarRowUI(
                id: desc.id,
                nameLabel: nameLbl,
                disabledLabel: disLbl,
                badgeSlot: slotBtn,
                upButton: upBtn,
                downButton: downBtn
            )
        }

        let mbFooter = NSTextField(labelWithString: "Click any #N icon to open or hide its window.")
        mbFooter.font = .systemFont(ofSize: 10.5)
        mbFooter.textColor = .tertiaryLabelColor
        iconsView.addSubview(mbFooter)
        self.menubarFooterLabel = mbFooter

        self.window = w
        isShowingMenubarIcons = false
        titleToggle.setActive(false)
        syncModuleCheckboxes()
        relayout(descriptors: descriptors, recenter: true)
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeReorderButton(symbolName: String, fallbackTitle: String, id: String, action: Selector) -> NSButton {
        let btn = NSButton(title: "", target: self, action: action)
        btn.bezelStyle = .rounded
        btn.controlSize = .small
        btn.identifier = NSUserInterfaceItemIdentifier(id)
        if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
            btn.image = sym.withSymbolConfiguration(cfg) ?? sym
            btn.imagePosition = .imageOnly
        } else {
            btn.title = fallbackTitle
        }
        return btn
    }

    private func relayout(descriptors: [ModuleDescriptor], recenter: Bool) {
        guard let w = window else { return }
        let width = Self.windowWidth
        let leftMargin: CGFloat = 18
        let usableWidth = width - leftMargin * 2
        let rightEdge = width - leftMargin

        // Layout main Config view (narrow 1-column module list matching 2.5 proportions)
        var mainY: CGFloat = 16
        if !descriptors.isEmpty {
            modulesHeaderLabel?.frame = NSRect(x: leftMargin, y: mainY, width: usableWidth, height: 18)
            mainY += 24

            let descById = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.id, $0) })
            for id in moduleOrder {
                guard let cell = moduleCells[id] else { continue }
                let desc = descById[id]
                let canOpen = desc?.canOpen ?? false
                let canHide = (desc?.canHideInMenu ?? false) && canOpen
                let note = desc?.statusNote ?? ""

                let cbWidth = min(ceil(cell.checkbox.fittingSize.width), usableWidth)
                cell.checkbox.frame = NSRect(x: leftMargin, y: mainY, width: cbWidth, height: 20)

                var cursorX = leftMargin + cbWidth + 6
                if canOpen {
                    let openW = ceil(cell.openButton.fittingSize.width)
                    cell.openButton.frame = NSRect(x: cursorX, y: mainY + 2, width: openW, height: 16)
                    cursorX += openW + 2
                } else {
                    cell.openButton.frame = .zero
                }

                if canHide {
                    let slashW: CGFloat = 7
                    cell.slashLabel.frame = NSRect(x: cursorX, y: mainY + 2, width: slashW, height: 16)
                    cursorX += slashW + 2
                    let hideW = ceil(cell.hideButton.fittingSize.width)
                    cell.hideButton.frame = NSRect(x: cursorX, y: mainY + 2, width: hideW, height: 16)
                    cursorX += hideW + 4
                } else {
                    cell.slashLabel.frame = .zero
                    cell.hideButton.frame = .zero
                }

                let noteW = max(0, rightEdge - cursorX)
                cell.noteLabel.frame = NSRect(x: cursorX, y: mainY + 3, width: noteW, height: 14)
                if !note.isEmpty && noteW < 20 {
                    cell.noteLabel.isHidden = true
                }

                mainY += 24
            }

            mainY += 8
            separatorBox?.frame = NSRect(x: leftMargin, y: mainY, width: usableWidth, height: 1)
            mainY += 14
        }

        iconLabel?.frame = NSRect(x: leftMargin, y: mainY + 2, width: 58, height: 16)
        iconModePopup?.frame = NSRect(x: leftMargin + 64, y: mainY, width: 84, height: 21)
        mainY += 28
        loginCheckbox?.frame = NSRect(x: leftMargin, y: mainY, width: usableWidth, height: 20)
        mainY += 34

        // Layout Menubar icons view
        var mbY: CGFloat = 16
        menubarHeaderLabel?.frame = NSRect(x: leftMargin, y: mbY, width: usableWidth, height: 18)
        mbY += 24
        numberingModePopup?.frame = NSRect(x: leftMargin, y: mbY, width: min(200, usableWidth), height: 21)
        mbY += 30

        let eligibleIds = descriptors.filter { $0.canHideInMenu }.map { $0.id }
        let orderedIconIds: [String]
        if let host = toggleHost {
            orderedIconIds = CoordinatorMenuLogic.normalizeMenubarIconSettings(
                host.menubarIconSettings(),
                eligibleIds: eligibleIds
            ).order
        } else {
            orderedIconIds = eligibleIds
        }

        for id in orderedIconIds {
            guard let row = menubarRowsById[id] else { continue }
            let downX = rightEdge - 22
            let upX = downX - 24
            let slotX = upX - 10 - 18

            let nameW = min(ceil(row.nameLabel.fittingSize.width), 120)
            row.nameLabel.frame = NSRect(x: leftMargin, y: mbY + 3, width: nameW, height: 17)

            let disX = leftMargin + nameW + 6
            let disW = max(0, min(64, slotX - disX - 6))
            row.disabledLabel.frame = NSRect(x: disX, y: mbY + 5, width: disW, height: 14)

            row.badgeSlot.frame = NSRect(x: slotX, y: mbY + 3, width: 18, height: 18)
            row.upButton.frame = NSRect(x: upX, y: mbY + 2, width: 22, height: 20)
            row.downButton.frame = NSRect(x: downX, y: mbY + 2, width: 22, height: 20)

            mbY += 26
        }

        mbY += 8
        menubarFooterLabel?.frame = NSRect(x: leftMargin, y: mbY, width: usableWidth, height: 15)
        mbY += 28

        let activeHeight = isShowingMenubarIcons ? mbY : mainY
        let contentSize = NSSize(width: width, height: activeHeight)
        mainContainer?.frame = NSRect(origin: .zero, size: NSSize(width: width, height: mainY))
        menubarIconsContainer?.frame = NSRect(origin: .zero, size: NSSize(width: width, height: mbY))
        mainContainer?.isHidden = isShowingMenubarIcons
        menubarIconsContainer?.isHidden = !isShowingMenubarIcons

        let oldFrame = w.frame
        let frameSize = w.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize)).size
        if recenter {
            w.setContentSize(contentSize)
            w.center()
        } else {
            let newOriginY = oldFrame.maxY - frameSize.height
            w.setFrame(NSRect(x: oldFrame.origin.x, y: newOriginY, width: frameSize.width, height: frameSize.height), display: true)
        }
    }

    private func toggleMenubarIconsView() {
        isShowingMenubarIcons.toggle()
        titlebarToggle?.setActive(isShowingMenubarIcons, animated: true)
        let descriptors = toggleHost?.primaryModuleDescriptors() ?? []
        syncMenubarIconsView(descriptors: descriptors)
        relayout(descriptors: descriptors, recenter: false)
    }

    @objc private func toggledModule(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let wantEnabled = (sender.state == .on)
        let applied = toggleHost?.setPrimaryModule(id, enabled: wantEnabled) ?? false
        if !applied {
            sender.state = wantEnabled ? .off : .on
        }
        syncModuleCheckboxes()
    }

    @objc private func openedOrClosedModule(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        if let desc = toggleHost?.primaryModuleDescriptors().first(where: { $0.id == id }),
           desc.isWindowOpen {
            toggleHost?.closePrimaryModule(id)
        } else {
            toggleHost?.openPrimaryModule(id)
        }
    }

    @objc private func toggledHideInMenu(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        guard let desc = toggleHost?.primaryModuleDescriptors().first(where: { $0.id == id }) else { return }
        toggleHost?.setPrimaryModule(id, hiddenInMenu: !desc.isHiddenInMenu)
    }

    @objc private func menubarNumberingModeChanged(_ sender: NSPopUpButton) {
        guard let host = toggleHost,
              let raw = sender.selectedItem?.representedObject as? String,
              let mode = MenubarNumberingMode(rawValue: raw) else { return }
        var settings = host.menubarIconSettings()
        settings.numberingMode = mode
        host.updateMenubarIconSettings(settings)
    }

    private func setMenubarIconEnabled(_ enabled: Bool, for id: String) {
        guard let host = toggleHost else { return }
        let eligibleIds = host.primaryModuleDescriptors().filter { $0.canHideInMenu }.map { $0.id }
        var settings = host.menubarIconSettings()
        CoordinatorMenuLogic.setMenubarIconEnabled(enabled, for: id, in: &settings, eligibleIds: eligibleIds)
        host.updateMenubarIconSettings(settings)
    }

    private func setMenubarIconCustomSelection(_ number: Int?, for id: String) {
        guard let host = toggleHost else { return }
        let eligibleIds = host.primaryModuleDescriptors().filter { $0.canHideInMenu }.map { $0.id }
        var settings = host.menubarIconSettings()
        if let num = number {
            CoordinatorMenuLogic.setCustomNumber(num, for: id, in: &settings, eligibleIds: eligibleIds)
            CoordinatorMenuLogic.setMenubarIconEnabled(true, for: id, in: &settings, eligibleIds: eligibleIds)
        } else {
            CoordinatorMenuLogic.setMenubarIconEnabled(false, for: id, in: &settings, eligibleIds: eligibleIds)
        }
        host.updateMenubarIconSettings(settings)
    }

    @objc private func moveMenubarRowUp(_ sender: NSButton) {
        moveMenubarRow(sender, direction: -1)
    }

    @objc private func moveMenubarRowDown(_ sender: NSButton) {
        moveMenubarRow(sender, direction: 1)
    }

    private func moveMenubarRow(_ sender: NSButton, direction: Int) {
        guard let host = toggleHost,
              let id = sender.identifier?.rawValue else { return }
        let eligibleIds = host.primaryModuleDescriptors().filter { $0.canHideInMenu }.map { $0.id }
        var settings = host.menubarIconSettings()
        if CoordinatorMenuLogic.moveMenubarModule(id: id, direction: direction, in: &settings, eligibleIds: eligibleIds) {
            host.updateMenubarIconSettings(settings)
        }
    }

    private func isLoginItem() -> Bool {
        if #available(macOS 13.0, *) {
            return modernLoginEnabled()
        } else {
            return legacyLoginItemEnabled()
        }
    }

    private func setLoginItem(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            modernSetLogin(enabled: enabled)
        } else {
            setLegacyLoginItem(enabled)
        }
    }

    @available(macOS 13.0, *)
    private func modernLoginEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    @available(macOS 13.0, *)
    private func modernSetLogin(enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSSound.beep()
        }
    }

    // macOS 11/12 fallback: LSSharedFileList login items.
    private func loginItemsList() -> LSSharedFileList? {
        LSSharedFileListCreate(nil, kLSSharedFileListSessionLoginItems.takeRetainedValue(), nil)?.takeRetainedValue()
    }

    private func legacyLoginItemEnabled() -> Bool {
        guard let list = loginItemsList() else { return false }
        let items = LSSharedFileListCopySnapshot(list, nil)?.takeRetainedValue() as? [LSSharedFileListItem] ?? []
        let appURL = Bundle.main.bundleURL as URL
        for item in items {
            var resolved: Unmanaged<CFURL>?
            if LSSharedFileListItemResolve(item, 0, &resolved, nil) == noErr,
               let url = resolved?.takeRetainedValue() as URL?,
               url == appURL {
                return true
            }
        }
        return false
    }

    private func setLegacyLoginItem(_ enabled: Bool) {
        guard let list = loginItemsList() else { NSSound.beep(); return }
        let appURL = Bundle.main.bundleURL as CFURL
        if enabled {
            LSSharedFileListInsertItemURL(list, kLSSharedFileListItemBeforeFirst.takeRetainedValue(), nil, nil, appURL, nil, nil)
        } else {
            let items = LSSharedFileListCopySnapshot(list, nil)?.takeRetainedValue() as? [LSSharedFileListItem] ?? []
            let target = Bundle.main.bundleURL
            for item in items {
                var resolved: Unmanaged<CFURL>?
                if LSSharedFileListItemResolve(item, 0, &resolved, nil) == noErr,
                   let url = resolved?.takeRetainedValue() as URL?,
                   url == target {
                    LSSharedFileListItemRemove(list, item)
                }
            }
        }
    }

    @objc private func toggledLogin(_ sender: NSButton) {
        setLoginItem(sender.state == .on)
        sender.state = isLoginItem() ? .on : .off
    }

    private func setupAppIconObservers() {
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.applyAppIcon()
            }
        }
        let distCenter = DistributedNotificationCenter.default()
        distCenter.addObserver(
            self,
            selector: #selector(systemThemeChanged),
            name: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
        distCenter.addObserver(
            self,
            selector: #selector(systemThemeChanged),
            name: Notification.Name("AppleIconAppearanceThemeChangedNotification"),
            object: nil
        )
    }

    @objc private func systemThemeChanged(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.applyAppIcon()
        }
    }

    private func isSystemDarkMode() -> Bool {
        if let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain) {
            if let iconTheme = global["AppleIconAppearanceTheme"] as? String {
                if iconTheme.localizedCaseInsensitiveContains("Dark") {
                    return true
                }
                if iconTheme.localizedCaseInsensitiveContains("Light") {
                    return false
                }
            }
            if let style = global["AppleInterfaceStyle"] as? String {
                return style.caseInsensitiveCompare("Dark") == .orderedSame
            }
            return false
        }
        return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func loadBundledIcon(dark: Bool) -> NSImage? {
        if dark {
            if let cached = cachedDarkIcon { return cached }
            let url = Bundle.main.url(forResource: "AppIconDark", withExtension: "icns")
                ?? Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
            if let url = url, let img = NSImage(contentsOf: url) {
                cachedDarkIcon = img
                return img
            }
        } else {
            if let cached = cachedLightIcon { return cached }
            if let url = Bundle.main.url(forResource: "AppIconLight", withExtension: "icns"),
               let img = NSImage(contentsOf: url) {
                cachedLightIcon = img
                return img
            }
        }
        return nil
    }

    func applyAppIcon() {
        let useDark: Bool
        switch currentIconMode {
        case .auto:
            useDark = isSystemDarkMode()
        case .dark:
            useDark = true
        case .light:
            useDark = false
        }
        guard let img = loadBundledIcon(dark: useDark) else { return }
        NSApp.applicationIconImage = img

        // Render directly into NSDockTile.contentView so macOS Dock force-dark-icons
        // does not re-shade our slate #3D5462 dark icon (or override an explicit Light
        // selection) into a near-black background.
        let tile = NSApp.dockTile
        let view: NSImageView
        if let existing = dockImageView {
            view = existing
        } else {
            let iv = NSImageView(frame: NSRect(origin: .zero, size: tile.size))
            iv.imageScaling = .scaleProportionallyUpOrDown
            dockImageView = iv
            view = iv
        }
        view.frame = NSRect(origin: .zero, size: tile.size)
        view.image = img
        if tile.contentView !== view {
            tile.contentView = view
        }
        view.needsDisplay = true
        tile.display()
    }

    private func selectCurrentIconMode() {
        guard let pop = iconModePopup else { return }
        if let idx = AppIconMode.allCases.firstIndex(of: currentIconMode) {
            pop.selectItem(at: idx)
        }
    }

    @objc private func iconModeChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let mode = AppIconMode(rawValue: raw) else { return }
        UserDefaults.standard.set(mode.rawValue, forKey: AppIconMode.defaultsKey)
        applyAppIcon()
    }
}
