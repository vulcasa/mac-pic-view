import AppKit

/// 图片信息浮层（左上角半透明卡片，不接收鼠标事件）
final class InfoOverlayView: NSView {
    private let nameLabel = UITheme.label("", font: UITheme.Fonts.section, color: UITheme.Colors.textPrimary)
    private let metaLabel = UITheme.label("", font: UITheme.Fonts.number, color: UITheme.Colors.textSecondary)
    private let exifLabel = UITheme.label("", font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
    private let hintLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.overlayBackground)
        setAccessibilityElement(true)
        setAccessibilityLabel(L("图片信息浮层"))
        layer?.cornerRadius = UITheme.Radius.card
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = UITheme.cgColor(UITheme.Colors.separator)
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.10
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -2)

        for label in [nameLabel, metaLabel, exifLabel, hintLabel] {
            label.alignment = .left
            label.lineBreakMode = .byTruncatingMiddle
            label.cell?.backgroundStyle = .normal
        }
        hintLabel.font = UITheme.Fonts.caption
        hintLabel.textColor = UITheme.Colors.textTertiary
        hintLabel.stringValue = L("按 I 关闭")
        nameLabel.maximumNumberOfLines = 1
        exifLabel.maximumNumberOfLines = 2
        exifLabel.cell?.wraps = true

        let stack = NSStackView(views: [nameLabel, metaLabel, exifLabel, hintLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = UITheme.Spacing.xs
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 220),
        ])
    }

    required init?(coder: NSCoder) { fatalError("不支持从 nib 加载") }

    func applyLanguage() {
        hintLabel.stringValue = L("按 I 关闭")
    }

    func refreshAppearance() {
        layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.overlayBackground)
        layer?.borderColor = UITheme.cgColor(UITheme.Colors.separator)
        nameLabel.textColor = UITheme.Colors.textPrimary
        metaLabel.textColor = UITheme.Colors.textSecondary
        exifLabel.textColor = UITheme.Colors.textTertiary
        hintLabel.textColor = UITheme.Colors.textTertiary
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func update(name: String, meta: String, exif: String) {
        nameLabel.stringValue = name
        metaLabel.stringValue = meta
        exifLabel.stringValue = exif.isEmpty ? L("无 EXIF 信息") : exif
    }

    var textForTesting: String {
        [nameLabel.stringValue, metaLabel.stringValue, exifLabel.stringValue].joined(separator: "\n")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

