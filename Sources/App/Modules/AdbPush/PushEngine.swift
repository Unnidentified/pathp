import Foundation

struct PushOptions {
    let maintainFolderStructure: Bool
    let verifySha256: Bool
}

struct PushPreflightResult {
    let isSingleFile: Bool
    let localRootPath: String
    let remoteRootPath: String
    let filesToPush: [RemoteFile]
    let dirsToCreate: [String]
    let totalBytes: Int64
    let availableBytes: Int64?
    let overwritePaths: [String]
    let unsafeFilenameIssues: [NtfsIssue]
}

struct PushProgress {
    let phase: String
    let fraction: Double?
    let detail: String
}

enum PushOutcome {
    case completed(String)
    case cancelled(String)
}

final class PushEngine {
    static func preflight(
        adbPath: String,
        serial: String,
        originPath: String,
        destinationPath: String,
        options: PushOptions,
        tracker: ProcessTracker
    ) throws -> PushPreflightResult {
        let fm = FileManager.default
        let cleanOrigin = originPath.hasSuffix("/") && originPath.count > 1
            ? String(originPath.dropLast())
            : originPath
        let cleanDest = destinationPath.hasSuffix("/") && destinationPath.count > 1
            ? String(destinationPath.dropLast())
            : destinationPath

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: cleanOrigin, isDirectory: &isDir) else {
            throw AdbError.commandFailed("Origin path does not exist on Mac: \(cleanOrigin)")
        }

        let isSingleFile = !isDir.boolValue
        let localRootPath: String
        let remoteRootPath = CoreLogic.resolveEffectiveDestination(
            destinationPath: cleanDest,
            originPath: cleanOrigin,
            isSingleFile: isSingleFile,
            maintainFolderStructure: options.maintainFolderStructure
        )

        var filesToPush: [RemoteFile] = []
        var dirsSet: Set<String> = []
        var allRelPaths: [String] = []

        if isSingleFile {
            localRootPath = (cleanOrigin as NSString).deletingLastPathComponent
            let fileName = (cleanOrigin as NSString).lastPathComponent
            let attrs: [FileAttributeKey: Any]
            do {
                attrs = try fm.attributesOfItem(atPath: cleanOrigin)
            } catch {
                throw AdbError.commandFailed("Failed while scanning origin \(cleanOrigin): \(error.localizedDescription)")
            }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            filesToPush.append(RemoteFile(relPath: fileName, sizeBytes: size))
            allRelPaths.append(fileName)
        } else {
            localRootPath = cleanOrigin
            let rootURL = URL(fileURLWithPath: cleanOrigin, isDirectory: true).resolvingSymlinksInPath()
            let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"

            if let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
                options: []
            ) {
                for case let url as URL in enumerator {
                    if tracker.isCancelled { throw AdbError.cancelled }
                    let values: URLResourceValues
                    do {
                        values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
                    } catch {
                        throw AdbError.commandFailed("Failed while scanning origin \(url.path): \(error.localizedDescription)")
                    }
                    if values.isSymbolicLink == true { continue }
                    let full = url.resolvingSymlinksInPath().path
                    guard full.hasPrefix(rootPrefix) else { continue }
                    let rawRel = String(full.dropFirst(rootPrefix.count))
                    let rel = CoreLogic.normalizeRelativePath(rawRel)
                    if rel.isEmpty || rel == "." { continue }
                    // Skip Finder metadata files automatically when pushing from macOS.
                    if (rel as NSString).lastPathComponent == ".DS_Store" { continue }

                    if values.isDirectory == true {
                        dirsSet.insert(rel)
                        allRelPaths.append(rel)
                    } else if values.isRegularFile == true {
                        let size = Int64(values.fileSize ?? 0)
                        filesToPush.append(RemoteFile(relPath: rel, sizeBytes: size))
                        allRelPaths.append(rel)
                        let parent = (rel as NSString).deletingLastPathComponent
                        if !parent.isEmpty && parent != "." {
                            dirsSet.insert(parent)
                        }
                    }
                }
            }
            filesToPush.sort { $0.relPath < $1.relPath }
        }

        let totalBytes = filesToPush.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let availableBytes: Int64?
        do {
            availableBytes = try AdbClient.remoteAvailableBytes(
                adbPath: adbPath,
                serial: serial,
                remotePath: cleanDest,
                tracker: tracker
            )
        } catch let err as AdbError {
            throw err
        } catch {
            throw AdbError.commandFailed("Failed while checking free space on device: \(error.localizedDescription)")
        }

        if let avail = availableBytes, totalBytes > avail {
            throw AdbError.commandFailed(
                "Not enough free space on Android device. Need \(CoreLogic.formatBytes(totalBytes)), available \(CoreLogic.formatBytes(avail))."
            )
        }

        let overwritePaths: [String]
        do {
            overwritePaths = try AdbClient.remoteExistingFilePaths(
                adbPath: adbPath,
                serial: serial,
                destinationRoot: remoteRootPath,
                relPaths: filesToPush.map { $0.relPath },
                tracker: tracker
            )
        } catch let err as AdbError {
            throw err
        } catch {
            throw AdbError.commandFailed("Failed while checking existing files on device: \(error.localizedDescription)")
        }

        let unsafeIssues = CoreLogic.scanNtfsIssues(relPaths: allRelPaths)
        let sortedDirs = dirsSet.sorted()

        return PushPreflightResult(
            isSingleFile: isSingleFile,
            localRootPath: localRootPath,
            remoteRootPath: remoteRootPath,
            filesToPush: filesToPush,
            dirsToCreate: sortedDirs,
            totalBytes: totalBytes,
            availableBytes: availableBytes,
            overwritePaths: overwritePaths,
            unsafeFilenameIssues: unsafeIssues
        )
    }

    static func execute(
        adbPath: String,
        serial: String,
        preflight: PushPreflightResult,
        options: PushOptions,
        tracker: ProcessTracker,
        onProgress: @escaping (PushProgress) -> Void
    ) throws -> PushOutcome {
        let totalFiles = preflight.filesToPush.count
        let totalBytes = preflight.totalBytes
        let startTime = Date()

        var writtenFiles: [String] = []
        var partialFile: String?
        var completedBytes: Int64 = 0

        onProgress(PushProgress(
            phase: "Pushing",
            fraction: totalBytes > 0 ? 0.0 : nil,
            detail: "Preparing destination folder on device..."
        ))

        do {
            var remoteDirs = [preflight.remoteRootPath]
            for relDir in preflight.dirsToCreate {
                remoteDirs.append("\(preflight.remoteRootPath)/\(relDir)")
            }
            try AdbClient.remoteCreateDirectories(
                adbPath: adbPath,
                serial: serial,
                directories: remoteDirs,
                tracker: tracker
            )
        } catch AdbError.cancelled {
            let unstarted = preflight.filesToPush.map { $0.relPath }
            return .cancelled(CoreLogic.formatPushCancelReport(written: [], partial: nil, notStarted: unstarted))
        } catch {
            let unstarted = preflight.filesToPush.map { $0.relPath }
            throw AdbError.commandFailed(CoreLogic.formatPushFailureReport(
                phase: "folder creation",
                file: preflight.remoteRootPath,
                reason: error.localizedDescription,
                written: [],
                partial: nil,
                notStarted: unstarted
            ))
        }

        var cancelOutcome: PushOutcome?
        for (idx, file) in preflight.filesToPush.enumerated() {
            try autoreleasepool {
                if tracker.isCancelled {
                    let unstarted = preflight.filesToPush[idx...].map { $0.relPath }
                    cancelOutcome = .cancelled(CoreLogic.formatPushCancelReport(written: writtenFiles, partial: partialFile, notStarted: unstarted))
                    return
                }

                let elapsed = max(Date().timeIntervalSince(startTime), 0.1)
                let speed = Double(completedBytes) / elapsed
                let frac = totalBytes > 0 ? min(Double(completedBytes) / Double(totalBytes), 1.0) : nil
                onProgress(PushProgress(
                    phase: "Pushing",
                    fraction: frac,
                    detail: CoreLogic.formatTransferStatus(
                        phase: "Pushing",
                        completedFiles: idx,
                        totalFiles: totalFiles,
                        completedBytes: completedBytes,
                        totalBytes: totalBytes,
                        speedBytesPerSec: speed
                    )
                ))

                let localItem = "\(preflight.localRootPath)/\(file.relPath)"
                let remoteItem = "\(preflight.remoteRootPath)/\(file.relPath)"

                do {
                    let res = try AdbClient.runProcess(
                        executable: adbPath,
                        arguments: ["-s", serial, "push", localItem, remoteItem],
                        tracker: tracker
                    )
                    if res.exitCode != 0 {
                        partialFile = file.relPath
                        let errMsg = res.stderr.isEmpty ? res.stdout : res.stderr
                        let unstarted = preflight.filesToPush.dropFirst(idx + 1).map { $0.relPath }
                        throw AdbError.commandFailed(CoreLogic.formatPushFailureReport(
                            phase: "push",
                            file: file.relPath,
                            reason: errMsg,
                            written: writtenFiles,
                            partial: partialFile,
                            notStarted: unstarted
                        ))
                    }
                } catch AdbError.cancelled {
                    partialFile = file.relPath
                    let unstarted = preflight.filesToPush.dropFirst(idx + 1).map { $0.relPath }
                    cancelOutcome = .cancelled(CoreLogic.formatPushCancelReport(written: writtenFiles, partial: partialFile, notStarted: unstarted))
                    return
                } catch let err as AdbError {
                    throw err
                } catch {
                    partialFile = file.relPath
                    let unstarted = preflight.filesToPush.dropFirst(idx + 1).map { $0.relPath }
                    throw AdbError.commandFailed(CoreLogic.formatPushFailureReport(
                        phase: "push",
                        file: file.relPath,
                        reason: error.localizedDescription,
                        written: writtenFiles,
                        partial: partialFile,
                        notStarted: unstarted
                    ))
                }

                writtenFiles.append(file.relPath)
                completedBytes += file.sizeBytes
            }
            if let outcome = cancelOutcome {
                return outcome
            }
        }

        let elapsed = max(Date().timeIntervalSince(startTime), 0.1)
        let avgSpeed = Double(totalBytes) / elapsed
        let fileWord = totalFiles == 1 ? "file" : "files"
        let pushSummary = "Pushed \(totalFiles) \(fileWord) (\(CoreLogic.formatBytes(totalBytes))) at \(CoreLogic.formatSpeed(avgSpeed))."

        if !options.verifySha256 {
            return .completed(pushSummary)
        }

        onProgress(PushProgress(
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
            let report = try Verifier.verifyLocalToRemote(
                adbPath: adbPath,
                serial: serial,
                localRootPath: preflight.localRootPath,
                remoteRootPath: preflight.remoteRootPath,
                expectedFiles: preflight.filesToPush,
                tracker: tracker
            ) { msg, frac in
                onProgress(PushProgress(phase: "Verifying", fraction: frac, detail: msg))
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

            return .completed("\(pushSummary) \(report.summaryLine)")
        } catch AdbError.cancelled {
            return .cancelled("Push completed (\(writtenFiles.count) \(fileWord)). Verification stopped; files are on the device but not verified.")
        } catch let err as AdbError {
            throw err
        } catch {
            throw AdbError.commandFailed(CoreLogic.formatPushFailureReport(
                phase: "SHA-256 verification",
                file: nil,
                reason: error.localizedDescription,
                written: writtenFiles,
                partial: nil,
                notStarted: []
            ))
        }
    }
}
