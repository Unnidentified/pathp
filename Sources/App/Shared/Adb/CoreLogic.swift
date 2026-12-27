import Foundation

struct AdbDevice: Equatable {
    let serial: String
    let state: String
    let model: String?
    let product: String?

    var isReady: Bool {
        state == "device"
    }

    var displayName: String {
        if let model = model, !model.isEmpty {
            return "\(model) (\(serial))"
        }
        return serial
    }

    var shortName: String {
        if let model = model, !model.isEmpty {
            return model
        }
        return serial
    }
}

struct RemoteFile: Equatable {
    let relPath: String
    let sizeBytes: Int64
}

struct RemoteEntry: Equatable {
    let name: String
    let isDirectory: Bool
    let sizeBytes: Int64
}

enum RemotePathKind: Equatable {
    case directory
    case file(sizeBytes: Int64)
    case missing
}

struct NtfsIssue: Equatable {
    let relPath: String
    let reasons: [String]
}

struct PullTask: Equatable {
    let remoteRelPath: String
    let destSubdirRelPath: String
    let isDirectory: Bool
}

struct PullPlan: Equatable {
    let tasks: [PullTask]
    let dirsToCreate: [String]
    let skippedNomediaCount: Int
}

struct ParsedManifest: Equatable {
    let hashes: [String: String]
    let malformedLines: Int
    let duplicatePaths: [String]
}

struct VerificationReport: Equatable {
    let totalExpected: Int
    let matched: Int
    let missing: [String]
    let extra: [String]
    let mismatched: [String]
    let sourceMalformed: Int
    let destMalformed: Int
    let duplicatePaths: [String]

    init(
        totalExpected: Int,
        matched: Int,
        missing: [String],
        extra: [String],
        mismatched: [String],
        sourceMalformed: Int,
        destMalformed: Int,
        duplicatePaths: [String] = []
    ) {
        self.totalExpected = totalExpected
        self.matched = matched
        self.missing = missing
        self.extra = extra
        self.mismatched = mismatched
        self.sourceMalformed = sourceMalformed
        self.destMalformed = destMalformed
        self.duplicatePaths = duplicatePaths
    }

    var isClean: Bool {
        missing.isEmpty && extra.isEmpty && mismatched.isEmpty
            && sourceMalformed == 0 && destMalformed == 0
            && duplicatePaths.isEmpty
            && matched == totalExpected
    }

    var summaryLine: String {
        if isClean {
            return "Verified \(matched)/\(totalExpected) SHA-256 matched (0 missing, 0 extra, 0 mismatched)."
        }
        var parts: [String] = ["\(matched)/\(totalExpected) matched"]
        if !missing.isEmpty { parts.append("\(missing.count) missing") }
        if !extra.isEmpty { parts.append("\(extra.count) extra") }
        if !mismatched.isEmpty { parts.append("\(mismatched.count) mismatched") }
        if sourceMalformed > 0 || destMalformed > 0 {
            parts.append("\(sourceMalformed + destMalformed) malformed hash lines")
        }
        if !duplicatePaths.isEmpty {
            parts.append("\(duplicatePaths.count) duplicate")
        }
        return "Verification failed: " + parts.joined(separator: ", ") + "."
    }
}

enum CoreLogic {
    static let ntfsIllegalCharacters = CharacterSet(charactersIn: "<>:\"\\|?*")
    static let ntfsReservedDeviceNames: Set<String> = [
        "CON", "PRN", "AUX", "NUL",
        "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"
    ]

    static func shellQuote(_ value: String) -> String {
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func chunkShellItems<T>(
        _ items: [T],
        maxItems: Int = 40,
        maxBytes: Int = 16_000,
        quotedByteLength: (T) -> Int
    ) -> [[T]] {
        guard !items.isEmpty else { return [] }
        let itemLimit = max(1, maxItems)
        let byteLimit = max(1, maxBytes)
        var chunks: [[T]] = []
        var current: [T] = []
        var currentBytes = 0

        for item in items {
            let itemLen = quotedByteLength(item)
            let addedBytes = current.isEmpty ? itemLen : itemLen + 1
            if !current.isEmpty && (current.count >= itemLimit || currentBytes + addedBytes > byteLimit) {
                chunks.append(current)
                current = [item]
                currentBytes = itemLen
            } else {
                current.append(item)
                currentBytes += addedBytes
            }
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    static func normalizeRelativePath(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
        while cleaned.hasPrefix("./") {
            cleaned.removeFirst(2)
        }
        while cleaned.hasPrefix("/") {
            cleaned.removeFirst()
        }
        while cleaned.count > 1 && cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        return cleaned.precomposedStringWithCanonicalMapping
    }

    static func parseAdbDevices(_ output: String) -> [AdbDevice] {
        var result: [AdbDevice] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("List of devices") || line.hasPrefix("*") {
                continue
            }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 2 else { continue }
            let serial = parts[0]
            let state = parts[1]
            var model: String?
            var product: String?
            for token in parts.dropFirst(2) {
                if token.hasPrefix("model:") {
                    model = String(token.dropFirst("model:".count)).replacingOccurrences(of: "_", with: " ")
                } else if token.hasPrefix("product:") {
                    product = String(token.dropFirst("product:".count))
                }
            }
            result.append(AdbDevice(serial: serial, state: state, model: model, product: product))
        }
        return result
    }

    static func parseRemoteFiles(_ output: String) -> [RemoteFile] {
        var files: [RemoteFile] = []
        for rawLine in output.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if line.isEmpty { continue }
            guard let spaceIdx = line.firstIndex(of: " ") else { continue }
            let sizeStr = String(line[..<spaceIdx])
            guard let size = Int64(sizeStr) else { continue }
            let pathStart = line.index(after: spaceIdx)
            let rawPath = String(line[pathStart...])
            let rel = normalizeRelativePath(rawPath)
            if rel.isEmpty || rel == "." { continue }
            files.append(RemoteFile(relPath: rel, sizeBytes: size))
        }
        return files
    }

    static func parseRemoteDirectories(_ output: String) -> [String] {
        var dirs: [String] = []
        for rawLine in output.components(separatedBy: "\n") {
            let rel = normalizeRelativePath(rawLine)
            if rel.isEmpty || rel == "." { continue }
            dirs.append(rel)
        }
        return dirs
    }

    static func parseRemoteEntries(_ output: String, includeHidden: Bool = false) -> [RemoteEntry] {
        var entries: [RemoteEntry] = []
        var seen: Set<String> = []
        for rawLine in output.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if line.isEmpty { continue }
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            let typeStr = String(parts[0]).trimmingCharacters(in: .whitespaces)
            let size = max(0, Int64(String(parts[1]).trimmingCharacters(in: .whitespaces)) ?? 0)
            var name = String(parts[2])
            if name.hasPrefix("./") {
                name.removeFirst(2)
            }
            if name.isEmpty || name == "." || name == ".." { continue }
            if !includeHidden && name.hasPrefix(".") { continue }
            let canonicalKey = name.precomposedStringWithCanonicalMapping
            if seen.contains(canonicalKey) { continue }
            seen.insert(canonicalKey)

            let isDir = (typeStr == "directory")
            entries.append(RemoteEntry(name: name, isDirectory: isDir, sizeBytes: isDir ? 0 : size))
        }
        return entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    static func parseRemotePathKind(_ output: String) -> RemotePathKind {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "DIR" {
            return .directory
        }
        if trimmed.hasPrefix("FILE ") {
            let sizePart = trimmed.dropFirst("FILE ".count).trimmingCharacters(in: .whitespaces)
            if let size = Int64(sizePart) {
                return .file(sizeBytes: size)
            }
            return .file(sizeBytes: 0)
        }
        return .missing
    }

    static func parseSingleSha256(_ output: String) -> String? {
        for rawLine in output.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if line.hasPrefix("\\") {
                line.removeFirst()
            }
            guard line.count >= 64 else { continue }
            let hashEnd = line.index(line.startIndex, offsetBy: 64)
            let hashPart = String(line[..<hashEnd]).lowercased()
            guard isHex64(hashPart) else { continue }
            if hashEnd == line.endIndex || line[hashEnd] == " " || line[hashEnd] == "\t" {
                return hashPart
            }
        }
        return nil
    }

    static func scanNtfsIssues(relPaths: [String]) -> [NtfsIssue] {
        var seen: Set<String> = []
        var issues: [NtfsIssue] = []

        for raw in relPaths {
            let rel = normalizeRelativePath(raw)
            if rel.isEmpty || seen.contains(rel) { continue }
            seen.insert(rel)

            var reasons: [String] = []
            let components = rel.split(separator: "/").map(String.init)
            var hasIllegal = false
            var hasControl = false
            var hasReserved = false
            var hasTrailingDot = false
            var hasTrailingSpace = false

            for comp in components {
                if comp.rangeOfCharacter(from: ntfsIllegalCharacters) != nil {
                    hasIllegal = true
                }
                if comp.unicodeScalars.contains(where: { $0.value <= 0x1F }) {
                    hasControl = true
                }
                let stem = comp.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? comp
                if ntfsReservedDeviceNames.contains(stem.trimmingCharacters(in: CharacterSet(charactersIn: " ")).uppercased()) {
                    hasReserved = true
                }
                if comp.hasSuffix(".") && comp != "." && comp != ".." {
                    hasTrailingDot = true
                }
                if comp.hasSuffix(" ") {
                    hasTrailingSpace = true
                }
            }

            if hasIllegal { reasons.append("illegal NTFS character") }
            if hasControl { reasons.append("control character") }
            if hasReserved { reasons.append("reserved NTFS name") }
            if hasTrailingDot { reasons.append("trailing dot") }
            if hasTrailingSpace { reasons.append("trailing space") }

            if !reasons.isEmpty {
                issues.append(NtfsIssue(relPath: rel, reasons: reasons))
            }
        }

        return issues.sorted { $0.relPath < $1.relPath }
    }

    static func isNomediaPath(_ relPath: String) -> Bool {
        let name = (relPath as NSString).lastPathComponent
        return name == ".nomedia"
    }

    static let defaultMaintainFolderStructure = true

    static func resolveEffectiveDestination(
        destinationPath: String,
        originPath: String,
        isSingleFile: Bool,
        maintainFolderStructure: Bool
    ) -> String {
        let cleanDest = destinationPath.hasSuffix("/") && destinationPath.count > 1
            ? String(destinationPath.dropLast())
            : destinationPath
        guard maintainFolderStructure, !isSingleFile else {
            return cleanDest
        }
        let cleanOrigin = originPath.hasSuffix("/") && originPath.count > 1
            ? String(originPath.dropLast())
            : originPath
        let folderName = (cleanOrigin as NSString).lastPathComponent
        guard !folderName.isEmpty, folderName != "/", folderName != "." else {
            return cleanDest
        }
        if cleanDest == "/" {
            return "/\(folderName)"
        }
        return "\(cleanDest)/\(folderName)"
    }

    static func validatePullPaths(origin: String, destination: String) -> String? {
        let trimmedOrigin = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDest = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let macPrefixes = ["/Users/", "/Volumes/", "/Applications/", "/Library/", "/System/", "/private/"]
        let androidPrefixes = ["/storage/", "/sdcard/", "/mnt/media_rw/"]

        if !trimmedOrigin.isEmpty {
            if macPrefixes.contains(where: { trimmedOrigin == String($0.dropLast()) || trimmedOrigin.hasPrefix($0) }) {
                return "adbpull is pull-only: Origin must be an Android path (such as /storage/emulated/0/...), not a Mac path."
            }
            if !trimmedOrigin.hasPrefix("/") {
                return "Origin must be an absolute Android path starting with / (such as /storage/emulated/0/...)."
            }
        }

        if !trimmedDest.isEmpty {
            if androidPrefixes.contains(where: { trimmedDest == String($0.dropLast()) || trimmedDest.hasPrefix($0) }) {
                return "adbpull is pull-only: Destination must be a Mac or external drive folder, not an Android path."
            }
            if !trimmedDest.hasPrefix("/") {
                return "Destination must be an absolute Mac or drive folder path starting with /."
            }
        }

        return nil
    }

    static func validatePushPaths(origin: String, destination: String) -> String? {
        let trimmedOrigin = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDest = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let macPrefixes = ["/Users/", "/Volumes/", "/Applications/", "/Library/", "/System/", "/private/"]
        let androidPrefixes = ["/storage/", "/sdcard/", "/mnt/media_rw/"]

        if !trimmedOrigin.isEmpty {
            if androidPrefixes.contains(where: { trimmedOrigin == String($0.dropLast()) || trimmedOrigin.hasPrefix($0) }) {
                return "adbpush is push-only: Origin must be a Mac or external drive file or folder, not an Android path."
            }
            if !trimmedOrigin.hasPrefix("/") {
                return "Origin must be an absolute Mac or drive path starting with /."
            }
        }

        if !trimmedDest.isEmpty {
            if macPrefixes.contains(where: { trimmedDest == String($0.dropLast()) || trimmedDest.hasPrefix($0) }) {
                return "adbpush is push-only: Destination must be an Android path (such as /storage/emulated/0/...), not a Mac path."
            }
            if !trimmedDest.hasPrefix("/") {
                return "Destination must be an absolute Android path starting with / (such as /storage/emulated/0/...)."
            }
        }

        return nil
    }

    static func parseAndroidDfAvailableBytes(_ output: String) -> Int64? {
        // Toybox `df -k <path>` outputs header + 1 data row (or wraps the filesystem name across 2 lines).
        let lines = output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard lines.count >= 2 else { return nil }

        let dataTokens = lines.dropFirst().flatMap { line in
            line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        }
        // Standard columns: Filesystem, 1K-blocks, Used, Available, Use%, Mounted-on
        guard dataTokens.count >= 4, let availKB = Int64(dataTokens[3]), availKB >= 0 else {
            return nil
        }
        let (bytes, overflow) = availKB.multipliedReportingOverflow(by: 1024)
        return overflow ? nil : bytes
    }

    static func computeOverwritePaths(localRelPaths: [String], remoteExistingPaths: [String]) -> [String] {
        // Android shared storage (sdcardfs/fuse) is case-insensitive, so fold case after NFC normalization.
        let remoteSet = Set(remoteExistingPaths.map { normalizeRelativePath($0).lowercased() })
        var hits: Set<String> = []
        for raw in localRelPaths {
            let norm = normalizeRelativePath(raw)
            if remoteSet.contains(norm.lowercased()) {
                hits.insert(norm)
            }
        }
        return hits.sorted()
    }

    static func formatPushCancelReport(written: [String], partial: String?, notStarted: [String]) -> String {
        return formatPushStateReport(prefix: "Cancelled.", written: written, partial: partial, notStarted: notStarted)
    }

    static func formatPushFailureReport(
        phase: String,
        file: String?,
        reason: String,
        written: [String],
        partial: String?,
        notStarted: [String]
    ) -> String {
        let target = file.map { " on \($0)" } ?? ""
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = trimmed.isEmpty ? "unknown error" : trimmed
        let state = formatPushStateReport(
            prefix: "Failed during \(phase)\(target): \(detail).",
            written: written,
            partial: partial,
            notStarted: notStarted
        )
        return state
    }

    private static func formatPushStateReport(prefix: String, written: [String], partial: String?, notStarted: [String]) -> String {
        let w = written.count
        let p = (partial != nil) ? 1 : 0
        let n = notStarted.count
        var parts = [prefix, "Written: \(w), partial: \(p), not started: \(n)."]
        if let partial = partial {
            parts.append("Interrupted file: \(partial).")
        }
        parts.append("Nothing was deleted on the device.")
        return parts.joined(separator: " ")
    }

    static func planPullTasks(files: [RemoteFile], directories: [String], skipNomedia: Bool) -> PullPlan {
        var dirChildrenDirs: [String: Set<String>] = ["" : []]
        var dirChildrenFiles: [String: Set<String>] = ["" : []]
        var dirsWithNomedia: Set<String> = []
        var skippedNomediaCount = 0

        func registerDir(_ dirPath: String) {
            if dirPath.isEmpty { return }
            let parts = dirPath.split(separator: "/").map(String.init)
            var parent = ""
            for part in parts {
                let current = parent.isEmpty ? part : "\(parent)/\(part)"
                dirChildrenDirs[parent, default: []].insert(current)
                if dirChildrenDirs[current] == nil {
                    dirChildrenDirs[current] = []
                }
                parent = current
            }
        }

        for dir in directories {
            registerDir(normalizeRelativePath(dir))
        }

        for file in files {
            let rel = normalizeRelativePath(file.relPath)
            let ns = rel as NSString
            let parent = ns.deletingLastPathComponent
            let cleanParent = (parent == "." || parent == "/") ? "" : parent
            if !cleanParent.isEmpty {
                registerDir(cleanParent)
            }
            if skipNomedia && isNomediaPath(rel) {
                skippedNomediaCount += 1
                if !cleanParent.isEmpty {
                    let parts = cleanParent.split(separator: "/").map(String.init)
                    var acc = ""
                    for part in parts {
                        acc = acc.isEmpty ? part : "\(acc)/\(part)"
                        dirsWithNomedia.insert(acc)
                    }
                }
                continue
            }
            dirChildrenFiles[cleanParent, default: []].insert(rel)
        }

        var tasks: [PullTask] = []
        var dirsToCreate: [String] = []

        func walk(parent: String) {
            let childFiles = (dirChildrenFiles[parent] ?? []).sorted()
            for fileRel in childFiles {
                tasks.append(PullTask(remoteRelPath: fileRel, destSubdirRelPath: parent, isDirectory: false))
            }

            let childDirs = (dirChildrenDirs[parent] ?? []).sorted()
            for dirRel in childDirs {
                if skipNomedia && dirsWithNomedia.contains(dirRel) {
                    dirsToCreate.append(dirRel)
                    walk(parent: dirRel)
                } else {
                    tasks.append(PullTask(remoteRelPath: dirRel, destSubdirRelPath: parent, isDirectory: true))
                }
            }
        }

        walk(parent: "")
        return PullPlan(tasks: tasks, dirsToCreate: dirsToCreate, skippedNomediaCount: skippedNomediaCount)
    }

    static func parseSha256Manifest(_ text: String) -> ParsedManifest {
        var hashes: [String: String] = [:]
        var malformed = 0
        var duplicates: [String] = []

        for rawLine in text.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if line.isEmpty { continue }
            var isEscaped = false
            if line.hasPrefix("\\") {
                isEscaped = true
                line.removeFirst()
            }
            guard line.count > 66 else {
                malformed += 1
                continue
            }
            let hashEnd = line.index(line.startIndex, offsetBy: 64)
            let hashPart = String(line[..<hashEnd]).lowercased()
            let sepEnd = line.index(hashEnd, offsetBy: 2)
            let sepPart = String(line[hashEnd..<sepEnd])

            guard sepPart == "  " || sepPart == " *", isHex64(hashPart) else {
                malformed += 1
                continue
            }
            let rawPath = String(line[sepEnd...])
            let unescapedPath = isEscaped ? unescapeSha256Path(rawPath) : rawPath
            let normPath = normalizeRelativePath(unescapedPath)
            if normPath.isEmpty {
                malformed += 1
                continue
            }
            if hashes[normPath] != nil {
                duplicates.append(normPath)
            }
            hashes[normPath] = hashPart
        }

        return ParsedManifest(hashes: hashes, malformedLines: malformed, duplicatePaths: duplicates)
    }

    private static func unescapeSha256Path(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count)
        var i = raw.startIndex
        while i < raw.endIndex {
            let ch = raw[i]
            if ch == "\\" {
                let next = raw.index(after: i)
                if next < raw.endIndex {
                    let esc = raw[next]
                    if esc == "\\" {
                        result.append("\\")
                        i = raw.index(after: next)
                        continue
                    } else if esc == "n" {
                        result.append("\n")
                        i = raw.index(after: next)
                        continue
                    } else if esc == "r" {
                        result.append("\r")
                        i = raw.index(after: next)
                        continue
                    }
                }
            }
            result.append(ch)
            i = raw.index(after: i)
        }
        return result
    }

    private static func isHex64(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        for scalar in value.unicodeScalars {
            let v = scalar.value
            let isDigit = (v >= 48 && v <= 57)
            let isLowerHex = (v >= 97 && v <= 102)
            if !isDigit && !isLowerHex {
                return false
            }
        }
        return true
    }

    static func compareHashManifests(
        source: ParsedManifest,
        destination: ParsedManifest,
        expectedPaths: Set<String>? = nil
    ) -> VerificationReport {
        let srcMap = source.hashes
        let dstMap = destination.hashes

        let srcKeys = Set(srcMap.keys)
        let dstKeys = Set(dstMap.keys)

        let normalizedExpected = expectedPaths.map { Set($0.map { normalizeRelativePath($0) }) }
        let requiredKeys = normalizedExpected.map { $0.union(srcKeys) } ?? srcKeys
        let missing = requiredKeys.subtracting(srcKeys.intersection(dstKeys)).sorted()
        let extra: [String]
        if let expected = normalizedExpected {
            extra = dstKeys.subtracting(expected).sorted()
        } else {
            extra = dstKeys.subtracting(srcKeys).sorted()
        }

        let common = srcKeys.intersection(dstKeys).sorted()
        var mismatched: [String] = []
        var matched = 0
        for path in common {
            if srcMap[path] == dstMap[path] {
                matched += 1
            } else {
                mismatched.append(path)
            }
        }

        let duplicates = Array(Set(source.duplicatePaths).union(destination.duplicatePaths)).sorted()

        return VerificationReport(
            totalExpected: requiredKeys.count,
            matched: matched,
            missing: missing,
            extra: extra,
            mismatched: mismatched,
            sourceMalformed: source.malformedLines,
            destMalformed: destination.malformedLines,
            duplicatePaths: duplicates
        )
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let b = Double(max(bytes, 0))
        if b < 1024 { return "\(max(bytes, 0)) B" }
        let kb = b / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        let gb = mb / 1024.0
        return String(format: "%.2f GB", gb)
    }

    static func formatSpeed(_ bytesPerSecond: Double) -> String {
        if bytesPerSecond <= 0 { return "0 MB/s" }
        let mb = bytesPerSecond / (1024.0 * 1024.0)
        if mb < 1.0 {
            let kb = bytesPerSecond / 1024.0
            if kb < 1.0 {
                return String(format: "%.0f B/s", bytesPerSecond)
            }
            return String(format: "%.0f KB/s", kb)
        }
        return String(format: "%.1f MB/s", mb)
    }

    static func formatTransferStatus(
        phase: String,
        completedFiles: Int,
        totalFiles: Int,
        completedBytes: Int64,
        totalBytes: Int64,
        speedBytesPerSec: Double?
    ) -> String {
        let top = "\(phase) \(completedFiles)/\(totalFiles) files"
        let bytes = "\(formatBytes(completedBytes)) / \(formatBytes(totalBytes))"
        if let speed = speedBytesPerSec {
            return "\(top)\n\(bytes) (\(formatSpeed(speed)))"
        }
        return "\(top)\n\(bytes)"
    }

    static func formatVerifyStatus(
        completedFiles: Int?,
        totalFiles: Int?,
        completedBytes: Int64,
        totalBytes: Int64,
        speedBytesPerSec: Double
    ) -> String {
        let top: String
        if let done = completedFiles, let total = totalFiles {
            top = "Verifying SHA-256: \(done)/\(total) files"
        } else {
            top = "Verifying SHA-256"
        }
        return "\(top)\n\(formatBytes(completedBytes)) / \(formatBytes(totalBytes)) (\(formatSpeed(speedBytesPerSec)))"
    }

    static func formatEta(seconds: Double) -> String {
        if !seconds.isFinite || seconds <= 0 || seconds >= Double(Int.max / 2) {
            return ""
        }
        let totalSecs = Int(seconds.rounded())
        if totalSecs < 60 {
            return "<1 min left"
        }
        let totalMins = (totalSecs + 30) / 60
        if totalMins < 60 {
            return "~\(totalMins) min left"
        }
        let hours = totalMins / 60
        let mins = totalMins % 60
        if mins == 0 {
            return "~\(hours) hr left"
        }
        return "~\(hours) hr \(mins) min left"
    }

    static func formatPhoneVerifyStatus(
        completedFiles: Int,
        totalFiles: Int,
        completedBytes: Int64,
        totalBytes: Int64,
        speedBytesPerSec: Double?,
        etaSeconds: Double?
    ) -> String {
        let top = "Phone SHA-256: \(completedFiles)/\(totalFiles) files"
        let bytes = "\(formatBytes(completedBytes)) / \(formatBytes(totalBytes))"
        guard let speed = speedBytesPerSec, speed > 0 else {
            return "\(top)\n\(bytes)"
        }
        let speedStr = formatSpeed(speed)
        if let eta = etaSeconds {
            let etaStr = formatEta(seconds: eta)
            if !etaStr.isEmpty {
                return "\(top)\n\(bytes) (\(speedStr), \(etaStr))"
            }
        }
        return "\(top)\n\(bytes) (\(speedStr))"
    }

    static func accessibleStatusText(_ text: String) -> String {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: ", ")
    }
}
