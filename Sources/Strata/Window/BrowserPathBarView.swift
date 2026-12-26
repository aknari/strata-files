import AppKit

/// A slim row above the status bar with the full path, one icon and name per folder, like Finder's path bar.
final class BrowserPathBarView: NSView {
    static let height: CGFloat = 24
    private static let sideInset: CGFloat = 14
    private static let gap: CGFloat = 4

    private final class Piece {
        let view: NSView
        let width: CGFloat
        let separator: Bool

        init(view: NSView, width: CGFloat, separator: Bool) {
            self.view = view
            self.width = width
            self.separator = separator
        }
    }

    private var pieces: [Piece] = []
    private var shownPath = ""
    private var icons: [String: NSImage] = [:]

    override init(frame: NSRect) {
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    func show(path: String) {
        guard path != shownPath else { return }
        shownPath = path
        for piece in pieces { piece.view.removeFromSuperview() }
        pieces.removeAll()
        toolTip = path.isEmpty ? nil : path
        guard !path.isEmpty else { return }
        let parts = components(of: path)
        for (index, part) in parts.enumerated() {
            if index > 0 {
                let chevron = NSTextField(labelWithString: "›")
                chevron.font = .systemFont(ofSize: 11, weight: .regular)
                chevron.textColor = .tertiaryLabelColor
                chevron.frame = NSRect(x: 0, y: 0, width: ceil(chevron.intrinsicContentSize.width),
                                       height: ceil(chevron.intrinsicContentSize.height))
                addSubview(chevron)
                pieces.append(Piece(view: chevron, width: chevron.frame.width, separator: true))
            }
            let item = segment(part, isCurrent: index == parts.count - 1)
            addSubview(item.view)
            pieces.append(item)
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    /// Drops leading folders while the bar is too narrow. The current item always stays.
    override func layout() {
        super.layout()
        let available = max(0, bounds.width - Self.sideInset * 2)
        let needed = pieces.reduce(0) { $0 + $1.width } + CGFloat(max(0, pieces.count - 1)) * Self.gap
        var hidden = 0
        var total = needed
        while hidden + 2 < pieces.count && total > available {
            total -= pieces[hidden].width + pieces[hidden + 1].width + Self.gap * 2
            hidden += 2
        }
        var x = Self.sideInset
        for (index, piece) in pieces.enumerated() {
            let visible = index >= hidden
            piece.view.isHidden = !visible
            guard visible else { continue }
            let height = piece.view.frame.height
            piece.view.frame.origin = NSPoint(x: x, y: (bounds.height - height) / 2)
            x += piece.width + Self.gap
        }
    }

    private func components(of path: String) -> [(name: String, path: String)] {
        let root = URL(fileURLWithPath: "/")
        let file = URL(fileURLWithPath: path).standardizedFileURL
        guard file.path != "/" else { return [(displayName(of: root), root.path)] }
        var current = root
        var parts: [(name: String, path: String)] = []
        for component in file.path.split(separator: "/") {
            current.append(path: String(component), directoryHint: .notDirectory)
            parts.append((displayName(of: current), current.path))
        }
        return parts.isEmpty ? [(displayName(of: file), file.path)] : parts
    }

    private func displayName(of url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.isEmpty || name == url.path ? (url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent) : name
    }

    private func segment(_ part: (name: String, path: String), isCurrent: Bool) -> Piece {
        let iconView = NSImageView()
        iconView.image = icon(for: part.path)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.frame = NSRect(x: 0, y: 0, width: 16, height: 16)
        let font = NSFont.systemFont(ofSize: 11, weight: isCurrent ? .medium : .regular)
        let textSize = (part.name as NSString).size(withAttributes: [.font: font])
        let textWidth = ceil(textSize.width) + 1
        let textHeight = ceil(textSize.height)
        let name = NSTextField(labelWithString: part.name)
        name.font = font
        name.textColor = isCurrent ? .labelColor : .secondaryLabelColor
        name.lineBreakMode = .byClipping
        name.cell?.truncatesLastVisibleLine = false
        let width = 16 + 4 + textWidth
        let item = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 16))
        name.frame = NSRect(x: 20, y: (16 - textHeight) / 2, width: textWidth, height: textHeight)
        item.addSubview(iconView)
        item.addSubview(name)
        return Piece(view: item, width: width, separator: false)
    }

    private func icon(for path: String) -> NSImage {
        if let cached = icons[path] { return cached }
        if icons.count > 256 { icons.removeAll() }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 16, height: 16)
        icons[path] = image
        return image
    }
}
