import Foundation

struct TransferOptions {
    let preserveTimestamps: Bool
    let maintainFolderStructure: Bool
    let skipNomedia: Bool
    let verifySha256: Bool
}

struct PreflightResult {
    let isSingleFile: Bool
    let filesToPull: [RemoteFile]
    let totalBytes: Int64
    let availableBytes: Int64
    let destinationFsType: String
    let ntfsIssues: [NtfsIssue]
    let plan: PullPlan
}

struct TransferProgress {
    let phase: String
    let fraction: Double?
    let detail: String
}

enum TransferOutcome {
    case completed(String)
    case verificationStopped(String)
}

final class TransferEngine {
    static func volumeInfo(atPath path: String) -> (availableBytes: Int64, fsType: String) {
        let url = URL(fileURLWithPath: path)
        var avail: Int64 = -1
        if let vals = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) {
            if let important = vals.volumeAvailableCapacityForImportantUsage, important > 0 {
                avail = important
            } else if let cap = vals.volumeAvailableCapacity {
                avail = Int64(cap)
            }
        }

        var fsType = "unknown"
        var statBuf = statfs()
        if statfs(path, &statBuf) == 0 {
            if avail < 0 {
                avail = Int64(statBuf.f_bavail) * Int64(statBuf.f_bsize)
            }
            let rawName = withUnsafePointer(to: &statBuf.f_fstypename) { ptr -> String in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { cstr in
                    String(cString: cstr)
                }
            }
            fsType = rawName
        }

        return (avail, fsType)
    }

    static func preflight(
        adbPath: String,
        serial: String,
        originPath: String,
        destinationPath: String,
        options: TransferOptions,
        tracker: ProcessTracker
    ) throws -> PreflightResult {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: destinationPath, isDirectory: &isDir) || !isDir.boolValue {
            throw AdbError.commandFailed("Destination folder does not exist: \(destinationPath)")
        }

        let cleanOrigin = originPath.hasSuffix("/") && originPath.count > 1
            ? String(originPath.dropLast())
            : originPath
        let kind = try AdbClient.remotePathKind(adbPath: adbPath, serial: serial, remotePath: cleanOrigin)

        let isSingleFile: Bool
        let filesToPull: [RemoteFile]
        let plan: PullPlan
        var allRelPaths: [String]

        switch kind {
        case .missing:
            throw AdbError.commandFailed("Origin path does not exist on device: \(originPath)")

        case .file(let sizeBytes):
            isSingleFile = true
            let fileName = (cleanOrigin as NSString).lastPathComponent
            let single = RemoteFile(relPath: fileName, sizeBytes: sizeBytes)
            filesToPull = [single]
            plan = PullPlan(
                tasks: [PullTask(remoteRelPath: fileName, destSubdirRelPath: "", isDirectory: false)],
                dirsToCreate: [],
                skippedNomediaCount: 0
            )
            allRelPaths = [fileName]

        case .directory:
            isSingleFile = false
            let inventory = try AdbClient.fetchRemoteInventory(
                adbPath: adbPath,
                serial: serial,
                originPath: cleanOrigin,
                tracker: tracker
            )
            plan = CoreLogic.planPullTasks(
                files: inventory.files,
                directories: inventory.directories,
                skipNomedia: options.skipNomedia
            )
            if options.skipNomedia {
                filesToPull = inventory.files.filter { !CoreLogic.isNomediaPath($0.relPath) }
            } else {
                filesToPull = inventory.files
            }
            allRelPaths = filesToPull.map { $0.relPath }
            allRelPaths.append(contentsOf: inventory.directories)
        }

        let totalBytes = filesToPull.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let vol = volumeInfo(atPath: destinationPath)

        if vol.availableBytes >= 0 && totalBytes > vol.availableBytes {
            throw AdbError.commandFailed(
                "Not enough free space on destination. Need \(CoreLogic.formatBytes(totalBytes)), available \(CoreLogic.formatBytes(vol.availableBytes))."
            )
        }

        let ntfsIssues = CoreLogic.scanNtfsIssues(relPaths: allRelPaths)

        return PreflightResult(
            isSingleFile: isSingleFile,
            filesToPull: filesToPull,
            totalBytes: totalBytes,
            availableBytes: vol.availableBytes,
            destinationFsType: vol.fsType,
            ntfsIssues: ntfsIssues,
            plan: plan
        )
    }

    static func execute(
        adbPath: String,
        serial: String,
        originPath: String,
        destinationPath: String,
        preflight: PreflightResult,
        options: TransferOptions,
        tracker: ProcessTracker,
        onProgress: @escaping (TransferProgress) -> Void
    ) throws -> TransferOutcome {
        let fm = FileManager.default
        let cleanOrigin = originPath.hasSuffix("/") && originPath.count > 1
            ? String(originPath.dropLast())
            : originPath
        let cleanDest = CoreLogic.resolveEffectiveDestination(
            destinationPath: destinationPath,
            originPath: cleanOrigin,
            isSingleFile: preflight.isSingleFile,
            maintainFolderStructure: options.maintainFolderStructure
        )

        if !fm.fileExists(atPath: cleanDest) {
            try fm.createDirectory(atPath: cleanDest, withIntermediateDirectories: true, attributes: nil)
        }

        for relDir in preflight.plan.dirsToCreate {
            let fullDir = "\(cleanDest)/\(relDir)"
            try fm.createDirectory(atPath: fullDir, withIntermediateDirectories: true, attributes: nil)
        }

        let totalFiles = preflight.filesToPull.count
        let totalBytes = preflight.totalBytes
        let expectedPaths = preflight.filesToPull.map { $0.relPath }
        let startTime = Date()

        onProgress(TransferProgress(
            phase: "Pulling",
            fraction: totalBytes > 0 ? 0.0 : nil,
            detail: CoreLogic.formatTransferStatus(
                phase: "Pulling",
                completedFiles: 0,
                totalFiles: totalFiles,
                completedBytes: 0,
                totalBytes: totalBytes,
                speedBytesPerSec: nil
            )
        ))

        // Background progress poller checks bytes written on expected destination paths.
        let pollLock = NSLock()
        var pollStopped = false
        let pollTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))

        func stopPolling() {
            pollLock.lock()
            let shouldCancel = !pollStopped
            pollStopped = true
            pollLock.unlock()
            if shouldCancel {
                pollTimer.cancel()
            }
        }

        pollTimer.schedule(deadline: .now() + 0.25, repeating: 0.4)
        pollTimer.setEventHandler {
            pollLock.lock()
            let stopped = pollStopped
            pollLock.unlock()
            if stopped || tracker.isCancelled { return }
            let snap = measureExpectedProgress(destRoot: cleanDest, expectedRelPaths: expectedPaths)
            let elapsed = max(Date().timeIntervalSince(startTime), 0.1)
            let speed = Double(snap.bytes) / elapsed
            let frac = totalBytes > 0 ? min(Double(snap.bytes) / Double(totalBytes), 1.0) : nil
            let detail = CoreLogic.formatTransferStatus(
                phase: "Pulling",
                completedFiles: snap.files,
                totalFiles: totalFiles,
                completedBytes: snap.bytes,
                totalBytes: totalBytes,
                speedBytesPerSec: speed
            )
            pollLock.lock()
            if !pollStopped && !tracker.isCancelled {
                onProgress(TransferProgress(phase: "Pulling", fraction: frac, detail: detail))
            }
            pollLock.unlock()
        }
        pollTimer.resume()

        do {
            for task in preflight.plan.tasks {
                try autoreleasepool {
                    if tracker.isCancelled {
                        stopPolling()
                        throw AdbError.cancelled
                    }
                    let remoteItem = preflight.isSingleFile ? cleanOrigin : "\(cleanOrigin)/\(task.remoteRelPath)"
                    let destParent: String
                    if task.destSubdirRelPath.isEmpty {
                        destParent = "\(cleanDest)/"
                    } else {
                        let sub = "\(cleanDest)/\(task.destSubdirRelPath)"
                        try fm.createDirectory(atPath: sub, withIntermediateDirectories: true, attributes: nil)
                        destParent = "\(sub)/"
                    }

                    var args = ["-s", serial, "pull"]
                    if options.preserveTimestamps {
                        args.append("-a")
                    }
                    args.append(remoteItem)
                    args.append(destParent)

                    let res: ProcessResult
                    do {
                        res = try AdbClient.runProcess(executable: adbPath, arguments: args, tracker: tracker)
                    } catch AdbError.cancelled {
                        throw AdbError.cancelled
                    } catch let err as AdbError {
                        throw err
                    } catch {
                        throw AdbError.commandFailed("Pull failed on \(task.remoteRelPath): \(error.localizedDescription)")
                    }
                    if res.exitCode != 0 {
                        stopPolling()
                        let errMsg = res.stderr.isEmpty ? res.stdout : res.stderr
                        throw AdbError.commandFailed("adb pull failed on \(task.remoteRelPath): \(errMsg.trimmingCharacters(in: .whitespacesAndNewlines))")
                    }
                }
            }
            stopPolling()
        } catch {
            stopPolling()
            throw error
        }

        let elapsed = max(Date().timeIntervalSince(startTime), 0.1)
        let avgSpeed = Double(totalBytes) / elapsed
        let fileWord = totalFiles == 1 ? "file" : "files"
        let pullSummary = "Copied \(totalFiles) \(fileWord) (\(CoreLogic.formatBytes(totalBytes))) at \(CoreLogic.formatSpeed(avgSpeed))."

        if !options.verifySha256 {
            return .completed(pullSummary)
        }

        onProgress(TransferProgress(
            phase: "Verifying",
            fraction: totalBytes > 0 ? 0.0 : nil,
            detail: CoreLogic.formatPhoneVerifyStatus(
                completedFiles: 0,
                totalFiles: totalFiles,
                completedBytes: 0,
                totalBytes: totalBytes,
                speedBytesPerSec: nil,
                etaSeconds: nil
            )
        ))
        do {
            let report: VerificationReport
            if preflight.isSingleFile, let file = preflight.filesToPull.first {
                let destFile = "\(cleanDest)/\(file.relPath)"
                report = try Verifier.verifySingleFile(
                    adbPath: adbPath,
                    serial: serial,
                    originFilePath: cleanOrigin,
                    destinationFilePath: destFile,
                    expectedSize: file.sizeBytes,
                    tracker: tracker
                ) { msg, frac in
                    onProgress(TransferProgress(phase: "Verifying", fraction: frac, detail: msg))
                }
            } else {
                report = try Verifier.verify(
                    adbPath: adbPath,
                    serial: serial,
                    originPath: cleanOrigin,
                    destinationPath: cleanDest,
                    expectedFiles: preflight.filesToPull,
                    skipNomedia: options.skipNomedia,
                    tracker: tracker
                ) { msg, frac in
                    onProgress(TransferProgress(phase: "Verifying", fraction: frac, detail: msg))
                }
            }

            if !report.isClean {
                var details = report.summaryLine
                if let firstMismatch = report.mismatched.first {
                    details += " First mismatch: \(firstMismatch)"
                } else if let firstMissing = report.missing.first {
                    details += " First missing: \(firstMissing)"
                }
                throw AdbError.commandFailed(details)
            }

            return .completed("\(pullSummary) \(report.summaryLine)")
        } catch AdbError.cancelled {
            return .verificationStopped("Transfer completed (\(totalFiles) \(fileWord)). Verification stopped; files were copied but not verified.")
        }
    }

    private static func measureExpectedProgress(destRoot: String, expectedRelPaths: [String]) -> (files: Int, bytes: Int64) {
        var count = 0
        var bytes: Int64 = 0
        var st = stat()
        for rel in expectedRelPaths {
            let full = "\(destRoot)/\(rel)"
            if stat(full, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG {
                count += 1
                bytes += Int64(st.st_size)
            }
        }
        return (count, bytes)
    }
}
