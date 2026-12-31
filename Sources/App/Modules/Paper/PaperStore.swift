import Darwin
import Foundation

struct PaperSettings: Codable, Equatable {
    var hideFromScreenCapture: Bool = false

    init(hideFromScreenCapture: Bool = false) {
        self.hideFromScreenCapture = hideFromScreenCapture
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.hideFromScreenCapture = (try? c.decode(Bool.self, forKey: .hideFromScreenCapture)) ?? false
    }
}

struct PaperSnapshot: Codable, Equatable {
    var version: Int = 1
    var content: String = ""
    var settings: PaperSettings = PaperSettings()

    init(version: Int = 1, content: String = "", settings: PaperSettings = PaperSettings()) {
        self.version = version
        self.content = content
        self.settings = settings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        self.content = (try? c.decode(String.self, forKey: .content)) ?? ""
        self.settings = (try? c.decode(PaperSettings.self, forKey: .settings)) ?? PaperSettings()
    }
}

final class PaperStore {
    let fileURL: URL
    let legacyFileURL: URL?
    private(set) var content: String = ""
    private(set) var settings: PaperSettings = PaperSettings()

    private static let legacyPapersDefaultsMigratedKey = "paper.legacyPapersDefaultsMigrated.v1"

    static func defaultFileURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/pathp/paper.json", isDirectory: false)
    }

    static func migrateLegacyPapersUserDefaults(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: legacyPapersDefaultsMigratedKey) else { return }

        let keyPairs = [
            ("module.papers.enabled", "module.paper.enabled"),
            ("module.papers.pinned", "module.paper.pinned"),
            ("module.papers.hiddenInMenu", "module.paper.hiddenInMenu")
        ]
        for (oldKey, newKey) in keyPairs {
            if let oldVal = defaults.object(forKey: oldKey) {
                if defaults.object(forKey: newKey) == nil {
                    defaults.set(oldVal, forKey: newKey)
                }
                defaults.removeObject(forKey: oldKey)
            }
        }

        if let order = defaults.stringArray(forKey: "menu.primaryModuleOrder"),
           order.contains("papers") {
            let mapped = order.map { $0 == "papers" ? "paper" : $0 }
            defaults.set(mapped, forKey: "menu.primaryModuleOrder")
        }

        if let data = defaults.data(forKey: "menubarIcons.config"),
           var obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            var changed = false
            if let order = obj["order"] as? [String], order.contains("papers") {
                obj["order"] = order.map { $0 == "papers" ? "paper" : $0 }
                changed = true
            }
            if var entries = obj["entries"] as? [String: Any], let oldEntry = entries["papers"] {
                if entries["paper"] == nil {
                    entries["paper"] = oldEntry
                }
                entries.removeValue(forKey: "papers")
                obj["entries"] = entries
                changed = true
            }
            if changed, let updated = try? JSONSerialization.data(withJSONObject: obj) {
                defaults.set(updated, forKey: "menubarIcons.config")
            }
        }

        defaults.set(true, forKey: legacyPapersDefaultsMigratedKey)
    }

    init(fileURL: URL = PaperStore.defaultFileURL(), legacyFileURL: URL? = nil) {
        self.fileURL = fileURL
        if let legacyFileURL = legacyFileURL {
            self.legacyFileURL = legacyFileURL
        } else if fileURL.lastPathComponent == "paper.json" {
            self.legacyFileURL = fileURL.deletingLastPathComponent().appendingPathComponent("papers.json", isDirectory: false)
        } else {
            self.legacyFileURL = nil
        }
    }

    func migrateLegacyPapersFileIfNeeded() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: fileURL.path),
              let oldURL = legacyFileURL,
              fm.fileExists(atPath: oldURL.path),
              let oldData = try? Data(contentsOf: oldURL),
              (try? JSONDecoder().decode(PaperSnapshot.self, from: oldData)) != nil else {
            return
        }
        let dir = fileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try fm.moveItem(at: oldURL, to: fileURL)
        } catch {
            do {
                try fm.copyItem(at: oldURL, to: fileURL)
                try? fm.removeItem(at: oldURL)
            } catch {
                return
            }
        }
        _ = chmod(fileURL.path, 0o600)
    }

    func load() {
        migrateLegacyPapersFileIfNeeded()
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(PaperSnapshot.self, from: data) else {
            return
        }
        self.content = decoded.content
        self.settings = decoded.settings
    }

    func setContent(_ newContent: String, saveImmediately: Bool = true) {
        if content == newContent { return }
        content = newContent
        if saveImmediately {
            save()
        }
    }

    func setHideFromScreenCapture(_ hidden: Bool) {
        if settings.hideFromScreenCapture == hidden { return }
        settings.hideFromScreenCapture = hidden
        save()
    }

    func save() {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let snapshot = PaperSnapshot(version: 1, content: content, settings: settings)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }

        let tmpURL = dir.appendingPathComponent(".\(fileURL.lastPathComponent).tmp.\(UUID().uuidString)")
        let created = fm.createFile(
            atPath: tmpURL.path,
            contents: data,
            attributes: [.posixPermissions: NSNumber(value: 0o600)]
        )
        guard created else { return }
        _ = chmod(tmpURL.path, 0o600)
        if rename(tmpURL.path, fileURL.path) != 0 {
            try? fm.removeItem(at: fileURL)
            if rename(tmpURL.path, fileURL.path) != 0 {
                try? fm.removeItem(at: tmpURL)
                return
            }
        }
        _ = chmod(fileURL.path, 0o600)
    }
}

// Pure Foundation Markdown analyzer for real-time inline styling without mutating
// the user's underlying Markdown text.
enum PaperMarkdownKind: Equatable {
    case heading(level: Int)
    case codeBlockLine(isFence: Bool)
    case blockquote
    case unorderedList
    case orderedList
    case taskList(checked: Bool)
    case horizontalRule
    case inlineCode
    case bold
    case italic
    case boldItalic
    case strikethrough
    case link(url: String)
    case syntaxMarker
}

struct PaperMarkdownToken: Equatable {
    let kind: PaperMarkdownKind
    let range: NSRange
}

enum PaperMarkdownParser {
    private static let headingRegex = try! NSRegularExpression(pattern: "^(#{1,6})([ \\t]+)(.*)$")
    private static let fenceRegex = try! NSRegularExpression(pattern: "^[ \\t]*```")
    private static let blockquoteRegex = try! NSRegularExpression(pattern: "^([ \\t]*>[ \\t]?)(.*)$")
    private static let taskListRegex = try! NSRegularExpression(pattern: "^([ \\t]*[-*+] \\[( |x|X)\\][ \\t]+)(.*)$")
    private static let unorderedListRegex = try! NSRegularExpression(pattern: "^([ \\t]*[-*+][ \\t]+)(.*)$")
    private static let orderedListRegex = try! NSRegularExpression(pattern: "^([ \\t]*[0-9]+\\.[ \\t]+)(.*)$")
    private static let hrRegex = try! NSRegularExpression(pattern: "^[ \\t]*([-*_])(?:[ \\t]*\\1){2,}[ \\t]*$")

    private static let inlineCodeRegex = try! NSRegularExpression(pattern: "(`+)([^`\\n]+?)\\1")
    private static let mdLinkRegex = try! NSRegularExpression(pattern: "\\[([^\\]\\n]+)\\]\\(([^\\)\\s\\n]+)\\)")
    private static let autoLinkRegex = try! NSRegularExpression(pattern: "https?://[^\\s<>\\)\\]]+")
    private static let boldItalicRegex = try! NSRegularExpression(pattern: "(\\*\\*\\*|___)(?=\\S)(.+?)(?<=\\S)\\1")
    private static let boldRegex = try! NSRegularExpression(pattern: "(\\*\\*|__)(?=\\S)(.+?)(?<=\\S)\\1")
    private static let italicStarRegex = try! NSRegularExpression(pattern: "(?<!\\*)\\*(?!\\*)(?=\\S)([^\\*\\n]+?)(?<=\\S)(?<!\\*)\\*(?!\\*)")
    private static let italicUnderscoreRegex = try! NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}_])_(?!_)(?=\\S)([^_\\n]+?)(?<=\\S)(?<!_)_(?![\\p{L}\\p{N}_])")
    private static let strikeRegex = try! NSRegularExpression(pattern: "(~~)(?=\\S)([^\\n]+?)(?<=\\S)\\1")

    static func parse(_ text: String) -> [PaperMarkdownToken] {
        let ns = text as NSString
        let totalLen = ns.length
        guard totalLen > 0 else { return [] }

        var tokens: [PaperMarkdownToken] = []
        var inCodeBlock = false
        var lineStart = 0

        while lineStart < totalLen {
            let lineRange = ns.lineRange(for: NSRange(location: lineStart, length: 0))
            var contentLen = lineRange.length
            while contentLen > 0 {
                let ch = ns.character(at: lineRange.location + contentLen - 1)
                if ch == 10 || ch == 13 {
                    contentLen -= 1
                } else {
                    break
                }
            }
            let trimLineRange = NSRange(location: lineRange.location, length: contentLen)

            if fenceRegex.firstMatch(in: text, options: [], range: trimLineRange) != nil {
                tokens.append(PaperMarkdownToken(kind: .codeBlockLine(isFence: true), range: trimLineRange))
                tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: trimLineRange))
                inCodeBlock.toggle()
            } else if inCodeBlock {
                tokens.append(PaperMarkdownToken(kind: .codeBlockLine(isFence: false), range: trimLineRange))
            } else if trimLineRange.length > 0 {
                parseNormalLine(text: text, lineRange: trimLineRange, tokens: &tokens)
            }

            lineStart = NSMaxRange(lineRange)
        }

        return tokens
    }

    private static func parseNormalLine(text: String, lineRange: NSRange, tokens: inout [PaperMarkdownToken]) {
        var inlineSearchRange = lineRange

        if let m = headingRegex.firstMatch(in: text, options: [], range: lineRange) {
            let hashes = m.range(at: 1)
            let space = m.range(at: 2)
            let level = min(6, max(1, hashes.length))
            let syntax = NSRange(location: hashes.location, length: hashes.length + space.length)
            tokens.append(PaperMarkdownToken(kind: .heading(level: level), range: lineRange))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: syntax))
            inlineSearchRange = m.range(at: 3)
        } else if hrRegex.firstMatch(in: text, options: [], range: lineRange) != nil {
            tokens.append(PaperMarkdownToken(kind: .horizontalRule, range: lineRange))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: lineRange))
            return
        } else if let m = blockquoteRegex.firstMatch(in: text, options: [], range: lineRange) {
            let marker = m.range(at: 1)
            tokens.append(PaperMarkdownToken(kind: .blockquote, range: lineRange))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: marker))
            inlineSearchRange = m.range(at: 2)
        } else if let m = taskListRegex.firstMatch(in: text, options: [], range: lineRange) {
            let marker = m.range(at: 1)
            let stateStr = (text as NSString).substring(with: m.range(at: 2)).lowercased()
            tokens.append(PaperMarkdownToken(kind: .taskList(checked: stateStr == "x"), range: lineRange))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: marker))
            inlineSearchRange = m.range(at: 3)
        } else if let m = unorderedListRegex.firstMatch(in: text, options: [], range: lineRange) {
            let marker = m.range(at: 1)
            tokens.append(PaperMarkdownToken(kind: .unorderedList, range: lineRange))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: marker))
            inlineSearchRange = m.range(at: 2)
        } else if let m = orderedListRegex.firstMatch(in: text, options: [], range: lineRange) {
            let marker = m.range(at: 1)
            tokens.append(PaperMarkdownToken(kind: .orderedList, range: lineRange))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: marker))
            inlineSearchRange = m.range(at: 2)
        }

        guard inlineSearchRange.length > 0 else { return }

        var protectedRanges: [NSRange] = []

        func overlapsProtected(_ r: NSRange) -> Bool {
            for p in protectedRanges where NSIntersectionRange(p, r).length > 0 {
                return true
            }
            return false
        }

        // 1. Inline code first (protects inner symbols from bold/italic parsing).
        for m in inlineCodeRegex.matches(in: text, options: [], range: inlineSearchRange) {
            let full = m.range
            let fence = m.range(at: 1)
            let body = m.range(at: 2)
            tokens.append(PaperMarkdownToken(kind: .inlineCode, range: body))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: fence))
            let closeRange = NSRange(location: NSMaxRange(body), length: fence.length)
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: closeRange))
            protectedRanges.append(full)
        }

        // 2. Markdown links [label](url).
        let ns = text as NSString
        for m in mdLinkRegex.matches(in: text, options: [], range: inlineSearchRange) {
            let full = m.range
            guard !overlapsProtected(full) else { continue }
            let label = m.range(at: 1)
            let urlRange = m.range(at: 2)
            let url = ns.substring(with: urlRange)
            let openBracket = NSRange(location: full.location, length: 1)
            let closeTail = NSRange(location: NSMaxRange(label), length: NSMaxRange(full) - NSMaxRange(label))
            tokens.append(PaperMarkdownToken(kind: .link(url: url), range: label))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: openBracket))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: closeTail))
            protectedRanges.append(full)
        }

        // 3. Bare URLs.
        for m in autoLinkRegex.matches(in: text, options: [], range: inlineSearchRange) {
            let full = m.range
            guard !overlapsProtected(full) else { continue }
            let url = ns.substring(with: full)
            tokens.append(PaperMarkdownToken(kind: .link(url: url), range: full))
            protectedRanges.append(full)
        }

        // 4. Bold+Italic, Bold, Italic, Strikethrough.
        var styledSpans: [NSRange] = []
        func overlapsBoldOrCode(_ r: NSRange) -> Bool {
            if overlapsProtected(r) { return true }
            for s in styledSpans where NSIntersectionRange(s, r).length > 0 {
                return true
            }
            return false
        }

        for m in boldItalicRegex.matches(in: text, options: [], range: inlineSearchRange) {
            let full = m.range
            guard !overlapsBoldOrCode(full) else { continue }
            let delim = m.range(at: 1)
            let body = m.range(at: 2)
            tokens.append(PaperMarkdownToken(kind: .boldItalic, range: body))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: delim))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: NSRange(location: NSMaxRange(body), length: delim.length)))
            styledSpans.append(full)
        }

        for m in boldRegex.matches(in: text, options: [], range: inlineSearchRange) {
            let full = m.range
            guard !overlapsBoldOrCode(full) else { continue }
            let delim = m.range(at: 1)
            let body = m.range(at: 2)
            tokens.append(PaperMarkdownToken(kind: .bold, range: body))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: delim))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: NSRange(location: NSMaxRange(body), length: delim.length)))
            styledSpans.append(full)
        }

        for m in italicStarRegex.matches(in: text, options: [], range: inlineSearchRange) {
            let full = m.range
            guard !overlapsBoldOrCode(full) else { continue }
            let body = m.range(at: 1)
            tokens.append(PaperMarkdownToken(kind: .italic, range: body))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: NSRange(location: full.location, length: 1)))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: NSRange(location: NSMaxRange(full) - 1, length: 1)))
        }

        for m in italicUnderscoreRegex.matches(in: text, options: [], range: inlineSearchRange) {
            let full = m.range
            guard !overlapsBoldOrCode(full) else { continue }
            let body = m.range(at: 1)
            tokens.append(PaperMarkdownToken(kind: .italic, range: body))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: NSRange(location: full.location, length: 1)))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: NSRange(location: NSMaxRange(full) - 1, length: 1)))
        }

        for m in strikeRegex.matches(in: text, options: [], range: inlineSearchRange) {
            let full = m.range
            guard !overlapsProtected(full) else { continue }
            let delim = m.range(at: 1)
            let body = m.range(at: 2)
            tokens.append(PaperMarkdownToken(kind: .strikethrough, range: body))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: delim))
            tokens.append(PaperMarkdownToken(kind: .syntaxMarker, range: NSRange(location: NSMaxRange(body), length: delim.length)))
        }
    }
}
