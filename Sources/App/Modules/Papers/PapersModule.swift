import Cocoa
import UniformTypeIdentifiers

private final class PapersFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class PapersTitlebarContainerView: NSView {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }
}

// Titlebar accessory placed directly to the left of WindowPinHelper:
// sharp white-filled "save" button + sharp white-bordered settings rectangle.
private final class PapersTitlebarControlsController: NSTitlebarAccessoryViewController {
    private weak var targetWindow: NSWindow?
    private let saveButton = NSButton(frame: .zero)
    private let settingsButton = NSButton(frame: .zero)
    private let settingsActiveDot = NSView(frame: .zero)
    private var isSettingsActive = false
    private var saveFlashWorkItem: DispatchWorkItem?

    var onSaveClicked: (() -> Void)?
    var onSettingsToggled: (() -> Void)?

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
        let container = PapersTitlebarContainerView(frame: NSRect(x: 0, y: 0, width: 64, height: 32))
        container.onLayout = { [weak self] in
            self?.layoutButtons()
        }

        saveButton.isBordered = false
        saveButton.bezelStyle = .regularSquare
        saveButton.setButtonType(.momentaryChange)
        saveButton.refusesFirstResponder = true
        saveButton.wantsLayer = true
        saveButton.layer?.cornerRadius = 0
        saveButton.layer?.backgroundColor = NSColor.white.cgColor
        saveButton.target = self
        saveButton.action = #selector(savePressed)
        saveButton.toolTip = "Export scratchpad as Markdown (.md)"
        saveButton.setAccessibilityLabel("Save Markdown")
        setSaveTitle("save")
        container.addSubview(saveButton)

        settingsButton.isBordered = false
        settingsButton.bezelStyle = .regularSquare
        settingsButton.setButtonType(.momentaryChange)
        settingsButton.title = ""
        settingsButton.refusesFirstResponder = true
        settingsButton.wantsLayer = true
        settingsButton.layer?.cornerRadius = 0
        settingsButton.layer?.borderWidth = 1.25
        settingsButton.layer?.borderColor = NSColor.white.withAlphaComponent(0.92).cgColor
        settingsButton.layer?.backgroundColor = NSColor.clear.cgColor
        settingsButton.target = self
        settingsButton.action = #selector(settingsPressed)
        settingsButton.toolTip = "Toggle papers settings"
        settingsButton.setAccessibilityLabel("papers settings")

        settingsActiveDot.wantsLayer = true
        settingsActiveDot.layer?.cornerRadius = 0
        settingsActiveDot.layer?.backgroundColor = NSColor.white.cgColor
        settingsActiveDot.isHidden = true
        settingsButton.addSubview(settingsActiveDot)

        container.addSubview(settingsButton)
        self.view = container
        layoutButtons()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        layoutButtons()
    }

    func setSettingsActive(_ active: Bool) {
        isSettingsActive = active
        settingsActiveDot.isHidden = !active
        settingsButton.layer?.backgroundColor = active
            ? NSColor.white.withAlphaComponent(0.16).cgColor
            : NSColor.clear.cgColor
        settingsButton.setAccessibilityValue(active ? "Settings open" : "Editor open")
    }

    func flashSaved() {
        saveFlashWorkItem?.cancel()
        setSaveTitle("saved")
        let item = DispatchWorkItem { [weak self] in
            self?.setSaveTitle("save")
            self?.saveFlashWorkItem = nil
        }
        saveFlashWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: item)
    }

    private func setSaveTitle(_ text: String) {
        saveButton.attributedTitle = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0x0b / 255.0, green: 0x0b / 255.0, blue: 0x0c / 255.0, alpha: 1)
            ]
        )
    }

    private func layoutButtons() {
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

        let settingsW: CGFloat = 15
        let settingsH: CGFloat = 15
        let saveW: CGFloat = 38
        let saveH: CGFloat = 15
        let gap: CGFloat = 6
        let rightPad: CGFloat = 2

        let settingsX = round(bounds.width - rightPad - settingsW)
        let settingsY = round(centerY - settingsH / 2)
        settingsButton.frame = NSRect(x: settingsX, y: settingsY, width: settingsW, height: settingsH)
        settingsActiveDot.frame = NSRect(x: 4, y: 4, width: settingsW - 8, height: settingsH - 8)

        let saveX = round(settingsX - gap - saveW)
        let saveY = round(centerY - saveH / 2)
        saveButton.frame = NSRect(x: saveX, y: saveY, width: saveW, height: saveH)
    }

    @objc private func savePressed() {
        onSaveClicked?()
    }

    @objc private func settingsPressed() {
        onSettingsToggled?()
    }
}

private final class PapersMarkdownTextView: NSTextView {
    var onPastePlainText: (() -> Void)?

    override func paste(_ sender: Any?) {
        pasteAsPlainText(sender)
        onPastePlainText?()
    }

    override func pasteAsRichText(_ sender: Any?) {
        pasteAsPlainText(sender)
        onPastePlainText?()
    }
}

// Isolated papers module: minimal blank grey live-Markdown scratchpad with
// titlebar save/settings buttons, 0600 auto-save, and screen-capture hiding.
final class PapersModule: NSObject, NSWindowDelegate, NSTextViewDelegate, AppModule {
    let moduleId = "papers"
    let menuTitle = "papers"
    var onWindowStateChanged: (() -> Void)?

    private let store = PapersStore()
    private var window: NSWindow?
    private var titlebarControls: PapersTitlebarControlsController?
    private var editorContainer: NSView!
    private var scrollView: NSScrollView!
    private var textView: PapersMarkdownTextView!
    private var placeholderLabel: NSTextField!
    private var settingsContainer: PapersFlippedView!
    private var hideFromCaptureCheckbox: NSButton!
    private var quitButton: NSButton!

    private var isShowingSettings = false
    private var isApplyingMarkdownStyles = false
    private var saveDebounceWorkItem: DispatchWorkItem?

    private static let surfaceColor = NSColor(srgbRed: 0.125, green: 0.125, blue: 0.133, alpha: 1.0)
    private static let baseFontSize: CGFloat = 13.5

    var isWindowVisible: Bool {
        window?.isVisible == true
    }

    func start() {
        store.load()
    }

    func enableModule() {
        store.load()
        onWindowStateChanged?()
    }

    func disableModule() {
        flushPendingSave()
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        store.load()
        if let existing = window {
            WindowPinHelper.sync(window: existing, moduleId: moduleId)
            applyWindowSharingType()
            syncFromStoreIfNeeded()
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if !isShowingSettings {
                existing.makeFirstResponder(textView)
            }
            onWindowStateChanged?()
            return
        }
        buildWindow()
        onWindowStateChanged?()
    }

    func closeWindow() {
        flushPendingSave()
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    func stopForAppTermination(isSystemShutdown: Bool) {
        _ = isSystemShutdown
        flushPendingSave()
    }

    func windowWillClose(_ notification: Notification) {
        flushPendingSave()
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    private func buildWindow() {
        let width: CGFloat = 360
        let height: CGFloat = 420

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        w.title = "papers"
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = Self.surfaceColor
        w.titlebarAppearsTransparent = true
        w.minSize = NSSize(width: 260, height: 210)
        w.delegate = self
        w.isReleasedWhenClosed = false
        w.center()

        // Attach pin first (rightmost), then custom save + settings controls to its left.
        WindowPinHelper.attach(to: w, moduleId: moduleId)
        let controls = PapersTitlebarControlsController(window: w)
        controls.onSaveClicked = { [weak self] in
            self?.exportMarkdownFile()
        }
        controls.onSettingsToggled = { [weak self] in
            self?.toggleSettingsView()
        }
        w.addTitlebarAccessoryViewController(controls)
        self.titlebarControls = controls

        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        root.autoresizingMask = [.width, .height]
        root.wantsLayer = true
        root.layer?.backgroundColor = Self.surfaceColor.cgColor
        w.contentView = root

        // Editor container
        let edContainer = NSView(frame: root.bounds)
        edContainer.autoresizingMask = [.width, .height]
        edContainer.wantsLayer = true
        edContainer.layer?.backgroundColor = Self.surfaceColor.cgColor
        root.addSubview(edContainer)
        self.editorContainer = edContainer

        let sv = NSScrollView(frame: edContainer.bounds)
        sv.autoresizingMask = [.width, .height]
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        sv.scrollerStyle = .overlay
        sv.scrollerKnobStyle = .light
        sv.drawsBackground = true
        sv.backgroundColor = Self.surfaceColor
        sv.borderType = .noBorder

        let tv = PapersMarkdownTextView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = true
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.drawsBackground = true
        tv.backgroundColor = Self.surfaceColor
        tv.insertionPointColor = .white
        tv.textContainerInset = NSSize(width: 18, height: 14)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        tv.linkTextAttributes = [
            .foregroundColor: NSColor(srgbRed: 0.48, green: 0.78, blue: 1.0, alpha: 1.0),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]
        tv.delegate = self
        tv.string = store.content
        sv.documentView = tv
        edContainer.addSubview(sv)
        self.scrollView = sv
        self.textView = tv

        let placeholder = NSTextField(labelWithString: "Write markdown...")
        placeholder.font = .systemFont(ofSize: Self.baseFontSize)
        placeholder.textColor = NSColor(white: 0.42, alpha: 1)
        placeholder.frame = NSRect(x: 23, y: height - 34, width: 220, height: 18)
        placeholder.autoresizingMask = [.minYMargin]
        edContainer.addSubview(placeholder)
        self.placeholderLabel = placeholder

        // Settings container (toggled in place via titlebar rectangle)
        let settingsView = PapersFlippedView(frame: root.bounds)
        settingsView.autoresizingMask = [.width, .height]
        settingsView.wantsLayer = true
        settingsView.layer?.backgroundColor = Self.surfaceColor.cgColor
        settingsView.isHidden = true
        root.addSubview(settingsView)
        self.settingsContainer = settingsView

        let title = NSTextField(labelWithString: "papers settings")
        title.font = .boldSystemFont(ofSize: 13)
        title.textColor = .labelColor
        title.frame = NSRect(x: 20, y: 18, width: 240, height: 18)
        settingsView.addSubview(title)

        let hideCheck = NSButton(checkboxWithTitle: "Hide from screen capture", target: self, action: #selector(hideFromCaptureToggled(_:)))
        hideCheck.font = .systemFont(ofSize: 12.5)
        hideCheck.state = store.settings.hideFromScreenCapture ? .on : .off
        hideCheck.frame = NSRect(x: 20, y: 50, width: 260, height: 20)
        settingsView.addSubview(hideCheck)
        self.hideFromCaptureCheckbox = hideCheck

        let hideNote = NSTextField(wrappingLabelWithString: "Hides this window from screenshots and screen recordings (sets window sharing to none).")
        hideNote.font = .systemFont(ofSize: 11)
        hideNote.textColor = .secondaryLabelColor
        hideNote.frame = NSRect(x: 38, y: 74, width: 280, height: 32)
        settingsView.addSubview(hideNote)

        let storageNote = NSTextField(labelWithString: "Auto-saved locally with 0600 permissions.")
        storageNote.font = .systemFont(ofSize: 11)
        storageNote.textColor = .tertiaryLabelColor
        storageNote.frame = NSRect(x: 20, y: 118, width: 280, height: 16)
        settingsView.addSubview(storageNote)

        let quitBtn = NSButton(title: "Quit module", target: self, action: #selector(quitModuleOnly))
        quitBtn.bezelStyle = .rounded
        quitBtn.controlSize = .small
        quitBtn.frame = NSRect(x: 20, y: 150, width: 92, height: 24)
        settingsView.addSubview(quitBtn)
        self.quitButton = quitBtn

        self.window = w
        isShowingSettings = false
        controls.setSettingsActive(false)
        applyWindowSharingType()
        applyLiveMarkdownFormatting()
        updatePlaceholderVisibility()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        w.makeFirstResponder(tv)
    }

    private func syncFromStoreIfNeeded() {
        guard let tv = textView else { return }
        if tv.string != store.content {
            tv.string = store.content
            applyLiveMarkdownFormatting()
        }
        hideFromCaptureCheckbox?.state = store.settings.hideFromScreenCapture ? .on : .off
        updatePlaceholderVisibility()
    }

    private func applyWindowSharingType() {
        window?.sharingType = store.settings.hideFromScreenCapture ? .none : .readOnly
    }

    private func toggleSettingsView() {
        isShowingSettings.toggle()
        editorContainer?.isHidden = isShowingSettings
        settingsContainer?.isHidden = !isShowingSettings
        titlebarControls?.setSettingsActive(isShowingSettings)
        hideFromCaptureCheckbox?.state = store.settings.hideFromScreenCapture ? .on : .off
        if !isShowingSettings {
            window?.makeFirstResponder(textView)
        } else {
            window?.makeFirstResponder(nil)
        }
    }

    private func updatePlaceholderVisibility() {
        placeholderLabel?.isHidden = !(textView?.string.isEmpty ?? true)
    }

    // MARK: - NSTextViewDelegate & Live Markdown

    func textDidChange(_ notification: Notification) {
        updatePlaceholderVisibility()
        if !(textView?.hasMarkedText() ?? false) {
            applyLiveMarkdownFormatting()
        }
        scheduleAutoSave()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !isApplyingMarkdownStyles, let tv = textView else { return }
        tv.typingAttributes = Self.defaultBodyAttributes()
    }

    private static func defaultBodyAttributes() -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.paragraphSpacing = 2
        return [
            .font: NSFont.systemFont(ofSize: baseFontSize, weight: .regular),
            .foregroundColor: NSColor(white: 0.92, alpha: 1.0),
            .paragraphStyle: style
        ]
    }

    private func applyLiveMarkdownFormatting() {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let fullText = tv.string
        let fullRange = NSRange(location: 0, length: (fullText as NSString).length)

        isApplyingMarkdownStyles = true
        defer { isApplyingMarkdownStyles = false }

        let savedSelection = tv.selectedRanges
        let bodyAttrs = Self.defaultBodyAttributes()

        storage.beginEditing()
        if fullRange.length > 0 {
            storage.setAttributes(bodyAttrs, range: fullRange)

            let tokens = PapersMarkdownParser.parse(fullText)
            let syntaxColor = NSColor(white: 0.44, alpha: 1.0)
            let codeFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
            let codeColor = NSColor(srgbRed: 0.78, green: 0.92, blue: 1.0, alpha: 1.0)
            let inlineCodeBg = NSColor(white: 1.0, alpha: 0.08)
            let blockCodeBg = NSColor(white: 1.0, alpha: 0.045)
            let linkColor = NSColor(srgbRed: 0.48, green: 0.78, blue: 1.0, alpha: 1.0)

            var headingLevelByLine: [(NSRange, Int)] = []

            for token in tokens {
                guard NSMaxRange(token.range) <= fullRange.length else { continue }
                switch token.kind {
                case .heading(let level):
                    headingLevelByLine.append((token.range, level))
                    let size: CGFloat
                    switch level {
                    case 1: size = 21
                    case 2: size = 18
                    case 3: size = 15.5
                    case 4: size = 14.5
                    default: size = 13.5
                    }
                    let pStyle = NSMutableParagraphStyle()
                    pStyle.lineSpacing = 3
                    pStyle.paragraphSpacingBefore = level == 1 ? 6 : 4
                    pStyle.paragraphSpacing = 4
                    storage.addAttributes([
                        .font: NSFont.systemFont(ofSize: size, weight: .bold),
                        .foregroundColor: NSColor.white,
                        .paragraphStyle: pStyle
                    ], range: token.range)

                case .codeBlockLine(let isFence):
                    let pStyle = NSMutableParagraphStyle()
                    pStyle.lineSpacing = 2.5
                    pStyle.firstLineHeadIndent = 8
                    pStyle.headIndent = 8
                    storage.addAttributes([
                        .font: codeFont,
                        .foregroundColor: isFence ? syntaxColor : NSColor(white: 0.85, alpha: 1.0),
                        .backgroundColor: blockCodeBg,
                        .paragraphStyle: pStyle
                    ], range: token.range)

                case .blockquote:
                    let pStyle = NSMutableParagraphStyle()
                    pStyle.lineSpacing = 3
                    pStyle.firstLineHeadIndent = 14
                    pStyle.headIndent = 14
                    storage.addAttributes([
                        .foregroundColor: NSColor(white: 0.74, alpha: 1.0),
                        .paragraphStyle: pStyle
                    ], range: token.range)

                case .unorderedList, .orderedList, .taskList:
                    let pStyle = NSMutableParagraphStyle()
                    pStyle.lineSpacing = 3
                    pStyle.headIndent = 18
                    storage.addAttribute(.paragraphStyle, value: pStyle, range: token.range)

                case .horizontalRule:
                    storage.addAttribute(.foregroundColor, value: syntaxColor, range: token.range)

                case .inlineCode:
                    storage.addAttributes([
                        .font: codeFont,
                        .foregroundColor: codeColor,
                        .backgroundColor: inlineCodeBg
                    ], range: token.range)

                case .bold:
                    applyFontTrait(.boldFontMask, to: token.range, in: storage)

                case .italic:
                    applyFontTrait(.italicFontMask, to: token.range, in: storage)

                case .boldItalic:
                    applyFontTrait([.boldFontMask, .italicFontMask], to: token.range, in: storage)

                case .strikethrough:
                    storage.addAttributes([
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                        .foregroundColor: NSColor(white: 0.60, alpha: 1.0)
                    ], range: token.range)

                case .link(let url):
                    var attrs: [NSAttributedString.Key: Any] = [
                        .foregroundColor: linkColor,
                        .underlineStyle: NSUnderlineStyle.single.rawValue
                    ]
                    if let parsed = URL(string: url) {
                        attrs[.link] = parsed
                    }
                    storage.addAttributes(attrs, range: token.range)

                case .syntaxMarker:
                    storage.addAttribute(.foregroundColor, value: syntaxColor, range: token.range)
                }
            }

            _ = headingLevelByLine
        }
        storage.endEditing()

        if !savedSelection.isEmpty {
            let maxLoc = (storage.string as NSString).length
            let clamped = savedSelection.compactMap { val -> NSValue? in
                let r = val.rangeValue
                let loc = min(r.location, maxLoc)
                let len = min(r.length, maxLoc - loc)
                return NSValue(range: NSRange(location: loc, length: len))
            }
            if !clamped.isEmpty {
                tv.setSelectedRanges(clamped, affinity: tv.selectionAffinity, stillSelecting: false)
            }
        }
        tv.typingAttributes = bodyAttrs
    }

    private func applyFontTrait(_ trait: NSFontTraitMask, to range: NSRange, in storage: NSTextStorage) {
        storage.enumerateAttribute(.font, in: range, options: []) { value, subRange, _ in
            let current = (value as? NSFont) ?? NSFont.systemFont(ofSize: Self.baseFontSize)
            let converted = NSFontManager.shared.convert(current, toHaveTrait: trait)
            storage.addAttribute(.font, value: converted, range: subRange)
        }
    }

    // MARK: - Persistence & Export

    private func scheduleAutoSave() {
        saveDebounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.store.setContent(self.textView?.string ?? "", saveImmediately: true)
            self.saveDebounceWorkItem = nil
        }
        saveDebounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private func flushPendingSave() {
        saveDebounceWorkItem?.cancel()
        saveDebounceWorkItem = nil
        if let tv = textView {
            store.setContent(tv.string, saveImmediately: true)
        }
    }

    private func exportMarkdownFile() {
        flushPendingSave()
        guard let w = window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "papers.md"
        panel.canCreateDirectories = true
        if #available(macOS 12.0, *) {
            panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        } else {
            panel.allowedFileTypes = ["md"]
        }
        let textToSave = textView?.string ?? store.content
        panel.beginSheetModal(for: w) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try textToSave.write(to: url, atomically: true, encoding: .utf8)
                self?.titlebarControls?.flashSaved()
            } catch {
                NSSound.beep()
            }
        }
    }

    // MARK: - Actions

    @objc private func hideFromCaptureToggled(_ sender: NSButton) {
        let hide = (sender.state == .on)
        store.setHideFromScreenCapture(hide)
        applyWindowSharingType()
    }

    @objc private func quitModuleOnly() {
        flushPendingSave()
        window?.orderOut(nil)
        onWindowStateChanged?()
    }
}
