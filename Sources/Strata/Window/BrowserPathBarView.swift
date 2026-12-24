import AppKit

/// A slim row above the status bar with the full path, one icon and name per folder, like Finder's path bar.
final class BrowserPathBarView: NSView {
    static let height: CGFloat = 24
    private let stack = NSStackView()
    private var shownPath = ""
    private var icons: [String: NSImage] = [:]

    override init(frame: NSRect) {
        super.init(frame: frame)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    func show(path: String) {
        guard path != shownPath else { return }
        shownPath = path
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        toolTip = path.isEmpty ? nil : path
        guard !path.isEmpty else { return }
        let parts = components(of: path)
        for (index, part) in parts.enumerated() {
            if index > 0 {
                let chevron = NSTextField(labelWithString: "›")
                chevron.font = .systemFont(ofSize: 11, weight: .regular)
                chevron.textColor = .tertiaryLabelColor
                chevron.setContentHuggingPriority(.required, for: .horizontal)
                chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
                stack.addArrangedSubview(chevron)
            }
            stack.addArrangedSubview(segment(part, isCurrent: index == parts.count - 1))
        }
        needsLayout = true
    }

    /// Drops leading folders while the bar is too narrow. The current item always stays.
    override func layout() {
        super.layout()
        let available = max(0, bounds.width - 28)
        let views = stack.arrangedSubviews
        views.forEach { $0.isHidden = false }
        var hide = 0
        while hide < views.count - 1 && stack.fittingSize.width > available {
            views[hide].isHidden = true
            views[hide + 1].isHidden = true
            hide += 2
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

    private func segment(_ part: (name: String, path: String), isCurrent: Bool) -> NSView {
        let iconView = NSImageView()
        iconView.image = icon(for: part.path)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.widthAnchor.constraint(equalToConstant: 16).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 16).isActive = true
        let name = NSTextField(labelWithString: part.name)
        name.font = .systemFont(ofSize: 11, weight: isCurrent ? .medium : .regular)
        name.textColor = isCurrent ? .labelColor : .secondaryLabelColor
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        let item = NSStackView(views: [iconView, name])
        item.orientation = .horizontal
        item.alignment = .centerY
        item.spacing = 4
        return item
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
