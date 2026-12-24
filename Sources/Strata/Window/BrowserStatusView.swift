import AppKit
import StrataModel

struct BrowserFooter {
    var details: String = ""
    /// The full path of the shown folder, or of the only selected item.
    var path: String = ""
    var capacity: String = ""
    var showsProgress = false
    var fraction: Double?

    var text: String { [details, capacity].filter { !$0.isEmpty }.joined(separator: "  ·  ") }
}

/// Counts and free space in the center, clipboard and progress on the left, icon size on the right.
final class BrowserStatusView: NSView {
    let label = NSTextField(labelWithString: "")
    let capacityLabel = NSTextField(labelWithString: "")
    let iconSlider = NSSlider()
    private let comma = NSTextField(labelWithString: ", ")
    private let progress = NSProgressIndicator()
    private weak var browser: BrowserViewController?
    let clipboard: ClipboardIndicator

    init(clipboard: Clipboard) {
        self.clipboard = ClipboardIndicator(clipboard: clipboard)
        super.init(frame: .zero)
        for field in [label, comma, capacityLabel] {
            field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            field.textColor = .secondaryLabelColor
            field.lineBreakMode = .byTruncatingMiddle
        }
        comma.isHidden = true
        label.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        label.setContentHuggingPriority(.init(200), for: .horizontal)
        capacityLabel.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                                      owner: self, userInfo: nil))
        capacityLabel.setContentHuggingPriority(.required, for: .horizontal)
        capacityLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        capacityLabel.isHidden = true
        iconSlider.minValue = FolderPresentation.iconSizeRange.lowerBound
        iconSlider.maxValue = FolderPresentation.iconSizeRange.upperBound
        iconSlider.isContinuous = true
        iconSlider.controlSize = .small
        iconSlider.isHidden = true
        iconSlider.target = self
        iconSlider.action = #selector(iconSizeChanged)
        iconSlider.setAccessibilityLabel(String(localized: "Icon size"))
        iconSlider.setContentHuggingPriority(.required, for: .horizontal)
        iconSlider.widthAnchor.constraint(equalToConstant: 90).isActive = true
        progress.style = .spinning
        progress.controlSize = .small
        progress.maxValue = 1
        progress.isHidden = true

        let leading = NSStackView(views: [progress, self.clipboard])
        leading.orientation = .horizontal
        leading.alignment = .centerY
        leading.spacing = 8
        leading.detachesHiddenViews = true
        let center = NSStackView(views: [label, comma, capacityLabel])
        center.orientation = .horizontal
        center.alignment = .centerY
        center.spacing = 0
        center.detachesHiddenViews = true
        center.setContentHuggingPriority(.init(200), for: .horizontal)
        let trailing = NSStackView(views: [iconSlider])
        trailing.orientation = .horizontal
        trailing.alignment = .centerY
        trailing.detachesHiddenViews = true
        for stack in [leading, center, trailing] {
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
        }
        let centered = center.centerXAnchor.constraint(equalTo: centerXAnchor)
        centered.priority = .init(750)
        NSLayoutConstraint.activate([
            leading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            leading.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            trailing.centerYAnchor.constraint(equalTo: centerYAnchor),
            center.centerYAnchor.constraint(equalTo: centerYAnchor),
            centered,
            center.leadingAnchor.constraint(greaterThanOrEqualTo: leading.trailingAnchor, constant: 8),
            center.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -8),
            center.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 10),
            center.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
        ])
    }

    func show(_ footer: BrowserFooter, for browser: BrowserViewController?) {
        self.browser = browser
        showProgress(footer)
        if label.stringValue != footer.details { label.stringValue = footer.details }
        let showsSlider = browser?.isShowingResults == false && browser?.effectiveMode == .grid
        iconSlider.isHidden = !showsSlider
        if showsSlider, let browser {
            let size = browser.iconSizeForViewOptions
            if abs(iconSlider.doubleValue - size) > 0.5 { iconSlider.doubleValue = size }
        }
        if capacityLabel.stringValue != footer.capacity {
            capacityLabel.stringValue = footer.capacity
            capacityLabel.isHidden = footer.capacity.isEmpty
        }
        comma.isHidden = footer.capacity.isEmpty || footer.details.isEmpty
        updateToolTip()
    }

    @objc private func iconSizeChanged() {
        browser?.setIconSize(iconSlider.doubleValue)
    }

    private func showProgress(_ footer: BrowserFooter) {
        let wasVisible = !progress.isHidden
        let visibilityChanged = wasVisible != footer.showsProgress
        if visibilityChanged {
            progress.isHidden = !footer.showsProgress
            label.textColor = footer.showsProgress ? .labelColor : .secondaryLabelColor
            if !footer.showsProgress { progress.stopAnimation(nil) }
        }
        label.toolTip = footer.showsProgress || browser?.isShowingResults == true ? footer.details : nil
        guard footer.showsProgress else { return }
        if let fraction = footer.fraction {
            if progress.isIndeterminate {
                progress.stopAnimation(nil)
                progress.isIndeterminate = false
            }
            progress.doubleValue = fraction
        } else if visibilityChanged || !progress.isIndeterminate {
            progress.isIndeterminate = true
            progress.startAnimation(nil)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateToolTip()
        browser?.requestVolumeSpaceDetails()
    }

    private func updateToolTip() {
        let details = browser?.volumeSpaceDescription
        if capacityLabel.toolTip != details { capacityLabel.toolTip = details }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }
}
