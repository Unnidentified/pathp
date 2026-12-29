import Cocoa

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
        var filenameKeepExtension: Bool = true

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
            self.copyPath = (try? c.decode(Bool.self, forKey: .copyPath)) ?? true
            self.copyTree = (try? c.decode(Bool.self, forKey: .copyTree)) ?? true
            self.copyContents = (try? c.decode(Bool.self, forKey: .copyContents)) ?? true
            self.copyFilename = (try? c.decode(Bool.self, forKey: .copyFilename)) ?? true
            self.filenameKeepExtension = (try? c.decode(Bool.self, forKey: .filenameKeepExtension)) ?? true
        }
    }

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

    private func buildWindow() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 324),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = "pathcop"
        w.delegate = self
        w.isReleasedWhenClosed = false
        w.center()

        let prefs = loadPrefs()

        let title = NSTextField(labelWithString: "Finder menu items")
        title.font = .boldSystemFont(ofSize: 13)
        title.frame = NSRect(x: 20, y: 278, width: 280, height: 20)
        w.contentView?.addSubview(title)

        let cp = NSButton(checkboxWithTitle: "Copy Path", target: self, action: #selector(toggled(_:)))
        cp.frame = NSRect(x: 20, y: 248, width: 280, height: 20)
        cp.state = prefs.copyPath ? .on : .off
        cp.identifier = NSUserInterfaceItemIdentifier("copyPath")
        w.contentView?.addSubview(cp)

        let ct = NSButton(checkboxWithTitle: "Copy Tree", target: self, action: #selector(toggled(_:)))
        ct.frame = NSRect(x: 20, y: 226, width: 280, height: 20)
        ct.state = prefs.copyTree ? .on : .off
        ct.identifier = NSUserInterfaceItemIdentifier("copyTree")
        w.contentView?.addSubview(ct)

        let cc = NSButton(checkboxWithTitle: "Copy Contents", target: self, action: #selector(toggled(_:)))
        cc.frame = NSRect(x: 20, y: 204, width: 280, height: 20)
        cc.state = prefs.copyContents ? .on : .off
        cc.identifier = NSUserInterfaceItemIdentifier("copyContents")
        w.contentView?.addSubview(cc)

        let cf = NSButton(checkboxWithTitle: "Copy Filename", target: self, action: #selector(toggled(_:)))
        cf.frame = NSRect(x: 20, y: 182, width: 280, height: 20)
        cf.state = prefs.copyFilename ? .on : .off
        cf.identifier = NSUserInterfaceItemIdentifier("copyFilename")
        w.contentView?.addSubview(cf)

        let ext = NSButton(checkboxWithTitle: "Filenames keep extension", target: self, action: #selector(toggled(_:)))
        ext.frame = NSRect(x: 40, y: 160, width: 260, height: 20)
        ext.state = prefs.filenameKeepExtension ? .on : .off
        ext.identifier = NSUserInterfaceItemIdentifier("filenameKeepExtension")
        w.contentView?.addSubview(ext)

        let hint = NSTextField(wrappingLabelWithString: "Right-click anywhere in Finder. Enable pathp first under System Settings > General > Login Items & Extensions > Finder Extensions.")
        hint.frame = NSRect(x: 20, y: 60, width: 280, height: 82)
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        w.contentView?.addSubview(hint)

        let quit = NSButton(title: "Quit pathcop", target: self, action: #selector(quitPathcopOnly))
        quit.frame = NSRect(x: 20, y: 16, width: 120, height: 28)
        quit.bezelStyle = .rounded
        w.contentView?.addSubview(quit)

        self.window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quitPathcopOnly() {
        disableAndStopExtension(wait: false)
        window?.orderOut(nil)
        onWindowStateChanged?()
    }

    @objc private func toggled(_ sender: NSButton) {
        var prefs = loadPrefs()
        switch sender.identifier?.rawValue {
        case "copyPath": prefs.copyPath = sender.state == .on
        case "copyTree": prefs.copyTree = sender.state == .on
        case "copyContents": prefs.copyContents = sender.state == .on
        case "copyFilename": prefs.copyFilename = sender.state == .on
        case "filenameKeepExtension": prefs.filenameKeepExtension = sender.state == .on
        default: break
        }
        savePrefs(prefs)
    }
}
