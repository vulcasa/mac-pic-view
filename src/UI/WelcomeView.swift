import AppKit

// MARK: - 欢迎页（白色背景）

final class WelcomeView: NSView {
    private(set) var localizedTitleForTesting = ""

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)
        setupContent()
        setAccessibilityLabel(L("看图欢迎页"))
        setAccessibilityHelp(L("可拖入图片或文件夹，或按 ⌘O 打开"))
    }

    func applyLanguage() {
        subviews.forEach { $0.removeFromSuperview() }
        setupContent()
        needsLayout = true
    }

    func refreshAppearance() {
        layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)
        // 卡片/文字颜色是创建时解析的，外观切换时重建一次内容
        subviews.forEach { $0.removeFromSuperview() }
        setupContent()
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func setupContent() {
        let iconView = NSImageView()
        iconView.image = WelcomeView.appIcon
        iconView.imageScaling = .scaleProportionallyUpOrDown

        let title = WelcomeView.label(L("看图"), font: UITheme.Fonts.display, color: UITheme.Colors.textPrimary)
        title.setAccessibilityLabel(L("看图"))
        localizedTitleForTesting = title.stringValue
        let subtitle = WelcomeView.label(L("轻量本地图片浏览"), font: UITheme.Fonts.body, color: UITheme.Colors.textSecondary)
        let card = WelcomeView.makeCard()
        let dragHint = WelcomeView.label(L("也可以把图片或文件夹拖进窗口"), font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        let keyHint = WelcomeView.label(L("← → 切换图片    F 全屏    Esc 退出"), font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        let featureHint = WelcomeView.label(L("[ ] 旋转    滚轮缩放    双击 适应/1:1    ⌘T 缩略图    ⌘I 简介"), font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)

        let stack = NSStackView(views: [iconView, title, subtitle, card, dragHint, keyHint, featureHint])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.setCustomSpacing(22, after: iconView)
        stack.setCustomSpacing(6, after: title)
        stack.setCustomSpacing(30, after: subtitle)
        stack.setCustomSpacing(24, after: card)
        stack.setCustomSpacing(6, after: dragHint)
        stack.setCustomSpacing(4, after: keyHint)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 128),
            iconView.heightAnchor.constraint(equalToConstant: 128),
            card.widthAnchor.constraint(equalToConstant: 300),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -14),
        ])
    }

    required init?(coder: NSCoder) { fatalError("不支持从 nib 加载") }

    private static var appIcon: NSImage? {
        if let path = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
           let image = NSImage(contentsOfFile: path) {
            return image
        }
        return NSApp.applicationIconImage
    }

    private static func label(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.alignment = .center
        return field
    }

    private static func makeRow(_ title: String, _ shortcut: String) -> NSView {
        let row = NSView()
        let name = NSTextField(labelWithString: title)
        name.font = UITheme.Fonts.body
        name.textColor = UITheme.Colors.textPrimary
        let key = NSTextField(labelWithString: shortcut)
        key.font = UITheme.Fonts.number
        key.textColor = UITheme.Colors.textSecondary
        for label in [name, key] {
            label.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(label)
        }
        NSLayoutConstraint.activate([
            name.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            name.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            key.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            key.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            row.heightAnchor.constraint(equalToConstant: 22),
        ])
        return row
    }

    private static func makeCard() -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.card)
        card.layer?.cornerRadius = UITheme.Radius.card

        let rows: [NSView] = [
            makeRow(L("打开文件…"), "⌘O"),
            makeRow(L("打开目录…"), "⇧⌘O"),
            makeRow(L("关闭窗口"), "⌘W"),
        ]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])
        return card
    }
}

