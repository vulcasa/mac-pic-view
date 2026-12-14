import AppKit

// MARK: - 底部浮动缩放工具栏

final class ZoomToolbarView: NSVisualEffectView {
    var onZoomOut: (() -> Void)?
    var onZoomIn: (() -> Void)?
    var onPercentMenu: ((NSButton) -> Void)?
    var onFit: (() -> Void)?
    var onActual: (() -> Void)?
    var onRotateLeft: (() -> Void)?
    var onRotateRight: (() -> Void)?
    var onToggleThumbnails: (() -> Void)?
    var onToggleSlideshow: (() -> Void)?
    var onToggleInfoOverlay: (() -> Void)?

    private var fitButton: NSButton!
    private var actualButton: NSButton!
    private var zoomOutButton: NSButton!
    private var zoomInButton: NSButton!
    private var rotateLeftButton: NSButton!
    private var rotateRightButton: NSButton!
    private let sizeLabel = NSTextField(labelWithString: "—")
    private let percentButton = NSButton(title: "100%", target: nil, action: nil)
    private let thumbnailsButton = NSButton()
    private let slideshowButton = NSButton()
    private let infoButton = NSButton()
    private var contentStack: NSStackView!

    var percentageText: String { percentButton.title }
    var sizeText: String { sizeLabel.stringValue }

    init() {
        super.init(frame: .zero)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true

        sizeLabel.font = UITheme.Fonts.caption
        sizeLabel.textColor = UITheme.Colors.textSecondary
        sizeLabel.alignment = .right

        percentButton.isBordered = false
        percentButton.font = UITheme.Fonts.number
        percentButton.contentTintColor = UITheme.Colors.textPrimary
        percentButton.target = self
        percentButton.action = #selector(percentClicked)
        percentButton.toolTip = L("缩放比例（点击选择预设）")
        percentButton.setAccessibilityLabel(L("缩放比例"))
        percentButton.setAccessibilityHelp(L("点击选择预设比例"))
        percentButton.refusesFirstResponder = false

        let zoomOut = iconButton("minus", "\(L("缩小")) ⌘−", #selector(zoomOutClicked))
        let zoomIn = iconButton("plus", "\(L("放大")) ⌘+", #selector(zoomInClicked))
        let fit = textButton(L("适应窗口"), "\(L("适应窗口")) ⌘0", #selector(fitClicked))
        let actual = textButton("1:1", "1:1 ⌘1", #selector(actualClicked))
        fitButton = fit
        actualButton = actual
        zoomOutButton = zoomOut
        zoomInButton = zoomIn
        let rotateLeft = iconButton("rotate.left", "\(L("向左旋转 90°")) ⇧⌘R", #selector(rotateLeftClicked))
        let rotateRight = iconButton("rotate.right", "\(L("向右旋转 90°")) ⌘R", #selector(rotateRightClicked))
        rotateLeftButton = rotateLeft
        rotateRightButton = rotateRight

        slideshowButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: L("幻灯片播放 / 暂停"))
        slideshowButton.isBordered = false
        slideshowButton.target = self
        slideshowButton.action = #selector(slideshowClicked)
        slideshowButton.toolTip = "\(L("幻灯片播放 / 暂停")) ⌘⇧P"
        slideshowButton.setAccessibilityLabel(L("幻灯片播放 / 暂停"))
        slideshowButton.refusesFirstResponder = false
        slideshowButton.contentTintColor = UITheme.Colors.textSecondary

        infoButton.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: "信息浮层")
        infoButton.isBordered = false
        infoButton.target = self
        infoButton.action = #selector(infoClicked)
        infoButton.toolTip = L("信息浮层 (I)")
        infoButton.setAccessibilityLabel(L("信息浮层"))
        infoButton.refusesFirstResponder = false
        infoButton.contentTintColor = UITheme.Colors.textSecondary

        thumbnailsButton.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "缩略图")
        thumbnailsButton.isBordered = false
        thumbnailsButton.target = self
        thumbnailsButton.action = #selector(thumbnailsClicked)
        thumbnailsButton.toolTip = "\(L("缩略图")) ⌘T"
        thumbnailsButton.setAccessibilityLabel(L("显示/隐藏缩略图"))
        thumbnailsButton.refusesFirstResponder = false
        thumbnailsButton.contentTintColor = UITheme.Colors.textSecondary

        let stack = NSStackView(views: [
            sizeLabel, separator(), zoomOut, percentButton, zoomIn, separator(),
            fit, actual, separator(), rotateLeft, rotateRight, slideshowButton, infoButton, separator(), thumbnailsButton,
        ])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 7
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)
        setAccessibilityLabel(L("缩放工具栏"))
        sizeLabel.setAccessibilityLabel(L("图片尺寸"))
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        contentStack = stack
    }

    required init?(coder: NSCoder) { fatalError("不支持从 nib 加载") }

    func setCompactWidth(_ width: CGFloat) {
        let hideSecondary = width < 760
        sizeLabel.isHidden = width < 820
        rotateLeftButton?.isHidden = hideSecondary
        rotateRightButton?.isHidden = hideSecondary
        slideshowButton.isHidden = hideSecondary
    }

    var accessibilityLabelsForTesting: [String] {
        [fitButton, actualButton, zoomOutButton, zoomInButton, rotateLeftButton, rotateRightButton,
         slideshowButton, infoButton, thumbnailsButton, percentButton].compactMap { $0?.accessibilityLabel() }
    }

    var compactStateForTesting: (sizeHidden: Bool, rotateHidden: Bool) {
        (sizeLabel.isHidden, rotateLeftButton?.isHidden ?? false)
    }

    func applyLanguage() {
        fitButton?.title = L("适应窗口")
        fitButton?.toolTip = "\(L("适应窗口")) ⌘0"
        actualButton?.toolTip = "1:1 ⌘1"
        zoomOutButton?.toolTip = "\(L("缩小")) ⌘−"
        zoomInButton?.toolTip = "\(L("放大")) ⌘+"
        rotateLeftButton?.toolTip = "\(L("向左旋转 90°")) ⇧⌘R"
        rotateRightButton?.toolTip = "\(L("向右旋转 90°")) ⌘R"
        infoButton.toolTip = L("信息浮层 (I)")
        infoButton.setAccessibilityLabel(L("信息浮层"))
        infoButton.refusesFirstResponder = false
        thumbnailsButton.toolTip = "\(L("缩略图")) ⌘T"
        thumbnailsButton.setAccessibilityLabel(L("显示/隐藏缩略图"))
        thumbnailsButton.refusesFirstResponder = false
        percentButton.toolTip = L("缩放比例（点击选择预设）")
        percentButton.setAccessibilityLabel(L("缩放比例"))
        percentButton.setAccessibilityHelp(L("点击选择预设比例"))
        percentButton.refusesFirstResponder = false
    }

    func setInfoOverlayState(visible: Bool) {
        infoButton.contentTintColor = visible ? UITheme.Colors.accent : UITheme.Colors.textSecondary
    }

    func setSlideshowState(active: Bool, paused: Bool) {
        let symbol = (active && !paused) ? "pause.fill" : "play.fill"
        slideshowButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "幻灯片")
        slideshowButton.contentTintColor = active
            ? UITheme.Colors.accent
            : UITheme.Colors.textSecondary
        slideshowButton.toolTip = "\(L("幻灯片播放 / 暂停")) ⌘⇧P"
    }

    func update(percentage: Int, pixelSize: NSSize, thumbnailsVisible: Bool) {
        percentButton.title = "\(max(1, percentage))%"
        sizeLabel.stringValue = (pixelSize.width > 0 && pixelSize.height > 0)
            ? "\(Int(pixelSize.width))×\(Int(pixelSize.height))"
            : "—"
        thumbnailsButton.state = thumbnailsVisible ? .on : .off
        thumbnailsButton.contentTintColor = thumbnailsVisible
            ? UITheme.Colors.accent
            : UITheme.Colors.textSecondary
    }

    private func iconButton(_ symbol: String, _ tooltip: String, _ action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) ?? NSImage()
        let button = NSButton(image: image, target: self, action: action)
        button.isBordered = false
        button.toolTip = tooltip
        button.contentTintColor = UITheme.Colors.textSecondary
        button.setAccessibilityLabel(tooltip)
        button.setAccessibilityHelp(tooltip)
        button.refusesFirstResponder = false
        return button
    }

    private func textButton(_ title: String, _ tooltip: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.isBordered = false
        button.font = UITheme.Fonts.caption
        button.contentTintColor = UITheme.Colors.textSecondary
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        button.setAccessibilityHelp(tooltip)
        button.refusesFirstResponder = false
        return button
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 1).isActive = true
        box.heightAnchor.constraint(equalToConstant: 18).isActive = true
        return box
    }

    @objc private func zoomOutClicked() { onZoomOut?() }
    @objc private func zoomInClicked() { onZoomIn?() }
    @objc private func fitClicked() { onFit?() }
    @objc private func actualClicked() { onActual?() }
    @objc private func rotateLeftClicked() { onRotateLeft?() }
    @objc private func rotateRightClicked() { onRotateRight?() }
    @objc private func thumbnailsClicked() { onToggleThumbnails?() }
    @objc private func slideshowClicked() { onToggleSlideshow?() }
    @objc private func infoClicked() { onToggleInfoOverlay?() }
    @objc private func percentClicked() { onPercentMenu?(percentButton) }
}

