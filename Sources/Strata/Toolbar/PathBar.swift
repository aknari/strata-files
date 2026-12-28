import AppKit

/// The address bar. Shows the location as clickable breadcrumbs; click empty space or press ⌘L to type a path, with
/// Tab completion and a list of matching folders (or folders with the typed name anywhere). The chevrons between
/// crumbs list that folder's subfolders for sideways jumps.
final class PathBar: NSView, NSTextFieldDelegate {
    /// Folder to show, plus an item inside it to select (when a file path was typed).
    var onNavigate: ((URL, URL?) -> Void)?
    var onFinishEditing: (() -> Void)?
    var onActivate: (() -> Void)?

    var url: URL? {
        didSet {
            title = nil
            if !isEditing { rebuild() }
        }
    }

    /// A title shown instead of breadcrumbs (Search, Recents…), kept across editing.
    private var title: (text: String, symbol: String)?
    var isShowingTitle: Bool { title != nil }

    /// Root of the git work tree being shown, if any; the branch pill follows its crumb.
    var gitRoot: URL? {
        didSet { if gitRoot?.path != oldValue?.path, !isEditing, url != nil { rebuild() } }
    }

    /// Set its `model` from the git status; hidden while the model is nil.
    let branchPill: GitBranchPill

    private let crumbs = PathBreadcrumbs()
    private let field = NSTextField()
    private(set) var isEditing = false
    private let suggestions: PathSuggestions
    private lazy var suggestionList: PathSuggestionList = {
        let list = PathSuggestionList(copies: copies, names: names)
        list.onPick = { [weak self] suggestion in self?.go(to: suggestion) }
        return list
    }()
    /// The field's lookup in progress: suggestions, or what Return or Tab finds on disk.
    private(set) var suggesting: Task<Void, Never>?
    private let copies: CopyProviders
    private let names: FolderNames
    private let preferences: Prefs
    private let remote: RemoteServices?
    /// Asked to open a saved server connection picked in the path menu.
    var onOpenConnection: ((SavedConnection) -> Void)?
    /// Shows only the folder on show, with an icon, like Finder's title; a click on it edits the path and a
    /// secondary click (two fingers on the trackpad) lists the parent folders from the disk.
    private let compact: Bool
    /// The account folder the first crumb shows as a cloud place, whose icon the bar waits for.
    private var cloudRootPath: String?
    private var showsCloudRoots: Bool
    private let embedded: Bool
    // Breadcrumbs must yield when AppKit measures the toolbar's minimum size.
    private static let toolbarSizingPriority = NSLayoutConstraint.Priority(
        rawValue: NSLayoutConstraint.Priority.fittingSizeCompression.rawValue - 1)

    var editorField: NSTextField { field }

    var crumbButtons: [CrumbButton] { crumbs.buttons }

    init(frame: NSRect = .zero, preferences: Prefs, places: PlaceChecks, index: FileIndex, copies: CopyProviders,
         names: FolderNames, clipboard: Clipboard, embedded: Bool = false, compact: Bool = false,
         remote: RemoteServices? = nil) {
        branchPill = GitBranchPill(clipboard: clipboard)
        self.copies = copies
        self.names = names
        self.preferences = preferences
        self.remote = remote
        showsCloudRoots = preferences.cloudRootCrumbs
        self.embedded = embedded
        self.compact = compact
        suggestions = PathSuggestions(preferences: preferences, places: places, index: index)
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        NotificationCenter.default.addObserver(self, selector: #selector(namesRead(_:)), name: .folderNamesRead,
                                               object: names)
        NotificationCenter.default.addObserver(self, selector: #selector(iconsLoaded(_:)), name: .iconsLoaded,
                                               object: IconCache.shared)
        preferences.notifications.addObserver(self, selector: #selector(cloudRootCrumbsChanged), name: .cloudRootCrumbsChanged,
                                              object: preferences)

        setUpCrumbs()
        setUpField()
        layOut()
    }

    private func setUpCrumbs() {
        crumbs.translatesAutoresizingMaskIntoConstraints = false
        addSubview(crumbs)
    }

    private func setUpField() {
        field.translatesAutoresizingMaskIntoConstraints = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = String(localized: "Go to folder…", comment: "Placeholder of the path bar while typing a path")
        field.lineBreakMode = .byTruncatingHead
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        field.delegate = self
        field.isHidden = true
        addSubview(field)
    }

    /// Embedded in a pane, the bar gives way to what's beside it; in the toolbar, it wishes for a width it gives up
    /// before other items overflow.
    private func layOut() {
        var constraints = [
            crumbs.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            crumbs.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            crumbs.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ]
        if embedded {
            setContentCompressionResistancePriority(.init(199), for: .horizontal)
            setContentHuggingPriority(.init(199), for: .horizontal)
            field.setContentCompressionResistancePriority(.init(199), for: .horizontal)
        } else {
            // A wish, weaker than the toolbar's own sizing: the bar gives up width before other items overflow.
            let preferred = widthAnchor.constraint(equalToConstant: 520)
            preferred.priority = Self.toolbarSizingPriority
            constraints += [
                heightAnchor.constraint(equalToConstant: 32),
                widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
                widthAnchor.constraint(lessThanOrEqualToConstant: 720),
                preferred,
            ]
        }
        NSLayoutConstraint.activate(constraints)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        if compact, event.modifierFlags.contains(.control), let url, title == nil {
            showPathMenu(for: url, event: event)
            return
        }
        beginEditing()
    }

    /// Secondary click (two fingers on the trackpad) or Control-click on the bar: the parent folders.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard compact, title == nil, let url else { return super.menu(for: event) }
        return pathMenu(for: url)
    }

    override func rightMouseDown(with event: NSEvent) {
        onActivate?()
        guard compact, let url, title == nil else { return super.rightMouseDown(with: event) }
        showPathMenu(for: url, event: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        guard compact, let url, title == nil else { return super.otherMouseDown(with: event) }
        showPathMenu(for: url, event: event)
    }

    private func showPathMenu(for url: URL, event: NSEvent) {
        let menu = pathMenu(for: url)
        menu.popUp(positioning: nil, at: convert(event.locationInWindow, from: nil), in: self)
    }

    /// Shows the parent-folder menu at `point`, in window coordinates, when the bar is compact and shows a folder.
    @discardableResult func showPathMenu(atWindowPoint point: NSPoint) -> Bool {
        guard compact, title == nil, let url else { return false }
        onActivate?()
        let menu = pathMenu(for: url)
        menu.popUp(positioning: nil, at: convert(point, from: nil), in: self)
        return true
    }

    /// Shows a single non-navigating crumb, for places that aren't folders (Search, Recents).
    func showTitle(_ title: String, symbol: String) {
        if isEditing { endEditing(restoreFocus: false) }
        if self.title?.text == title, self.title?.symbol == symbol, !crumbs.buttons.isEmpty { return }
        self.title = (title, symbol)
        let crumb = CrumbButton(title: title, symbol: symbol, emphasized: true)
        crumb.target = self
        crumb.action = #selector(titleCrumbClicked)
        crumb.isEnabled = true
        crumbs.show([PathBreadcrumbs.Step(button: crumb)])
    }

    @objc private func titleCrumbClicked() {
        onActivate?()
    }

    // MARK: - Breadcrumbs

    private func rebuild() {
        if let currentTitle = title {
            title = nil
            showTitle(currentTitle.text, symbol: currentTitle.symbol)
            return
        }
        guard let url else { crumbs.show([]); return }
        if compact {
            rebuildCompact(url)
            return
        }
        let parts = Self.components(of: url, copies: copies, names: names, cloudRoots: showsCloudRoots)
        cloudRootPath = parts.first.flatMap { $0.cloud == nil ? nil : $0.url.path }
        let repoRootPath = gitRoot?.lexicallyStandardized.path
        var steps: [PathBreadcrumbs.Step] = []
        for (index, part) in parts.enumerated() {
            let isLast = index == parts.count - 1
            let icon = part.cloud == nil ? nil : IconCache.shared.icon(forPath: part.url.path, folder: true)
            let crumb = CrumbButton(title: part.title, symbol: part.symbol, emphasized: isLast, cloud: part.cloud, icon: icon)
            crumb.toolTip = Format.tildePath(part.url)
            crumb.target = self
            crumb.action = #selector(crumbClicked(_:))
            crumb.destination = part.url
            var step = PathBreadcrumbs.Step(button: crumb)
            let isRepoRoot = part.url.lexicallyStandardized.path == repoRootPath
            if isRepoRoot {
                step.branch = branchPill
            }
            if !isLast {
                let name = part.title.isEmpty ? part.url.lastPathComponent : part.title
                let chevron = ChevronButton(folder: part.url, name: name) { [weak self] target in
                    self?.onActivate?()
                    self?.onNavigate?(target, nil)
                }
                step.chevron = chevron
            }
            steps.append(step)
        }
        crumbs.show(steps)
    }

    /// One crumb with the folder on show, its icon and name, and the branch pill when it's in a repository.
    private func rebuildCompact(_ url: URL) {
        let parts = Self.components(of: url, copies: copies, names: names, cloudRoots: false, fromDisk: true)
        guard let part = parts.last else { crumbs.show([]); return }
        let title = part.title.isEmpty ? Places.displayName(part.url, copies: copies, names: names) : part.title
        let folderIcon = part.cloud == nil ? nil : Self.smallIcon(for: part.url.path)
        let crumb = CrumbButton(title: title, symbol: part.cloud == nil ? part.symbol : nil, emphasized: true,
                                cloud: part.cloud, icon: folderIcon)
        if part.cloud == nil, part.symbol == nil, let icon = Self.smallIcon(for: part.url.path) {
            crumb.image = icon
            crumb.imagePosition = .imageLeading
            crumb.imageHugsTitle = true
        }
        crumb.destination = part.url
        crumb.toolTip = Format.tildePath(part.url)
        crumb.target = self
        crumb.action = #selector(compactCrumbClicked(_:))
        crumb.pathMenuProvider = { [weak self] in
            guard let self, let url = self.url else { return nil }
            return self.pathMenu(for: url)
        }
        var step = PathBreadcrumbs.Step(button: crumb)
        if gitRoot != nil { step.branch = branchPill }
        crumbs.show([step])
    }

    @objc private func compactCrumbClicked(_ sender: CrumbButton) {
        onActivate?()
        beginEditing()
    }

    /// The folders from the disk down to `url`, in order; the current folder is shown strong and does nothing.
    func pathMenu(for url: URL) -> NSMenu {
        let parts = Self.components(of: url, copies: copies, names: names, cloudRoots: false, fromDisk: true)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let computer = computerMenuItem()
        if computer.isEnabled { menu.addItem(computer) }
        for (index, part) in parts.enumerated() {
            let isCurrent = index == parts.count - 1
            let title = part.title.isEmpty ? Places.displayName(part.url, copies: copies, names: names) : part.title
            let item = NSMenuItem(title: title, action: isCurrent ? nil : #selector(pathMenuItemPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = part.url
            item.image = menuIcon(for: part)
            if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
            item.isEnabled = !isCurrent
            if isCurrent {
                item.attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)])
            }
            menu.addItem(item)
        }
        let connections = savedConnections()
        if !connections.isEmpty {
            menu.addItem(.separator())
            for connection in connections {
                let row = NSMenuItem(title: connection.name, action: #selector(savedConnectionPicked(_:)), keyEquivalent: "")
                row.target = self
                row.representedObject = connection
                row.image = connectionIcon(for: connection)
                if #available(macOS 27.0, *) { row.preferredImageVisibility = .visible }
                menu.addItem(row)
            }
        }
        return menu
    }

    @objc private func pathMenuItemPicked(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? URL else { return }
        onActivate?()
        onNavigate?(target, nil)
    }

    /// The computer, like Finder's top path entry: it opens `/Volumes`, which lists every mounted disk.
    private func computerMenuItem() -> NSMenuItem {
        let title = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let item = NSMenuItem(title: title, action: #selector(pathMenuItemPicked(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = URL(filePath: "/Volumes", directoryHint: .isDirectory)
        item.image = computerIcon()
        if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
        item.isEnabled = true
        return item
    }

    private func computerIcon() -> NSImage? {
        if let image = NSImage(named: NSImage.computerName) {
            let copy = (image.copy() as? NSImage) ?? image
            copy.size = NSSize(width: 16, height: 16)
            return copy
        }
        return NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
    }

    /// The folder's real Finder icon, like the ones in Finder's path menu; a symbol when the path is not on disk.
    private func menuIcon(for part: Crumb) -> NSImage? {
        menuIcon(for: part.url, symbol: part.symbol, cloud: part.cloud)
    }

    private func menuIcon(for url: URL, symbol: String?, cloud: CloudProvider?) -> NSImage? {
        if FileManager.default.fileExists(atPath: url.path) {
            let image = NSWorkspace.shared.icon(forFile: url.path)
            let copy = (image.copy() as? NSImage) ?? image
            copy.size = NSSize(width: 16, height: 16)
            return copy
        }
        if cloud != nil {
            return Self.smallIcon(for: url.path)
                ?? NSImage(systemSymbolName: "cloud.fill", accessibilityDescription: nil)
        }
        if let symbol {
            return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        }
        return Self.smallIcon(for: url.path)
    }

    /// Saved servers and network shares, as the sidebar's Connections manager lists them.
    private func savedConnections() -> [SavedConnection] {
        guard let remote else { return [] }
        return remote.servers.all.map(SavedConnection.server) + remote.shares.all.map(SavedConnection.share)
    }

    private func connectionIcon(for connection: SavedConnection) -> NSImage? {
        let symbol: String
        switch connection {
        case .server(let server):
            symbol = server.kind.isObjectStorage ? "externaldrive.connected.to.line.below" : "server.rack"
        case .share:
            symbol = "network"
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
    }

    @objc private func savedConnectionPicked(_ sender: NSMenuItem) {
        guard let connection = sender.representedObject as? SavedConnection else { return }
        onActivate?()
        onOpenConnection?(connection)
    }

    /// A folder's icon at 16 points, for a crumb or a menu row.
    private static func smallIcon(for path: String) -> NSImage? {
        let image = IconCache.shared.icon(forPath: path, folder: true)
        let copy = (image.copy() as? NSImage) ?? image
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }

    /// Finder's names arrived for folders along the path: the crumbs show them.
    @objc private func namesRead(_ notification: Notification) {
        guard !isEditing, title == nil, let path = url?.path,
              let paths = notification.userInfo?["paths"] as? Set<String>,
              paths.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return }
        rebuild()
    }

    /// The cloud account's own icon (Dropbox's, iCloud's), or the current folder's icon, arrived: it shows.
    @objc private func iconsLoaded(_ notification: Notification) {
        guard !isEditing, title == nil, let paths = notification.userInfo?["paths"] as? Set<String> else { return }
        if let cloudRootPath, paths.contains(cloudRootPath) { rebuild(); return }
        if compact, let path = url?.path, paths.contains(path) { rebuild() }
    }

    /// Settings ▸ Appearance ▸ Folders ▸ Show cloud folders as their own place.
    @objc private func cloudRootCrumbsChanged() {
        guard preferences.cloudRootCrumbs != showsCloudRoots else { return }
        showsCloudRoots = preferences.cloudRootCrumbs
        if !isEditing, title == nil, url != nil { rebuild() }
    }

    @objc private func crumbClicked(_ sender: CrumbButton) {
        onActivate?()
        guard let destination = sender.destination else { return }
        onNavigate?(destination, nil)
    }

    /// One step of the path bar: its title, where it leads, its symbol, if any, and the cloud account it stands for.
    typealias Crumb = (title: String, url: URL, symbol: String?, cloud: CloudProvider?)

    private static func components(of url: URL, depth: Int = 0, copies: CopyProviders, names: FolderNames,
                                   cloudRoots: Bool, fromDisk: Bool = false) -> [Crumb] {
        // Containers, then a container, then its folders from `/`.
        if let folder = copies.containerCopies.containersFolder(of: url) {
            return [(String(localized: "Containers", comment: "Sidebar section title: Docker containers"), folder, "shippingbox", nil)]
                + steps(of: url, below: folder)
        }
        // On a server: the server, then its folders from `/`.
        if let (server, top) = copies.remoteCopies.server(containing: url) {
            return [(server.name, top, server.kind.isObjectStorage ? "externaldrive.connected.to.line.below" : "server.rack", nil)]
                + steps(of: url, below: top)
        }
        // Inside an archive opened as a folder: the archive's own location, the archive, then the folders inside it
        // (an archive opened from inside another one nests, a few levels at most).
        if depth < 8, let (archive, top) = ArchiveCache.archive(containing: url) {
            return components(of: archive.deletingLastPathComponent(), depth: depth + 1, copies: copies, names: names,
                              cloudRoots: cloudRoots, fromDisk: fromDisk)
                + [(archive.lastPathComponent, top, "archivebox", nil)] + steps(of: url, below: top)
        }
        return localComponents(of: url, copies: copies, names: names, cloudRoots: cloudRoots, fromDisk: fromDisk)
    }

    /// Each folder from `top` (not included) down to `url`, by its own name.
    private static func steps(of url: URL, below top: URL) -> [Crumb] {
        var parts: [Crumb] = []
        var current = top
        let inner = url.lexicallyStandardized.path.dropFirst(top.lexicallyStandardized.path.count).split(separator: "/")
        for component in inner {
            current = current.appending(path: String(component))
            parts.append((String(component), current, nil, nil))
        }
        return parts
    }

    /// Your home folder, another disk or the startup disk, then each folder by the name it's shown with; a Trash as
    /// one "Trash" step. With `cloudRoots`, a cloud account (Dropbox, iCloud Drive…) starts the path in place of
    /// Home › Library › CloudStorage.
    static func localComponents(of url: URL, copies: CopyProviders, names: FolderNames, home homeFolder: URL = Places.home,
                                cloudRoots: Bool, fromDisk: Bool = false) -> [Crumb] {
        let path = url.lexicallyStandardized.path
        let home = homeFolder.lexicallyStandardized.path
        var parts: [Crumb] = []
        let root: String
        if !fromDisk, cloudRoots, let (account, provider) = CloudFolders.cloudRoot(for: url, home: homeFolder),
           case let top = account.lexicallyStandardized.path, path == top || path.hasPrefix(top + "/") {
            root = top
            let account = URL(filePath: top, directoryHint: .isDirectory)
            var name = names.name(account)
            if provider == .iCloud, name == account.lastPathComponent {
                name = String(localized: "iCloud Drive", comment: "Path bar: the iCloud Drive folder")
            }
            parts.append((name, account, nil, provider))
        } else if !fromDisk, path == home || path.hasPrefix(home + "/") {
            root = home
            // Icon only, unless home is the folder being shown.
            let homeURL = URL(filePath: home, directoryHint: .isDirectory)
            parts.append((path == home ? names.name(homeURL) : "", homeURL, "house.fill", nil))
        } else if path.hasPrefix("/Volumes/"), let name = path.split(separator: "/").dropFirst().first {
            root = "/Volumes/\(name)"
            parts.append((String(name), URL(filePath: root, directoryHint: .isDirectory), "externaldrive.fill", nil))
        } else {
            root = "/"
            let startup = URL(filePath: "/", directoryHint: .isDirectory), name = names.name(startup)
            parts.append((name == startup.lastPathComponent ? "Macintosh HD" : name, startup, "internaldrive.fill", nil))
        }
        // Each step's URL is spelled with what's known, never asking the disk.
        var current = URL(filePath: root, directoryHint: .isDirectory)
        for component in path.dropFirst(root.count).split(separator: "/") {
            current = current.appending(path: String(component))
            // Another disk's Trash is `.Trashes/<uid>`: shown as one "Trash" step.
            if component == ".Trashes", Trash.isTrash(current.appending(path: String(getuid()))) { continue }
            if Trash.isTrash(current) {
                parts.append((String(localized: "Trash", comment: "Path bar: a Trash folder"), current, "trash", nil))
            } else {
                parts.append((Places.displayName(current, copies: copies, names: names), current, nil, nil))
            }
        }
        return parts
    }

    // MARK: - Editing

    func beginEditing() {
        guard url != nil, !isEditing else { return }
        onActivate?()
        guard let url, !isEditing else { return }
        isEditing = true
        alphaValue = 1
        suggestions.begin(at: url)
        if let window {
            for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(windowMoved), name: name, object: window)
            }
        }
        crumbs.isHidden = true
        field.isHidden = false
        var text = Format.tildePath(url)
        if !text.hasSuffix("/") { text += "/" }
        field.stringValue = text
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    func cancelEditing() {
        // Navigation cancels editing on every path bar, including bars that have never been edited.
        endEditing(restoreFocus: false)
    }

    isolated deinit { stopObservingChanges() }

    private func stopObservingChanges() {
        preferences.notifications.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    func stopBackgroundWork() {
        stopObservingChanges()
        cancelEditing()
    }

    private func endEditing(restoreFocus: Bool) {
        guard isEditing else { return }
        isEditing = false
        closeSuggestions()
        if let window {
            for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
                NotificationCenter.default.removeObserver(self, name: name, object: window)
            }
        }
        field.isHidden = true
        crumbs.isHidden = false
        rebuild()
        if restoreFocus { onFinishEditing?() }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        endEditing(restoreFocus: false)
    }

    func controlTextDidChange(_ notification: Notification) {
        suggestionList.resetChoice()
        updateSuggestions()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            commit()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            // The list closes first; a second Esc stops editing.
            if suggestionList.isVisible {
                closeSuggestions()
            } else {
                endEditing(restoreFocus: true)
            }
            return true
        case #selector(NSResponder.insertTab(_:)):
            if suggestionList.hasChosen, let chosen = suggestionList.selected {
                complete(to: chosen.url)
            } else {
                complete()
            }
            return true
        case #selector(NSResponder.moveDown(_:)) where suggestionList.isVisible:
            suggestionList.move(1)
            return true
        case #selector(NSResponder.moveUp(_:)) where suggestionList.isVisible:
            suggestionList.move(-1)
            return true
        default:
            return false
        }
    }

    // MARK: - Suggestions

    /// Looks again a moment after typing stops; what was being looked up for older text is dropped.
    private func updateSuggestions() {
        suggesting?.cancel()
        let text = field.stringValue
        let current = url
        suggesting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(70))
            guard let self, !Task.isCancelled else { return }
            let found = await suggestions.suggestions(for: text, in: current)
            guard !Task.isCancelled, isEditing, field.stringValue == text else { return }
            // Nothing to add when the only suggestion is the folder already typed.
            let typed = resolvedPath()
            if found.count == 1, found[0].url.lexicallyStandardized.path == URL(filePath: typed, directoryHint: .inferFromPath).lexicallyStandardized.path {
                return closeSuggestions()
            }
            let typedIsThere = await FileEntry.opening(URL(filePath: typed, directoryHint: .inferFromPath)) != .missing
            guard !Task.isCancelled, isEditing, field.stringValue == text else { return }
            suggestionList.show(found, for: text, highlightFirst: !typedIsThere, below: self)
        }
    }

    /// The list doesn't follow a window being moved or resized: it closes (typing brings it back).
    @objc private func windowMoved() {
        suggestionList.close()
    }

    private func closeSuggestions() {
        suggesting?.cancel()
        suggesting = nil
        suggestionList.close()
    }

    private func go(to suggestion: PathSuggestion) {
        endEditing(restoreFocus: true)
        onNavigate?(suggestion.url.lexicallyStandardized, nil)
    }

    /// Tab on a chosen suggestion: its path goes in the field, to keep typing inside it.
    private func complete(to folder: URL) {
        field.stringValue = Format.tildePath(folder) + "/"
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        updateSuggestions()
    }

    private func resolvedPath() -> String {
        let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        let expanded = (text as NSString).expandingTildeInPath
        guard let url, !expanded.hasPrefix("/") else { return expanded }
        return url.appending(path: expanded).path
    }

    /// Return: a suggestion picked with the arrows, else what's typed if it's there, else the best suggestion for what's
    /// typed now (looked up first if the list is for older text).
    private func commit() {
        if suggestionList.hasChosen, let chosen = suggestionList.selected { return go(to: chosen) }
        let path = resolvedPath(), text = field.stringValue, current = url
        suggesting?.cancel()
        suggesting = Task { [weak self] in
            let (opening, located) = await FileEntry.locate(URL(filePath: path, directoryHint: .inferFromPath))
            guard let self, !Task.isCancelled, isEditing, field.stringValue == text else { return }
            guard opening != .missing else {
                if suggestionList.forText == text, let best = suggestionList.items.first { return go(to: best) }
                let found = await suggestions.suggestions(for: text, in: current)
                guard !Task.isCancelled, isEditing, field.stringValue == text else { return }
                if let best = found.first { go(to: best) } else { shake() }
                return
            }
            let target = URL(filePath: located.path, directoryHint: opening == .folder ? .isDirectory : .notDirectory)
            endEditing(restoreFocus: true)
            if opening == .folder {
                onNavigate?(target, nil)
            } else {
                onNavigate?(target.deletingLastPathComponent(), target)
            }
        }
    }

    /// Completes the last path component against the folders on disk, as far as it's unambiguous.
    private func complete() {
        let path = resolvedPath(), text = field.stringValue
        let directory = path.hasSuffix("/") ? path : (path as NSString).deletingLastPathComponent
        let prefix = path.hasSuffix("/") ? "" : (path as NSString).lastPathComponent
        suggesting?.cancel()
        suggesting = Task { [weak self] in
            let matches = await Self.folders(in: directory, startingWith: prefix)
            guard let self, !Task.isCancelled, isEditing, field.stringValue == text else { return }
            guard let matches else { return shake() }
            complete(prefix, in: directory, from: matches)
        }
    }

    /// The folders in `directory` whose names start with `prefix` (any case; hidden ones only for a hidden prefix), in
    /// Finder's order; nil when `directory` can't be read.
    nonisolated static func folders(in directory: String, startingWith prefix: String) async -> [String]? {
        await OwnThread.run {
            let fm = FileManager.default
            guard let names = try? fm.contentsOfDirectory(atPath: directory) else { return nil }
            return names.filter { name in
                guard name.lowercased().hasPrefix(prefix.lowercased()), !name.hasPrefix(".") || prefix.hasPrefix(".") else { return false }
                var isDir: ObjCBool = false
                return fm.fileExists(atPath: (directory as NSString).appendingPathComponent(name), isDirectory: &isDir) && isDir.boolValue
            }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }

    /// Completes `prefix` as far as `matches` (the folders of `directory` starting with it) agree.
    private func complete(_ prefix: String, in directory: String, from matches: [String]) {
        guard let first = matches.first else {
            Sounds.beep()
            return
        }
        let completed: String
        if matches.count == 1 {
            completed = first + "/"
        } else {
            var end = first.startIndex
            while end < first.endIndex {
                let next = first.index(after: end)
                let candidateLower = first[..<next].lowercased()
                if matches.dropFirst().allSatisfy({ $0.lowercased().hasPrefix(candidateLower) }) {
                    end = next
                } else {
                    break
                }
            }
            completed = String(first[..<end])
            if completed.count == prefix.count { Sounds.beep() }
        }
        let newPath = (directory as NSString).appendingPathComponent(completed)
        field.stringValue = (newPath as NSString).abbreviatingWithTildeInPath + (matches.count == 1 ? "/" : "")
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        updateSuggestions()
    }

    private func shake() {
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = [0, -9, 9, -6, 6, -3, 3, 0]
        animation.duration = 0.4
        layer?.add(animation, forKey: "shake")
        Sounds.beep()
    }
}

/// A breadcrumb segment with a soft hover highlight.
final class CrumbButton: NSButton {
    static let minimumCloudWidth: CGFloat = 44
    var destination: URL?
    /// Builds the menu a secondary click (or Control-click) on this crumb shows; nil keeps the usual behavior.
    var pathMenuProvider: (() -> NSMenu?)?
    /// The cloud account this crumb stands for: it sits in a pill of the service's color.
    let cloud: CloudProvider?
    private var tracking: NSTrackingArea?
    private var hovered = false

    init(title: String, symbol: String?, emphasized: Bool, cloud: CloudProvider? = nil, icon: NSImage? = nil) {
        self.cloud = cloud
        super.init(frame: .zero)
        cell = CrumbButtonCell(textCell: "")
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: emphasized ? .semibold : .regular),
            .foregroundColor: emphasized ? NSColor.labelColor : NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ])
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: title.isEmpty ? String(localized: "Home", comment: "Accessibility: the home folder crumb") : title)
            symbolConfiguration = .init(pointSize: 12, weight: .medium)
            contentTintColor = .secondaryLabelColor
            imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            imageHugsTitle = true
        }
        if cloud != nil {
            // The account folder's own icon (Dropbox's, iCloud's), or a cloud until it has been read.
            let shown = (icon?.copy() as? NSImage)
                ?? NSImage(systemSymbolName: "cloud.fill", accessibilityDescription: nil) ?? NSImage()
            shown.size = NSSize(width: 16, height: 16)
            image = shown
            imagePosition = .imageLeading
            imageHugsTitle = true
            setAccessibilityLabel(String(localized: "\(title), cloud storage",
                                         comment: "Accessibility: the path bar crumb of a cloud account, like Dropbox"))
            setHighlight(false)
        }
        (cell as? NSButtonCell)?.lineBreakMode = .byTruncatingTail
        cell?.usesSingleLineMode = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let pathMenuProvider else { return super.menu(for: event) }
        return pathMenuProvider()
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let menu = pathMenuProvider?() {
            menu.popUp(positioning: nil, at: convert(event.locationInWindow, from: nil), in: self)
            return
        }
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let pathMenuProvider, let menu = pathMenuProvider() else { return super.rightMouseDown(with: event) }
        menu.popUp(positioning: nil, at: convert(event.locationInWindow, from: nil), in: self)
    }

    override func otherMouseDown(with event: NSEvent) {
        guard let pathMenuProvider, let menu = pathMenuProvider() else { return super.otherMouseDown(with: event) }
        menu.popUp(positioning: nil, at: convert(event.locationInWindow, from: nil), in: self)
    }

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.height = 24
        return size
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { setHighlight(true) }
    override func mouseExited(with event: NSEvent) { setHighlight(false) }

    override func viewDidHide() {
        setHighlight(false)
        super.viewDidHide()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { setHighlight(false) }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        setHighlight(hovered)
    }

    func setHighlight(_ on: Bool) {
        hovered = on
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = fill(hovered: on)?.cgColor
        }
    }

    /// A cloud crumb keeps its tint and deepens it under the pointer; others show a hover fill only.
    private func fill(hovered on: Bool) -> NSColor? {
        guard let cloud else { return on ? NSColor.labelColor.withAlphaComponent(0.08) : nil }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return cloud.tint.withAlphaComponent(on ? (dark ? 0.32 : 0.22) : (dark ? 0.24 : 0.14))
    }
}

private final class CrumbButtonCell: NSButtonCell {
    private var horizontalInset: CGFloat { title.isEmpty ? 7 : 8 }

    // AppKit includes these drawing insets when measuring the title and image together.
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        let content = super.drawingRect(forBounds: rect)
        let inset = min(horizontalInset, max(0, content.width / 2))
        return content.insetBy(dx: inset, dy: 0)
    }

    override func hitTest(for event: NSEvent, in cellFrame: NSRect, of controlView: NSView) -> NSCell.HitResult {
        let point = controlView.convert(event.locationInWindow, from: nil)
        guard isEnabled, cellFrame.contains(point) else { return [] }
        return [.contentArea, .trackableArea]
    }
}

/// The separator between crumbs; click it to jump to a sibling folder.
final class ChevronButton: NSButton {
    typealias FolderReader = @Sendable (URL) async -> [URL]
    private let folder: URL
    private let navigate: (URL) -> Void
    private let readFolders: FolderReader
    private let presentMenu: @MainActor (ChevronButton, [URL]) -> Void
    private var tracking: NSTrackingArea?
    private var readRevision = 0
    /// Its subfolders being read for the menu.
    private(set) var reading: Task<Void, Never>?

    init(folder: URL, name: String, readFolders: @escaping FolderReader = ChevronButton.subfolders,
         presentMenu: (@MainActor (ChevronButton, [URL]) -> Void)? = nil, navigate: @escaping (URL) -> Void) {
        self.folder = folder
        self.navigate = navigate
        self.readFolders = readFolders
        self.presentMenu = presentMenu ?? { button, folders in button.popUpMenu(listing: folders) }
        super.init(frame: .zero)
        isBordered = false
        image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: String(localized: "Subfolders"))
        symbolConfiguration = .init(pointSize: 9, weight: .semibold)
        contentTintColor = .tertiaryLabelColor
        imagePosition = .imageOnly
        wantsLayer = true
        layer?.cornerRadius = 5
        target = self
        action = #selector(showMenu)
        toolTip = String(localized: "Folders in \(folder.lastPathComponent)", comment: "Menu of a folder's subfolders; the folder's name")
        setAccessibilityLabel(String(localized: "Folders in \(name)",
                                     comment: "Menu of a folder's subfolders; the folder's name"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        reading?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 14, height: 22) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = nil }

    override func viewDidHide() {
        cancelReading()
        layer?.backgroundColor = nil
        super.viewDidHide()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            if let window { NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window) }
            cancelReading()
            layer?.backgroundColor = nil
            if let newWindow {
                NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose(_:)),
                                                       name: NSWindow.willCloseNotification, object: newWindow)
            }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    @objc private func windowWillClose(_ notification: Notification) { cancelReading() }

    @discardableResult private func cancelReading() -> Int {
        readRevision &+= 1
        let revision = readRevision
        let previous = reading
        reading = nil
        previous?.cancel()
        return revision
    }

    @objc private func showMenu() {
        let revision = cancelReading()
        guard revision == readRevision, let owner = window, canPresentMenu(in: owner) else { return }
        let read = readFolders
        reading = Task { [weak self, weak owner, folder] in
            guard !Task.isCancelled else { return }
            let folders = await read(folder)
            guard let self, !Task.isCancelled, revision == readRevision else { return }
            reading = nil
            guard let owner, canPresentMenu(in: owner) else { return }
            presentMenu(self, folders)
        }
    }

    private func canPresentMenu(in owner: NSWindow) -> Bool {
        window === owner && owner.isVisible && owner.attachedSheet == nil && isEnabled && !isHiddenOrHasHiddenAncestor
    }

    /// The folders in `folder` a click on the chevron lists: visible ones, not packages, in Finder's order.
    nonisolated static func subfolders(of folder: URL) async -> [URL] {
        await OwnThread.run {
            let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
            let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
            return urls.filter {
                let values = try? $0.resourceValues(forKeys: Set(keys))
                return values?.isDirectory == true && values?.isPackage != true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
    }

    private func popUpMenu(listing folders: [URL]) {
        let menu = NSMenu()
        for url in folders.prefix(400) {
            let item = NSMenuItem(title: url.lastPathComponent, action: #selector(pick(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            let folderIcon = IconCache.shared.icon(forPath: url.path, folder: true)
            let icon = (folderIcon.copy() as? NSImage) ?? folderIcon
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
            menu.addItem(item)
        }
        if folders.isEmpty {
            let empty = NSMenuItem(title: String(localized: "No Folders", comment: "Menu item: the folder has no subfolders"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 4), in: self)
    }

    @objc private func pick(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        navigate(url)
    }
}

extension CloudProvider {
    /// Each service's own brand color, which the cloud crumb is tinted with.
    var tint: NSColor {
        switch self {
        case .dropbox: NSColor(srgbRed: 0x00 / 255, green: 0x61 / 255, blue: 0xFE / 255, alpha: 1)
        case .googleDrive: NSColor(srgbRed: 0x1A / 255, green: 0x73 / 255, blue: 0xE8 / 255, alpha: 1)
        case .oneDrive: NSColor(srgbRed: 0x00 / 255, green: 0x78 / 255, blue: 0xD4 / 255, alpha: 1)
        case .box: NSColor(srgbRed: 0x00 / 255, green: 0x61 / 255, blue: 0xD5 / 255, alpha: 1)
        case .iCloud: .systemBlue
        case .other: .controlAccentColor
        }
    }
}
