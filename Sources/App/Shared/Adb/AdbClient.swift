import Foundation

enum AdbError: LocalizedError {
    case adbNotFound
    case noDeviceConnected
    case deviceUnauthorized(String)
    case deviceOffline(String)
    case commandFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .adbNotFound:
            return "adb not found. Install Android Platform Tools or put adb in ~/Downloads/platform-tools/adb."
        case .noDeviceConnected:
            return "No Android device connected"
        case .deviceUnauthorized(let serial):
            return "Device \(serial) is unauthorized."
        case .deviceOffline(let serial):
            return "Device \(serial) is offline. Replug the USB cable and try again."
        case .commandFailed(let detail):
            return detail.isEmpty ? "adb command failed." : detail
        case .cancelled:
            return "Cancelled."
        }
    }
}

struct ProcessResult {
    let exitCode: Int32
    let stdout: String
    let stderr: String
}

final class ProcessTracker {
    private let lock = NSLock()
    private var active: [Process] = []
    private var cancelledFlag = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelledFlag
    }

    func reset() {
        lock.lock()
        cancelledFlag = false
        active.removeAll()
        lock.unlock()
    }

    func register(_ proc: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelledFlag {
            return false
        }
        active.append(proc)
        return true
    }

    func unregister(_ proc: Process) {
        lock.lock()
        active.removeAll { $0 === proc }
        lock.unlock()
    }

    func cancelAll() {
        lock.lock()
        cancelledFlag = true
        let procs = active
        lock.unlock()
        for p in procs where p.isRunning {
            p.terminate()
        }
    }
}

final class AdbClient {
    static func findAdbPath() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path

        var candidates: [String] = []
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":") {
                candidates.append(String(dir) + "/adb")
            }
        }
        candidates.append(contentsOf: [
            "\(home)/Downloads/platform-tools/adb",
            "\(home)/Library/Android/sdk/platform-tools/adb",
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            "\(home)/bin/adb"
        ])

        for path in candidates {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    static func runProcess(
        executable: String,
        arguments: [String],
        tracker: ProcessTracker? = nil
    ) throws -> ProcessResult {
        if tracker?.isCancelled == true {
            throw AdbError.cancelled
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let outRead = outPipe.fileHandleForReading
        let outWrite = outPipe.fileHandleForWriting
        let errRead = errPipe.fileHandleForReading
        let errWrite = errPipe.fileHandleForWriting
        var started = false
        defer {
            if !started {
                try? outWrite.close()
                try? errWrite.close()
            }
            try? outRead.close()
            try? errRead.close()
        }

        if let tracker = tracker, !tracker.register(proc) {
            throw AdbError.cancelled
        }
        defer { tracker?.unregister(proc) }

        try proc.run()
        started = true
        // Close parent copies of write ends defensively so readers always observe EOF.
        try? outWrite.close()
        try? errWrite.close()

        // Re-check cancellation after proc.run() to close the race where cancelAll() ran before isRunning flipped true.
        if tracker?.isCancelled == true && proc.isRunning {
            proc.terminate()
        }

        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            autoreleasepool {
                outData = (try? outRead.readToEnd()) ?? Data()
            }
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            autoreleasepool {
                errData = (try? errRead.readToEnd()) ?? Data()
            }
            group.leave()
        }

        proc.waitUntilExit()
        group.wait()

        if tracker?.isCancelled == true {
            throw AdbError.cancelled
        }

        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        return ProcessResult(exitCode: proc.terminationStatus, stdout: stdout, stderr: stderr)
    }

    static func listDevices(adbPath: String) throws -> [AdbDevice] {
        let res = try runProcess(executable: adbPath, arguments: ["devices", "-l"])
        if res.exitCode != 0 {
            throw AdbError.commandFailed(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return CoreLogic.parseAdbDevices(res.stdout)
    }

    static func listRemoteEntries(
        adbPath: String,
        serial: String,
        remotePath: String,
        includeHidden: Bool = false
    ) throws -> [RemoteEntry] {
        let quoted = CoreLogic.shellQuote(remotePath)
        let cmd = "cd \(quoted) && find . -mindepth 1 -maxdepth 1 -exec stat -L -c \"%F\t%s\t%n\" {} + 2>/dev/null"
        let res = try runProcess(executable: adbPath, arguments: ["-s", serial, "shell", cmd])
        if res.exitCode != 0 && res.stdout.isEmpty {
            let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AdbError.commandFailed(msg.isEmpty ? "Cannot read \(remotePath)" : msg)
        }
        return CoreLogic.parseRemoteEntries(res.stdout, includeHidden: includeHidden)
    }

    static func remotePathKind(adbPath: String, serial: String, remotePath: String) throws -> RemotePathKind {
        let quoted = CoreLogic.shellQuote(remotePath)
        let cmd = "if [ -d \(quoted) ]; then echo DIR; elif [ -f \(quoted) ]; then echo \"FILE $(stat -L -c '%s' \(quoted))\"; else echo NONE; fi"
        let res = try runProcess(executable: adbPath, arguments: ["-s", serial, "shell", cmd])
        if res.exitCode != 0 {
            let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let out = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = err.isEmpty ? out : err
            throw AdbError.commandFailed(detail.isEmpty ? "Cannot inspect \(remotePath) on device." : detail)
        }
        return CoreLogic.parseRemotePathKind(res.stdout)
    }

    static func fetchRemoteInventory(
        adbPath: String,
        serial: String,
        originPath: String,
        tracker: ProcessTracker
    ) throws -> (files: [RemoteFile], directories: [String]) {
        let quoted = CoreLogic.shellQuote(originPath)

        let filesCmd = "cd \(quoted) && find . -type f -exec stat -c '%s %n' {} +"
        let filesRes = try runProcess(executable: adbPath, arguments: ["-s", serial, "shell", filesCmd], tracker: tracker)
        if filesRes.exitCode != 0 && filesRes.stdout.isEmpty {
            let err = filesRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !err.isEmpty {
                throw AdbError.commandFailed("Failed to list source files: \(err)")
            }
        }

        let dirsCmd = "cd \(quoted) && find . -mindepth 1 -type d"
        let dirsRes = try runProcess(executable: adbPath, arguments: ["-s", serial, "shell", dirsCmd], tracker: tracker)
        if dirsRes.exitCode != 0 && dirsRes.stdout.isEmpty {
            let err = dirsRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !err.isEmpty {
                throw AdbError.commandFailed("Failed to list source directories: \(err)")
            }
        }

        let files = CoreLogic.parseRemoteFiles(filesRes.stdout)
        let dirs = CoreLogic.parseRemoteDirectories(dirsRes.stdout)
        return (files, dirs)
    }

    static func remoteAvailableBytes(
        adbPath: String,
        serial: String,
        remotePath: String,
        tracker: ProcessTracker
    ) throws -> Int64? {
        var probe = remotePath.isEmpty ? "/storage/emulated/0" : remotePath
        for _ in 0..<8 {
            let quoted = CoreLogic.shellQuote(probe)
            let res = try runProcess(
                executable: adbPath,
                arguments: ["-s", serial, "shell", "df -k \(quoted) 2>/dev/null"],
                tracker: tracker
            )
            if res.exitCode == 0, let bytes = CoreLogic.parseAndroidDfAvailableBytes(res.stdout) {
                return bytes
            }
            if probe == "/" { break }
            let parent = (probe as NSString).deletingLastPathComponent
            probe = parent.isEmpty ? "/" : parent
        }
        return nil
    }

    static func remoteExistingFilePaths(
        adbPath: String,
        serial: String,
        destinationRoot: String,
        relPaths: [String],
        tracker: ProcessTracker
    ) throws -> [String] {
        guard !relPaths.isEmpty else { return [] }
        let kind = try remotePathKind(adbPath: adbPath, serial: serial, remotePath: destinationRoot)
        guard case .directory = kind else {
            return []
        }

        let quotedRoot = CoreLogic.shellQuote(destinationRoot)
        let res = try runProcess(
            executable: adbPath,
            arguments: ["-s", serial, "shell", "cd \(quotedRoot) && find . -type f 2>/dev/null"],
            tracker: tracker
        )
        if res.exitCode != 0 && res.stdout.isEmpty {
            return []
        }
        let remotePaths = res.stdout
            .components(separatedBy: .newlines)
            .map { CoreLogic.normalizeRelativePath($0) }
            .filter { !$0.isEmpty && $0 != "." }
        return CoreLogic.computeOverwritePaths(localRelPaths: relPaths, remoteExistingPaths: remotePaths)
    }

    static func remoteCreateDirectories(
        adbPath: String,
        serial: String,
        directories: [String],
        tracker: ProcessTracker
    ) throws {
        guard !directories.isEmpty else { return }
        // Batch mkdir -p by both count and UTF-8 byte budget to stay under adbd/shell limits.
        let chunks = CoreLogic.chunkShellItems(directories, maxItems: 40, maxBytes: 16_000) {
            CoreLogic.shellQuote($0).utf8.count
        }
        for chunk in chunks {
            let quoted = chunk.map { CoreLogic.shellQuote($0) }.joined(separator: " ")
            let res = try runProcess(
                executable: adbPath,
                arguments: ["-s", serial, "shell", "mkdir -p \(quoted)"],
                tracker: tracker
            )
            if res.exitCode != 0 {
                let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw AdbError.commandFailed("Failed to create folder on device: \(err.isEmpty ? res.stdout : err)")
            }
        }
    }
}
