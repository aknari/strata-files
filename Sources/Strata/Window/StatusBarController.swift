import AppKit

/// Full path above item count, selection size and free space, attached under the file list.
final class StatusBarController: NSSplitViewItemAccessoryViewController {
    private let status: BrowserStatusView
    private let pathBar = BrowserPathBarView()
    private var height: NSLayoutConstraint?
    /// Asked to go to a folder clicked in the path bar under the file list.
    var onNavigate: ((URL) -> Void)?

    init(clipboard: Clipboard) {
        status = BrowserStatusView(clipboard: clipboard)
        super.init(nibName: nil, bundle: nil)
        pathBar.onNavigate = { [weak self] url in self?.onNavigate?(url) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func loadView() {
        let container = ThemeAccessoryView()
        pathBar.translatesAutoresizingMaskIntoConstraints = false
        pathBar.isHidden = true
        status.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(pathBar)
        container.addSubview(status)
        let height = container.heightAnchor.constraint(equalToConstant: 28)
        self.height = height
        NSLayoutConstraint.activate([
            height,
            pathBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            pathBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            pathBar.topAnchor.constraint(equalTo: container.topAnchor),
            status.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            status.topAnchor.constraint(equalTo: pathBar.bottomAnchor),
            status.heightAnchor.constraint(equalToConstant: 28),
            status.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        view = container
    }

    var text: String {
        get { BrowserFooter(details: status.label.stringValue, capacity: status.capacityLabel.stringValue).text }
        set { show(BrowserFooter(details: newValue), for: nil) }
    }

    func show(_ footer: BrowserFooter, for browser: BrowserViewController?) {
        status.show(footer, for: browser)
        pathBar.show(path: footer.path)
        pathBar.isHidden = footer.path.isEmpty
        height?.constant = 28 + (footer.path.isEmpty ? 0 : BrowserPathBarView.height)
    }
}
