import Cocoa

private enum DnsGatePrefKey {
    static let profileId = "dnsgate.nextdnsProfileId"
    static let deviceName = "dnsgate.nextdnsDeviceName"
    static let probeMode = "dnsgate.probeMode"
    static let selectedUpstream = "dnsgate.selectedUpstream"
    static let autoPoll = "dnsgate.autoPoll"
    static let pollIntervalSec = "dnsgate.pollIntervalSec"
}

private final class DnsGateTitlebarLoadingContainerView: NSView {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onLayout?()
    }
}

private final class DnsGateTitlebarLoadingController: NSTitlebarAccessoryViewController {
    private let trackWidth: CGFloat = 96
    private let trackHeight: CGFloat = 5
    private let trackView = NSView()
    private let fillView = NSView()
    private var progressTimer: Timer?
    private var progress: CGFloat = 0
    private var generation: UInt64 = 0
    private var isLoading = false

    init() {
        super.init(nibName: nil, bundle: nil)
        self.layoutAttribute = .right
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    override func loadView() {
        let container = DnsGateTitlebarLoadingContainerView(frame: NSRect(x: 0, y: 0, width: 108, height: 32))
        container.onLayout = { [weak self] in
            self?.layoutTrack()
        }

        trackView.wantsLayer = true
        trackView.layer?.cornerRadius = trackHeight / 2
        trackView.layer?.masksToBounds = true
        trackView.alphaValue = 0
        trackView.isHidden = true

        fillView.wantsLayer = true
        fillView.layer?.cornerRadius = trackHeight / 2
        fillView.frame = NSRect(x: 0, y: 0, width: 0, height: trackHeight)
        trackView.addSubview(fillView)
        container.addSubview(trackView)
        self.view = container
        layoutTrack()
    }

    private func layoutTrack() {
        let bounds = view.bounds
        guard bounds.height > 0 else { return }
        let x = max(0, floor((bounds.width - trackWidth) / 2))
        let y = round((bounds.height - trackHeight) / 2)
        trackView.frame = NSRect(x: x, y: y, width: trackWidth, height: trackHeight)
        trackView.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.14).cgColor
        fillView.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        if !isLoading && trackView.isHidden {
            fillView.frame = NSRect(x: 0, y: 0, width: 0, height: trackHeight)
        }
    }

    func beginLoading() {
        generation &+= 1
        progressTimer?.invalidate()
        progressTimer = nil
        isLoading = true
        progress = 0.08
        layoutTrack()

        trackView.isHidden = false
        trackView.alphaValue = 1
        fillView.frame = NSRect(x: 0, y: 0, width: trackWidth * progress, height: trackHeight)

        let timer = Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { [weak self] _ in
            guard let self = self, self.isLoading else { return }
            self.progress += (0.88 - self.progress) * 0.045
            self.fillView.frame = NSRect(x: 0, y: 0, width: self.trackWidth * self.progress, height: self.trackHeight)
        }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    func completeAndHide(completion: @escaping () -> Void) {
        generation &+= 1
        let gen = generation
        progressTimer?.invalidate()
        progressTimer = nil
        isLoading = false

        guard !trackView.isHidden else {
            completion()
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let fillDuration: TimeInterval = reduceMotion ? 0.04 : 0.18
        let fadeDuration: TimeInterval = reduceMotion ? 0.04 : 0.20

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = fillDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fillView.animator().frame = NSRect(x: 0, y: 0, width: trackWidth, height: trackHeight)
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.generation == gen else { return }
                completion()
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = fadeDuration
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.trackView.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    DispatchQueue.main.async {
                        guard let self = self, self.generation == gen else { return }
                        self.trackView.isHidden = true
                        self.fillView.frame = NSRect(x: 0, y: 0, width: 0, height: self.trackHeight)
                    }
                })
            }
        })
    }

    func cancelImmediate() {
        generation &+= 1
        progressTimer?.invalidate()
        progressTimer = nil
        isLoading = false
        trackView.alphaValue = 0
        trackView.isHidden = true
        fillView.frame = NSRect(x: 0, y: 0, width: 0, height: trackHeight)
    }
}

// Isolated dnsgate module: drives the embedded Go cfwarpd daemon (usque MASQUE
// utun + AdGuard dnsproxy local DoH) over /var/run/pathp-dnsgate.sock.
final class DnsGateModule: NSObject, NSWindowDelegate, NSTextFieldDelegate, AppModule {
    let moduleId = "dnsgate"
    let menuTitle = "dnsgate"
    var onWindowStateChanged: (() -> Void)?

    private var window: NSWindow?
    private var loadingBarController: DnsGateTitlebarLoadingController?
    private let service = DnsGateProbeService()
    private let tracker = ProcessTracker()

    private var warpDot: NSView!
    private var daemonActionPopup: NSPopUpButton!
    private var warpToggle: NSSwitch!

    private var dnsDot: NSView!
    private var profileIdField: NSTextField!
    private var deviceNameField: NSTextField!
    private var dnsUpstreamPopup: NSPopUpButton!
    private var nextDnsToggle: NSSwitch!


    private var autoPollCheck: NSButton!
    private var intervalPopup: NSPopUpButton!
    private var setupButton: NSButton!
    private var detailsButton: NSButton!
    private var probeNowButton: NSButton!
    private var quitButton: NSButton!

    private var mouseDownMonitor: Any?
    private var pollTimer: Timer?
    private var isProbing = false
    private var pendingReprobe = false
    private var isRunningAction = false
    private var isEngineLoading = false
    private var isRestoringState = false
    private var isTearingDown = false
    private var loadingGeneration: UInt64 = 0
    private var hasPromptedDaemonSetup = false
    private var isPresentingSetupSheet = false
    private var suppressInitialAutofocus = false
    private var isManualProbeInFlight = false
    private var probeFeedbackResetWorkItem: DispatchWorkItem?
    private var latestSample: DnsGateSample?
    private var isDaemonActive = false
    private var installedProfile: InstalledNextDnsProfile?
    private let detectedComputerName = DnsGateProbeService.localComputerName()

    var isWindowVisible: Bool {
        window?.isVisible == true
    }

    var isModuleRunning: Bool {
        isWindowVisible || isDaemonActive
    }

    private static func isDaemonRoutingActive(_ status: CfWarpDaemonStatus?) -> Bool {
        guard let s = status else { return false }
        return s.tunnelOn || (s.dnsRunning && s.dnsMode != NextDnsProbeMode.systemDefault.rawValue)
    }

    private func refreshDaemonRunningState() {
        service.fetchDaemonStatus { [weak self] status in
            guard let self = self else { return }
            let active = Self.isDaemonRoutingActive(status)
            if active != self.isDaemonActive {
                self.isDaemonActive = active
                self.onWindowStateChanged?()
            }
        }
    }

    private func syncRememberedStateFromLiveStatusIfAppropriate(_ status: CfWarpDaemonStatus?) {
        guard let st = status, !isRunningAction, !isRestoringState, !isTearingDown else { return }
        var remembered = DnsGateLogic.loadRememberedState()
        guard !remembered.stoppedByModuleQuit else { return }
        let liveDns = NextDnsProbeMode(rawValue: st.dnsMode) ?? .systemDefault
        if !DnsGateLogic.hasPersistedRememberedTargets() || remembered.warpOn != st.tunnelOn || remembered.dnsMode != liveDns {
            remembered.warpOn = st.tunnelOn
            remembered.dnsMode = liveDns
            DnsGateLogic.saveRememberedState(remembered)
        }
    }

    private func applyDaemonStatusImmediately(_ st: CfWarpDaemonStatus) {
        let active = Self.isDaemonRoutingActive(st)
        if active != isDaemonActive {
            isDaemonActive = active
            onWindowStateChanged?()
        }

        let iface = st.tunIface ?? ""
        warpToggle?.state = st.tunnelOn ? .on : .off
        if st.tunnelOn {
            daemonActionPopup?.item(at: 0)?.title = iface.isEmpty ? "MASQUE (connecting...)" : "MASQUE (\(iface))"
            warpDot?.layer?.backgroundColor = (iface.isEmpty ? NSColor.systemYellow : NSColor.systemGreen).cgColor
        } else {
            daemonActionPopup?.item(at: 0)?.title = "MASQUE (off)"
            warpDot?.layer?.backgroundColor = NSColor.systemGray.cgColor
        }
        daemonActionPopup?.selectItem(at: 0)

        if let liveMode = NextDnsProbeMode(rawValue: st.dnsMode) {
            switch liveMode {
            case .nextdns:
                UserDefaults.standard.set(NextDnsProbeMode.nextdns.rawValue, forKey: DnsGatePrefKey.selectedUpstream)
                UserDefaults.standard.set(NextDnsProbeMode.nextdns.rawValue, forKey: DnsGatePrefKey.probeMode)
                dnsUpstreamPopup?.selectItem(at: 0)
                dnsUpstreamPopup?.isEnabled = true
                nextDnsToggle?.state = .on
            case .cloudflare:
                UserDefaults.standard.set(NextDnsProbeMode.cloudflare.rawValue, forKey: DnsGatePrefKey.selectedUpstream)
                UserDefaults.standard.set(NextDnsProbeMode.cloudflare.rawValue, forKey: DnsGatePrefKey.probeMode)
                dnsUpstreamPopup?.selectItem(at: 1)
                dnsUpstreamPopup?.isEnabled = true
                nextDnsToggle?.state = .on
            case .systemDefault:
                UserDefaults.standard.set(NextDnsProbeMode.systemDefault.rawValue, forKey: DnsGatePrefKey.probeMode)
                dnsUpstreamPopup?.selectItem(at: currentSelectedUpstream == .cloudflare ? 1 : 0)
                dnsUpstreamPopup?.isEnabled = false
                nextDnsToggle?.state = .off
            }
        }
    }

    func start() {
        UserDefaults.standard.register(defaults: [
            DnsGatePrefKey.profileId: "",
            DnsGatePrefKey.deviceName: "",
            DnsGatePrefKey.probeMode: NextDnsProbeMode.systemDefault.rawValue,
            DnsGatePrefKey.selectedUpstream: NextDnsProbeMode.nextdns.rawValue,
            DnsGatePrefKey.autoPoll: true,
            DnsGatePrefKey.pollIntervalSec: 2
        ])

        var remembered = DnsGateLogic.loadRememberedState()
        if remembered.restoreOnLaunch {
            remembered.restoreOnLaunch = false
            remembered.stoppedByModuleQuit = false
            DnsGateLogic.saveRememberedState(remembered)
            if remembered.hasActiveTargets {
                restoreRememberedState()
                return
            }
        }

        service.fetchDaemonStatus { [weak self] status in
            guard let self = self else { return }
            let active = Self.isDaemonRoutingActive(status)
            if active != self.isDaemonActive {
                self.isDaemonActive = active
                self.onWindowStateChanged?()
            }
            if !DnsGateLogic.hasPersistedRememberedTargets() {
                self.syncRememberedStateFromLiveStatusIfAppropriate(status)
            }
        }
    }

    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        var remembered = DnsGateLogic.loadRememberedState()
        let shouldRestore = (remembered.stoppedByModuleQuit || remembered.restoreOnLaunch) && remembered.hasActiveTargets
        if remembered.stoppedByModuleQuit || remembered.restoreOnLaunch {
            remembered.stoppedByModuleQuit = false
            remembered.restoreOnLaunch = false
            DnsGateLogic.saveRememberedState(remembered)
        }

        if let existing = window {
            WindowPinHelper.sync(window: existing, moduleId: moduleId)
            suppressInitialAutofocus = true
            existing.makeKeyAndOrderFront(nil)
            existing.makeFirstResponder(nil)
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async { [weak self] in
                self?.window?.makeFirstResponder(nil)
                self?.suppressInitialAutofocus = false
            }
            installMouseDownMonitor()
            refreshInstalledProfile()
            syncConfiguredNextDnsFromDisk()
            checkDaemonOnOpenIfNeeded()
            syncPollTimer()
            if shouldRestore {
                restoreRememberedState()
            } else if isRestoringState {
                applyOptimisticRestoreStateToWindow(remembered)
                beginEngineLoading()
            } else {
                triggerProbe()
            }
            onWindowStateChanged?()
            return
        }
        buildWindow()
        installMouseDownMonitor()
        refreshInstalledProfile()
        syncConfiguredNextDnsFromDisk()
        checkDaemonOnOpenIfNeeded()
        syncPollTimer()
        if shouldRestore {
            restoreRememberedState()
        } else if isRestoringState {
            applyOptimisticRestoreStateToWindow(remembered)
            beginEngineLoading()
        } else {
            triggerProbe()
        }
        onWindowStateChanged?()
    }

    func enableModule() {
        var remembered = DnsGateLogic.loadRememberedState()
        let shouldRestore = (remembered.stoppedByModuleQuit || remembered.restoreOnLaunch) && remembered.hasActiveTargets
        if remembered.stoppedByModuleQuit || remembered.restoreOnLaunch {
            remembered.stoppedByModuleQuit = false
            remembered.restoreOnLaunch = false
            DnsGateLogic.saveRememberedState(remembered)
        }
        if shouldRestore {
            restoreRememberedState()
        } else {
            refreshDaemonRunningState()
        }
    }

    func disableModule() {
        stopDaemonAndHideWindow()
    }

    private func applyOptimisticRestoreStateToWindow(_ remembered: DnsGateRememberedState) {
        let targets = remembered.effectiveRestoreTargets(profileId: currentProfileId)
        warpToggle?.state = targets.warpOn ? .on : .off
        if targets.dnsMode != .systemDefault {
            UserDefaults.standard.set(targets.dnsMode.rawValue, forKey: DnsGatePrefKey.selectedUpstream)
            UserDefaults.standard.set(targets.dnsMode.rawValue, forKey: DnsGatePrefKey.probeMode)
            dnsUpstreamPopup?.selectItem(at: targets.dnsMode == .cloudflare ? 1 : 0)
            dnsUpstreamPopup?.isEnabled = true
            nextDnsToggle?.state = .on
        } else {
            UserDefaults.standard.set(NextDnsProbeMode.systemDefault.rawValue, forKey: DnsGatePrefKey.probeMode)
            dnsUpstreamPopup?.selectItem(at: currentSelectedUpstream == .cloudflare ? 1 : 0)
            dnsUpstreamPopup?.isEnabled = false
            nextDnsToggle?.state = .off
        }
    }

    private func restoreRememberedState() {
        guard !isRestoringState else { return }
        var remembered = DnsGateLogic.loadRememberedState()
        let targets = remembered.effectiveRestoreTargets(profileId: currentProfileId)
        if targets.dnsMode != remembered.dnsMode {
            remembered.dnsMode = targets.dnsMode
            DnsGateLogic.saveRememberedState(remembered)
        }
        guard targets.warpOn || targets.dnsMode != .systemDefault else {
            refreshDaemonRunningState()
            return
        }

        isRestoringState = true
        isTearingDown = false
        isRunningAction = true
        applyOptimisticRestoreStateToWindow(remembered)
        if isWindowVisible {
            beginEngineLoading()
        } else {
            loadingGeneration &+= 1
        }
        let gen = loadingGeneration

        service.restoreDaemonState(warpOn: targets.warpOn, dnsMode: targets.dnsMode) { [weak self] result in
            guard let self = self else { return }
            self.isRestoringState = false
            self.isRunningAction = false
            switch result {
            case .success(let status):
                if let st = status {
                    if self.isWindowVisible {
                        self.applyDaemonStatusImmediately(st)
                    } else {
                        let active = Self.isDaemonRoutingActive(st)
                        if active != self.isDaemonActive {
                            self.isDaemonActive = active
                            self.onWindowStateChanged?()
                        }
                    }
                }
                if self.loadingGeneration == gen {
                    if self.isWindowVisible {
                        self.setControlsEnabled(true)
                        self.finishEngineLoadingWithProbe(generation: gen, probeMode: targets.dnsMode)
                    } else {
                        self.isEngineLoading = false
                        self.loadingBarController?.cancelImmediate()
                        self.setControlsEnabled(true)
                    }
                }
            case .failure(let err):
                if self.loadingGeneration == gen {
                    if self.isWindowVisible {
                        self.setControlsEnabled(true)
                        self.finishEngineLoadingWithProbe(generation: gen, probeMode: targets.dnsMode) { [weak self] in
                            self?.presentActionError(title: "Restore Failed", message: err.localizedDescription)
                        }
                    } else {
                        self.isEngineLoading = false
                        self.loadingBarController?.cancelImmediate()
                        self.setControlsEnabled(true)
                    }
                }
            }
        }
    }

    private func stopDaemonAndHideWindow() {
        stopPollingAndCancel()
        isTearingDown = true
        isRestoringState = false

        var remembered = DnsGateLogic.loadRememberedState()
        if !remembered.stoppedByModuleQuit && !DnsGateLogic.hasPersistedRememberedTargets(),
           let st = latestSample?.daemonStatus {
            remembered.warpOn = st.tunnelOn
            remembered.dnsMode = NextDnsProbeMode(rawValue: st.dnsMode) ?? .systemDefault
        }
        remembered.stoppedByModuleQuit = true
        remembered.restoreOnLaunch = false
        DnsGateLogic.saveRememberedState(remembered)

        isDaemonActive = false
        warpToggle?.state = .off
        nextDnsToggle?.state = .off
        dnsUpstreamPopup?.isEnabled = false
        window?.orderOut(nil)
        onWindowStateChanged?()
        service.stopTunnelAndResetDns { [weak self] status in
            guard let self = self else { return }
            self.isTearingDown = false
            let stillActive = Self.isDaemonRoutingActive(status)
            if stillActive != self.isDaemonActive {
                self.isDaemonActive = stillActive
                self.onWindowStateChanged?()
            }
        }
    }

    func stopForAppTermination(isSystemShutdown: Bool) {
        stopPollingAndCancel()
        isTearingDown = true

        var remembered = DnsGateLogic.loadRememberedState()
        if !remembered.stoppedByModuleQuit, let st = latestSample?.daemonStatus {
            remembered.warpOn = st.tunnelOn
            remembered.dnsMode = NextDnsProbeMode(rawValue: st.dnsMode) ?? .systemDefault
        }
        remembered = remembered.preparedForAppTermination(isDaemonActive: isDaemonActive || isRestoringState)
        DnsGateLogic.saveRememberedState(remembered)
        UserDefaults.standard.synchronize()

        if !isSystemShutdown {
            service.stopTunnelAndResetDnsSync(timeoutSec: 4)
        }
    }

    func closeWindow() {
        stopPollingAndCancel()
        window?.orderOut(nil)
        onWindowStateChanged?()
    }
    func windowWillClose(_ notification: Notification) {
        stopPollingAndCancel()
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if suppressInitialAutofocus {
            window?.makeFirstResponder(nil)
        }
    }
    func windowDidResignKey(_ notification: Notification) {
        if let w = window,
           (profileIdField?.currentEditor() != nil || deviceNameField?.currentEditor() != nil) {
            w.makeFirstResponder(nil)
        }
    }

    deinit {
        removeMouseDownMonitor()
    }

    private func installMouseDownMonitor() {
        guard mouseDownMonitor == nil else { return }
        mouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self,
                  let w = self.window,
                  w.isVisible,
                  event.window === w,
                  let cv = w.contentView else {
                return event
            }
            let fr = w.firstResponder
            let editingProfile = (self.profileIdField?.currentEditor() != nil && fr === self.profileIdField?.currentEditor())
            let editingDevice = (self.deviceNameField?.currentEditor() != nil && fr === self.deviceNameField?.currentEditor())
            guard editingProfile || editingDevice else {
                return event
            }

            let ptInContent = cv.convert(event.locationInWindow, from: nil)
            let hitProfile = self.profileIdField?.frame.contains(ptInContent) == true
            let hitDevice = self.deviceNameField?.frame.contains(ptInContent) == true
            if !hitProfile && !hitDevice {
                w.makeFirstResponder(nil)
            }
            return event
        }
    }

    private func removeMouseDownMonitor() {
        if let monitor = mouseDownMonitor {
            NSEvent.removeMonitor(monitor)
            mouseDownMonitor = nil
        }
    }

    private func stopPollingAndCancel() {
        pollTimer?.invalidate()
        pollTimer = nil
        removeMouseDownMonitor()
        tracker.cancelAll()
        isProbing = false
        pendingReprobe = false
        isManualProbeInFlight = false
        isEngineLoading = false
        isRunningAction = false
        loadingGeneration &+= 1
        loadingBarController?.cancelImmediate()
        probeFeedbackResetWorkItem?.cancel()
        probeFeedbackResetWorkItem = nil
        probeNowButton?.isEnabled = true
        probeNowButton?.title = "Probe"
    }

    private var currentProfileId: String {
        let saved = UserDefaults.standard.string(forKey: DnsGatePrefKey.profileId) ?? ""
        return DnsGateLogic.normalizeProfileId(saved) ?? ""
    }

    private var currentDeviceName: String {
        let saved = UserDefaults.standard.string(forKey: DnsGatePrefKey.deviceName) ?? ""
        return DnsGateLogic.normalizeDeviceName(saved) ?? ""
    }

    private var currentSelectedUpstream: NextDnsProbeMode {
        let raw = UserDefaults.standard.string(forKey: DnsGatePrefKey.selectedUpstream) ?? NextDnsProbeMode.nextdns.rawValue
        return raw == NextDnsProbeMode.cloudflare.rawValue ? .cloudflare : .nextdns
    }

    private var currentProbeMode: NextDnsProbeMode {
        let raw = UserDefaults.standard.string(forKey: DnsGatePrefKey.probeMode) ?? NextDnsProbeMode.nextdns.rawValue
        return NextDnsProbeMode(rawValue: raw) ?? .nextdns
    }

    private func makeDot(color: NSColor) -> NSView {
        let d = NSView()
        d.translatesAutoresizingMaskIntoConstraints = false
        d.wantsLayer = true
        d.layer?.cornerRadius = 0
        d.layer?.backgroundColor = color.cgColor
        NSLayoutConstraint.activate([
            d.widthAnchor.constraint(equalToConstant: 8),
            d.heightAnchor.constraint(equalToConstant: 8)
        ])
        return d
    }

    private func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = NSFont.systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    private func buildWindow() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 288, height: 180),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = "dnsgate"
        w.appearance = NSAppearance(named: .darkAqua)
        w.delegate = self
        w.isReleasedWhenClosed = false
        WindowPinHelper.attach(to: w, moduleId: moduleId)
        let barController = DnsGateTitlebarLoadingController()
        w.addTitlebarAccessoryViewController(barController)
        self.loadingBarController = barController
        w.center()

        let cv = w.contentView!

        // Row 1: WARP (MASQUE utun daemon)
        let wDot = makeDot(color: .systemGray)
        self.warpDot = wDot

        let wLabel = makeLabel("WARP", size: 12, weight: .semibold)

        let actionPop = NSPopUpButton(frame: .zero, pullsDown: false)
        actionPop.translatesAutoresizingMaskIntoConstraints = false
        actionPop.controlSize = .small
        actionPop.font = NSFont.systemFont(ofSize: 11)
        actionPop.addItem(withTitle: "MASQUE (checking...)")
        actionPop.menu?.addItem(.separator())
        actionPop.addItem(withTitle: "Reconnect tunnel")
        actionPop.lastItem?.tag = 1
        actionPop.addItem(withTitle: "Re-register WARP identity")
        actionPop.lastItem?.tag = 2
        actionPop.menu?.addItem(.separator())
        actionPop.addItem(withTitle: "Setup / update daemon...")
        actionPop.lastItem?.tag = 3
        actionPop.addItem(withTitle: "Uninstall daemon...")
        actionPop.lastItem?.tag = 4
        actionPop.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        actionPop.target = self
        actionPop.action = #selector(daemonActionSelected(_:))
        self.daemonActionPopup = actionPop

        let wToggle = NSSwitch()
        wToggle.translatesAutoresizingMaskIntoConstraints = false
        wToggle.controlSize = .small
        wToggle.state = .off
        wToggle.toolTip = "Toggle Cloudflare WARP MASQUE tunnel"
        wToggle.target = self
        wToggle.action = #selector(warpToggleChanged(_:))
        self.warpToggle = wToggle

        // Row 2: NextDNS (dnsproxy + profile)
        let dDot = makeDot(color: .systemGray)
        self.dnsDot = dDot

        let dLabel = makeLabel("DNS", size: 12, weight: .semibold)

        let idField = NSTextField(string: currentProfileId)
        idField.translatesAutoresizingMaskIntoConstraints = false
        idField.controlSize = .small
        idField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        idField.placeholderString = "abc123"
        idField.delegate = self
        idField.target = self
        idField.action = #selector(profileIdSubmitted)
        self.profileIdField = idField

        let dnsPop = NSPopUpButton(frame: .zero, pullsDown: false)
        dnsPop.translatesAutoresizingMaskIntoConstraints = false
        dnsPop.controlSize = .small
        dnsPop.font = NSFont.systemFont(ofSize: 11)
        dnsPop.addItems(withTitles: ["NextDNS", "1.1.1.1"])
        let initialUpstream = currentSelectedUpstream
        dnsPop.selectItem(at: initialUpstream == .cloudflare ? 1 : 0)
        dnsPop.isEnabled = (currentProbeMode != .systemDefault)
        dnsPop.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        dnsPop.target = self
        dnsPop.action = #selector(dnsUpstreamChanged(_:))
        self.dnsUpstreamPopup = dnsPop

        let dToggle = NSSwitch()
        dToggle.translatesAutoresizingMaskIntoConstraints = false
        dToggle.controlSize = .small
        dToggle.state = (currentProbeMode != .systemDefault) ? .on : .off
        dToggle.toolTip = "Toggle encrypted DNS (off uses Default network DNS)"
        dToggle.target = self
        dToggle.action = #selector(nextDnsToggleChanged(_:))
        self.nextDnsToggle = dToggle

        let profLabel = makeLabel("Profile", size: 11, weight: .regular, color: .secondaryLabelColor)

        let devField = NSTextField(string: currentDeviceName)
        devField.translatesAutoresizingMaskIntoConstraints = false
        devField.controlSize = .small
        devField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        devField.placeholderString = detectedComputerName
        devField.toolTip = "NextDNS device label (nextdns.device). Leave blank to use \(detectedComputerName)."
        devField.delegate = self
        devField.target = self
        devField.action = #selector(deviceNameSubmitted)
        self.deviceNameField = devField
        idField.nextKeyView = devField

        idField.toolTip = "NextDNS profile ID"

        // Row 4: Footer controls
        let autoPoll = NSButton(checkboxWithTitle: "Auto", target: self, action: #selector(autoPollToggled(_:)))
        autoPoll.translatesAutoresizingMaskIntoConstraints = false
        autoPoll.controlSize = .small
        autoPoll.font = NSFont.systemFont(ofSize: 11)
        autoPoll.state = UserDefaults.standard.bool(forKey: DnsGatePrefKey.autoPoll) ? .on : .off
        autoPoll.setContentHuggingPriority(.required, for: .vertical)
        self.autoPollCheck = autoPoll

        let intPop = NSPopUpButton(frame: .zero, pullsDown: false)
        intPop.translatesAutoresizingMaskIntoConstraints = false
        intPop.controlSize = .small
        intPop.font = NSFont.systemFont(ofSize: 11)
        intPop.addItems(withTitles: ["1s", "2s", "5s"])
        let savedSec = UserDefaults.standard.integer(forKey: DnsGatePrefKey.pollIntervalSec)
        switch savedSec {
        case 1: intPop.selectItem(at: 0)
        case 5: intPop.selectItem(at: 2)
        default: intPop.selectItem(at: 1)
        }
        intPop.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        intPop.target = self
        intPop.action = #selector(pollIntervalChanged(_:))
        self.intervalPopup = intPop

        let setupBtn = NSButton(title: "Setup", target: self, action: #selector(setupDaemonClicked))
        setupBtn.translatesAutoresizingMaskIntoConstraints = false
        setupBtn.bezelStyle = .rounded
        setupBtn.controlSize = .small
        setupBtn.isHidden = true
        self.setupButton = setupBtn

        let detailsBtn = NSButton(title: "Details", target: self, action: #selector(detailsClicked))
        detailsBtn.translatesAutoresizingMaskIntoConstraints = false
        detailsBtn.bezelStyle = .rounded
        detailsBtn.controlSize = .small
        detailsBtn.isHidden = false
        self.detailsButton = detailsBtn

        let probeBtn = NSButton(title: "Probe", target: self, action: #selector(probeNowClicked))
        probeBtn.translatesAutoresizingMaskIntoConstraints = false
        probeBtn.bezelStyle = .rounded
        probeBtn.controlSize = .small
        self.probeNowButton = probeBtn

        let quitBtn = NSButton(title: "Quit module", target: self, action: #selector(quitModuleOnly))
        quitBtn.translatesAutoresizingMaskIntoConstraints = false
        quitBtn.bezelStyle = .rounded
        quitBtn.controlSize = .small
        self.quitButton = quitBtn

        for v in [wDot, wLabel, actionPop, wToggle, dDot, dLabel, dnsPop, dToggle, profLabel, idField, devField, autoPoll, intPop, setupBtn, detailsBtn, probeBtn, quitBtn] as [NSView] {
            cv.addSubview(v)
        }

        NSLayoutConstraint.activate([
            // Row 1: WARP
            wDot.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 16),
            wDot.topAnchor.constraint(equalTo: cv.topAnchor, constant: 18),

            wLabel.centerYAnchor.constraint(equalTo: wDot.centerYAnchor),
            wLabel.leadingAnchor.constraint(equalTo: wDot.trailingAnchor, constant: 7),
            wLabel.widthAnchor.constraint(equalToConstant: 46),

            wToggle.centerYAnchor.constraint(equalTo: wDot.centerYAnchor),
            wToggle.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -16),

            actionPop.centerYAnchor.constraint(equalTo: wDot.centerYAnchor),
            actionPop.leadingAnchor.constraint(equalTo: wLabel.trailingAnchor, constant: 8),
            actionPop.trailingAnchor.constraint(equalTo: wToggle.leadingAnchor, constant: -8),

            // Row 2: DNS
            dDot.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 16),
            dDot.topAnchor.constraint(equalTo: wDot.bottomAnchor, constant: 20),

            dLabel.centerYAnchor.constraint(equalTo: dDot.centerYAnchor),
            dLabel.leadingAnchor.constraint(equalTo: dDot.trailingAnchor, constant: 7),
            dLabel.widthAnchor.constraint(equalToConstant: 46),

            dToggle.centerYAnchor.constraint(equalTo: dDot.centerYAnchor),
            dToggle.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -16),

            dnsPop.centerYAnchor.constraint(equalTo: dDot.centerYAnchor),
            dnsPop.leadingAnchor.constraint(equalTo: dLabel.trailingAnchor, constant: 8),
            dnsPop.trailingAnchor.constraint(equalTo: dToggle.leadingAnchor, constant: -8),

            // Row 3: Profile ID + Device name
            idField.topAnchor.constraint(equalTo: dnsPop.bottomAnchor, constant: 12),
            idField.leadingAnchor.constraint(equalTo: dLabel.trailingAnchor, constant: 8),
            idField.widthAnchor.constraint(equalToConstant: 64),

            devField.centerYAnchor.constraint(equalTo: idField.centerYAnchor),
            devField.leadingAnchor.constraint(equalTo: idField.trailingAnchor, constant: 8),
            devField.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -16),

            profLabel.centerYAnchor.constraint(equalTo: idField.centerYAnchor),
            profLabel.leadingAnchor.constraint(equalTo: dLabel.leadingAnchor),
            profLabel.widthAnchor.constraint(equalToConstant: 46),

            // Row 4: Polling + Probe
            autoPoll.topAnchor.constraint(equalTo: idField.bottomAnchor, constant: 18),
            autoPoll.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 16),

            intPop.centerYAnchor.constraint(equalTo: autoPoll.centerYAnchor),
            intPop.leadingAnchor.constraint(equalTo: autoPoll.trailingAnchor, constant: 4),
            intPop.trailingAnchor.constraint(equalTo: detailsBtn.trailingAnchor),

            probeBtn.centerYAnchor.constraint(equalTo: autoPoll.centerYAnchor),
            probeBtn.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -16),
            probeBtn.widthAnchor.constraint(equalToConstant: 90),

            // Row 5: Setup + Quit
            quitBtn.topAnchor.constraint(equalTo: probeBtn.bottomAnchor, constant: 10),
            quitBtn.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -16),
            quitBtn.widthAnchor.constraint(equalToConstant: 90),
            quitBtn.bottomAnchor.constraint(equalTo: cv.bottomAnchor, constant: -16),

            setupBtn.centerYAnchor.constraint(equalTo: quitBtn.centerYAnchor),
            setupBtn.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 16),
            setupBtn.widthAnchor.constraint(equalToConstant: 90),

            detailsBtn.centerYAnchor.constraint(equalTo: quitBtn.centerYAnchor),
            detailsBtn.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 16),
            detailsBtn.widthAnchor.constraint(equalToConstant: 90)
        ])

        w.layoutIfNeeded()
        w.setContentSize(NSSize(width: 288, height: cv.fittingSize.height))
        w.center()
        self.window = w
        suppressInitialAutofocus = true
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in
            self?.window?.makeFirstResponder(nil)
            self?.suppressInitialAutofocus = false
        }
    }

    private func refreshInstalledProfile() {
        service.detectInstalledNextDnsProfile { [weak self] profile in
            guard let self = self else { return }
            self.installedProfile = profile
            if let pid = profile?.profileId,
               self.profileIdField?.currentEditor() == nil,
               self.profileIdField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.profileIdField.stringValue = pid
                UserDefaults.standard.set(pid, forKey: DnsGatePrefKey.profileId)
                self.triggerProbe()
            }
        }
    }

    private func syncConfiguredNextDnsFromDisk() {
        service.readConfiguredNextDnsSettings { [weak self] configExists, cfgProfileId, cfgDeviceName in
            guard let self = self, configExists else { return }
            var changed = false
            if let pid = cfgProfileId {
                let prev = UserDefaults.standard.string(forKey: DnsGatePrefKey.profileId) ?? ""
                UserDefaults.standard.set(pid, forKey: DnsGatePrefKey.profileId)
                if self.profileIdField?.currentEditor() == nil {
                    self.profileIdField?.stringValue = pid
                }
                if prev != pid {
                    changed = true
                }
            }
            if let dev = cfgDeviceName {
                UserDefaults.standard.set(dev, forKey: DnsGatePrefKey.deviceName)
                if self.deviceNameField?.currentEditor() == nil {
                    self.deviceNameField?.stringValue = dev
                }
            }
            if changed {
                self.triggerProbe()
            }
        }
    }

    private func checkDaemonOnOpenIfNeeded() {
        service.checkInstallEnvironment { [weak self] state, officialWarpLoaded in
            guard let self = self else { return }
            if !self.isEngineLoading {
                let ready = (state == .ready)
                self.setupButton?.isHidden = ready
                self.detailsButton?.isHidden = !ready
            }
            guard !self.hasPromptedDaemonSetup,
                  !self.isPresentingSetupSheet,
                  self.isWindowVisible,
                  state != .ready else {
                return
            }
            self.hasPromptedDaemonSetup = true
            self.presentDaemonInstallPrompt(state: state, officialWarpLoaded: officialWarpLoaded)
        }
    }

    private func presentDaemonInstallPrompt(state: DaemonInstallState, officialWarpLoaded: Bool) {
        guard let w = window, !isPresentingSetupSheet else { return }
        isPresentingSetupSheet = true

        let alert = NSAlert()
        alert.alertStyle = .informational
        switch state {
        case .needsUpdate:
            alert.messageText = "Update dnsgate Tunnel Daemon?"
        case .stopped:
            alert.messageText = "Start dnsgate Tunnel Daemon?"
        case .needsInstall, .ready:
            alert.messageText = "Install dnsgate Tunnel Daemon?"
        }

        var info = "dnsgate needs a one-time administrator install to run its embedded MASQUE utun tunnel (usque) and local DoH resolver (127.0.0.1:53). After Touch ID or password approval, toggling WARP and DNS requires no further prompts."
        if officialWarpLoaded {
            info += "\n\nCloudflare WARP's background daemon is currently active and will be stopped and unloaded so the two tunnels do not conflict."
        }
        alert.informativeText = info
        alert.addButton(withTitle: state == .stopped ? "Start Daemon" : "Install & Start")
        alert.addButton(withTitle: "Not Now")
        alert.window.appearance = NSAppearance(named: .darkAqua)

        alert.beginSheetModal(for: w) { [weak self] response in
            guard let self = self else { return }
            self.isPresentingSetupSheet = false
            if response == .alertFirstButtonReturn {
                self.runDaemonInstallFlow(stopOfficialWarp: officialWarpLoaded)
            }
        }
    }

    private func beginEngineLoading() {
        isEngineLoading = true
        loadingGeneration &+= 1
        setControlsEnabled(false)
        loadingBarController?.beginLoading()
    }

    private func settleAndFinishEngineLoading(
        probeMode: NextDnsProbeMode? = nil,
        commitBeforeUI: (() -> Void)? = nil,
        afterUISettled: (() -> Void)? = nil
    ) {
        let gen = loadingGeneration
        let pid = currentProfileId
        let dev = currentDeviceName
        let mode = probeMode ?? currentProbeMode
        let settleTracker = ProcessTracker()

        service.runSample(profileId: pid, deviceName: dev, probeMode: mode, tracker: settleTracker) { [weak self] sample in
            guard let self = self, self.loadingGeneration == gen else { return }
            let finish = { [weak self] in
                guard let self = self, self.loadingGeneration == gen else { return }
                commitBeforeUI?()
                self.isRunningAction = false
                self.isEngineLoading = false
                self.setControlsEnabled(true)
                self.latestSample = sample
                self.applySampleToUI(sample)
                afterUISettled?()
                self.syncPollTimer()
            }
            if let bar = self.loadingBarController {
                bar.completeAndHide(completion: finish)
            } else {
                finish()
            }
        }
    }


    private func finishEngineLoadingWithProbe(
        generation gen: UInt64,
        probeMode: NextDnsProbeMode? = nil,
        afterUISettled: (() -> Void)? = nil
    ) {
        let pid = currentProfileId
        let dev = currentDeviceName
        let mode = probeMode ?? currentProbeMode
        let settleTracker = ProcessTracker()

        service.runSample(profileId: pid, deviceName: dev, probeMode: mode, tracker: settleTracker) { [weak self] sample in
            guard let self = self, self.loadingGeneration == gen else { return }
            let finish = { [weak self] in
                guard let self = self, self.loadingGeneration == gen else { return }
                self.isEngineLoading = false
                self.latestSample = sample
                self.applySampleToUI(sample)
                afterUISettled?()
                self.syncPollTimer()
            }
            if let bar = self.loadingBarController {
                bar.completeAndHide(completion: finish)
            } else {
                finish()
            }
        }
    }

    private func runDaemonInstallFlow(stopOfficialWarp: Bool) {
        guard !isRunningAction else { return }
        _ = commitProfileId(triggerNewProbe: false)
        _ = commitDeviceName(triggerNewProbe: false)
        isRunningAction = true
        setControlsEnabled(false)
        let gen = loadingGeneration

        let initialMode = DnsGateLogic.effectiveDnsMode(requested: currentProbeMode, profileId: currentProfileId)
        service.installOrRepairDaemon(
            profileId: currentProfileId,
            deviceName: currentDeviceName,
            dnsMode: initialMode,
            stopOfficialWarp: stopOfficialWarp,
            onAuthorized: { [weak self] in
                guard let self = self, self.isRunningAction, self.loadingGeneration == gen else { return }
                self.beginEngineLoading()
            }
        ) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success:
                if !self.isEngineLoading {
                    self.beginEngineLoading()
                }
                self.settleAndFinishEngineLoading()
            case .failure(let err):
                if self.isEngineLoading {
                    self.settleAndFinishEngineLoading(afterUISettled: { [weak self] in
                        self?.presentActionError(title: "Daemon Setup Failed", message: err.localizedDescription)
                    })
                } else {
                    self.isRunningAction = false
                    self.setControlsEnabled(true)
                    self.presentActionError(title: "Daemon Setup Failed", message: err.localizedDescription)
                    self.triggerProbe()
                }
            }
        }
    }

    private func setControlsEnabled(_ enabled: Bool) {
        warpToggle?.isEnabled = enabled
        daemonActionPopup?.isEnabled = enabled
        dnsUpstreamPopup?.isEnabled = enabled && (currentProbeMode != .systemDefault)
        nextDnsToggle?.isEnabled = enabled
        setupButton?.isEnabled = enabled
        detailsButton?.isEnabled = enabled
        probeNowButton?.isEnabled = enabled
    }

    private func syncPollTimer() {
        pollTimer?.invalidate()
        pollTimer = nil
        guard isWindowVisible, autoPollCheck?.state == .on else { return }
        let sec = max(1, UserDefaults.standard.integer(forKey: DnsGatePrefKey.pollIntervalSec))
        pollTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(sec), repeats: true) { [weak self] _ in
            self?.triggerProbe()
        }
    }

    private func triggerProbe() {
        guard isWindowVisible else {
            isManualProbeInFlight = false
            probeNowButton?.isEnabled = true
            probeNowButton?.title = "Probe"
            return
        }
        if isEngineLoading || isRunningAction || isRestoringState {
            return
        }
        if isProbing {
            pendingReprobe = true
            return
        }
        isProbing = true
        pendingReprobe = false
        tracker.reset()

        let gen = loadingGeneration
        let pid = currentProfileId
        let dev = currentDeviceName
        let mode = currentProbeMode
        service.runSample(profileId: pid, deviceName: dev, probeMode: mode, tracker: tracker) { [weak self] sample in
            guard let self = self else { return }
            self.isProbing = false
            if self.loadingGeneration != gen || self.isEngineLoading || self.isRunningAction || self.isRestoringState {
                return
            }
            self.latestSample = sample
            self.applySampleToUI(sample)
            if self.isManualProbeInFlight && !self.pendingReprobe {
                self.isManualProbeInFlight = false
                self.probeNowButton?.isEnabled = true
                let ok = (sample.cfTrace != nil || sample.nextDnsResult != nil || sample.daemonStatus != nil)
                self.probeNowButton?.title = ok ? "Updated" : "Failed"
                let resetWork = DispatchWorkItem { [weak self] in
                    self?.probeNowButton?.title = "Probe"
                }
                self.probeFeedbackResetWorkItem?.cancel()
                self.probeFeedbackResetWorkItem = resetWork
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: resetWork)
            }
            if self.pendingReprobe {
                self.pendingReprobe = false
                self.triggerProbe()
            }
        }
    }

    private func applySampleToUI(_ s: DnsGateSample) {
        let daemonReady = (s.daemonInstallState == .ready)
        setupButton?.isHidden = daemonReady
        detailsButton?.isHidden = !daemonReady

        // WARP dot & controls
        let warpColor: NSColor
        switch s.daemonInstallState {
        case .needsInstall:
            warpColor = .systemRed
        case .stopped:
            warpColor = .systemRed
        case .ready, .needsUpdate:
            switch s.warpState {
            case .connected:
                warpColor = s.isWarpTraceOn ? .systemGreen : .systemYellow
            case .connecting:
                warpColor = .systemYellow
            case .disconnected:
                warpColor = .systemGray
            case .unable, .unknown:
                warpColor = .systemRed
            }
        }
        warpDot?.layer?.backgroundColor = warpColor.cgColor

        if s.daemonInstallState == .needsInstall {
            if !isRunningAction && !isRestoringState {
                warpToggle?.state = .off
            }
            daemonActionPopup?.item(at: 0)?.title = "Daemon missing"
        } else if s.daemonInstallState == .stopped {
            if !isRunningAction && !isRestoringState {
                warpToggle?.state = .off
            }
            daemonActionPopup?.item(at: 0)?.title = "Daemon stopped"
        } else {
            let tunnelOn = s.daemonStatus?.tunnelOn ?? false
            if !isRunningAction && !isRestoringState {
                warpToggle?.state = tunnelOn ? .on : .off
            }
            if tunnelOn {
                let iface = (s.daemonStatus?.tunIface ?? "").isEmpty ? "utun" : s.daemonStatus!.tunIface!
                daemonActionPopup?.item(at: 0)?.title = "MASQUE (\(iface))"
            } else {
                daemonActionPopup?.item(at: 0)?.title = "MASQUE (off)"
            }
        }
        daemonActionPopup?.selectItem(at: 0)

        // Sync DNS dropdown and master toggle to live daemon dns_mode when available
        if let dnsModeRaw = s.daemonStatus?.dnsMode,
           let liveMode = NextDnsProbeMode(rawValue: dnsModeRaw),
           !isRunningAction && !isRestoringState {
            switch liveMode {
            case .nextdns:
                UserDefaults.standard.set(NextDnsProbeMode.nextdns.rawValue, forKey: DnsGatePrefKey.selectedUpstream)
                UserDefaults.standard.set(NextDnsProbeMode.nextdns.rawValue, forKey: DnsGatePrefKey.probeMode)
                dnsUpstreamPopup?.selectItem(at: 0)
                dnsUpstreamPopup?.isEnabled = true
                nextDnsToggle?.state = .on
            case .cloudflare:
                UserDefaults.standard.set(NextDnsProbeMode.cloudflare.rawValue, forKey: DnsGatePrefKey.selectedUpstream)
                UserDefaults.standard.set(NextDnsProbeMode.cloudflare.rawValue, forKey: DnsGatePrefKey.probeMode)
                dnsUpstreamPopup?.selectItem(at: 1)
                dnsUpstreamPopup?.isEnabled = true
                nextDnsToggle?.state = .on
            case .systemDefault:
                UserDefaults.standard.set(NextDnsProbeMode.systemDefault.rawValue, forKey: DnsGatePrefKey.probeMode)
                dnsUpstreamPopup?.selectItem(at: currentSelectedUpstream == .cloudflare ? 1 : 0)
                dnsUpstreamPopup?.isEnabled = false
                nextDnsToggle?.state = .off
            }
        } else if !isRunningAction && !isRestoringState {
            let encryptedOn = (currentProbeMode != .systemDefault)
            dnsUpstreamPopup?.selectItem(at: currentSelectedUpstream == .cloudflare ? 1 : 0)
            dnsUpstreamPopup?.isEnabled = encryptedOn
            nextDnsToggle?.state = encryptedOn ? .on : .off
        }

        syncRememberedStateFromLiveStatusIfAppropriate(s.daemonStatus)

        // DNS dot
        let dnsColor: NSColor
        if let nd = s.nextDnsResult {
            if nd.isNextDnsActive {
                dnsColor = nd.hasRecognizedProfile
                    ? NSColor(calibratedRed: 0.20, green: 0.84, blue: 0.82, alpha: 1.0)
                    : .systemYellow
            } else {
                dnsColor = .systemGray
            }
        } else {
            dnsColor = .systemRed
        }
        dnsDot?.layer?.backgroundColor = dnsColor.cgColor

        let daemonActiveNow = Self.isDaemonRoutingActive(s.daemonStatus)
        if daemonActiveNow != isDaemonActive {
            isDaemonActive = daemonActiveNow
            onWindowStateChanged?()
        }

        // Tooltips for live probe telemetry and any daemon errors
        let cfPart: String
        if let trace = s.cfTrace {
            let warpVal = trace.warp ?? "off"
            let colo = trace.colo.map { ", \($0)" } ?? ""
            cfPart = "CF \(DnsGateLogic.formatMs(s.cfTraceLatencyMs)) (warp=\(warpVal)\(colo))"
        } else {
            cfPart = "CF err"
        }

        let dohPart: String
        if let doh = s.dohProbeResult {
            let state = doh.filteredByNextDns ? "Blocked" : (s.nextDnsProbeMode == .cloudflare ? "1.1.1.1" : "Open")
            dohPart = "DoH \(DnsGateLogic.formatMs(s.dohProbeLatencyMs)) (\(state))"
        } else {
            dohPart = "DoH --"
        }

        if let tunErr = s.daemonStatus?.tunErr, !tunErr.isEmpty {
            warpDot?.toolTip = "Tunnel: \(tunErr)"
        } else {
            warpDot?.toolTip = "\(s.warpState.rawValue) | \(cfPart)"
        }

        if let dnsErr = s.daemonStatus?.dnsErr, !dnsErr.isEmpty {
            dnsDot?.toolTip = "DNS: \(dnsErr)"
        } else if let nd = s.nextDnsResult {
            let dev = nd.deviceName.map { ", \($0)" } ?? ""
            dnsDot?.toolTip = "NextDNS: \(nd.status)\(dev) | \(dohPart)"
        } else {
            dnsDot?.toolTip = "NextDNS: err | \(dohPart)"
        }
    }

    private func presentActionError(title: String, message: String) {
        guard let w = window, w.isVisible, !isPresentingSetupSheet else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.window.appearance = NSAppearance(named: .darkAqua)
        alert.beginSheetModal(for: w, completionHandler: nil)
    }

    // MARK: - Profile ID Editing

    func controlTextDidEndEditing(_ obj: Notification) {
        let field = obj.object as? NSTextField
        if field === deviceNameField {
            _ = commitDeviceName(triggerNewProbe: false)
        } else if field === profileIdField {
            _ = commitProfileId(triggerNewProbe: false)
        }
    }

    @objc private func profileIdSubmitted() {
        _ = commitProfileId(triggerNewProbe: true)
        window?.makeFirstResponder(nil)
    }

    @objc private func deviceNameSubmitted() {
        _ = commitDeviceName(triggerNewProbe: true)
        window?.makeFirstResponder(nil)
    }

    @discardableResult
    private func commitProfileId(triggerNewProbe: Bool) -> Bool {
        let raw = profileIdField?.stringValue ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean: String
        if trimmed.isEmpty {
            clean = ""
        } else if let valid = DnsGateLogic.normalizeProfileId(trimmed) {
            clean = valid
        } else {
            profileIdField?.stringValue = currentProfileId
            NSSound.beep()
            return false
        }
        profileIdField?.stringValue = clean
        let previous = UserDefaults.standard.string(forKey: DnsGatePrefKey.profileId) ?? ""
        UserDefaults.standard.set(clean, forKey: DnsGatePrefKey.profileId)

        if clean.isEmpty && currentProbeMode == .nextdns {
            UserDefaults.standard.set(NextDnsProbeMode.systemDefault.rawValue, forKey: DnsGatePrefKey.probeMode)
            var remembered = DnsGateLogic.loadRememberedState()
            if remembered.dnsMode == .nextdns {
                remembered.dnsMode = .systemDefault
                DnsGateLogic.saveRememberedState(remembered)
            }
            nextDnsToggle?.state = .off
            dnsUpstreamPopup?.isEnabled = false
        }

        if previous != clean || triggerNewProbe {
            let daemonInstalled = FileManager.default.fileExists(atPath: DnsGateLogic.daemonPlistPath)
            let configExists = FileManager.default.fileExists(atPath: DnsGateProbeService.configFileURL().path)
            if daemonInstalled || configExists {
                service.updateNextDnsConfig(
                    profileId: clean,
                    deviceName: currentDeviceName,
                    reloadIfActive: true
                ) { [weak self] result in
                    if case .failure(let err) = result {
                        self?.presentActionError(title: "NextDNS Config Error", message: err.localizedDescription)
                    }
                    self?.triggerProbe()
                }
            } else if triggerNewProbe {
                triggerProbe()
            }
        }
        return true
    }

    @discardableResult
    private func commitDeviceName(triggerNewProbe: Bool) -> Bool {
        let raw = deviceNameField?.stringValue ?? ""
        guard let clean = DnsGateLogic.normalizeDeviceName(raw) else {
            deviceNameField?.stringValue = currentDeviceName
            NSSound.beep()
            return false
        }
        deviceNameField?.stringValue = clean
        let previous = UserDefaults.standard.string(forKey: DnsGatePrefKey.deviceName) ?? ""
        UserDefaults.standard.set(clean, forKey: DnsGatePrefKey.deviceName)

        if previous != clean || triggerNewProbe {
            let daemonInstalled = FileManager.default.fileExists(atPath: DnsGateLogic.daemonPlistPath)
            let configExists = FileManager.default.fileExists(atPath: DnsGateProbeService.configFileURL().path)
            if daemonInstalled || configExists {
                service.updateNextDnsConfig(
                    profileId: currentProfileId,
                    deviceName: clean,
                    reloadIfActive: true
                ) { [weak self] result in
                    if case .failure(let err) = result {
                        self?.presentActionError(title: "NextDNS Config Error", message: err.localizedDescription)
                    }
                    self?.triggerProbe()
                }
            } else if triggerNewProbe {
                triggerProbe()
            }
        }
        return true
    }

    // MARK: - Actions

    @objc private func autoPollToggled(_ sender: NSButton) {
        let on = sender.state == .on
        UserDefaults.standard.set(on, forKey: DnsGatePrefKey.autoPoll)
        syncPollTimer()
        if on {
            triggerProbe()
        }
    }

    @objc private func pollIntervalChanged(_ sender: NSPopUpButton) {
        let sec: Int
        switch sender.indexOfSelectedItem {
        case 0: sec = 1
        case 2: sec = 5
        default: sec = 2
        }
        UserDefaults.standard.set(sec, forKey: DnsGatePrefKey.pollIntervalSec)
        syncPollTimer()
    }

    @objc private func probeNowClicked() {
        _ = commitProfileId(triggerNewProbe: false)
        _ = commitDeviceName(triggerNewProbe: false)
        probeFeedbackResetWorkItem?.cancel()
        probeFeedbackResetWorkItem = nil
        isManualProbeInFlight = true
        probeNowButton?.title = "Probing..."
        probeNowButton?.isEnabled = false
        triggerProbe()
    }

    @objc private func detailsClicked() {
        guard let w = window else { return }
        let s = latestSample
        var lines: [String] = []

        if let st = s?.daemonStatus {
            let tunText = st.tunnelOn ? "on (\((st.tunIface ?? "").isEmpty ? "utun" : st.tunIface!))" : "off"
            lines.append("Tunnel: \(tunText)")
            if let err = st.tunErr, !err.isEmpty {
                lines.append("Tunnel error: \(err)")
            }
        } else {
            lines.append("Tunnel: \(s?.warpState.rawValue ?? "Unknown")")
        }

        if let trace = s?.cfTrace {
            let warpVal = trace.warp ?? "off"
            let colo = trace.colo ?? "--"
            let ip = trace.ip ?? "--"
            lines.append("CF trace: warp=\(warpVal), colo=\(colo), ip=\(ip) (\(DnsGateLogic.formatMs(s?.cfTraceLatencyMs)))")
        } else {
            lines.append("CF trace: unavailable")
        }

        let dnsMode = s?.nextDnsProbeMode.shortLabel ?? currentProbeMode.shortLabel
        if let nd = s?.nextDnsResult {
            let proto = nd.protocolName ?? "--"
            let dev = nd.deviceName ?? "--"
            lines.append("DNS (\(dnsMode)): \(nd.status), \(proto), device=\(dev) (\(DnsGateLogic.formatMs(s?.nextDnsLatencyMs)))")
        } else {
            lines.append("DNS (\(dnsMode)): unavailable")
        }

        if let doh = s?.dohProbeResult {
            let dohState = doh.filteredByNextDns ? "Blocked" : (s?.nextDnsProbeMode == .cloudflare ? "1.1.1.1" : "Open")
            lines.append("DoH test: \(dohState) (\(DnsGateLogic.formatMs(s?.dohProbeLatencyMs)))")
        }

        if let stats = s?.daemonStats {
            let hitPct = Int((stats.dnsCacheRate * 100.0).rounded())
            lines.append("")
            lines.append("Daemon uptime: \(stats.uptimeSec)s, reconnects: \(stats.reconnects)")
            lines.append("DNS queries: \(stats.dnsQueries) (\(hitPct)% cached), fallbacks: \(stats.dnsFallbacks)")
            lines.append("Direct pins: \(stats.directPins), routes: \(stats.directRoutes)")
        }

        let summary = lines.joined(separator: "\n")
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "dnsgate Status"
        alert.informativeText = summary
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open Log")
        alert.addButton(withTitle: "Copy")
        alert.window.appearance = NSAppearance(named: .darkAqua)
        alert.beginSheetModal(for: w) { resp in
            if resp == .alertSecondButtonReturn {
                let logFile = DnsGateProbeService.logsDirURL().appendingPathComponent("dnsgate.log")
                if FileManager.default.fileExists(atPath: logFile.path) {
                    NSWorkspace.shared.open(logFile)
                } else {
                    NSWorkspace.shared.open(DnsGateProbeService.logsDirURL())
                }
            } else if resp == .alertThirdButtonReturn {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(summary, forType: .string)
            }
        }
    }

    @objc private func quitModuleOnly() {
        stopDaemonAndHideWindow()
    }

    @objc private func setupDaemonClicked() {
        service.checkInstallEnvironment { [weak self] state, officialWarpLoaded in
            guard let self = self else { return }
            self.presentDaemonInstallPrompt(state: state, officialWarpLoaded: officialWarpLoaded)
        }
    }

    @objc private func warpToggleChanged(_ sender: NSSwitch) {
        let turnOn = (sender.state == .on)
        guard !isRunningAction else {
            sender.state = turnOn ? .off : .on
            return
        }

        if latestSample?.daemonInstallState == .needsInstall || latestSample?.daemonInstallState == .stopped {
            sender.state = .off
            setupDaemonClicked()
            return
        }

        isRunningAction = true
        beginEngineLoading()
        let gen = loadingGeneration

        service.applyWarpToggle(turnOn: turnOn) { [weak self] outcome in
            guard let self = self, self.loadingGeneration == gen else { return }
            switch outcome {
            case .unavailable(let installState):
                self.isRunningAction = false
                self.isEngineLoading = false
                self.loadingBarController?.cancelImmediate()
                self.setControlsEnabled(true)
                sender.state = .off
                var remembered = DnsGateLogic.loadRememberedState()
                remembered.warpOn = false
                DnsGateLogic.saveRememberedState(remembered)
                self.presentDaemonInstallPrompt(
                    state: installState,
                    officialWarpLoaded: DnsGateProbeService.isOfficialWarpDaemonLoaded()
                )
            case .success(let rep):
                var remembered = DnsGateLogic.loadRememberedState()
                remembered.warpOn = turnOn
                remembered.stoppedByModuleQuit = false
                DnsGateLogic.saveRememberedState(remembered)

                self.isRunningAction = false
                self.setControlsEnabled(true)
                if let st = rep.status {
                    self.applyDaemonStatusImmediately(st)
                }
                self.finishEngineLoadingWithProbe(generation: gen)
            case .failure(let err):
                self.isRunningAction = false
                self.setControlsEnabled(true)
                sender.state = turnOn ? .off : .on
                self.finishEngineLoadingWithProbe(generation: gen) { [weak self] in
                    self?.presentActionError(title: "WARP Toggle Failed", message: err.localizedDescription)
                }
            }
        }
    }

    @objc private func daemonActionSelected(_ sender: NSPopUpButton) {
        let tag = sender.selectedItem?.tag ?? 0
        sender.selectItem(at: 0)
        guard tag != 0 else { return }

        switch tag {
        case 1: // Reconnect tunnel
            guard !isRunningAction else { return }
            isRunningAction = true
            beginEngineLoading()
            service.runDaemonCommand(cmd: "restart") { [weak self] result in
                guard let self = self else { return }
                if case .failure(let err) = result {
                    self.settleAndFinishEngineLoading(afterUISettled: { [weak self] in
                        self?.presentActionError(title: "Reconnect Failed", message: err.localizedDescription)
                    })
                } else {
                    self.settleAndFinishEngineLoading()
                }
            }
        case 2: // Re-register WARP identity
            guard !isRunningAction else { return }
            isRunningAction = true
            beginEngineLoading()
            service.reRegisterIdentity { [weak self] result in
                guard let self = self else { return }
                if case .failure(let err) = result {
                    self.settleAndFinishEngineLoading(afterUISettled: { [weak self] in
                        self?.presentActionError(title: "WARP Registration Failed", message: err.localizedDescription)
                    })
                } else {
                    self.settleAndFinishEngineLoading()
                }
            }
        case 3: // Setup / update daemon
            setupDaemonClicked()
        case 4: // Uninstall daemon
            guard let w = window else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Uninstall dnsgate Daemon?"
            alert.informativeText = "This stops the MASQUE tunnel, restores your network DNS settings, and removes /Library/LaunchDaemons/\(DnsGateLogic.daemonLabel).plist."
            alert.addButton(withTitle: "Uninstall")
            alert.addButton(withTitle: "Cancel")
            alert.window.appearance = NSAppearance(named: .darkAqua)
            alert.beginSheetModal(for: w) { [weak self] resp in
                guard let self = self, resp == .alertFirstButtonReturn else { return }
                self.isRunningAction = true
                self.setControlsEnabled(false)
                let gen = self.loadingGeneration
                self.service.uninstallDaemon(onAuthorized: { [weak self] in
                    guard let self = self, self.isRunningAction, self.loadingGeneration == gen else { return }
                    self.beginEngineLoading()
                }) { [weak self] res in
                    guard let self = self else { return }
                    if case .failure(let err) = res {
                        if self.isEngineLoading {
                            self.settleAndFinishEngineLoading(afterUISettled: { [weak self] in
                                self?.presentActionError(title: "Uninstall Failed", message: err.localizedDescription)
                            })
                        } else {
                            self.isRunningAction = false
                            self.setControlsEnabled(true)
                            self.presentActionError(title: "Uninstall Failed", message: err.localizedDescription)
                            self.triggerProbe()
                        }
                    } else {
                        if !self.isEngineLoading {
                            self.beginEngineLoading()
                        }
                        self.settleAndFinishEngineLoading()
                    }
                }
            }
        default:
            break
        }
    }

    @objc private func nextDnsToggleChanged(_ sender: NSSwitch) {
        let mode: NextDnsProbeMode = (sender.state == .on) ? currentSelectedUpstream : .systemDefault
        applyProbeMode(mode)
    }

    @objc private func dnsUpstreamChanged(_ sender: NSPopUpButton) {
        let upstream: NextDnsProbeMode = (sender.indexOfSelectedItem == 1) ? .cloudflare : .nextdns
        if nextDnsToggle?.state == .on {
            applyProbeMode(upstream)
        } else {
            UserDefaults.standard.set(upstream.rawValue, forKey: DnsGatePrefKey.selectedUpstream)
        }
    }

    private func applyProbeMode(_ mode: NextDnsProbeMode) {
        guard !isRunningAction else {
            let prevProbe = currentProbeMode
            nextDnsToggle?.state = (prevProbe != .systemDefault) ? .on : .off
            dnsUpstreamPopup?.selectItem(at: currentSelectedUpstream == .cloudflare ? 1 : 0)
            return
        }
        _ = commitProfileId(triggerNewProbe: false)
        _ = commitDeviceName(triggerNewProbe: false)

        let prevProbe = currentProbeMode
        let prevUpstream = currentSelectedUpstream

        if mode == .nextdns && currentProfileId.isEmpty {
            nextDnsToggle?.state = (prevProbe != .systemDefault) ? .on : .off
            dnsUpstreamPopup?.selectItem(at: prevUpstream == .cloudflare ? 1 : 0)
            dnsUpstreamPopup?.isEnabled = (prevProbe != .systemDefault)
            window?.makeFirstResponder(profileIdField)
            presentActionError(
                title: "NextDNS Profile ID Required",
                message: "Enter your NextDNS profile ID (for example abc123) or switch DNS to 1.1.1.1."
            )
            return
        }

        // Reflect target control state immediately without snapping backward.
        nextDnsToggle?.state = (mode != .systemDefault) ? .on : .off
        if mode != .systemDefault {
            dnsUpstreamPopup?.selectItem(at: mode == .cloudflare ? 1 : 0)
        }
        dnsUpstreamPopup?.isEnabled = (mode != .systemDefault)

        isRunningAction = true
        beginEngineLoading()
        let gen = loadingGeneration

        let commitNewMode = {
            if mode != .systemDefault {
                UserDefaults.standard.set(mode.rawValue, forKey: DnsGatePrefKey.selectedUpstream)
            }
            UserDefaults.standard.set(mode.rawValue, forKey: DnsGatePrefKey.probeMode)
            var remembered = DnsGateLogic.loadRememberedState()
            remembered.dnsMode = mode
            remembered.stoppedByModuleQuit = false
            DnsGateLogic.saveRememberedState(remembered)
        }

        service.applyDnsMode(mode: mode) { [weak self] outcome in
            guard let self = self, self.loadingGeneration == gen else { return }
            switch outcome {
            case .unavailable:
                commitNewMode()
                self.isRunningAction = false
                self.setControlsEnabled(true)
                self.finishEngineLoadingWithProbe(generation: gen, probeMode: mode)
            case .success(let rep):
                commitNewMode()
                self.isRunningAction = false
                self.setControlsEnabled(true)
                if let st = rep.status {
                    self.applyDaemonStatusImmediately(st)
                }
                self.finishEngineLoadingWithProbe(generation: gen, probeMode: mode)
            case .failure(let err):
                self.nextDnsToggle?.state = (prevProbe != .systemDefault) ? .on : .off
                self.dnsUpstreamPopup?.selectItem(at: prevUpstream == .cloudflare ? 1 : 0)
                self.dnsUpstreamPopup?.isEnabled = (prevProbe != .systemDefault)
                self.isRunningAction = false
                self.setControlsEnabled(true)
                self.finishEngineLoadingWithProbe(generation: gen, probeMode: prevProbe) { [weak self] in
                    self?.presentActionError(title: "DNS Switch Failed", message: err.localizedDescription)
                }
            }
        }
    }
}
