import CommonCrypto
import Foundation

final class Verifier {
    private static let readBufferSize = 8 * 1024 * 1024
    private static let remoteChunkSize = 40

    private struct DualHashProgressState {
        var macDone = false
        var macFiles = 0
        var macBytes: Int64 = 0
        var macSpeed: Double = 0
        var phoneDone = false
        var phoneFiles = 0
        var phoneBytes: Int64 = 0
        var phoneSpeed: Double?
        var phoneEta: Double?

        func render(totalFiles: Int, totalBytes: Int64) -> (String, Double?) {
            let macFrac = totalBytes > 0 ? min(Double(macBytes) / Double(totalBytes), 1.0) : nil
            let phoneFrac = totalBytes > 0 ? min(Double(phoneBytes) / Double(totalBytes), 1.0) : nil

            // Show phone progress once Mac finishes, or when phone has started and is behind Mac.
            let showPhone = macDone || (phoneFiles > 0 && (phoneFrac ?? 0) <= (macFrac ?? 0))
            if showPhone {
                let msg = CoreLogic.formatPhoneVerifyStatus(
                    completedFiles: phoneFiles,
                    totalFiles: totalFiles,
                    completedBytes: phoneBytes,
                    totalBytes: totalBytes,
                    speedBytesPerSec: phoneSpeed,
                    etaSeconds: phoneEta
                )
                return (msg, phoneFrac)
            }

            let msg = CoreLogic.formatVerifyStatus(
                completedFiles: macFiles,
                totalFiles: totalFiles,
                completedBytes: macBytes,
                totalBytes: totalBytes,
                speedBytesPerSec: macSpeed
            )
            return (msg, macFrac)
        }
    }

    static func verify(
        adbPath: String,
        serial: String,
        originPath: String,
        destinationPath: String,
        expectedFiles: [RemoteFile],
        skipNomedia: Bool,
        tracker: ProcessTracker,
        onProgress: @escaping (String, Double?) -> Void
    ) throws -> VerificationReport {
        if expectedFiles.isEmpty {
            return VerificationReport(
                totalExpected: 0,
                matched: 0,
                missing: [],
                extra: [],
                mismatched: [],
                sourceMalformed: 0,
                destMalformed: 0
            )
        }

        let sortedExpected = expectedFiles.sorted {
            CoreLogic.normalizeRelativePath($0.relPath) < CoreLogic.normalizeRelativePath($1.relPath)
        }
        let totalFiles = sortedExpected.count
        let totalBytes = sortedExpected.reduce(Int64(0)) { $0 + $1.sizeBytes }

        var phoneManifest: ParsedManifest?
        var phoneError: Error?
        var localManifest: ParsedManifest?
        var localError: Error?

        let stateLock = NSLock()
        var progressState = DualHashProgressState()

        func emitLocked() {
            let (msg, frac) = progressState.render(totalFiles: totalFiles, totalBytes: totalBytes)
            if !tracker.isCancelled {
                onProgress(msg, frac)
            }
        }

        let group = DispatchGroup()

        // Hash remote files in chunks of 40 so phone progress, speed, and ETA update live.
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                phoneManifest = try hashRemoteChunked(
                    adbPath: adbPath,
                    serial: serial,
                    remoteRootPath: originPath,
                    expectedFiles: sortedExpected,
                    tracker: tracker
                ) { doneFiles, doneBytes, speed, eta in
                    stateLock.lock()
                    progressState.phoneFiles = doneFiles
                    progressState.phoneBytes = doneBytes
                    progressState.phoneSpeed = speed
                    progressState.phoneEta = eta
                    let show = progressState.macDone || doneFiles > 0
                    if show {
                        emitLocked()
                    }
                    stateLock.unlock()
                }
            } catch {
                phoneError = error
            }
            stateLock.lock()
            progressState.phoneDone = true
            stateLock.unlock()
            group.leave()
        }

        // Sequential single-stream hashing on Mac/external drive so spinning HDDs do not thrash.
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                localManifest = try hashLocalSequential(
                    destinationPath: destinationPath,
                    expectedFiles: sortedExpected,
                    tracker: tracker
                ) { doneFiles, doneBytes, speed in
                    stateLock.lock()
                    progressState.macFiles = doneFiles
                    progressState.macBytes = doneBytes
                    progressState.macSpeed = speed
                    emitLocked()
                    stateLock.unlock()
                }
                stateLock.lock()
                progressState.macDone = true
                if !progressState.phoneDone {
                    emitLocked()
                }
                stateLock.unlock()
            } catch {
                localError = error
            }
            group.leave()
        }

        group.wait()

        if tracker.isCancelled {
            throw AdbError.cancelled
        }
        if let err = phoneError {
            throw err
        }
        if let err = localError {
            throw err
        }
        guard let src = phoneManifest, let dst = localManifest else {
            throw AdbError.commandFailed("SHA-256 verification did not produce manifests.")
        }

        let expectedSet = Set(sortedExpected.map { CoreLogic.normalizeRelativePath($0.relPath) })
        return CoreLogic.compareHashManifests(source: src, destination: dst, expectedPaths: expectedSet)
    }

    static func verifySingleFile(
        adbPath: String,
        serial: String,
        originFilePath: String,
        destinationFilePath: String,
        expectedSize: Int64,
        tracker: ProcessTracker,
        onProgress: @escaping (String, Double?) -> Void
    ) throws -> VerificationReport {
        let fileName = CoreLogic.normalizeRelativePath((originFilePath as NSString).lastPathComponent)
        var phoneHash: String?
        var phoneError: Error?
        var localHash: String?
        var localError: Error?

        let stateLock = NSLock()
        var phoneFinished = false

        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let quoted = CoreLogic.shellQuote(originFilePath)
                let res = try AdbClient.runProcess(
                    executable: adbPath,
                    arguments: ["-s", serial, "shell", "sha256sum \(quoted)"],
                    tracker: tracker
                )
                if res.exitCode != 0 {
                    let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    throw AdbError.commandFailed("Phone SHA-256 failed: \(err)")
                }
                guard let parsed = CoreLogic.parseSingleSha256(res.stdout) else {
                    throw AdbError.commandFailed("Phone SHA-256 returned unexpected output.")
                }
                phoneHash = parsed
            } catch {
                phoneError = error
            }
            stateLock.lock()
            phoneFinished = true
            stateLock.unlock()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                if !FileManager.default.fileExists(atPath: destinationFilePath) {
                    localHash = nil
                } else {
                    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: readBufferSize)
                    defer { buffer.deallocate() }
                    var hashedBytes: Int64 = 0
                    let startTime = Date()
                    var lastReport = Date.distantPast
                    localHash = try sha256File(path: destinationFilePath, buffer: buffer, tracker: tracker) { chunkBytes in
                        hashedBytes += Int64(chunkBytes)
                        let now = Date()
                        if now.timeIntervalSince(lastReport) >= 0.35 {
                            lastReport = now
                            let elapsed = max(now.timeIntervalSince(startTime), 0.1)
                            let speed = Double(hashedBytes) / elapsed
                            let frac = expectedSize > 0 ? min(Double(hashedBytes) / Double(expectedSize), 1.0) : nil
                            let msg = CoreLogic.formatVerifyStatus(
                                completedFiles: nil,
                                totalFiles: nil,
                                completedBytes: hashedBytes,
                                totalBytes: expectedSize,
                                speedBytesPerSec: speed
                            )
                            onProgress(msg, frac)
                        }
                    }
                    stateLock.lock()
                    let doneOnPhone = phoneFinished
                    stateLock.unlock()
                    if !doneOnPhone && !tracker.isCancelled {
                        let msg = CoreLogic.formatPhoneVerifyStatus(
                            completedFiles: 0,
                            totalFiles: 1,
                            completedBytes: 0,
                            totalBytes: expectedSize,
                            speedBytesPerSec: nil,
                            etaSeconds: nil
                        )
                        onProgress(msg, nil)
                    }
                }
            } catch {
                localError = error
            }
            group.leave()
        }

        group.wait()

        if tracker.isCancelled {
            throw AdbError.cancelled
        }
        if let err = phoneError {
            throw err
        }
        if let err = localError {
            throw err
        }
        guard let srcHash = phoneHash else {
            throw AdbError.commandFailed("SHA-256 verification did not produce a source hash.")
        }

        let srcManifest = ParsedManifest(hashes: [fileName: srcHash], malformedLines: 0, duplicatePaths: [])
        let dstHashes = localHash.map { [fileName: $0] } ?? [:]
        let dstManifest = ParsedManifest(hashes: dstHashes, malformedLines: 0, duplicatePaths: [])
        return CoreLogic.compareHashManifests(source: srcManifest, destination: dstManifest, expectedPaths: [fileName])
    }

    static func verifyLocalToRemote(
        adbPath: String,
        serial: String,
        localRootPath: String,
        remoteRootPath: String,
        expectedFiles: [RemoteFile],
        tracker: ProcessTracker,
        onProgress: @escaping (String, Double?) -> Void
    ) throws -> VerificationReport {
        if expectedFiles.isEmpty {
            return VerificationReport(
                totalExpected: 0,
                matched: 0,
                missing: [],
                extra: [],
                mismatched: [],
                sourceMalformed: 0,
                destMalformed: 0
            )
        }

        let sortedExpected = expectedFiles.sorted {
            CoreLogic.normalizeRelativePath($0.relPath) < CoreLogic.normalizeRelativePath($1.relPath)
        }
        let totalFiles = sortedExpected.count
        let totalBytes = sortedExpected.reduce(Int64(0)) { $0 + $1.sizeBytes }

        var localHashes: [String: String] = [:]
        var localError: Error?
        var remoteManifest: ParsedManifest?
        var remoteError: Error?

        let stateLock = NSLock()
        var progressState = DualHashProgressState()

        func emitLocked() {
            let (msg, frac) = progressState.render(totalFiles: totalFiles, totalBytes: totalBytes)
            if !tracker.isCancelled {
                onProgress(msg, frac)
            }
        }

        let group = DispatchGroup()

        // Hash only the pushed files on the device in chunks of 40 so phone progress, speed, and ETA update live.
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                remoteManifest = try hashRemoteChunked(
                    adbPath: adbPath,
                    serial: serial,
                    remoteRootPath: remoteRootPath,
                    expectedFiles: sortedExpected,
                    tracker: tracker
                ) { doneFiles, doneBytes, speed, eta in
                    stateLock.lock()
                    progressState.phoneFiles = doneFiles
                    progressState.phoneBytes = doneBytes
                    progressState.phoneSpeed = speed
                    progressState.phoneEta = eta
                    let show = progressState.macDone || doneFiles > 0
                    if show {
                        emitLocked()
                    }
                    stateLock.unlock()
                }
            } catch {
                remoteError = error
            }
            stateLock.lock()
            progressState.phoneDone = true
            stateLock.unlock()
            group.leave()
        }

        // Sequential single-stream SHA-256 on the Mac origin to avoid thrashing external HDDs.
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: readBufferSize)
                defer { buffer.deallocate() }
                var hashedBytes: Int64 = 0
                var hashedFiles = 0
                let startTime = Date()
                var lastReport = Date.distantPast

                for entry in sortedExpected {
                    if tracker.isCancelled { throw AdbError.cancelled }
                    let normRel = CoreLogic.normalizeRelativePath(entry.relPath)
                    let full = "\(localRootPath)/\(normRel)"
                    guard FileManager.default.fileExists(atPath: full) else { continue }
                    let digest = try sha256File(path: full, buffer: buffer, tracker: tracker) { chunkBytes in
                        hashedBytes += Int64(chunkBytes)
                        let now = Date()
                        if now.timeIntervalSince(lastReport) >= 0.35 {
                            lastReport = now
                            let elapsed = max(now.timeIntervalSince(startTime), 0.1)
                            let speed = Double(hashedBytes) / elapsed
                            stateLock.lock()
                            progressState.macFiles = hashedFiles
                            progressState.macBytes = hashedBytes
                            progressState.macSpeed = speed
                            emitLocked()
                            stateLock.unlock()
                        }
                    }
                    hashedFiles += 1
                    localHashes[normRel] = digest
                }

                stateLock.lock()
                progressState.macFiles = hashedFiles
                progressState.macBytes = hashedBytes
                progressState.macDone = true
                if !progressState.phoneDone {
                    emitLocked()
                }
                stateLock.unlock()
            } catch {
                localError = error
            }
            group.leave()
        }

        group.wait()

        if tracker.isCancelled { throw AdbError.cancelled }
        if let err = remoteError { throw err }
        if let err = localError { throw err }

        let srcManifest = ParsedManifest(hashes: localHashes, malformedLines: 0, duplicatePaths: [])
        let dstManifest = remoteManifest ?? ParsedManifest(hashes: [:], malformedLines: 0, duplicatePaths: [])
        let expectedSet = Set(sortedExpected.map { CoreLogic.normalizeRelativePath($0.relPath) })
        return CoreLogic.compareHashManifests(source: srcManifest, destination: dstManifest, expectedPaths: expectedSet)
    }

    private static func hashRemoteChunked(
        adbPath: String,
        serial: String,
        remoteRootPath: String,
        expectedFiles: [RemoteFile],
        tracker: ProcessTracker,
        onChunkProgress: (Int, Int64, Double?, Double?) -> Void
    ) throws -> ParsedManifest {
        let totalBytes = expectedFiles.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let quotedRoot = CoreLogic.shellQuote(remoteRootPath)
        let startTime = Date()
        var remoteHashes: [String: String] = [:]
        var remoteMalformed = 0
        var remoteDuplicates: [String] = []
        var doneFiles = 0
        var doneBytes: Int64 = 0

        onChunkProgress(0, 0, nil, nil)

        let chunks = CoreLogic.chunkShellItems(expectedFiles, maxItems: remoteChunkSize, maxBytes: 16_000) {
            CoreLogic.shellQuote("./" + CoreLogic.normalizeRelativePath($0.relPath)).utf8.count
        }
        for chunk in chunks {
            if tracker.isCancelled { throw AdbError.cancelled }
            let args = chunk.map {
                CoreLogic.shellQuote("./" + CoreLogic.normalizeRelativePath($0.relPath))
            }.joined(separator: " ")
            let cmd = "cd \(quotedRoot) && sha256sum \(args)"
            let res = try AdbClient.runProcess(
                executable: adbPath,
                arguments: ["-s", serial, "shell", cmd],
                tracker: tracker
            )
            if res.exitCode != 0 && res.stdout.isEmpty {
                let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw AdbError.commandFailed("Phone SHA-256 failed: \(err)")
            }
            let parsed = CoreLogic.parseSha256Manifest(res.stdout)
            remoteMalformed += parsed.malformedLines
            remoteDuplicates.append(contentsOf: parsed.duplicatePaths)
            for (k, v) in parsed.hashes {
                if remoteHashes[k] != nil {
                    remoteDuplicates.append(k)
                }
                remoteHashes[k] = v
            }
            doneFiles += chunk.count
            doneBytes += chunk.reduce(Int64(0)) { $0 + $1.sizeBytes }
            let elapsed = max(Date().timeIntervalSince(startTime), 0.1)
            let speed = Double(doneBytes) / elapsed
            let remaining = Double(max(Int64(0), totalBytes - doneBytes))
            let eta: Double? = (speed > 0 && remaining > 0) ? (remaining / speed) : nil
            onChunkProgress(doneFiles, doneBytes, speed, eta)
        }

        return ParsedManifest(hashes: remoteHashes, malformedLines: remoteMalformed, duplicatePaths: remoteDuplicates)
    }

    private static func hashLocalSequential(
        destinationPath: String,
        expectedFiles: [RemoteFile],
        tracker: ProcessTracker,
        onLocalProgress: (Int, Int64, Double) -> Void
    ) throws -> ParsedManifest {
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: destinationPath, isDirectory: true).resolvingSymlinksInPath()
        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"

        // Collect all files under destination sorted by path so HDD reads stay sequential.
        var relPaths: [(rel: String, full: String)] = []
        if let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) {
            for case let fileURL as URL in enumerator {
                if tracker.isCancelled { throw AdbError.cancelled }
                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true { continue }
                if values?.isRegularFile != true { continue }
                let full = fileURL.resolvingSymlinksInPath().path
                guard full.hasPrefix(rootPrefix) else { continue }
                let rawRel = String(full.dropFirst(rootPrefix.count))
                let normRel = CoreLogic.normalizeRelativePath(rawRel)
                // Ignore Finder metadata files that macOS may create on external volumes.
                if (normRel as NSString).lastPathComponent == ".DS_Store" { continue }
                relPaths.append((rel: normRel, full: full))
            }
        }
        relPaths.sort { $0.rel < $1.rel }

        var hashedBytes: Int64 = 0
        var hashedFiles = 0
        var hashes: [String: String] = [:]
        var duplicates: [String] = []
        let startTime = Date()
        var lastReport = Date.distantPast

        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: readBufferSize)
        defer { buffer.deallocate() }

        for entry in relPaths {
            if tracker.isCancelled { throw AdbError.cancelled }
            let digest = try sha256File(path: entry.full, buffer: buffer, tracker: tracker) { chunkBytes in
                hashedBytes += Int64(chunkBytes)
                let now = Date()
                if now.timeIntervalSince(lastReport) >= 0.35 {
                    lastReport = now
                    let elapsed = max(now.timeIntervalSince(startTime), 0.1)
                    let speed = Double(hashedBytes) / elapsed
                    onLocalProgress(hashedFiles, hashedBytes, speed)
                }
            }
            hashedFiles += 1
            if hashes[entry.rel] != nil {
                duplicates.append(entry.rel)
            }
            hashes[entry.rel] = digest
        }

        return ParsedManifest(hashes: hashes, malformedLines: 0, duplicatePaths: duplicates)
    }

    private static func sha256File(
        path: String,
        buffer: UnsafeMutablePointer<UInt8>,
        tracker: ProcessTracker,
        onChunk: (Int) -> Void
    ) throws -> String {
        let fd = open(path, O_RDONLY)
        if fd < 0 {
            throw AdbError.commandFailed("Cannot read \(path) for verification (errno \(errno)).")
        }
        defer { close(fd) }

        var ctx = CC_SHA256_CTX()
        CC_SHA256_Init(&ctx)

        while true {
            if tracker.isCancelled { throw AdbError.cancelled }
            let n = read(fd, buffer, readBufferSize)
            if n < 0 {
                throw AdbError.commandFailed("Read error while hashing \(path) (errno \(errno)).")
            }
            if n == 0 { break }
            CC_SHA256_Update(&ctx, buffer, CC_LONG(n))
            onChunk(n)
        }

        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &ctx)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
