import AppKit

// MARK: - 全局 UI 设计令牌（颜色 / 字阶 / 间距，所有自绘界面统一引用）

enum UITheme {
    enum Colors {
        private static func dynamic(_ light: NSColor, _ dark: NSColor, _ name: String) -> NSColor {
            NSColor(name: NSColor.Name(name)) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            }
        }

        static let background = dynamic(.white, NSColor(calibratedWhite: 0.105, alpha: 1), "pv.background")
        static let card = dynamic(NSColor(calibratedWhite: 0.965, alpha: 1),
                                  NSColor(calibratedWhite: 0.17, alpha: 1), "pv.card")
        static let textPrimary = dynamic(NSColor(calibratedWhite: 0.11, alpha: 1),
                                         NSColor(calibratedWhite: 0.93, alpha: 1), "pv.textPrimary")
        static let textSecondary = dynamic(NSColor(calibratedWhite: 0.42, alpha: 1),
                                           NSColor(calibratedWhite: 0.68, alpha: 1), "pv.textSecondary")
        static let textTertiary = dynamic(NSColor(calibratedWhite: 0.60, alpha: 1),
                                          NSColor(calibratedWhite: 0.50, alpha: 1), "pv.textTertiary")
        static let separator = dynamic(NSColor(calibratedWhite: 0.90, alpha: 1),
                                       NSColor(calibratedWhite: 0.30, alpha: 1), "pv.separator")
        static let accent = NSColor.controlAccentColor
        static let hover = dynamic(NSColor(calibratedWhite: 0.0, alpha: 0.05),
                                   NSColor(calibratedWhite: 1.0, alpha: 0.09), "pv.hover")
        static let checkerLight = dynamic(NSColor(calibratedWhite: 0.97, alpha: 1),
                                          NSColor(calibratedWhite: 0.25, alpha: 1), "pv.checkerLight")
        static let checkerDark = dynamic(NSColor(calibratedWhite: 0.85, alpha: 1),
                                         NSColor(calibratedWhite: 0.18, alpha: 1), "pv.checkerDark")
        static let thumbnailBackground = dynamic(NSColor(calibratedWhite: 0.90, alpha: 1),
                                                 NSColor(calibratedWhite: 0.14, alpha: 1), "pv.thumbnailBackground")
        static let overlayBackground = dynamic(NSColor(calibratedWhite: 1.0, alpha: 0.90),
                                               NSColor(calibratedWhite: 0.08, alpha: 0.92), "pv.overlay")
    }

    static func cgColor(_ color: NSColor) -> CGColor {
        var result = color.cgColor
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            result = color.cgColor
        }
        return result
    }

    static var isDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// 只允许这 6 档字号，禁止页面里手写任意 size（grep 检查 NSFont 不得裸用）
    enum Fonts {
        static let display = NSFont.systemFont(ofSize: 22, weight: .semibold)
        static let title = NSFont.systemFont(ofSize: 17, weight: .semibold)
        static let section = NSFont.systemFont(ofSize: 13, weight: .semibold)
        static let body = NSFont.systemFont(ofSize: 13)
        static let caption = NSFont.systemFont(ofSize: 11)
        static let number = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    }

    static var reduceMotionOverride: Bool?

    static var shouldReduceMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let card: CGFloat = 12
        static let button: CGFloat = 14
        static let field: CGFloat = 8
    }

    enum Size {
        static let buttonHeight: CGFloat = 28
        static let icon: CGFloat = 16
        static let panelWidth: CGFloat = 380
    }

    // MARK: 常用控件

    static func label(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.alignment = .center
        return field
    }

    static func softButton(title: String, target: Any?, action: Selector?) -> PillButton {
        PillButton(title: title, primary: false, target: target, action: action)
    }

    static func primaryButton(title: String, target: Any?, action: Selector?) -> PillButton {
        PillButton(title: title, primary: true, target: target, action: action)
    }
}

/// 自动跟随外观刷新背景色的容器视图
final class ThemedBackgroundView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)
    }

    required init?(coder: NSCoder) { fatalError("不支持从 nib 加载") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)
        needsDisplay = true
    }
}

/// 统一风格的胶囊按钮：无边框、圆角 14、主/次两种
final class PillButton: NSButton {
    private let isPrimary: Bool
    private var hoverArea: NSTrackingArea?

    init(title: String, primary: Bool, target: Any?, action: Selector?) {
        isPrimary = primary
        super.init(frame: .zero)
        self.target = target as AnyObject?
        self.action = action
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = UITheme.Radius.button
        layer?.backgroundColor = UITheme.cgColor(normalBackground)
        if !primary {
            layer?.borderWidth = 1
            layer?.borderColor = UITheme.cgColor(UITheme.Colors.separator)
        }
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: UITheme.Fonts.body,
            .foregroundColor: primary ? NSColor.white : UITheme.Colors.textPrimary,
        ])
        setAccessibilityLabel(title)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: UITheme.Size.buttonHeight).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("不支持从 nib 加载") }

    private var normalBackground: NSColor {
        isPrimary ? UITheme.Colors.accent : UITheme.Colors.card
    }

    private var hoverBackground: NSColor {
        if isPrimary {
            return UITheme.Colors.accent.blended(withFraction: 0.12, of: .black) ?? UITheme.Colors.accent
        }
        return UITheme.isDark
            ? (UITheme.Colors.card.blended(withFraction: 0.08, of: .white) ?? UITheme.Colors.card)
            : (UITheme.Colors.card.blended(withFraction: 0.06, of: .black) ?? UITheme.Colors.card)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: max(88, attributedTitle.size().width + 32), height: UITheme.Size.buttonHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = UITheme.cgColor(hoverBackground)
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = UITheme.cgColor(normalBackground)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = UITheme.cgColor(normalBackground)
        layer?.borderColor = UITheme.cgColor(UITheme.Colors.separator)
    }
}

