import Cocoa

protocol AppModule: AnyObject {
    var moduleId: String { get }
    var menuTitle: String { get }
    var isWindowVisible: Bool { get }
    var hasActiveWork: Bool { get }
    var isVerifyingWork: Bool { get }
    var activeWorkQuitWarning: String? { get }
    var onWindowStateChanged: (() -> Void)? { get set }

    func start()
    func showWindow()
    func enableModule()
    func disableModule()
    func cancelActiveWork()
    func stopForAppTermination(isSystemShutdown: Bool)
}

extension AppModule {
    var hasActiveWork: Bool { false }
    var isVerifyingWork: Bool { false }
    var activeWorkQuitWarning: String? { nil }
    func enableModule() {}
    func disableModule() {}
    func cancelActiveWork() {}
    func stopForAppTermination(isSystemShutdown: Bool) {}
}

struct ModuleDescriptor {
    let id: String
    let title: String
    let isEnabled: Bool
}

protocol ModuleToggleHost: AnyObject {
    func primaryModuleDescriptors() -> [ModuleDescriptor]
    func setPrimaryModule(_ id: String, enabled: Bool) -> Bool
}

enum AppActivationHelper {
    static func syncPolicy(hasVisibleWindow: Bool) {
        if !hasVisibleWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
