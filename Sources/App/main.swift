import Cocoa
import CoreGraphics

if CommandLine.arguments.contains("--request-permissions") {
    if !CGPreflightScreenCaptureAccess() {
        _ = CGRequestScreenCaptureAccess()
    }
    exit(0)
}

// Thin bootstrap wiring isolated modules through AppCoordinator.
// Traditional delegate bootstrap (no @main): without a Main nib, @main never
// wires the delegate, so applicationDidFinishLaunching would never fire.
let coordinator = AppCoordinator(
    primaryModules: [
        AdbPullWindowController(),
        AdbPushWindowController(),
        PathcopModule(),
        ByperModule(),
        DnsGateModule(),
        SquaresModule(),
        PapersModule(),
        TextExtModule()
    ],
    utilityModules: [
        ConfigModule()
    ],
    defaultLaunchModuleId: {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--module"), idx + 1 < args.count {
            return args[idx + 1]
        }
        if let env = ProcessInfo.processInfo.environment["PATHP_MODULE"], !env.isEmpty {
            return env
        }
        return "config"
    }()
)

let app = NSApplication.shared
app.delegate = coordinator
app.run()
