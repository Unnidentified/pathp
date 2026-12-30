import CommonCrypto
import Foundation
import Security

enum DnsGateDaemonCommandOutcome {
    case success(CfWarpDaemonReply)
    case unavailable(DaemonInstallState)
    case failure(Error)
}

final class DnsGateProbeService {
    private let controlQueue = DispatchQueue(label: "com.gefaass.pathp.dnsgate.control", qos: .userInitiated)
    private let probeQueue = DispatchQueue(label: "com.gefaass.pathp.dnsgate.probe", qos: .userInitiated, attributes: .concurrent)

    // Bridge AuthorizationExecuteWithPrivileges so SecurityAgent attributes the
    // prompt to pathp and offers Touch ID before password, instead of routing
    // through /bin/sh via osascript.
    @_silgen_name("AuthorizationExecuteWithPrivileges")
    private static func authExecuteWithPrivileges(
        _ authorization: AuthorizationRef,
        _ pathToTool: UnsafePointer<CChar>,
        _ options: UInt32,
        _ arguments: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
        _ communicationsPipe: UnsafeMutablePointer<UnsafeMutablePointer<FILE>?>?
    ) -> OSStatus

    static func findBundledDaemonPath() -> String? {
        let fm = FileManager.default
        if let resURL = Bundle.main.resourceURL {
            let p = resURL.appendingPathComponent("cfwarpd").path
            if fm.isExecutableFile(atPath: p) {
                return p
            }
        }
        let sibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("build/cfwarpd").path
        if fm.isExecutableFile(atPath: sibling) {
            return sibling
        }
        return nil
    }

    static func findBundledInstallerPath() -> String? {
        let fm = FileManager.default
        if let resURL = Bundle.main.resourceURL {
            let p = resURL.appendingPathComponent("dnsgate-daemon-installer").path
            if fm.isExecutableFile(atPath: p) {
                return p
            }
        }
        let sibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("build/dnsgate-daemon-installer").path
        if fm.isExecutableFile(atPath: sibling) {
            return sibling
        }
        return nil
    }

    static func findCurlPath() -> String {
        let fm = FileManager.default
        for path in ["/usr/bin/curl", "/opt/homebrew/opt/curl/bin/curl", "/usr/local/bin/curl"] {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        return "/usr/bin/curl"
    }

    static func localComputerName() -> String {
        if let res = try? AdbClient.runProcess(
            executable: "/usr/sbin/scutil",
            arguments: ["--get", "ComputerName"]
        ), res.exitCode == 0 {
            let trimmed = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        if let host = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !host.isEmpty {
            return host
        }
        return "Mac"
    }

    static func configDirURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/cfwarp", isDirectory: true)
    }

    static func configFileURL() -> URL {
        configDirURL().appendingPathComponent("config.yml")
    }

    static func identityFileURL() -> URL {
        configDirURL().appendingPathComponent("config-native.json")
    }

    static func logsDirURL() -> URL {
        configDirURL().appendingPathComponent("logs", isDirectory: true)
    }

    static func sha256Hex(ofFile path: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else {
            return nil
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { buf in
            _ = CC_SHA256(buf.baseAddress, CC_LONG(buf.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func currentDaemonInstallState() -> DaemonInstallState {
        let fm = FileManager.default
        guard fm.fileExists(atPath: DnsGateLogic.daemonPlistPath),
              fm.isExecutableFile(atPath: DnsGateLogic.daemonBinaryPath) else {
            return .needsInstall
        }
        if let bundledPath = findBundledDaemonPath(),
           let bundledHash = sha256Hex(ofFile: bundledPath) {
            let installedHash = (try? String(contentsOfFile: DnsGateLogic.daemonVersionPath, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if installedHash != bundledHash {
                return .needsUpdate
            }
        }
        if case .success(let rep) = sendSocketCommandSync(cmd: "ping", timeoutSec: 1), rep.ok {
            return .ready
        }
        return .stopped
    }

    static func isOfficialWarpDaemonLoaded() -> Bool {
        let res = try? AdbClient.runProcess(
            executable: "/bin/launchctl",
            arguments: ["print", "system/com.cloudflare.1dot1dot1dot1.macos.warp.daemon"]
        )
        return res?.exitCode == 0
    }

    static func sendSocketCommandSync(
        cmd: String,
        args: [String] = [],
        socketPath: String = DnsGateLogic.daemonSocketPath,
        timeoutSec: Int = 8
    ) -> Result<CfWarpDaemonReply, Error> {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        if fd < 0 {
            return .failure(makeError("Failed to create Unix socket (errno \(errno))."))
        }
        defer { Darwin.close(fd) }

        var tv = timeval(tv_sec: timeoutSec, tv_usec: 0)
        _ = withUnsafePointer(to: &tv) { ptr in
            Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
            return Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }

        var addr = sockaddr_un()
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8) + [0]
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        if pathBytes.count > maxLen {
            return .failure(makeError("Socket path too long."))
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { rawPtr in
            rawPtr.copyBytes(from: pathBytes)
        }

        let connRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.connect(fd, saPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if connRes != 0 {
            return .failure(makeError("Daemon socket not reachable (errno \(errno))."))
        }

        var payloadObj: [String: Any] = ["cmd": cmd]
        if !args.isEmpty {
            payloadObj["args"] = args
        }
        guard let reqData = try? JSONSerialization.data(withJSONObject: payloadObj),
              var reqStr = String(data: reqData, encoding: .utf8) else {
            return .failure(makeError("Failed to encode daemon request."))
        }
        reqStr.append("\n")
        let outBytes = Array(reqStr.utf8)
        let sent = outBytes.withUnsafeBytes { buf in
            Darwin.write(fd, buf.baseAddress, buf.count)
        }
        if sent != outBytes.count {
            return .failure(makeError("Failed to write command to daemon socket."))
        }

        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n > 0 {
                received.append(chunk, count: n)
                if received.contains(0x0A) {
                    break
                }
            } else {
                break
            }
        }
        guard let rawReply = String(data: received, encoding: .utf8),
              let reply = DnsGateLogic.parseDaemonReply(rawReply) else {
            return .failure(makeError("Invalid reply from daemon."))
        }
        if !reply.ok {
            return .failure(makeError(reply.msg ?? "Daemon command '\(cmd)' failed."))
        }
        return .success(reply)
    }

    private static func makeError(_ message: String, code: Int = 1) -> NSError {
        NSError(domain: "dnsgate", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func runPrivilegedInstaller(
        arguments: [String],
        onAuthorized: (() -> Void)? = nil
    ) -> Result<Void, Error> {
        guard let helperPath = findBundledInstallerPath() else {
            return .failure(makeError("Bundled dnsgate-daemon-installer missing."))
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
        if authStatus == errAuthorizationCanceled {
            return .failure(makeError("Authorization cancelled.", code: Int(authStatus)))
        }
        guard authStatus == errAuthorizationSuccess, let auth = authRef else {
            return .failure(makeError("Authorization failed (status \(authStatus)).", code: Int(authStatus)))
        }
        defer { AuthorizationFree(auth, []) }
        if let onAuthorized = onAuthorized {
            DispatchQueue.main.async {
                onAuthorized()
            }
        }

        var cArgs = arguments.map { strdup($0) }
        defer {
            for ptr in cArgs {
                free(ptr)
            }
        }
        cArgs.append(nil)

        var commPipe: UnsafeMutablePointer<FILE>? = nil
        let execStatus = cArgs.withUnsafeMutableBufferPointer { buf in
            Self.authExecuteWithPrivileges(auth, helperPath, 0, buf.baseAddress, &commPipe)
        }
        var outputData = Data()
        if let pipe = commPipe {
            var buf = [UInt8](repeating: 0, count: 512)
            while true {
                let n = Darwin.fread(&buf, 1, buf.count, pipe)
                if n > 0 {
                    if outputData.count < 4096 {
                        outputData.append(buf, count: min(n, 4096 - outputData.count))
                    }
                } else {
                    break
                }
            }
            Darwin.fclose(pipe)
        }
        guard execStatus == errAuthorizationSuccess else {
            return .failure(makeError("Privileged helper failed to launch (status \(execStatus)).", code: Int(execStatus)))
        }
        let helperOut = String(data: outputData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if helperOut.hasPrefix("DNSGATE_ERR:") {
            let step = String(helperOut.dropFirst("DNSGATE_ERR:".count))
            return .failure(makeError("Privileged daemon install step '\(step)' failed."))
        }
        return .success(())
    }

    func detectInstalledNextDnsProfile(completion: @escaping (InstalledNextDnsProfile?) -> Void) {
        probeQueue.async {
            let res = try? AdbClient.runProcess(
                executable: "/usr/sbin/system_profiler",
                arguments: ["SPConfigurationProfileDataType"]
            )
            let profile = res.flatMap { DnsGateLogic.parseInstalledNextDnsProfile($0.stdout) }
            DispatchQueue.main.async {
                completion(profile)
            }
        }
    }

    func checkInstallEnvironment(completion: @escaping (DaemonInstallState, Bool) -> Void) {
        probeQueue.async {
            let state = Self.currentDaemonInstallState()
            let officialWarp = Self.isOfficialWarpDaemonLoaded()
            DispatchQueue.main.async {
                completion(state, officialWarp)
            }
        }
    }

    func runDaemonCommand(cmd: String, args: [String] = [], completion: @escaping (Result<CfWarpDaemonReply, Error>) -> Void) {
        controlQueue.async {
            let result = Self.sendSocketCommandSync(cmd: cmd, args: args, timeoutSec: 15)
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    func fetchDaemonStatus(completion: @escaping (CfWarpDaemonStatus?) -> Void) {
        probeQueue.async {
            let state = Self.currentDaemonInstallState()
            guard state == .ready || state == .needsUpdate,
                  case .success(let rep) = Self.sendSocketCommandSync(cmd: "status", timeoutSec: 1) else {
                DispatchQueue.main.async {
                    completion(nil)
                }
                return
            }
            DispatchQueue.main.async {
                completion(rep.status)
            }
        }
    }

    func stopTunnelAndResetDns(completion: ((CfWarpDaemonStatus?) -> Void)? = nil) {
        controlQueue.async {
            let state = Self.currentDaemonInstallState()
            guard state == .ready || state == .needsUpdate else {
                DispatchQueue.main.async {
                    completion?(nil)
                }
                return
            }
            _ = Self.sendSocketCommandSync(cmd: "dns", args: ["default"], timeoutSec: 8)
            _ = Self.sendSocketCommandSync(cmd: "stop", timeoutSec: 8)
            var latestStatus: CfWarpDaemonStatus?
            if case .success(let rep) = Self.sendSocketCommandSync(cmd: "status", timeoutSec: 2) {
                latestStatus = rep.status
            }
            DispatchQueue.main.async {
                completion?(latestStatus)
            }
        }
    }


    func applyWarpToggle(turnOn: Bool, completion: @escaping (DnsGateDaemonCommandOutcome) -> Void) {
        controlQueue.async {
            let state = Self.currentDaemonInstallState()
            guard state == .ready || state == .needsUpdate else {
                DispatchQueue.main.async {
                    completion(.unavailable(state))
                }
                return
            }
            let cmd = turnOn ? "start" : "stop"
            let result = Self.sendSocketCommandSync(cmd: cmd, timeoutSec: 15)
            DispatchQueue.main.async {
                switch result {
                case .success(let rep):
                    completion(.success(rep))
                case .failure(let err):
                    completion(.failure(err))
                }
            }
        }
    }

    func applyDnsMode(mode: NextDnsProbeMode, completion: @escaping (DnsGateDaemonCommandOutcome) -> Void) {
        controlQueue.async {
            let state = Self.currentDaemonInstallState()
            guard state == .ready || state == .needsUpdate else {
                DispatchQueue.main.async {
                    completion(.unavailable(state))
                }
                return
            }
            let result = Self.sendSocketCommandSync(cmd: "dns", args: [mode.rawValue], timeoutSec: 15)
            DispatchQueue.main.async {
                switch result {
                case .success(let rep):
                    completion(.success(rep))
                case .failure(let err):
                    completion(.failure(err))
                }
            }
        }
    }

    func restoreDaemonState(
        warpOn: Bool,
        dnsMode: NextDnsProbeMode,
        completion: @escaping (Result<CfWarpDaemonStatus?, Error>) -> Void
    ) {
        controlQueue.async {
            let state = Self.currentDaemonInstallState()
            guard state == .ready || state == .needsUpdate else {
                DispatchQueue.main.async {
                    completion(.success(nil))
                }
                return
            }

            if dnsMode != .systemDefault {
                if case .failure(let err) = Self.sendSocketCommandSync(cmd: "dns", args: [dnsMode.rawValue], timeoutSec: 12) {
                    DispatchQueue.main.async {
                        completion(.failure(err))
                    }
                    return
                }
            }

            if warpOn {
                if case .failure(let err) = Self.sendSocketCommandSync(cmd: "start", timeoutSec: 12) {
                    DispatchQueue.main.async {
                        completion(.failure(err))
                    }
                    return
                }
            }

            var latestStatus: CfWarpDaemonStatus?
            if case .success(let rep) = Self.sendSocketCommandSync(cmd: "status", timeoutSec: 2) {
                latestStatus = rep.status
            }
            DispatchQueue.main.async {
                completion(.success(latestStatus))
            }
        }
    }

    func stopTunnelAndResetDnsSync(timeoutSec: Int = 4) {
        controlQueue.sync {
            let state = Self.currentDaemonInstallState()
            guard state == .ready || state == .needsUpdate else { return }
            var currentStatus: CfWarpDaemonStatus?
            if case .success(let rep) = Self.sendSocketCommandSync(cmd: "status", timeoutSec: 1) {
                currentStatus = rep.status
            }
            if currentStatus == nil || currentStatus?.dnsMode != NextDnsProbeMode.systemDefault.rawValue {
                _ = Self.sendSocketCommandSync(cmd: "dns", args: ["default"], timeoutSec: timeoutSec)
            }
            if currentStatus == nil || currentStatus?.tunnelOn == true {
                _ = Self.sendSocketCommandSync(cmd: "stop", timeoutSec: timeoutSec)
            }
        }
    }

    func readConfiguredNextDnsSettings(completion: @escaping (_ configExists: Bool, _ profileId: String?, _ deviceName: String?) -> Void) {
        probeQueue.async {
            let cfgPath = Self.configFileURL().path
            guard FileManager.default.fileExists(atPath: cfgPath),
                  let helper = Self.findBundledDaemonPath() else {
                DispatchQueue.main.async {
                    completion(false, nil, nil)
                }
                return
            }

            let pidRes = try? AdbClient.runProcess(
                executable: "/usr/bin/env",
                arguments: ["CFWARP_CONFIG=\(cfgPath)", helper, "config", "get", "nextdns.profile"]
            )
            let devRes = try? AdbClient.runProcess(
                executable: "/usr/bin/env",
                arguments: ["CFWARP_CONFIG=\(cfgPath)", helper, "config", "get", "nextdns.device"]
            )

            let cfgProfileId = pidRes.flatMap { $0.exitCode == 0 ? DnsGateLogic.normalizeProfileId($0.stdout) : nil }
            let cfgDeviceName = devRes.flatMap { $0.exitCode == 0 ? DnsGateLogic.normalizeDeviceName($0.stdout) : nil }

            DispatchQueue.main.async {
                completion(true, cfgProfileId, cfgDeviceName)
            }
        }
    }

    func updateNextDnsConfig(
        profileId: String,
        deviceName: String,
        reloadIfActive: Bool,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let trimmedId = profileId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanId: String
        if trimmedId.isEmpty {
            cleanId = ""
        } else if let valid = DnsGateLogic.normalizeProfileId(trimmedId) {
            cleanId = valid
        } else {
            DispatchQueue.main.async {
                completion(.failure(Self.makeError("Invalid NextDNS profile ID.")))
            }
            return
        }
        let cleanDev = DnsGateLogic.normalizeDeviceName(deviceName) ?? ""
        controlQueue.async {
            do {
                let initialMode: NextDnsProbeMode = cleanId.isEmpty ? .systemDefault : .nextdns
                try Self.ensureUserConfigExists(profileId: cleanId, deviceName: cleanDev, dnsMode: initialMode)
                guard let helper = Self.findBundledDaemonPath() else {
                    throw Self.makeError("Bundled cfwarpd binary missing.")
                }

                let cfgPath = Self.configFileURL().path
                let pidRes = try AdbClient.runProcess(
                    executable: "/usr/bin/env",
                    arguments: ["CFWARP_CONFIG=\(cfgPath)", helper, "config", "set", "nextdns.profile", cleanId]
                )
                if pidRes.exitCode != 0 {
                    let msg = pidRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    throw Self.makeError(msg.isEmpty ? "Failed to update nextdns.profile." : msg)
                }

                let devRes = try AdbClient.runProcess(
                    executable: "/usr/bin/env",
                    arguments: ["CFWARP_CONFIG=\(cfgPath)", helper, "config", "set", "nextdns.device", cleanDev]
                )
                if devRes.exitCode != 0 {
                    let msg = devRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    throw Self.makeError(msg.isEmpty ? "Failed to update nextdns.device." : msg)
                }

                if reloadIfActive,
                   case .success(let statusRep) = Self.sendSocketCommandSync(cmd: "status", timeoutSec: 2),
                   statusRep.status?.dnsMode == NextDnsProbeMode.nextdns.rawValue {
                    let targetMode = cleanId.isEmpty ? NextDnsProbeMode.systemDefault.rawValue : NextDnsProbeMode.nextdns.rawValue
                    if case .failure(let reloadErr) = Self.sendSocketCommandSync(cmd: "dns", args: [targetMode], timeoutSec: 10) {
                        throw reloadErr
                    }
                }
                DispatchQueue.main.async { completion(.success(())) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func reRegisterIdentity(completion: @escaping (Result<Void, Error>) -> Void) {
        controlQueue.async {
            do {
                guard let helper = Self.findBundledDaemonPath() else {
                    throw Self.makeError("Bundled cfwarpd binary missing.")
                }
                try FileManager.default.createDirectory(at: Self.configDirURL(), withIntermediateDirectories: true)
                let idURL = Self.identityFileURL()
                let tmpURL = Self.configDirURL().appendingPathComponent("config-native.new.json")
                try? FileManager.default.removeItem(at: tmpURL)

                let res = try AdbClient.runProcess(executable: helper, arguments: ["register", tmpURL.path])
                if res.exitCode != 0 {
                    let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    throw Self.makeError(msg.isEmpty ? "WARP registration failed." : msg)
                }
                try? FileManager.default.removeItem(at: idURL)
                try FileManager.default.moveItem(at: tmpURL, to: idURL)

                if Self.currentDaemonInstallState() == .ready {
                    _ = Self.sendSocketCommandSync(cmd: "restart", timeoutSec: 15)
                }
                DispatchQueue.main.async { completion(.success(())) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func installOrRepairDaemon(
        profileId: String,
        deviceName: String = "",
        dnsMode: NextDnsProbeMode,
        stopOfficialWarp: Bool,
        onAuthorized: (() -> Void)? = nil,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let cleanId = DnsGateLogic.normalizeProfileId(profileId) ?? ""
        let cleanDev = DnsGateLogic.normalizeDeviceName(deviceName) ?? ""
        let effectiveDnsMode = DnsGateLogic.effectiveDnsMode(requested: dnsMode, profileId: cleanId)
        controlQueue.async {
            do {
                guard let bundled = Self.findBundledDaemonPath(),
                      let bundledHash = Self.sha256Hex(ofFile: bundled) else {
                    throw Self.makeError("Bundled cfwarpd binary not found inside app bundle.")
                }

                try Self.ensureUserConfigExists(profileId: cleanId, deviceName: cleanDev, dnsMode: effectiveDnsMode)
                let cfgPath = Self.configFileURL().path
                if !cleanId.isEmpty {
                    _ = try? AdbClient.runProcess(
                        executable: "/usr/bin/env",
                        arguments: ["CFWARP_CONFIG=\(cfgPath)", bundled, "config", "set", "nextdns.profile", cleanId]
                    )
                }
                _ = try? AdbClient.runProcess(
                    executable: "/usr/bin/env",
                    arguments: ["CFWARP_CONFIG=\(cfgPath)", bundled, "config", "set", "nextdns.device", cleanDev]
                )

                if !FileManager.default.fileExists(atPath: Self.identityFileURL().path) {
                    let reg = try AdbClient.runProcess(executable: bundled, arguments: ["register", Self.identityFileURL().path])
                    if reg.exitCode != 0 {
                        let msg = reg.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                        throw Self.makeError(msg.isEmpty ? "Failed to register MASQUE WARP identity." : msg)
                    }
                }

                let stageDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("pathp-dnsgate-install-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: stageDir) }

                let stagedPlist = stageDir.appendingPathComponent("\(DnsGateLogic.daemonLabel).plist")
                let stagedVersion = stageDir.appendingPathComponent("dnsgate.sha256")
                let plistText = DnsGateLogic.buildLaunchDaemonPlist(
                    configPath: Self.configFileURL().path,
                    logPath: Self.logsDirURL().appendingPathComponent("dnsgate.log").path,
                    startupLogPath: Self.logsDirURL().appendingPathComponent("dnsgate.startup.log").path
                )
                try plistText.write(to: stagedPlist, atomically: true, encoding: .utf8)
                try (bundledHash + "\n").write(to: stagedVersion, atomically: true, encoding: .utf8)

                if stopOfficialWarp,
                   let warpCli = Self.findLegacyWarpCliPath() {
                    _ = try? AdbClient.runProcess(executable: warpCli, arguments: ["disconnect"])
                }

                let authRes = Self.runPrivilegedInstaller(
                    arguments: [
                        "install",
                        bundled,
                        stagedPlist.path,
                        stagedVersion.path,
                        stopOfficialWarp ? "1" : "0"
                    ],
                    onAuthorized: onAuthorized
                )
                if case .failure(let err) = authRes {
                    throw err
                }

                var ready = false
                for _ in 0..<40 {
                    if case .success(let rep) = Self.sendSocketCommandSync(cmd: "ping", timeoutSec: 1), rep.ok {
                        ready = true
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.2)
                }
                if !ready {
                    throw Self.makeError("Daemon did not respond after authorization.")
                }

                DispatchQueue.main.async { completion(.success(())) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func uninstallDaemon(
        onAuthorized: (() -> Void)? = nil,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        controlQueue.async {
            if Self.currentDaemonInstallState() == .ready {
                _ = Self.sendSocketCommandSync(cmd: "dns", args: ["default"], timeoutSec: 5)
                _ = Self.sendSocketCommandSync(cmd: "stop", timeoutSec: 5)
            }
            let authRes = Self.runPrivilegedInstaller(arguments: ["uninstall"], onAuthorized: onAuthorized)
            if case .failure(let err) = authRes {
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            for _ in 0..<20 {
                if !FileManager.default.fileExists(atPath: DnsGateLogic.daemonPlistPath) {
                    break
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
            DispatchQueue.main.async { completion(.success(())) }
        }
    }

    private static func findLegacyWarpCliPath() -> String? {
        let candidates = [
            "/usr/local/bin/warp-cli",
            "/Applications/Cloudflare WARP.app/Contents/Resources/warp-cli"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func ensureUserConfigExists(profileId: String, deviceName: String = "", dnsMode: NextDnsProbeMode) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: configDirURL(), withIntermediateDirectories: true)
        try fm.createDirectory(at: logsDirURL(), withIntermediateDirectories: true)
        let cfgURL = configFileURL()
        if !fm.fileExists(atPath: cfgURL.path) {
            let content = DnsGateLogic.buildInitialConfigYml(profileId: profileId, deviceName: deviceName, dnsMode: dnsMode)
            try content.write(to: cfgURL, atomically: true, encoding: .utf8)
        }
    }

    func runSample(
        profileId: String,
        deviceName: String = "",
        probeMode: NextDnsProbeMode,
        tracker: ProcessTracker,
        completion: @escaping (DnsGateSample) -> Void
    ) {
        let cleanId = DnsGateLogic.normalizeProfileId(profileId) ?? ""
        let effectiveDevice = DnsGateLogic.effectiveDeviceName(custom: deviceName, computerName: Self.localComputerName())
        let curlPath = Self.findCurlPath()

        probeQueue.async {
            let installState = Self.currentDaemonInstallState()
            var daemonStatus: CfWarpDaemonStatus?
            var daemonStats: CfWarpDaemonStats?

            if installState == .ready || installState == .needsUpdate {
                if case .success(let rep) = Self.sendSocketCommandSync(cmd: "status", timeoutSec: 2) {
                    daemonStatus = rep.status
                }
                if case .success(let rep) = Self.sendSocketCommandSync(cmd: "stats", timeoutSec: 2) {
                    daemonStats = rep.stats
                }
            }

            let group = DispatchGroup()
            let stateLock = NSLock()

            var cfTrace: CloudflareTraceResult?
            var cfLatencyMs: Double?
            var nextDnsResult: NextDnsTestResult?
            var nextDnsLatencyMs: Double?
            var dohResult: NextDnsDoHResult?
            var dohLatencyMs: Double?
            var errors: [String] = []

            // 1. Cloudflare trace via 1.1.1.1 so it rides the utun even with split-tunnel excludes
            group.enter()
            self.probeQueue.async {
                defer { group.leave() }
                let fmt = "\n\(DnsGateLogic.timingMarker) dns=%{time_namelookup} conn=%{time_connect} ttfb=%{time_starttransfer} total=%{time_total} code=%{http_code}\n"
                let args = ["-sS4", "--max-time", "4", "-w", fmt, "https://1.1.1.1/cdn-cgi/trace"]
                do {
                    let res = try AdbClient.runProcess(executable: curlPath, arguments: args, tracker: tracker)
                    let parsedOut = DnsGateLogic.parseCurlTimingOutput(res.stdout)
                    let trace = DnsGateLogic.parseCloudflareTrace(parsedOut.body)
                    stateLock.lock()
                    cfTrace = trace
                    cfLatencyMs = parsedOut.timing.totalMs
                    if res.exitCode != 0 || trace == nil {
                        let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                        errors.append(msg.isEmpty ? "CF trace unavailable" : "CF trace: \(msg)")
                    }
                    stateLock.unlock()
                } catch AdbError.cancelled {
                    return
                } catch {
                    stateLock.lock()
                    errors.append("CF trace error")
                    stateLock.unlock()
                }
            }

            // 2. test.nextdns.io probe: uses system resolver when daemon manages DNS,
            // or --doh-url comparison if daemon is not yet installed.
            group.enter()
            self.probeQueue.async {
                defer { group.leave() }
                let fmt = "\n\(DnsGateLogic.timingMarker) dns=%{time_namelookup} conn=%{time_connect} ttfb=%{time_starttransfer} total=%{time_total} code=%{http_code}\n"
                var args = ["-sSL", "--max-time", "5"]
                if daemonStatus == nil {
                    switch probeMode {
                    case .nextdns:
                        if let upstream = DnsGateLogic.nextDnsUpstreamURL(profileId: cleanId, deviceName: effectiveDevice) {
                            args.append(contentsOf: ["--doh-url", upstream])
                        }
                    case .cloudflare:
                        args.append(contentsOf: ["--doh-url", "https://1.1.1.1/dns-query"])
                    case .systemDefault:
                        break
                    }
                }
                args.append(contentsOf: ["-w", fmt, "https://test.nextdns.io/"])

                do {
                    let res = try AdbClient.runProcess(executable: curlPath, arguments: args, tracker: tracker)
                    let parsedOut = DnsGateLogic.parseCurlTimingOutput(res.stdout)
                    let nd = DnsGateLogic.parseNextDnsTestJSON(parsedOut.body)
                    stateLock.lock()
                    nextDnsResult = nd
                    nextDnsLatencyMs = parsedOut.timing.totalMs
                    if res.exitCode != 0 || nd == nil {
                        let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                        errors.append(msg.isEmpty ? "test.nextdns.io failed" : "NextDNS test: \(msg)")
                    }
                    stateLock.unlock()
                } catch AdbError.cancelled {
                    return
                } catch {
                    stateLock.lock()
                    errors.append("NextDNS test error")
                    stateLock.unlock()
                }
            }

            // 3. Direct DoH filter probe (doubleclick.net)
            group.enter()
            self.probeQueue.async {
                defer { group.leave() }
                let fmt = "\n\(DnsGateLogic.timingMarker) total=%{time_total} code=%{http_code}\n"
                let maybeUrlString: String?
                switch probeMode {
                case .nextdns, .systemDefault:
                    maybeUrlString = DnsGateLogic.nextDnsDoHJsonURL(profileId: cleanId, deviceName: effectiveDevice)
                case .cloudflare:
                    maybeUrlString = "https://1.1.1.1/dns-query?name=doubleclick.net&type=A"
                }
                guard let urlString = maybeUrlString else { return }
                let args = [
                    "-sS",
                    "--max-time", "4",
                    "-H", "Accept: application/dns-json",
                    "-w", fmt,
                    urlString
                ]
                do {
                    let res = try AdbClient.runProcess(executable: curlPath, arguments: args, tracker: tracker)
                    let parsedOut = DnsGateLogic.parseCurlTimingOutput(res.stdout)
                    let doh = DnsGateLogic.parseDoHJson(parsedOut.body)
                    stateLock.lock()
                    dohResult = doh
                    dohLatencyMs = parsedOut.timing.totalMs
                    stateLock.unlock()
                } catch {
                    // Supplemental filter check
                }
            }

            group.wait()

            let warpState = DnsGateLogic.deriveWarpState(
                installState: installState,
                status: daemonStatus,
                trace: cfTrace
            )

            let sample = DnsGateSample(
                timestamp: Date(),
                daemonInstallState: installState,
                daemonStatus: daemonStatus,
                daemonStats: daemonStats,
                warpState: warpState,
                cfTraceLatencyMs: cfLatencyMs,
                cfTrace: cfTrace,
                nextDnsProbeMode: probeMode,
                nextDnsProfileId: cleanId,
                nextDnsDeviceName: effectiveDevice,
                nextDnsResult: nextDnsResult,
                nextDnsLatencyMs: nextDnsLatencyMs,
                dohProbeResult: dohResult,
                dohProbeLatencyMs: dohLatencyMs,
                errorSummary: errors.isEmpty ? nil : errors.joined(separator: " | ")
            )

            DispatchQueue.main.async {
                completion(sample)
            }
        }
    }
}
