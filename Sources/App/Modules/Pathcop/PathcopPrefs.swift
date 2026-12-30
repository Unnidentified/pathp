import Foundation

struct PathcopPrefs: Codable, Equatable {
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

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        self.copyPath = (try? c.decode(Bool.self, forKey: .copyPath)) ?? true
        self.copyTree = (try? c.decode(Bool.self, forKey: .copyTree)) ?? false
        self.copyContents = (try? c.decode(Bool.self, forKey: .copyContents)) ?? true
        self.copyFilename = (try? c.decode(Bool.self, forKey: .copyFilename)) ?? false
        self.pathQuoteSpaces = (try? c.decode(Bool.self, forKey: .pathQuoteSpaces)) ?? true
        self.pathMultiline = (try? c.decode(Bool.self, forKey: .pathMultiline)) ?? false
        self.treeIncludeDates = (try? c.decode(Bool.self, forKey: .treeIncludeDates)) ?? false
        self.treeIncludeHidden = (try? c.decode(Bool.self, forKey: .treeIncludeHidden)) ?? false
        self.contentsMarkdownFences = (try? c.decode(Bool.self, forKey: .contentsMarkdownFences)) ?? true
        self.contentsIncludeHidden = (try? c.decode(Bool.self, forKey: .contentsIncludeHidden)) ?? false
        self.filenameKeepExtension = (try? c.decode(Bool.self, forKey: .filenameKeepExtension)) ?? false
        self.filenameMultiline = (try? c.decode(Bool.self, forKey: .filenameMultiline)) ?? false
    }
}
