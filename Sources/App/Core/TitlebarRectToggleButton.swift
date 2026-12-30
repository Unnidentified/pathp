import Cocoa

// Shared sharp 15x10.5 pt (30x21 px at 2x) animated rectangle toggle button used in
// Config and papers titlebars beside WindowPinHelper.
final class TitlebarRectToggleButton: NSView {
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

    private var currentGap: CGFloat = 0
    private var currentColorT: CGFloat = 0
    private var currentScale: CGFloat = 1.0

    private var animatingToTarget = false
    private var transStartTime: CFTimeInterval = 0
    private var transDuration: CFTimeInterval = 0.22
    private var transStartGap: CGFloat = 0
    private var transTargetGap: CGFloat = 0
    private var transStartColorT: CGFloat = 0
    private var transTargetColorT: CGFloat = 0
    private var transStartScale: CGFloat = 1.0
    private var transTargetScale: CGFloat = 1.0

    var activeAccessibilityValue = "Active"
    var inactiveAccessibilityValue = "Inactive"
    var onActivated: (() -> Void)?

    static func alignedCenterY(in view: NSView, window: NSWindow?) -> CGFloat {
        let bounds = view.bounds
        var centerY = bounds.height - 16
        if let win = window ?? view.window,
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
        return centerY
    }

    static func frame(rightEdgeX: CGFloat, centerY: CGFloat) -> NSRect {
        let hitW = rectSize.width + visualInset.x * 2.0
        let hitH = rectSize.height + visualInset.y * 2.0
        let visualX = round(rightEdgeX - rectSize.width)
        // Snap bottom edge on half-point (1 px at 2x) so the 15x10.5 rect lands on exact pixels.
        let visualY = round((centerY - rectSize.height / 2.0) * 2.0) / 2.0
        return NSRect(
            x: visualX - visualInset.x,
            y: visualY - visualInset.y,
            width: hitW,
            height: hitH
        )
    }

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
        setAccessibilityValue(active ? activeAccessibilityValue : inactiveAccessibilityValue)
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
                animatingToTarget = false
                transStartTime = CACurrentMediaTime()
                transStartScale = currentScale
                transTargetScale = Self.pressedScale
                transStartColorT = currentColorT
                transTargetColorT = 1.0
                transDuration = 0.16
                startTimer()
            } else {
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
                    setAccessibilityValue(nextActive ? activeAccessibilityValue : inactiveAccessibilityValue)
                    if reduceMotion {
                        stopTimer()
                        animatingToTarget = false
                        currentGap = nextActive ? Self.settledGap : 0.0
                        currentColorT = nextActive ? 1.0 : 0.0
                        currentScale = 1.0
                        renderLayers()
                    } else if nextActive {
                        beginEaseTransition(
                            targetGap: Self.settledGap,
                            targetColorT: 1.0,
                            targetScale: 1.0,
                            duration: 0.24
                        )
                    } else {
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
