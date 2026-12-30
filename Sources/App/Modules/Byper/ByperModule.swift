import Cocoa

#if arch(arm64)
import Security

// Isolated byper module (Apple Silicon only): hosts ByperHostController with
// its own menu bar battery pill and popover while sharing com.gefaass.byper
// preferences with the standalone app and CLI.
final class ByperModule: AppModule, ModuleToggleHostAware {
    let moduleId = "byper"
    let menuTitle = "byper"
    var onWindowStateChanged: (() -> Void)?
    weak var toggleHost: ModuleToggleHost?

    private let defaults: UserDefaults = UserDefaults(suiteName: "com.gefaass.byper") ?? .standard
    private var host: ByperHostController?
    private var blockedByStandalone = false
    private var shuttingDownFromPopover = false

    var hasOwnStatusItem: Bool { true }
    var showInCoordinatorMenu: Bool { false }
    var isSupportedOnCurrentHost: Bool { true }
    var isWindowVisible: Bool { false }
    var canOpenFromConfig: Bool { host?.isRunning == true }
    var statusItemScreenFrame: NSRect? { host?.statusItemScreenFrame }

    var statusNote: String? {
        if blockedByStandalone || ByperHostController.standaloneAppRunning() {
            return "standalone app running"
        }
        if host?.isRunning == true && !CLIEngineBridge.isCliSuidRoot(at: "/usr/local/bin/byper") {
            return "CLI setup needed"
        }
        return nil
    }

    func start() {
        enableModule()
    }

    func enableModule() {
        if host?.isRunning == true {
            return
        }
        if ByperHostController.standaloneAppRunning() {
            blockedByStandalone = true
            return
        }
        blockedByStandalone = false

        CLIEngineBridge.allowInstallPrompts = true
        CLIEngineBridge.helperInstaller = { [weak self] in
            self?.installCliOnlyWithAdminPrivileges() ?? false
        }

        let controller = ByperHostController(
            defaults: defaults,
            manageLoginItem: false,
            onRequestQuit: { [weak self] in
                guard let self = self else { return }
                self.shuttingDownFromPopover = true
                _ = self.toggleHost?.setPrimaryModule(self.moduleId, enabled: false)
            }
        )
        self.host = controller
        controller.start()
        controller.popover?.onWillShow = { [weak self] in
            self?.toggleHost?.dismissCoordinatorPopoverImmediately()
        }
        controller.popover?.shouldDeferDismissOnMouseDown = { [weak self] _ in
            self?.toggleHost?.isCoordinatorStatusItemHit(at: NSEvent.mouseLocation) ?? false
        }
    }

    func disableModule() {
        let saveResume = !shuttingDownFromPopover
        shuttingDownFromPopover = false
        host?.stop(saveResumeState: saveResume)
        host = nil
        blockedByStandalone = false
    }

    func showWindow() {
        guard host?.isRunning == true else { return }
        host?.togglePopover()
    }

    func dismissOwnPopoverImmediately() {
        host?.closePopover(immediate: true)
    }

    func stopForAppTermination(isSystemShutdown: Bool) {
        _ = isSystemShutdown
        shuttingDownFromPopover = false
        host?.stop(saveResumeState: false)
        host = nil
        blockedByStandalone = false
    }

    // Bridge AuthorizationExecuteWithPrivileges so the admin prompt names
    // pathp (with Touch ID support) instead of routing through /bin/sh.
    @_silgen_name("AuthorizationExecuteWithPrivileges")
    private static func authExecuteWithPrivileges(
        _ authorization: AuthorizationRef,
        _ pathToTool: UnsafePointer<CChar>,
        _ options: UInt32,
        _ arguments: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
        _ communicationsPipe: OpaquePointer?
    ) -> OSStatus

    private func installCliOnlyWithAdminPrivileges() -> Bool {
        guard let resURL = Bundle.main.resourceURL else { return false }
        let cliPath = resURL.appendingPathComponent("byper").path
        let helperPath = resURL.appendingPathComponent("byper-cli-installer").path
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: cliPath),
              fm.isExecutableFile(atPath: helperPath) else {
            return false
        }

        var authRef: AuthorizationRef?
        let authFlags: AuthorizationFlags = [.interactionAllowed, .extendRights, .preAuthorize]
        let authStatus: OSStatus = kAuthorizationRightExecute.withCString { namePtr in
            var rightItem = AuthorizationItem(name: namePtr, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &rightItem) { itemsPtr in
                var rights = AuthorizationRights(count: 1, items: itemsPtr)
                return AuthorizationCreate(&rights, nil, authFlags, &authRef)
            }
        }
        guard authStatus == errAuthorizationSuccess, let auth = authRef else {
            return false
        }
        defer { AuthorizationFree(auth, []) }

        let modeArg = strdup("install-cli-only")
        let cliArg = strdup(cliPath)
        defer {
            free(modeArg)
            free(cliArg)
        }
        var argv: [UnsafeMutablePointer<CChar>?] = [modeArg, cliArg, nil]
        let execStatus = Self.authExecuteWithPrivileges(auth, helperPath, 0, &argv, nil)
        guard execStatus == errAuthorizationSuccess else {
            return false
        }

        var installed = false
        for _ in 0..<30 {
            if CLIEngineBridge.isCliSuidRoot(at: "/usr/local/bin/byper") {
                installed = true
                break
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        if installed && Self.isSipDebugEnabled() {
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "SIP debug restriction is enabled"
                alert.informativeText = "The byper CLI was installed to /usr/local/bin/byper, but bypass charging requires relaxing SIP's debug restriction. Boot into Recovery, open Terminal, and run:\n\ncsrutil enable --without debug"
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }
        return installed
    }

    private static func isSipDebugEnabled() -> Bool {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/csrutil")
        proc.arguments = ["status"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard let text = String(data: data, encoding: .utf8) else { return false }
            if text.contains("Debugging Restrictions: disabled") {
                return false
            }
            if text.contains("Debugging Restrictions: enabled") {
                return true
            }
            return text.contains("System Integrity Protection status: enabled.")
        } catch {
            return false
        }
    }
}

#else

// Intel placeholder so x86_64 builds keep compiling without vendored byper code.
final class ByperModule: AppModule, ModuleToggleHostAware {
    let moduleId = "byper"
    let menuTitle = "byper"
    var onWindowStateChanged: (() -> Void)?
    weak var toggleHost: ModuleToggleHost?

    var hasOwnStatusItem: Bool { true }
    var showInCoordinatorMenu: Bool { false }
    var isSupportedOnCurrentHost: Bool { false }
    var statusNote: String? { "Apple Silicon only" }
    var isWindowVisible: Bool { false }

    func start() {}
    func showWindow() {}
}

#endif
