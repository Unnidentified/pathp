import Cocoa
import UniformTypeIdentifiers

private final class RemoteNode {
    let name: String
    let fullPath: String
    let isDirectory: Bool
    let sizeBytes: Int64
    let isPlaceholder: Bool
    var children: [RemoteNode]?
    var isLoading = false

    init(name: String, fullPath: String, isDirectory: Bool, sizeBytes: Int64, isPlaceholder: Bool = false) {
        self.name = name
        self.fullPath = fullPath
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.isPlaceholder = isPlaceholder
    }

    static func placeholder(_ text: String) -> RemoteNode {
        return RemoteNode(name: text, fullPath: "", isDirectory: false, sizeBytes: 0, isPlaceholder: true)
    }
}

private final class BrowserPanel: NSPanel {
    var onToggleHidden: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == [.command, .shift], event.charactersIgnoringModifiers == "." {
            onToggleHidden?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class RemoteNameCellView: NSTableCellView {
    let iconView = NSImageView()
    let nameLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 12)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(iconView)
        addSubview(nameLabel)
        self.imageView = iconView
        self.textField = nameLabel

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class RemoteSizeCellView: NSTableCellView {
    let sizeLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.alignment = .right
        sizeLabel.lineBreakMode = .byClipping

        addSubview(sizeLabel)
        self.textField = sizeLabel

        NSLayoutConstraint.activate([
            sizeLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            sizeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            sizeLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            sizeLabel.textColor = (backgroundStyle == .emphasized) ? .selectedControlTextColor : .secondaryLabelColor
        }
    }
}

// Finder-style list sheet for browsing folders and files on the connected Android device.
final class RemoteBrowserSheet: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let panel: NSPanel
    private let adbPath: String
    private let serial: String
    private var currentPath: String
    private var rootNodes: [RemoteNode] = []
    private var showHidden = false
    private var loadGeneration = 0
    private var iconCache: [String: NSImage] = [:]

    private let pathLabel: NSTextField
    private let statusLabel: NSTextField
    private let outlineView: NSOutlineView
    private let upButton: NSButton
    private let refreshButton: NSButton
    private let selectButton: NSButton
    private let onSelect: (String) -> Void
    private let directoriesOnly: Bool
    private var deviceUnavailable = false

    init(
        adbPath: String,
        serial: String,
        initialPath: String,
        title: String = "Select Android folder or file",
        directoriesOnly: Bool = false,
        onSelect: @escaping (String) -> Void
    ) {
        self.adbPath = adbPath
        self.serial = serial
        self.currentPath = initialPath.isEmpty ? "/storage/emulated/0" : initialPath
        self.directoriesOnly = directoriesOnly
        self.onSelect = onSelect

        let p = BrowserPanel(
            contentRect: NSRect(x: 0, y: 0, width: 390, height: 380),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        p.title = title
        p.appearance = NSAppearance(named: .darkAqua)
        p.minSize = NSSize(width: 340, height: 300)
        self.panel = p

        let content = p.contentView!

        let up = NSButton(title: "Up", target: nil, action: nil)
        up.translatesAutoresizingMaskIntoConstraints = false
        up.bezelStyle = .rounded
        up.controlSize = .small
        content.addSubview(up)
        self.upButton = up

        let pathLbl = NSTextField(labelWithString: self.currentPath)
        pathLbl.translatesAutoresizingMaskIntoConstraints = false
        pathLbl.font = .systemFont(ofSize: 11)
        pathLbl.textColor = .secondaryLabelColor
        pathLbl.lineBreakMode = .byTruncatingHead
        pathLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        content.addSubview(pathLbl)
        self.pathLabel = pathLbl

        let refresh = NSButton(title: "Refresh", target: nil, action: nil)
        refresh.translatesAutoresizingMaskIntoConstraints = false
        refresh.bezelStyle = .rounded
        refresh.controlSize = .small
        content.addSubview(refresh)
        self.refreshButton = refresh

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .controlBackgroundColor

        let ov = NSOutlineView()
        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.width = 250
        nameCol.minWidth = 140
        nameCol.resizingMask = .autoresizingMask
        ov.addTableColumn(nameCol)

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        sizeCol.width = 76
        sizeCol.minWidth = 76
        sizeCol.maxWidth = 76
        sizeCol.resizingMask = []
        ov.addTableColumn(sizeCol)

        ov.outlineTableColumn = nameCol
        ov.headerView = nil
        ov.style = .plain
        ov.rowHeight = 24
        ov.intercellSpacing = NSSize(width: 4, height: 0)
        ov.indentationPerLevel = 16
        ov.indentationMarkerFollowsCell = true
        ov.usesAlternatingRowBackgroundColors = true
        ov.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        scroll.documentView = ov
        content.addSubview(scroll)
        self.outlineView = ov

        let st = NSTextField(labelWithString: "Expand folders with triangles, double-click to open.")
        st.translatesAutoresizingMaskIntoConstraints = false
        st.font = .systemFont(ofSize: 11)
        st.textColor = .secondaryLabelColor
        st.lineBreakMode = .byTruncatingTail
        content.addSubview(st)
        self.statusLabel = st

        let cancelBtn = NSButton(title: "Cancel", target: nil, action: nil)
        cancelBtn.translatesAutoresizingMaskIntoConstraints = false
        cancelBtn.bezelStyle = .rounded
        cancelBtn.keyEquivalent = "\u{1b}"
        content.addSubview(cancelBtn)

        let selBtn = NSButton(title: "Select", target: nil, action: nil)
        selBtn.translatesAutoresizingMaskIntoConstraints = false
        selBtn.bezelStyle = .rounded
        selBtn.keyEquivalent = "\r"
        content.addSubview(selBtn)
        self.selectButton = selBtn

        NSLayoutConstraint.activate([
            up.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            up.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            up.widthAnchor.constraint(equalToConstant: 48),

            refresh.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            refresh.centerYAnchor.constraint(equalTo: up.centerYAnchor),
            refresh.widthAnchor.constraint(equalToConstant: 64),

            pathLbl.leadingAnchor.constraint(equalTo: up.trailingAnchor, constant: 10),
            pathLbl.trailingAnchor.constraint(equalTo: refresh.leadingAnchor, constant: -10),
            pathLbl.centerYAnchor.constraint(equalTo: up.centerYAnchor),

            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: up.bottomAnchor, constant: 10),
            scroll.bottomAnchor.constraint(equalTo: st.topAnchor, constant: -8),

            st.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            st.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            st.bottomAnchor.constraint(equalTo: selBtn.topAnchor, constant: -10),

            selBtn.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            selBtn.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            selBtn.widthAnchor.constraint(equalToConstant: 82),

            cancelBtn.trailingAnchor.constraint(equalTo: selBtn.leadingAnchor, constant: -8),
            cancelBtn.centerYAnchor.constraint(equalTo: selBtn.centerYAnchor),
            cancelBtn.widthAnchor.constraint(equalToConstant: 76)
        ])

        super.init()

        p.onToggleHidden = { [weak self] in
            self?.toggleHiddenFiles()
        }

        up.target = self
        up.action = #selector(goUp)
        refresh.target = self
        refresh.action = #selector(refreshListing)
        cancelBtn.target = self
        cancelBtn.action = #selector(cancelSheet)
        selBtn.target = self
        selBtn.action = #selector(confirmSelection)
        ov.dataSource = self
        ov.delegate = self
        ov.target = self
        ov.doubleAction = #selector(doubleClickedRow)

        p.layoutIfNeeded()
        ov.sizeToFit()

        loadRootDirectory(self.currentPath, allowFallbackToParent: true)
    }

    private func iconForNode(_ node: RemoteNode) -> NSImage {
        if node.isPlaceholder {
            return NSImage()
        }
        if node.isDirectory {
            if let cached = iconCache["__dir__"] {
                return cached
            }
            let img = NSWorkspace.shared.icon(for: .folder)
            img.size = NSSize(width: 16, height: 16)
            iconCache["__dir__"] = img
            return img
        }
        let ext = (node.name as NSString).pathExtension.lowercased()
        let key = "ext:\(ext)"
        if let cached = iconCache[key] {
            return cached
        }
        let type = (!ext.isEmpty ? UTType(filenameExtension: ext) : nil) ?? .data
        let img = NSWorkspace.shared.icon(for: type)
        img.size = NSSize(width: 16, height: 16)
        iconCache[key] = img
        return img
    }

    private func joinPath(parent: String, child: String) -> String {
        if parent == "/" {
            return "/\(child)"
        }
        return "\(parent)/\(child)"
    }

    private func makeNodes(from entries: [RemoteEntry], parentPath: String) -> [RemoteNode] {
        return entries.map { entry in
            RemoteNode(
                name: entry.name,
                fullPath: joinPath(parent: parentPath, child: entry.name),
                isDirectory: entry.isDirectory,
                sizeBytes: entry.sizeBytes
            )
        }
    }

    private func toggleHiddenFiles() {
        showHidden.toggle()
        loadRootDirectory(currentPath, allowFallbackToParent: false)
    }

    private func collectExpandedPaths() -> Set<String> {
        var expanded: Set<String> = []
        let rows = outlineView.numberOfRows
        for row in 0..<rows {
            guard let node = outlineView.item(atRow: row) as? RemoteNode,
                  node.isDirectory,
                  !node.isPlaceholder,
                  outlineView.isItemExpanded(node) else { continue }
            expanded.insert(node.fullPath)
        }
        return expanded
    }

    private func currentSelectedPath() -> String? {
        let row = outlineView.selectedRow
        guard row >= 0,
              let node = outlineView.item(atRow: row) as? RemoteNode,
              !node.isPlaceholder else { return nil }
        return node.fullPath
    }

    private func deviceReadinessError(adbPath: String, serial: String) -> String? {
        do {
            let devs = try AdbClient.listDevices(adbPath: adbPath)
            if let match = devs.first(where: { $0.serial == serial }) {
                if match.isReady { return nil }
                if match.state == "unauthorized" {
                    return AdbError.deviceUnauthorized(serial).localizedDescription
                }
                if match.state == "offline" {
                    return AdbError.deviceOffline(serial).localizedDescription
                }
                return "Device \(serial) is \(match.state)."
            }
            if let unauth = devs.first(where: { $0.state == "unauthorized" }) {
                return AdbError.deviceUnauthorized(unauth.serial).localizedDescription
            }
            if let offline = devs.first(where: { $0.state == "offline" }) {
                return AdbError.deviceOffline(offline.serial).localizedDescription
            }
            return AdbError.noDeviceConnected.localizedDescription
        } catch {
            return error.localizedDescription
        }
    }

    private func loadRootDirectory(
        _ path: String,
        allowFallbackToParent: Bool,
        checkDevice: Bool = false,
        preserveExpanded: Set<String> = [],
        preserveSelected: String? = nil
    ) {
        let normalized = path.isEmpty ? "/" : path
        loadGeneration += 1
        let gen = loadGeneration
        currentPath = normalized
        pathLabel.stringValue = normalized
        upButton.isEnabled = (normalized != "/")
        refreshButton.isEnabled = false
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = "Loading..."
        rootNodes = []
        outlineView.reloadData()

        let adb = adbPath
        let dev = serial
        let includeHidden = showHidden
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if checkDevice, let errMsg = self?.deviceReadinessError(adbPath: adb, serial: dev) {
                DispatchQueue.main.async {
                    guard let self = self, self.loadGeneration == gen else { return }
                    self.deviceUnavailable = true
                    self.refreshButton.isEnabled = true
                    self.selectButton.isEnabled = false
                    self.upButton.isEnabled = false
                    self.rootNodes = []
                    self.outlineView.reloadData()
                    self.statusLabel.textColor = .systemOrange
                    self.statusLabel.stringValue = errMsg
                }
                return
            }
            do {
                let entries = try AdbClient.listRemoteEntries(
                    adbPath: adb,
                    serial: dev,
                    remotePath: normalized,
                    includeHidden: includeHidden
                )
                DispatchQueue.main.async {
                    guard let self = self, self.loadGeneration == gen else { return }
                    self.deviceUnavailable = false
                    self.refreshButton.isEnabled = true
                    self.selectButton.isEnabled = true
                    self.upButton.isEnabled = (normalized != "/")
                    self.rootNodes = self.makeNodes(from: entries, parentPath: normalized)
                    self.outlineView.reloadData()
                    self.restoreTreeState(
                        nodes: self.rootNodes,
                        expandedPaths: preserveExpanded,
                        selectedPath: preserveSelected,
                        generation: gen
                    )
                    self.updateSelectionStatus()
                }
            } catch {
                let devErr = self?.deviceReadinessError(adbPath: adb, serial: dev)
                DispatchQueue.main.async {
                    guard let self = self, self.loadGeneration == gen else { return }
                    self.refreshButton.isEnabled = true
                    if allowFallbackToParent && normalized != "/" && devErr == nil {
                        let parent = (normalized as NSString).deletingLastPathComponent
                        let next = parent.isEmpty ? "/storage/emulated/0" : parent
                        if next != normalized {
                            self.loadRootDirectory(next, allowFallbackToParent: true)
                            return
                        }
                    }
                    if let devErr = devErr {
                        self.deviceUnavailable = true
                        self.selectButton.isEnabled = false
                        self.upButton.isEnabled = false
                        self.statusLabel.textColor = .systemOrange
                        self.statusLabel.stringValue = devErr
                        return
                    }
                    self.statusLabel.textColor = .systemOrange
                    self.statusLabel.stringValue = error.localizedDescription
                }
            }
        }
    }

    private func restoreTreeState(
        nodes: [RemoteNode],
        expandedPaths: Set<String>,
        selectedPath: String?,
        generation gen: Int
    ) {
        if let target = selectedPath {
            for node in nodes where node.fullPath == target {
                let row = outlineView.row(forItem: node)
                if row >= 0 {
                    outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                }
                break
            }
        }
        guard !expandedPaths.isEmpty else { return }
        for node in nodes where node.isDirectory && expandedPaths.contains(node.fullPath) {
            loadChildren(for: node, expandAfterLoad: true, expandedPaths: expandedPaths, selectedPath: selectedPath, generation: gen)
        }
    }

    private func loadChildren(
        for node: RemoteNode,
        expandAfterLoad: Bool = false,
        expandedPaths: Set<String> = [],
        selectedPath: String? = nil,
        generation expectedGen: Int? = nil
    ) {
        guard node.isDirectory, !node.isLoading else { return }
        node.isLoading = true
        node.children = [RemoteNode.placeholder("Loading...")]

        let gen = expectedGen ?? loadGeneration
        let adb = adbPath
        let dev = serial
        let targetPath = node.fullPath
        let includeHidden = showHidden

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let entries = try AdbClient.listRemoteEntries(
                    adbPath: adb,
                    serial: dev,
                    remotePath: targetPath,
                    includeHidden: includeHidden
                )
                DispatchQueue.main.async {
                    guard let self = self, self.loadGeneration == gen else { return }
                    node.isLoading = false
                    let kids = self.makeNodes(from: entries, parentPath: targetPath)
                    node.children = kids
                    self.outlineView.reloadItem(node, reloadChildren: true)
                    if expandAfterLoad {
                        self.outlineView.expandItem(node)
                        self.restoreTreeState(
                            nodes: kids,
                            expandedPaths: expandedPaths,
                            selectedPath: selectedPath,
                            generation: gen
                        )
                    }
                    self.updateSelectionStatus()
                }
            } catch {
                let devErr = self?.deviceReadinessError(adbPath: adb, serial: dev)
                DispatchQueue.main.async {
                    guard let self = self, self.loadGeneration == gen else { return }
                    node.isLoading = false
                    if let devErr = devErr {
                        self.deviceUnavailable = true
                        self.selectButton.isEnabled = false
                        self.upButton.isEnabled = false
                        self.rootNodes = []
                        self.outlineView.reloadData()
                        self.statusLabel.textColor = .systemOrange
                        self.statusLabel.stringValue = devErr
                        return
                    }
                    node.children = [RemoteNode.placeholder("Unreadable folder")]
                    self.outlineView.reloadItem(node, reloadChildren: true)
                }
            }
        }
    }

    private func updateSelectionStatus() {
        if deviceUnavailable { return }
        statusLabel.textColor = .secondaryLabelColor
        let row = outlineView.selectedRow
        if row >= 0, let node = outlineView.item(atRow: row) as? RemoteNode, !node.isPlaceholder {
            if node.isDirectory {
                statusLabel.stringValue = "Folder: \(node.name)"
            } else {
                statusLabel.stringValue = "File: \(node.name) (\(CoreLogic.formatBytes(node.sizeBytes)))"
            }
            return
        }
        if rootNodes.isEmpty {
            statusLabel.stringValue = "Empty folder. Click Select to use this folder."
        } else {
            statusLabel.stringValue = "Click triangle to expand, double-click folder to open."
        }
    }

    @objc private func refreshListing() {
        let expanded = collectExpandedPaths()
        let selected = currentSelectedPath()
        loadRootDirectory(
            currentPath,
            allowFallbackToParent: false,
            checkDevice: true,
            preserveExpanded: expanded,
            preserveSelected: selected
        )
    }

    @objc private func goUp() {
        let parent = (currentPath as NSString).deletingLastPathComponent
        loadRootDirectory(parent.isEmpty ? "/" : parent, allowFallbackToParent: false, checkDevice: true)
    }

    @objc private func doubleClickedRow() {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? RemoteNode, !node.isPlaceholder else { return }
        if node.isDirectory {
            loadRootDirectory(node.fullPath, allowFallbackToParent: false)
        } else if !directoriesOnly {
            confirmSelection()
        }
    }

    @objc private func cancelSheet() {
        panel.sheetParent?.endSheet(panel, returnCode: .cancel)
    }

    @objc private func confirmSelection() {
        let row = outlineView.selectedRow
        let chosen: String
        if row >= 0, let node = outlineView.item(atRow: row) as? RemoteNode, !node.isPlaceholder,
           (!directoriesOnly || node.isDirectory) {
            chosen = node.fullPath
        } else {
            chosen = currentPath
        }
        panel.sheetParent?.endSheet(panel, returnCode: .OK)
        onSelect(chosen)
    }

    // MARK: NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil {
            return rootNodes.count
        }
        guard let node = item as? RemoteNode else { return 0 }
        return node.children?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil {
            return rootNodes[index]
        }
        let node = item as! RemoteNode
        return node.children![index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? RemoteNode else { return false }
        return node.isDirectory && !node.isPlaceholder
    }

    // MARK: NSOutlineViewDelegate

    func outlineViewItemWillExpand(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] as? RemoteNode else { return }
        if node.children == nil {
            loadChildren(for: node)
        }
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        guard let node = item as? RemoteNode else { return false }
        if node.isPlaceholder { return false }
        return !directoriesOnly || node.isDirectory
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        updateSelectionStatus()
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? RemoteNode else { return nil }
        let colId = tableColumn?.identifier.rawValue ?? "name"

        if colId == "size" {
            let id = NSUserInterfaceItemIdentifier("remoteSize")
            let cell: RemoteSizeCellView
            if let existing = outlineView.makeView(withIdentifier: id, owner: self) as? RemoteSizeCellView {
                cell = existing
            } else {
                cell = RemoteSizeCellView(frame: .zero)
                cell.identifier = id
            }
            if node.isPlaceholder || node.isDirectory {
                cell.sizeLabel.stringValue = ""
            } else {
                cell.sizeLabel.stringValue = CoreLogic.formatBytes(node.sizeBytes)
            }
            return cell
        }

        let id = NSUserInterfaceItemIdentifier("remoteName")
        let cell: RemoteNameCellView
        if let existing = outlineView.makeView(withIdentifier: id, owner: self) as? RemoteNameCellView {
            cell = existing
        } else {
            cell = RemoteNameCellView(frame: .zero)
            cell.identifier = id
        }

        if node.isPlaceholder {
            cell.iconView.image = nil
            cell.nameLabel.stringValue = node.name
            cell.nameLabel.textColor = .tertiaryLabelColor
        } else {
            cell.iconView.image = iconForNode(node)
            cell.nameLabel.stringValue = node.name
            cell.nameLabel.textColor = .labelColor
        }
        return cell
    }
}

