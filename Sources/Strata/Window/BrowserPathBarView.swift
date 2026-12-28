import AppKit

/// A slim row above the status bar with the full path, one icon and name per folder, like Finder's path bar.
/// A parent folder can be clicked to go to it; the last item, the one on show, is a plain label.
final class BrowserPathBarView: NSView {
    static let height: CGFloat = 24
    private static let sideInset: CGFloat = 14
    private static let gap: CGFloat = 4
    private static let clickPadding: CGFloat = 6

    /// Asked to go to a folder shown in the bar.
    var onNavigate: ((URL) -> Void)?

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
        let clickable = !isCurrent
        let font = NSFont.systemFont(ofSize: 11, weight: isCurrent ? .medium : .regular)
        let textSize = (part.name as NSString).size(withAttributes: [.font: font])
        let textWidth = ceil(textSize.width) + 1
        let textHeight = ceil(textSize.height)
        let height: CGFloat = 20
        let inset = clickable ? Self.clickPadding : 0
        let width = 16 + 4 + textWidth + inset * 2
        let item = PieceView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        item.setAccessibilityLabel(part.name)
        if clickable {
            let target = URL(fileURLWithPath: part.path)
            item.onClick = { [weak self] in self?.onNavigate?(target) }
            item.setAccessibilityRole(.button)
            item.setAccessibilityElement(true)
        }
        let iconView = NSImageView()
        iconView.image = icon(for: part.path)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.frame = NSRect(x: inset, y: (height - 16) / 2, width: 16, height: 16)
        let name = NSTextField(labelWithString: part.name)
        name.font = font
        name.textColor = isCurrent ? .labelColor : .secondaryLabelColor
        name.lineBreakMode = .byClipping
        name.cell?.truncatesLastVisibleLine = false
        name.frame = NSRect(x: inset + 20, y: (height - textHeight) / 2, width: textWidth, height: textHeight)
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

/// One folder in the path bar: a soft hover highlight and a click when it can be navigated to.
private final class PieceView: NSView {
    var onClick: (() -> Void)?
    private var tracking: NSTrackingArea?
    private var hovered = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.cornerCurve = .continuous
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = nil
        guard onClick != nil else { return }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        if onClick != nil { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onClick else { return false }
        onClick()
        return true
    }

    override func mouseEntered(with event: NSEvent) { setHighlight(true) }
    override func mouseExited(with event: NSEvent) { setHighlight(false) }

    override func mouseUp(with event: NSEvent) {
        guard let onClick else { return super.mouseUp(with: event) }
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) { onClick() }
        setHighlight(false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        setHighlight(hovered)
    }

    private func setHighlight(_ on: Bool) {
        hovered = on
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = on ? NSColor.labelColor.withAlphaComponent(0.08).cgColor : nil
        }
    }
}
