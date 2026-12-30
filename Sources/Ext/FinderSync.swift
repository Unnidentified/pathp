import Cocoa
import FinderSync

@objc(pathpFinderSync)
class FinderSync: FIFinderSync {

    // Safety rails so a giant folder can't freeze Finder.
    private let maxTreeEntries = 5000
    private let maxTreeDepth = 8

    // Caps so Copy Contents can't blow up the clipboard.
    private let maxContentFiles = 200
    private let maxContentBytes = 1_000_000
    private let maxSingleFileReadBytes = 256_000

    // The FinderSync extension is sandboxed, so FileManager.homeDirectoryForCurrentUser
    // points inside ~/Library/Containers/com.gefaass.pathp.ext/Data. Resolve the real
    // user home via getpwuid so prefs.json written by the host app is read directly.
    private static func realUserHomeURL() -> URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    private func prefsFileURL() -> URL {
        let fm = FileManager.default
        let realSupport = Self.realUserHomeURL().appendingPathComponent("Library/Application Support", isDirectory: true)
        let containerSupport = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let candidates = [
            realSupport.appendingPathComponent("pathp/prefs.json"),
            containerSupport.appendingPathComponent("pathp/prefs.json"),
            realSupport.appendingPathComponent("pathcop/prefs.json"),
            realSupport.appendingPathComponent("CopyPath/prefs.json")
        ]
        for candidate in candidates where fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        return candidates[0]
    }

    private struct Prefs {
        var enabled: Bool = true
        var copyPath: Bool = true
        var copyTree: Bool = false
        var copyContents: Bool = true
        var copyFilename: Bool = false
        var pathQuoteSpaces: Bool = true
        var pathMultiline: Bool = false
        var treeIncludeDates: Bool = false
        var treeIncludeHidden: Bool = false
        var contentsMarkdownFences: Bool = true
        var contentsIncludeHidden: Bool = false
        var filenameKeepExtension: Bool = false
        var filenameMultiline: Bool = false
    }

    private var prefs: Prefs {
        let url = prefsFileURL()
        if let data = try? Data(contentsOf: url),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return Prefs(
                enabled: (obj["enabled"] as? Bool) ?? true,
                copyPath: (obj["copyPath"] as? Bool) ?? true,
                copyTree: (obj["copyTree"] as? Bool) ?? false,
                copyContents: (obj["copyContents"] as? Bool) ?? true,
                copyFilename: (obj["copyFilename"] as? Bool) ?? false,
                pathQuoteSpaces: (obj["pathQuoteSpaces"] as? Bool) ?? true,
                pathMultiline: (obj["pathMultiline"] as? Bool) ?? false,
                treeIncludeDates: (obj["treeIncludeDates"] as? Bool) ?? false,
                treeIncludeHidden: (obj["treeIncludeHidden"] as? Bool) ?? false,
                contentsMarkdownFences: (obj["contentsMarkdownFences"] as? Bool) ?? true,
                contentsIncludeHidden: (obj["contentsIncludeHidden"] as? Bool) ?? false,
                filenameKeepExtension: (obj["filenameKeepExtension"] as? Bool) ?? false,
                filenameMultiline: (obj["filenameMultiline"] as? Bool) ?? false
            )
        }
        return Prefs()
    }

    private func menuIcon(_ name: String) -> NSImage? {
        // Template icons tint to the menu highlight, which washes
        // them out. Plain white stays readable in both modes.
        // All icons are centered on one shared canvas, so a wide glyph
        // like textformat ("Aa") renders at the same width as the rest.
        guard let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        icon.isTemplate = false
        let canvas = NSSize(width: 16, height: 16)
        let out = NSImage(size: canvas)
        out.lockFocus()
        let targetH = min(icon.size.height, canvas.height)
        let scale = targetH / max(icon.size.height, 0.01)
        let iw = min(icon.size.width * scale, canvas.width)
        let ih = targetH
        let origin = NSPoint(x: (canvas.width - iw) / 2, y: (canvas.height - ih) / 2)
        icon.draw(in: NSRect(origin: origin, size: NSSize(width: iw, height: ih)),
                  from: NSRect(origin: .zero, size: icon.size),
                  operation: .sourceOver, fraction: 1.0)
        out.unlockFocus()
        out.isTemplate = false
        if let white = out.copy() as? NSImage {
            white.lockFocus()
            NSColor.white.set()
            NSRect(origin: .zero, size: canvas).fill(using: .sourceAtop)
            white.unlockFocus()
            white.isTemplate = false
            return white
        }
        return out
    }

    // Finder only asks an extension for a menu when the clicked item lives
    // under one of the registered directoryURLs. Registering "/" covers the
    // boot volume only, because mounted drives under /Volumes are separate
    // filesystem roots. However, putting a volume root directly into
    // directoryURLs makes macOS replace that drive's sidebar icon with
    // pathcop's app icon (FB16171915). So for non-root mounted volumes,
    // register their top-level non-hidden subdirectories instead of the
    // volume root itself. Scanning runs off the main thread so a stalled
    // network share cannot hang Finder's right-click menu.
    private var volumeObservers: [NSObjectProtocol] = []
    private var prefsObserver: NSObjectProtocol?
    private let volumeScanQueue = DispatchQueue(label: "com.gefaass.pathp.volume-scan", qos: .utility)
    private var lastVolumeRefresh = Date.distantPast
    private var isRefreshingVolumes = false

    override init() {
        super.init()
        if prefs.enabled {
            // Register "/" synchronously so the boot volume works immediately,
            // then scan external volume subdirectories on the background queue.
            FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
            refreshDirectoryURLs()
        } else {
            FIFinderSyncController.default().directoryURLs = []
        }

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification,
                     NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self = self else { return }
                if self.prefs.enabled {
                    self.refreshDirectoryURLs()
                } else {
                    FIFinderSyncController.default().directoryURLs = []
                }
            }
            volumeObservers.append(token)
        }
        prefsObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.gefaass.pathp.prefsChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            if self.prefs.enabled {
                self.refreshDirectoryURLs()
            } else {
                FIFinderSyncController.default().directoryURLs = []
            }
        }
    }

    deinit {
        let center = NSWorkspace.shared.notificationCenter
        for token in volumeObservers { center.removeObserver(token) }
        if let obs = prefsObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
    }

    // "/Volumes/X/" and "/Volumes/X" are the same path. Without trimming the
    // trailing slash the change check below sees a difference every time and
    // re-registers unnecessarily.
    private func normalized(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    // Boot volume plus top-level visible subdirectories of every non-root
    // mounted volume (skipping /System/Volumes/* which are internal OS mounts
    // and symlinks to avoid loops or cross-volume jumps).
    private func desiredDirectoryURLs() -> Set<String> {
        var paths: Set<String> = ["/"]
        let fm = FileManager.default
        let volumes = fm.mountedVolumeURLs(
            includingResourceValuesForKeys: nil,
            options: []) ?? []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]

        for volumeURL in volumes {
            let volPath = normalized(volumeURL.path)
            if volPath == "/" || volPath.hasPrefix("/System/Volumes/") {
                continue
            }
            let children = (try? fm.contentsOfDirectory(
                at: volumeURL,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles])) ?? []
            for child in children {
                let vals = try? child.resourceValues(forKeys: Set(keys))
                guard vals?.isDirectory == true, vals?.isSymbolicLink != true else {
                    continue
                }
                paths.insert(normalized(child.path))
            }
        }
        return paths
    }

    private func refreshDirectoryURLs() {
        guard !isRefreshingVolumes else { return }
        isRefreshingVolumes = true
        lastVolumeRefresh = Date()

        volumeScanQueue.async { [weak self] in
            guard let self = self else { return }
            let wanted = self.desiredDirectoryURLs()
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                defer { self.isRefreshingVolumes = false }
                let controller = FIFinderSyncController.default()
                // Compare by normalized path, not by URL object, so trailing
                // slash differences do not trigger redundant re-registration.
                let current = Set(controller.directoryURLs.map { self.normalized($0.path) })
                if current != wanted {
                    controller.directoryURLs = Set(wanted.map { URL(fileURLWithPath: $0) })
                }
            }
        }
    }

    // Safety net for newly created top-level folders or missed mount events.
    // Runs asynchronously on volumeScanQueue so menu(for:) never blocks.
    private func refreshDirectoryURLsIfStale() {
        guard Date().timeIntervalSince(lastVolumeRefresh) > 5 else { return }
        refreshDirectoryURLs()
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let flags = prefs
        let menu = NSMenu(title: "")
        guard flags.enabled else {
            FIFinderSyncController.default().directoryURLs = []
            return menu
        }

        // Cheap check first: a drive mounted since the last refresh must show
        // up in this menu, not the next one.
        refreshDirectoryURLsIfStale()

        switch menuKind {
        case .contextualMenuForItems,
             .contextualMenuForContainer,
             .contextualMenuForSidebar:
            if flags.copyPath {
                let item = NSMenuItem(title: "Copy Path", action: #selector(copyPathClicked(_:)), keyEquivalent: "")
                item.image = menuIcon("doc.on.doc")
                menu.addItem(item)
            }
            if flags.copyTree {
                let item = NSMenuItem(title: "Copy Tree", action: #selector(copyTreeClicked(_:)), keyEquivalent: "")
                item.image = menuIcon("arrow.triangle.branch")
                menu.addItem(item)
            }
            if flags.copyContents {
                let item = NSMenuItem(title: "Copy Contents", action: #selector(copyContentsClicked(_:)), keyEquivalent: "")
                item.image = menuIcon("doc.plaintext")
                menu.addItem(item)
            }
            if flags.copyFilename {
                let item = NSMenuItem(title: "Copy Filename", action: #selector(copyFilenameClicked(_:)), keyEquivalent: "")
                item.image = menuIcon("textformat")
                menu.addItem(item)
            }
        default:
            break
        }
        return menu
    }

    // MARK: - Targets

    private func targetURLs() -> [URL] {
        let controller = FIFinderSyncController.default()
        // 1. Right-click on file(s): selected items win.
        // 2. Right-click on empty folder background / Desktop: targetedURL is the folder itself.
        if let selected = controller.selectedItemURLs(), !selected.isEmpty {
            return selected
        }
        if let target = controller.targetedURL() {
            return [target]
        }
        return []
    }

    private func copyToClipboard(_ string: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(string, forType: .string)
    }

    private func isDir(_ url: URL) -> Bool {
        var flag: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &flag)
        return flag.boolValue
    }

    // MARK: - Copy Path

    @IBAction func copyPathClicked(_ sender: AnyObject?) {
        let urls = targetURLs()
        guard !urls.isEmpty else { return }
        let flags = prefs

        let separator = flags.pathMultiline ? "\n" : " "
        let paths = urls.map { flags.pathQuoteSpaces ? quoteIfNeeded($0.path) : $0.path }.joined(separator: separator)
        copyToClipboard(paths)
    }

    private static let shellSafeCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+:@,"
    )

    private func quoteIfNeeded(_ path: String) -> String {
        if path.isEmpty || path.unicodeScalars.contains(where: { !Self.shellSafeCharacters.contains($0) }) {
            return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        return path
    }

    // MARK: - Copy Filename

    @IBAction func copyFilenameClicked(_ sender: AnyObject?) {
        let urls = targetURLs()
        guard !urls.isEmpty else { return }
        let flags = prefs
        let names = urls.map { displayName(for: $0, keepExtension: flags.filenameKeepExtension) }
        copyToClipboard(names.joined(separator: flags.filenameMultiline ? "\n" : " "))
    }

    private func displayName(for url: URL, keepExtension: Bool) -> String {
        let full = url.lastPathComponent
        guard !keepExtension else { return full }
        guard !url.pathExtension.isEmpty else { return full }
        let stem = url.deletingPathExtension().lastPathComponent
        return stem.isEmpty ? full : stem
    }

    // MARK: - Copy Contents (adaptive: one file raw, many files as a content tree)

    @IBAction func copyContentsClicked(_ sender: AnyObject?) {
        let urls = targetURLs()
        guard !urls.isEmpty else { return }
        let flags = prefs

        let collected = collectTextFiles(from: urls, includeHidden: flags.contentsIncludeHidden)
        guard !collected.files.isEmpty else {
            copyToClipboard("(no readable text files found)")
            return
        }

        // One file: its raw contents, nothing added.
        if collected.files.count == 1 && urls.count == 1 && !isDir(urls[0]) {
            copyToClipboard(readText(at: collected.files[0]) ?? "")
            return
        }

        // Folders or several files: contents laid out as a tree, spacing kept.
        copyToClipboard(contentsTree(
            for: collected.files,
            hitFileLimit: collected.hitFileLimit,
            markdownFences: flags.contentsMarkdownFences
        ))
    }

    // Extension -> markdown fence language.
    private func fenceLanguage(for url: URL) -> String {
        if url.lastPathComponent == "Dockerfile" { return "dockerfile" }
        if url.lastPathComponent == "Makefile" { return "make" }
        switch url.pathExtension.lowercased() {
        case "swift": return "swift"
        case "m", "mm": return "objectivec"
        case "c", "h": return "c"
        case "cpp", "hpp", "cc", "cxx": return "cpp"
        case "cs": return "csharp"
        case "py": return "python"
        case "rb": return "ruby"
        case "js", "mjs", "cjs": return "javascript"
        case "ts": return "typescript"
        case "tsx", "jsx": return "tsx"
        case "vue", "svelte": return "html"
        case "java", "kt", "kts", "scala": return "java"
        case "go": return "go"
        case "rs": return "rust"
        case "php": return "php"
        case "lua", "pl", "pm", "r": return "lua"
        case "sh", "bash", "zsh", "fish": return "bash"
        case "ps1": return "powershell"
        case "bat", "cmd": return "bat"
        case "json", "jsonc": return "json"
        case "yml", "yaml": return "yaml"
        case "toml", "ini", "cfg", "conf", "env": return "toml"
        case "xml", "plist", "xib", "storyboard": return "xml"
        case "html", "htm": return "html"
        case "css", "scss", "less": return "css"
        case "sql": return "sql"
        case "graphql", "gql": return "graphql"
        case "md", "markdown": return "markdown"
        case "tex": return "latex"
        case "txt", "text", "log", "csv": return "text"
        default: return ""
        }
    }

    private func collectTextFiles(from urls: [URL], includeHidden: Bool) -> (files: [URL], hitFileLimit: Bool) {
        var out: [URL] = []
        var seen = Set<String>()
        var hitFileLimit = false
        func add(_ url: URL) {
            let key = url.standardizedFileURL.path
            guard !seen.contains(key) else { return }
            seen.insert(key)
            var flag: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &flag),
                  !flag.boolValue,
                  isTextFile(url) else { return }
            if out.count >= maxContentFiles {
                hitFileLimit = true
                return
            }
            out.append(url)
        }
        let enumOptions: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        for url in urls {
            var flag: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) else { continue }
            if flag.boolValue {
                let walker = FileManager.default.enumerator(
                    at: url, includingPropertiesForKeys: [.isDirectoryKey],
                    options: enumOptions)
                while let item = walker?.nextObject() as? URL {
                    let name = item.lastPathComponent
                    if includeHidden && (name == ".git" || name == ".DS_Store") {
                        if name == ".git" && isDir(item) {
                            walker?.skipDescendants()
                        }
                        continue
                    }
                    add(item)
                    if hitFileLimit { break }
                }
            } else {
                add(url)
            }
            if hitFileLimit { break }
        }
        let sorted = out.sorted { $0.path.localizedCaseInsensitiveCompare($1.path) == .orderedAscending }
        return (sorted, hitFileLimit)
    }

    private func isTextFile(_ url: URL) -> Bool {
        // Skip obvious binaries by extension first.
        let bin: Set<String> = ["png","jpg","jpeg","gif","webp","bmp","ico","icns",
            "pdf","zip","gz","bz2","xz","7z","tar","rar","dmg","pkg","app",
            "o","a","so","dylib","class","pyc","mp3","mp4","mov","m4a","wav",
            "sqlite","db","ttf","otf","woff","woff2"]
        if bin.contains(url.pathExtension.lowercased()) { return false }
        // Then sniff the first bytes for NUL.
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        let sample = (try? fh.read(upToCount: 8192)) ?? Data()
        if sample.isEmpty { return true }
        return !sample.contains(0)
    }

    private func readText(at url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        let raw: Data
        do {
            raw = try fh.read(upToCount: maxSingleFileReadBytes + 1) ?? Data()
        } catch {
            return nil
        }
        let truncatedByBytes = raw.count > maxSingleFileReadBytes
        let data = truncatedByBytes ? raw.prefix(maxSingleFileReadBytes) : raw
        let text: String?
        if let s = String(data: data, encoding: .utf8) {
            text = s
        } else if truncatedByBytes, let s = String(data: trimTrailingIncompleteUTF8(data), encoding: .utf8) {
            text = s
        } else if let s = String(data: truncatedByBytes ? data.prefix(data.count & ~1) : data, encoding: .utf16) {
            text = s
        } else {
            text = String(data: data, encoding: .macOSRoman)
        }
        guard let body = text else { return nil }
        return truncatedByBytes ? body + "\n… (file truncated)" : body
    }

    private func trimTrailingIncompleteUTF8(_ data: Data) -> Data {
        var slice = data
        while let last = slice.last, (last & 0xC0) == 0x80 {
            slice = slice.dropLast()
        }
        if let last = slice.last, (last & 0xC0) == 0xC0 {
            slice = slice.dropLast()
        }
        return slice
    }

    private func contentsTree(for files: [URL], hitFileLimit: Bool, markdownFences: Bool) -> String {
        let base = commonBase(of: files)
        var parts: [String] = []
        var total = 0
        var truncated = false
        for (i, file) in files.enumerated() {
            let rel = relativePath(of: file, to: base)
            let lang = fenceLanguage(for: file)
            let body = readText(at: file) ?? "(unreadable)"
            // Keep original spacing, cap runaway files.
            let clipped = clip(body, limit: 50_000)
            if markdownFences {
                parts.append("## \(rel)\n```\(lang)\n\(clipped)\n```")
            } else {
                parts.append("=== \(rel) ===\n\(clipped)")
            }
            total += clipped.utf8.count
            let hasMoreFiles = (i + 1 < files.count)
            if total >= maxContentBytes && hasMoreFiles {
                truncated = true
                parts.append("\n… (truncated, too much content)")
                break
            }
        }
        if !truncated && hitFileLimit {
            parts.append("\n… (truncated, too much content)")
        }
        parts.append("")
        parts.append("\(files.count) file\(files.count == 1 ? "" : "s")")
        return parts.joined(separator: "\n\n")
    }

    private func commonBase(of files: [URL]) -> URL {
        guard let first = files.first else { return URL(fileURLWithPath: "/") }
        var base = first.deletingLastPathComponent()
        for f in files.dropFirst() {
            while !f.path.hasPrefix(base.path + "/") && base.path != "/" {
                base = base.deletingLastPathComponent()
            }
        }
        return base
    }

    private func relativePath(of file: URL, to base: URL) -> String {
        let p = file.path
        let b = base.path
        if p.hasPrefix(b + "/") { return String(p.dropFirst(b.count + 1)) }
        return file.lastPathComponent
    }

    private func clip(_ s: String, limit: Int) -> String {
        guard s.count > limit else { return s }
        return String(s.prefix(limit)) + "\n… (file truncated)"
    }

    // MARK: - Copy Tree (ls -R, but neat)

    @IBAction func copyTreeClicked(_ sender: AnyObject?) {
        let urls = targetURLs()
        guard !urls.isEmpty else { return }
        let flags = prefs

        var sections: [String] = []
        for url in urls {
            var isDirFlag: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirFlag)
            if exists && isDirFlag.boolValue {
                sections.append(tree(for: url, includeDates: flags.treeIncludeDates, includeHidden: flags.treeIncludeHidden))
            } else {
                let suffix = flags.treeIncludeDates ? fileDateSuffix(url) : ""
                sections.append(url.lastPathComponent + suffix)
            }
        }
        copyToClipboard(sections.joined(separator: "\n\n"))
    }

    private func fileDateSuffix(_ url: URL) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "d MMM yyyy HH:mm"
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return "" }
        var bits: [String] = []
        if let m = attrs[.modificationDate] as? Date { bits.append("mod " + fmt.string(from: m)) }
        if let c = attrs[.creationDate] as? Date { bits.append("created " + fmt.string(from: c)) }
        return bits.isEmpty ? "" : "  (" + bits.joined(separator: ", ") + ")"
    }

    private func treeChildren(of url: URL, includeHidden: Bool) -> [URL] {
        let opts: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        let got = ((try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey],
            options: opts)) ?? []).filter { item in
            if !includeHidden { return true }
            let name = item.lastPathComponent
            return name != ".DS_Store" && name != ".git"
        }
        // Directories first, then files, alphabetical.
        return got.sorted {
            let d0 = isDir($0), d1 = isDir($1)
            if d0 != d1 { return d0 && !d1 }
            return $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
        }
    }

    private func tree(for root: URL, includeDates: Bool, includeHidden: Bool) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "d MMM yyyy HH:mm"

        func dates(of url: URL) -> String {
            guard includeDates else { return "" }
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return "" }
            var bits: [String] = []
            if let m = attrs[.modificationDate] as? Date { bits.append("mod " + fmt.string(from: m)) }
            if let c = attrs[.creationDate] as? Date { bits.append("created " + fmt.string(from: c)) }
            return bits.isEmpty ? "" : "  (" + bits.joined(separator: ", ") + ")"
        }

        var lines: [String] = [root.path + dates(of: root)]
        var count = 0
        var truncated = false

        func walk(_ url: URL, prefix: String, depth: Int) {
            if truncated { return }
            if depth > maxTreeDepth {
                lines.append(prefix + "└── … (deeper levels skipped)")
                truncated = true
                return
            }
            let kids = treeChildren(of: url, includeHidden: includeHidden)
            for (i, child) in kids.enumerated() {
                if count >= maxTreeEntries {
                    lines.append(prefix + "└── … (truncated, too many entries)")
                    truncated = true
                    return
                }
                count += 1
                let last = i == kids.count - 1
                let branch = last ? "└── " : "├── "
                let name = child.lastPathComponent + (isDir(child) ? "/" : "") + dates(of: child)
                lines.append(prefix + branch + name)
                if isDir(child) {
                    walk(child, prefix: prefix + (last ? "    " : "│   "), depth: depth + 1)
                }
            }
        }

        walk(root, prefix: "", depth: 1)

        if count == 0 {
            lines.append("(empty)")
        } else {
            lines.append("")
            let note = truncated ? " (truncated)" : ""
            lines.append("\(count) item\(count == 1 ? "" : "s")\(note)")
        }
        return lines.joined(separator: "\n")
    }
}
