import Cocoa

private final class PathcopDisclosureButton: NSButton {
    private let chevronLayer = CAShapeLayer()
    private(set) var isExpanded = false
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        wantsLayer = true
        focusRingType = .none

        let path = CGMutablePath()
        path.move(to: CGPoint(x: -1.8, y: 3.6))
        path.addLine(to: CGPoint(x: 2.0, y: 0.0))
        path.addLine(to: CGPoint(x: -1.8, y: -3.6))

        chevronLayer.path = path
        chevronLayer.fillColor = nil
        chevronLayer.lineWidth = 1.55
        chevronLayer.lineCap = .round
        chevronLayer.lineJoin = .round
        chevronLayer.bounds = CGRect(x: -6, y: -6, width: 12, height: 12)
        chevronLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        chevronLayer.isGeometryFlipped = true
        layer?.addSublayer(chevronLayer)
        updateColors()
    }

    override func draw(_ dirtyRect: NSRect) {
        // Rendered purely via chevronLayer so NSButtonCell never paints over animations.
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chevronLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateColors()
    }

    override func mouseDown(with event: NSEvent) {
        updateColors(pressed: true)
        super.mouseDown(with: event)
        updateColors(pressed: false)
    }

    private func updateColors(pressed: Bool = false) {
        var resolved: CGColor = NSColor.secondaryLabelColor.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = (pressed || isHovered) ? NSColor.labelColor : NSColor.secondaryLabelColor
            resolved = color.cgColor
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chevronLayer.strokeColor = resolved
        CATransaction.commit()
    }

    func setExpanded(_ expanded: Bool, animated: Bool, duration: TimeInterval = 0.13) {
        let targetAngle: CGFloat = expanded ? .pi / 2 : 0
        let changed = (expanded != isExpanded)
        isExpanded = expanded
        state = expanded ? .on : .off
        setAccessibilityValue(expanded ? "expanded" : "collapsed")

        if !animated || !changed {
            chevronLayer.removeAnimation(forKey: "chevronRotation")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            chevronLayer.transform = CATransform3DMakeRotation(targetAngle, 0, 0, 1)
            CATransaction.commit()
            return
        }

        let currentAngle: CGFloat
        if let pres = chevronLayer.presentation(),
           let zVal = pres.value(forKeyPath: "transform.rotation.z") as? CGFloat {
            currentAngle = zVal
        } else {
            currentAngle = expanded ? 0 : .pi / 2
        }

        let anim = CABasicAnimation(keyPath: "transform.rotation.z")
        anim.fromValue = currentAngle
        anim.toValue = targetAngle
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        anim.isRemovedOnCompletion = true

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chevronLayer.transform = CATransform3DMakeRotation(targetAngle, 0, 0, 1)
        chevronLayer.add(anim, forKey: "chevronRotation")
        CATransaction.commit()
    }
}

private final class PathcopFlippedView: NSView {
    override var isFlipped: Bool { true }
}

// Isolated pathcop module: owns FinderSync extension lifecycle, prefs.json
// sharing/migration, and the pathcop settings window.
final class PathcopModule: NSObject, NSWindowDelegate, AppModule {
    let moduleId = "pathcop"
    let menuTitle = "pathcop"
    var onWindowStateChanged: (() -> Void)?

    private var window: NSWindow?
    private let extID = "com.gefaass.pathp.ext"
    private var extensionStopped = true

    private let prefsDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/pathp", isDirectory: true)
    private var prefsURL: URL {
        prefsDir.appendingPathComponent("prefs.json")
    }

    private struct Prefs: Codable {
        var enabled: Bool = true
        var copyPath: Bool = true
        var copyTree: Bool = true
        var copyContents: Bool = true
        var copyFilename: Bool = true
        var pathQuoteSpaces: Bool = true
        var pathMultiline: Bool = false
        var treeIncludeDates: Bool = true
        var treeIncludeHidden: Bool = false
        var contentsMarkdownFences: Bool = true
        var contentsIncludeHidden: Bool = false
        var filenameKeepExtension: Bool = true
        var filenameMultiline: Bool = false

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
            self.copyPath = (try? c.decode(Bool.self, forKey: .copyPath)) ?? true
            self.copyTree = (try? c.decode(Bool.self, forKey: .copyTree)) ?? true
            self.copyContents = (try? c.decode(Bool.self, forKey: .copyContents)) ?? true
            self.copyFilename = (try? c.decode(Bool.self, forKey: .copyFilename)) ?? true
            self.pathQuoteSpaces = (try? c.decode(Bool.self, forKey: .pathQuoteSpaces)) ?? true
            self.pathMultiline = (try? c.decode(Bool.self, forKey: .pathMultiline)) ?? false
            self.treeIncludeDates = (try? c.decode(Bool.self, forKey: .treeIncludeDates)) ?? true
            self.treeIncludeHidden = (try? c.decode(Bool.self, forKey: .treeIncludeHidden)) ?? false
            self.contentsMarkdownFences = (try? c.decode(Bool.self, forKey: .contentsMarkdownFences)) ?? true
            self.contentsIncludeHidden = (try? c.decode(Bool.self, forKey: .contentsIncludeHidden)) ?? false
            self.filenameKeepExtension = (try? c.decode(Bool.self, forKey: .filenameKeepExtension)) ?? true
            self.filenameMultiline = (try? c.decode(Bool.self, forKey: .filenameMultiline)) ?? false
        }
    }

    private struct OptionRowUI {
        let key: String
        let arrowButton: PathcopDisclosureButton
        let mainCheckbox: NSButton
        let submenuContainer: NSView
        let subCheckboxes: [NSButton]
        let submenuHeight: CGFloat
    }

    private var titleLabel: NSTextField!
    private var optionRows: [OptionRowUI] = []
    private var expandedRows: Set<String> = []
    private var hintLabel: NSTextField!
    private var quitButton: NSButton!
    private var layoutGeneration = 0

    var isWindowVisible: Bool {
        window?.isVisible == true
    }

    var isModuleRunning: Bool {
        !extensionStopped || isWindowVisible
    }

    func start() {
        var initial = loadPrefs()
        initial.enabled = true
        savePrefs(initial)
        enableExtension()
    }

    func enableModule() {
        var prefs = loadPrefs()
        prefs.enabled = true
        savePrefs(prefs)
        enableExtension()
    }

    func disableModule() {
        var prefs = loadPrefs()
        prefs.enabled = false
        savePrefs(prefs)
        disableAndStopExtension(wait: false)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        if extensionStopped {
            enableExtension()
        }
        if let existing = window {
            let wasHidden = !existing.isVisible
            if wasHidden {
                expandedRows.removeAll()
                syncControlsFromPrefs()
                layoutWindow(animated: false)
            } else {
                syncControlsFromPrefs()
            }
            WindowPinHelper.sync(window: existing, moduleId: moduleId)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            onWindowStateChanged?()
            return
        }
        buildWindow()
        onWindowStateChanged?()
    }

    func stopForAppTermination(isSystemShutdown: Bool) {
        // Leave the extension enabled during logout/reboot (if module is enabled).
        // When the user explicitly quits, disable and stop the extension process so
        // the Finder context menu disappears right away.
        guard !isSystemShutdown else { return }
        disableAndStopExtension(wait: true)
    }

    func windowWillClose(_ notification: Notification) {
        expandedRows.removeAll()
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    private func runTool(_ path: String, _ args: [String], wait: Bool = false) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        try? task.run()
        if wait { task.waitUntilExit() }
    }

    private func enableExtension() {
        extensionStopped = false
        runTool("/usr/bin/pluginkit", ["-e", "use", "-i", extID])
        onWindowStateChanged?()
    }

    private func disableAndStopExtension(wait: Bool) {
        extensionStopped = true
        runTool("/usr/bin/pluginkit", ["-e", "ignore", "-i", extID], wait: wait)
        runTool("/usr/bin/pkill", ["-x", "pathext"], wait: wait)
    }

    private func loadPrefs() -> Prefs {
        // Migrate from older pathcop or CopyPath locations once.
        let fm = FileManager.default
        let support = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        if !fm.fileExists(atPath: prefsURL.path) {
            for legacy in ["pathcop/prefs.json", "CopyPath/prefs.json"] {
                let oldURL = support.appendingPathComponent(legacy)
                if fm.fileExists(atPath: oldURL.path) {
                    try? fm.createDirectory(at: prefsDir, withIntermediateDirectories: true)
                    try? fm.copyItem(at: oldURL, to: prefsURL)
                    break
                }
            }
        }
        if let data = try? Data(contentsOf: prefsURL),
           let p = try? JSONDecoder().decode(Prefs.self, from: data) {
            return p
        }
        return Prefs()
    }

    private func savePrefs(_ p: Prefs) {
        try? FileManager.default.createDirectory(at: prefsDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(p) {
            try? data.write(to: prefsURL, options: .atomic)
        }
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name("com.gefaass.pathp.prefsChanged"),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    private func makeRow(
        key: String,
        title: String,
        subItems: [(id: String, title: String)],
        in container: NSView
    ) -> OptionRowUI {
        let arrow = PathcopDisclosureButton(frame: .zero)
        arrow.setExpanded(false, animated: false)
        arrow.identifier = NSUserInterfaceItemIdentifier("arrow.\(key)")
        arrow.target = self
        arrow.action = #selector(disclosureToggled(_:))
        arrow.setAccessibilityLabel("Toggle \(title) options")
        container.addSubview(arrow)

        let main = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggled(_:)))
        main.identifier = NSUserInterfaceItemIdentifier(key)
        container.addSubview(main)

        let subContainer = PathcopFlippedView(frame: .zero)
        subContainer.wantsLayer = true
        subContainer.layer?.masksToBounds = true
        subContainer.alphaValue = 0
        subContainer.isHidden = true
        container.addSubview(subContainer)

        var subs: [NSButton] = []
        for (idx, item) in subItems.enumerated() {
            let cb = NSButton(checkboxWithTitle: item.title, target: self, action: #selector(toggled(_:)))
            cb.controlSize = .small
            cb.font = .systemFont(ofSize: 12)
            cb.identifier = NSUserInterfaceItemIdentifier(item.id)
            cb.frame = NSRect(x: 0, y: CGFloat(idx) * 21 + 2, width: 198, height: 18)
            subContainer.addSubview(cb)
            subs.append(cb)
        }

        let subHeight = CGFloat(subItems.count) * 21 + 4
        return OptionRowUI(
            key: key,
            arrowButton: arrow,
            mainCheckbox: main,
            submenuContainer: subContainer,
            subCheckboxes: subs,
            submenuHeight: subHeight
        )
    }

    private func buildWindow() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 264, height: 274),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = "pathcop"
        w.delegate = self
        w.isReleasedWhenClosed = false
        WindowPinHelper.attach(to: w, moduleId: moduleId)

        let root = PathcopFlippedView(frame: NSRect(x: 0, y: 0, width: 264, height: 274))
        w.contentView = root

        let title = NSTextField(labelWithString: "Finder menu items")
        title.font = .boldSystemFont(ofSize: 13)
        title.frame = NSRect(x: 18, y: 18, width: 228, height: 20)
        root.addSubview(title)
        self.titleLabel = title

        expandedRows.removeAll()
        optionRows = [
            makeRow(
                key: "copyPath",
                title: "Copy Path",
                subItems: [
                    ("pathQuoteSpaces", "Quote paths with spaces"),
                    ("pathMultiline", "One path per line")
                ],
                in: root
            ),
            makeRow(
                key: "copyTree",
                title: "Copy Tree",
                subItems: [
                    ("treeIncludeDates", "Include modified/created dates"),
                    ("treeIncludeHidden", "Include hidden files")
                ],
                in: root
            ),
            makeRow(
                key: "copyContents",
                title: "Copy Contents",
                subItems: [
                    ("contentsMarkdownFences", "Wrap in Markdown fences"),
                    ("contentsIncludeHidden", "Include hidden files")
                ],
                in: root
            ),
            makeRow(
                key: "copyFilename",
                title: "Copy Filename",
                subItems: [
                    ("filenameKeepExtension", "Keep extension"),
                    ("filenameMultiline", "One name per line")
                ],
                in: root
            )
        ]

        let hint = NSTextField(wrappingLabelWithString: "Right-click anywhere in Finder. Enable pathp first under System Settings > General > Login Items & Extensions > Finder Extensions.")
        hint.font = .systemFont(ofSize: 11)
        hint.preferredMaxLayoutWidth = 228
        hint.textColor = .secondaryLabelColor
        root.addSubview(hint)
        self.hintLabel = hint

        let quit = NSButton(title: "Quit pathcop", target: self, action: #selector(quitPathcopOnly))
        quit.bezelStyle = .rounded
        root.addSubview(quit)
        self.quitButton = quit

        self.window = w
        syncControlsFromPrefs()
        layoutWindow(animated: false)
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func syncControlsFromPrefs() {
        let prefs = loadPrefs()
        for row in optionRows {
            let mainEnabled: Bool
            switch row.key {
            case "copyPath": mainEnabled = prefs.copyPath
            case "copyTree": mainEnabled = prefs.copyTree
            case "copyContents": mainEnabled = prefs.copyContents
            case "copyFilename": mainEnabled = prefs.copyFilename
            default: mainEnabled = true
            }
            row.mainCheckbox.state = mainEnabled ? .on : .off
            row.arrowButton.setExpanded(expandedRows.contains(row.key), animated: false)

            for sub in row.subCheckboxes {
                let on: Bool
                switch sub.identifier?.rawValue {
                case "pathQuoteSpaces": on = prefs.pathQuoteSpaces
                case "pathMultiline": on = prefs.pathMultiline
                case "treeIncludeDates": on = prefs.treeIncludeDates
                case "treeIncludeHidden": on = prefs.treeIncludeHidden
                case "contentsMarkdownFences": on = prefs.contentsMarkdownFences
                case "contentsIncludeHidden": on = prefs.contentsIncludeHidden
                case "filenameKeepExtension": on = prefs.filenameKeepExtension
                case "filenameMultiline": on = prefs.filenameMultiline
                default: on = false
                }
                sub.state = on ? .on : .off
                sub.isEnabled = mainEnabled
            }
        }
    }

    private func computeLayoutFrames() -> (
        contentHeight: CGFloat,
        arrows: [NSRect],
        mains: [NSRect],
        subs: [NSRect],
        hintFrame: NSRect,
        quitFrame: NSRect
    ) {
        var y: CGFloat = 46
        var arrows: [NSRect] = []
        var mains: [NSRect] = []
        var subs: [NSRect] = []

        for row in optionRows {
            let expanded = expandedRows.contains(row.key)
            arrows.append(NSRect(x: 14, y: y + 2, width: 18, height: 18))
            mains.append(NSRect(x: 34, y: y + 1, width: 214, height: 20))
            y += 23
            let subH: CGFloat = expanded ? row.submenuHeight : 0
            subs.append(NSRect(x: 52, y: y, width: 198, height: subH))
            y += subH + (expanded ? 4 : 2)
        }

        y += 8
        let hintWidth: CGFloat = 228
        let fittedHint = ceil(hintLabel.sizeThatFits(NSSize(width: hintWidth, height: 240)).height)
        let hintHeight = max(44, fittedHint + 2)
        let hintFrame = NSRect(x: 18, y: y, width: hintWidth, height: hintHeight)
        y += hintHeight + 10
        let quitFrame = NSRect(x: 18, y: y, width: 120, height: 28)
        y += 44
        return (y, arrows, mains, subs, hintFrame, quitFrame)
    }

    private func layoutWindow(animated: Bool) {
        guard let w = window else { return }
        let layout = computeLayoutFrames()
        let oldFrame = w.frame
        let targetContentSize = NSSize(width: 264, height: layout.contentHeight)
        let targetFrameSize = w.frameRect(forContentRect: NSRect(origin: .zero, size: targetContentSize)).size
        let newOriginY = oldFrame.maxY - targetFrameSize.height
        let targetWindowFrame = NSRect(
            x: oldFrame.origin.x,
            y: newOriginY,
            width: targetFrameSize.width,
            height: targetFrameSize.height
        )

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !animated || reduceMotion {
            for (idx, row) in optionRows.enumerated() {
                let expanded = expandedRows.contains(row.key)
                row.arrowButton.setExpanded(expanded, animated: false)
                row.arrowButton.frame = layout.arrows[idx]
                row.mainCheckbox.frame = layout.mains[idx]
                row.submenuContainer.frame = layout.subs[idx]
                row.submenuContainer.alphaValue = expanded ? 1 : 0
                row.submenuContainer.isHidden = !expanded
            }
            hintLabel.frame = layout.hintFrame
            quitButton.frame = layout.quitFrame
            w.setFrame(targetWindowFrame, display: true)
            return
        }

        layoutGeneration += 1
        let gen = layoutGeneration
        let duration: TimeInterval = 0.13
        let fadeDuration: TimeInterval = 0.08
        let curve = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)

        for row in optionRows {
            let expanded = expandedRows.contains(row.key)
            if expanded && row.submenuContainer.isHidden {
                row.submenuContainer.alphaValue = 0
                row.submenuContainer.isHidden = false
            }
            row.arrowButton.setExpanded(expanded, animated: true, duration: duration)
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = fadeDuration
            ctx.timingFunction = curve
            for row in self.optionRows {
                let expanded = self.expandedRows.contains(row.key)
                row.submenuContainer.animator().alphaValue = expanded ? 1 : 0
            }
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = curve
            ctx.allowsImplicitAnimation = true
            for (idx, row) in self.optionRows.enumerated() {
                row.arrowButton.animator().frame = layout.arrows[idx]
                row.mainCheckbox.animator().frame = layout.mains[idx]
                row.submenuContainer.animator().frame = layout.subs[idx]
            }
            self.hintLabel.animator().frame = layout.hintFrame
            self.quitButton.animator().frame = layout.quitFrame
            w.animator().setFrame(targetWindowFrame, display: true)
        } completionHandler: { [weak self] in
            guard let self = self, self.layoutGeneration == gen else { return }
            for row in self.optionRows where !self.expandedRows.contains(row.key) {
                row.submenuContainer.isHidden = true
            }
        }
    }

    @objc private func disclosureToggled(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              raw.hasPrefix("arrow.") else { return }
        let key = String(raw.dropFirst("arrow.".count))
        if expandedRows.contains(key) {
            expandedRows.remove(key)
        } else {
            expandedRows.insert(key)
        }
        layoutWindow(animated: true)
    }

    @objc private func quitPathcopOnly() {
        disableAndStopExtension(wait: false)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    @objc private func toggled(_ sender: NSButton) {
        var prefs = loadPrefs()
        let on = sender.state == .on
        switch sender.identifier?.rawValue {
        case "copyPath": prefs.copyPath = on
        case "copyTree": prefs.copyTree = on
        case "copyContents": prefs.copyContents = on
        case "copyFilename": prefs.copyFilename = on
        case "pathQuoteSpaces": prefs.pathQuoteSpaces = on
        case "pathMultiline": prefs.pathMultiline = on
        case "treeIncludeDates": prefs.treeIncludeDates = on
        case "treeIncludeHidden": prefs.treeIncludeHidden = on
        case "contentsMarkdownFences": prefs.contentsMarkdownFences = on
        case "contentsIncludeHidden": prefs.contentsIncludeHidden = on
        case "filenameKeepExtension": prefs.filenameKeepExtension = on
        case "filenameMultiline": prefs.filenameMultiline = on
        default: break
        }
        savePrefs(prefs)
        syncControlsFromPrefs()
    }
}
