import Cocoa

protocol AppModule: AnyObject {
    var moduleId: String { get }
    var menuTitle: String { get }
    var isWindowVisible: Bool { get }
    var hasActiveWork: Bool { get }
    var isVerifyingWork: Bool { get }
    var activeWorkQuitWarning: String? { get }
    var hasOwnStatusItem: Bool { get }
    var statusItemScreenFrame: NSRect? { get }
    var showInCoordinatorMenu: Bool { get }
    var isSupportedOnCurrentHost: Bool { get }
    var canOpenFromConfig: Bool { get }
    var statusNote: String? { get }
    var onWindowStateChanged: (() -> Void)? { get set }
    var isModuleRunning: Bool { get }

    func start()
    func showWindow()
    func enableModule()
    func disableModule()
    func cancelActiveWork()
    func stopForAppTermination(isSystemShutdown: Bool)
    func dismissOwnPopoverImmediately()
}

extension AppModule {
    var hasActiveWork: Bool { false }
    var isVerifyingWork: Bool { false }
    var activeWorkQuitWarning: String? { nil }
    var hasOwnStatusItem: Bool { false }
    var statusItemScreenFrame: NSRect? { nil }
    var showInCoordinatorMenu: Bool { true }
    var isSupportedOnCurrentHost: Bool { true }
    var canOpenFromConfig: Bool { isSupportedOnCurrentHost }
    var statusNote: String? { nil }
    var isModuleRunning: Bool { isWindowVisible || hasActiveWork }
    func enableModule() {}
    func disableModule() {}
    func cancelActiveWork() {}
    func stopForAppTermination(isSystemShutdown: Bool) {}
    func dismissOwnPopoverImmediately() {}
}

struct ModuleDescriptor {
    let id: String
    let title: String
    let isEnabled: Bool
    let isSupported: Bool
    let statusNote: String?
    let canOpen: Bool

    init(id: String, title: String, isEnabled: Bool, isSupported: Bool = true, statusNote: String? = nil, canOpen: Bool? = nil) {
        self.id = id
        self.title = title
        self.isEnabled = isEnabled
        self.isSupported = isSupported
        self.statusNote = statusNote
        self.canOpen = canOpen ?? (isEnabled && isSupported)
    }
}

protocol ModuleToggleHost: AnyObject {
    func primaryModuleDescriptors() -> [ModuleDescriptor]
    func setPrimaryModule(_ id: String, enabled: Bool) -> Bool
    func openPrimaryModule(_ id: String)
    func isCoordinatorStatusItemHit(at screenPoint: NSPoint) -> Bool
    func dismissCoordinatorPopoverImmediately()
}

protocol ModuleToggleHostAware: AnyObject {
    var toggleHost: ModuleToggleHost? { get set }
}

enum AppActivationHelper {
    static func syncPolicy(hasVisibleWindow: Bool) {
        if !hasVisibleWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
