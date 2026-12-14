// PicView —— 极简本地看图器（macOS / AppKit，单文件，无第三方依赖）
//
// 需求对应：
//   1. 简单、轻量：单文件 ~300 行，纯 AppKit；二进制 < 200KB
//   2. 递归读取目录内所有图片（含任意层子目录）
//   3. ←/→ 切换上一张/下一张（到头/到尾停住，长按连续）
//   4. 默认不留浏览记录：设置可持久化；最近文件/路径需在设置里显式开启
//   5. 多格式：jpg/png/gif(动图)/heic/webp/avif/tiff/bmp/ico/psd… 由 ImageIO 解码
//
// 界面：启动显示白色欢迎页（菜单：文件 → 打开文件… / 打开目录… / 关闭），照片区域白底
// 构建：./build.sh
// 使用：双击 /Applications/PicView.app，菜单或拖拽打开；也可命令行传路径
// 自检：dist/PicView.app/Contents/MacOS/PicView --scan <dir>
//       dist/PicView.app/Contents/MacOS/PicView --selftest <dir>

import AppKit
import CoreServices
import ImageIO
import UniformTypeIdentifiers

// MARK: - 支持的图片扩展名（ImageIO 能解码的常见格式）

let supportedImageExtensions: Set<String> = [
    "jpg", "jpeg", "jpe", "png", "gif", "bmp", "dib",
    "tif", "tiff", "heic", "heif", "webp", "avif",
    "ico", "icns", "psd", "tga", "jp2", "j2k", "exr", "hdr", "dng",
]

// MARK: - 可取消加载令牌

final class CancellationToken {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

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

    static func iconButton(symbol: String, tooltip: String, target: Any?, action: Selector?) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) ?? NSImage()
        let button = NSButton(image: image, target: target, action: action)
        button.isBordered = false
        button.toolTip = tooltip
        button.contentTintColor = Colors.textSecondary
        return button
    }

    static func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return box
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
        return UITheme.Colors.card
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

// MARK: - 多语言（zh-Hans / zh-Hant / ja / en / ru）

enum AppAppearance: Int, CaseIterable {
    case system = 0
    case light = 1
    case dark = 2

    var displayName: String {
        switch self {
        case .system: return L("跟随系统")
        case .light: return L("浅色")
        case .dark: return L("深色")
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum AppLanguage: Int, CaseIterable {
    case system = 0
    case zhHans = 1
    case zhHant = 2
    case ja = 3
    case en = 4
    case ru = 5

    var code: String {
        switch self {
        case .system: return "system"
        case .zhHans: return "zh-Hans"
        case .zhHant: return "zh-Hant"
        case .ja: return "ja"
        case .en: return "en"
        case .ru: return "ru"
        }
    }

    var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .ja: return "日本語"
        case .en: return "English"
        case .ru: return "Русский"
        }
    }
}

enum Localization {
    static let preferenceKey = "local.picview.language"
    private(set) static var selected: AppLanguage = loadSelected()

    static var resolved: AppLanguage {
        if selected != .system { return selected }
        let preferred = Locale.preferredLanguages.first ?? "en"
        if preferred.hasPrefix("zh-Hant") || preferred.hasPrefix("zh-TW") || preferred.hasPrefix("zh-HK") {
            return .zhHant
        }
        if preferred.hasPrefix("zh") { return .zhHans }
        if preferred.hasPrefix("ja") { return .ja }
        if preferred.hasPrefix("ru") { return .ru }
        if preferred.hasPrefix("en") { return .en }
        return .en
    }

    static var isChinese: Bool { resolved == .zhHans || resolved == .zhHant }

    static func t(_ key: String) -> String {
        guard resolved != .zhHans else { return key }
        return translations[resolved.code]?[key] ?? extraTranslations[resolved.code]?[key] ?? key
    }

    static func set(_ language: AppLanguage) {
        selected = language
        if language == .system {
            UserDefaults.standard.removeObject(forKey: preferenceKey)
        } else {
            UserDefaults.standard.set(language.code, forKey: preferenceKey)
        }
    }

    /// 自检时使用：只改内存，不写 UserDefaults
    static func setForTesting(_ language: AppLanguage) {
        selected = language
    }

    private static func loadSelected() -> AppLanguage {
        if let override = ProcessInfo.processInfo.environment["PICVIEW_LANG"] {
            switch override {
            case "zh-Hans": return .zhHans
            case "zh-Hant": return .zhHant
            case "ja": return .ja
            case "en": return .en
            case "ru": return .ru
            default: break
            }
        }
        guard let code = UserDefaults.standard.string(forKey: preferenceKey) else { return .system }
        switch code {
        case "zh-Hans": return .zhHans
        case "zh-Hant": return .zhHant
        case "ja": return .ja
        case "en": return .en
        case "ru": return .ru
        default: return .system
        }
    }

    private static let extraTranslations: [String: [String: String]] = [
        "zh-Hant": ["原图": "原圖", "秒": "秒", "隐藏缩略图": "隱藏縮圖", "显示缩略图": "顯示縮圖",
                    "顺时针旋转 90°": "順時針旋轉 90°", "原比例": "原比例", "缩放比例（点击选择预设）": "縮放比例（點擊選擇預設）",
                    "米": "公尺", "像素": "像素", "bit/通道": "bit/通道", "镜头": "鏡頭", "闪光灯": "閃光燈", "自动": "自動", "手动": "手動",
            "数字化时间": "數位化時間", "张图片": "張圖片",
            "未闪光": "未閃光", "闪光": "閃光", "闪光（未检测到回光）": "閃光（未偵測到回光）", "强制闪光": "強制閃光",
            "强制闪光（已闪光）": "強制閃光（已閃光）", "自动闪光（已闪光）": "自動閃光（已閃光）", "自动闪光（未闪光）": "自動閃光（未閃光）",
            "无闪光灯功能": "無閃光燈功能", "防红眼闪光": "防紅眼閃光", "防红眼闪光（未检测到回光）": "防紅眼閃光（未偵測到回光）",
            "强制防红眼闪光": "強制防紅眼閃光", "强制闪光 + 防红眼": "強制閃光 + 防紅眼", "自动防红眼（已闪光）": "自動防紅眼（已閃光）",
            "自动防红眼（未闪光）": "自動防紅眼（未閃光）", "未定义": "未定義", "程序自动": "程式自動", "光圈优先": "光圈優先",
            "快门优先": "快門優先", "创意程序": "創意程式", "动作程序": "動作程式", "人像模式": "人像模式", "风景模式": "風景模式",
            "未知": "未知", "平均测光": "平均測光", "中央重点测光": "中央重點測光", "点测光": "點測光", "多点测光": "多點測光",
            "评价测光": "評價測光", "局部测光": "局部測光", "正常": "正常", "水平翻转": "水平翻轉", "旋转 180°": "旋轉 180°",
            "垂直翻转": "垂直翻轉", "镜像并旋转 90°": "鏡像並旋轉 90°", "旋转 90°": "旋轉 90°", "镜像并旋转 270°": "鏡像並旋轉 270°", "旋转 270°": "旋轉 270°",
            "设置": "設定", "通用": "一般", "快捷键": "快速鍵", "隐私与记录": "隱私與記錄", "默认背景": "預設背景",
            "显示缩略图条": "顯示縮圖列", "缩略图大小": "縮圖大小", "显示语言": "顯示語言",
            "切换语言后设置窗口会关闭，重新打开即可看到新语言。": "切換語言後設定視窗會關閉，重新開啟即可看到新語言。",
            "记住上次打开的文件夹": "記住上次開啟的資料夾", "记录最近打开的文件/文件夹": "記錄最近開啟的檔案/資料夾",
            "启动时恢复上次查看的图片": "啟動時恢復上次檢視的圖片", "最近记录：%d 条": "最近記錄：%d 筆",
            "清空浏览记录": "清除瀏覽記錄", "默认不记录任何浏览路径或历史；只有勾选后才会保存在本机。": "預設不記錄任何瀏覽路徑或歷史；只有勾選後才會儲存在本機。",
            "关于面板": "關於面板", "打印…": "列印…", "导出…": "匯出…", "导出": "匯出", "保存…": "儲存…",
            "复制到剪贴板": "拷貝到剪貼簿", "复制为图片": "拷貝為圖片", "修改": "修改", "按下新键…": "按下新按鍵…",
            "重置快捷键": "重設快速鍵", "菜单栏显示的快捷键不变；这里修改的是应用内按键。": "選單列顯示的快速鍵不變；此處修改的是應用程式內按鍵。",
            "恢复默认设置": "恢復預設設定", "菜单栏会显示自定义按键；⌘ 快捷键保持不变。": "選單列會顯示自訂按鍵；⌘ 快速鍵保持不變。", "文件夹已空": "資料夾已空", "外观": "外觀", "浅色": "淺色", "深色": "深色"],
        "ja": ["原图": "元画像", "秒": "秒", "隐藏缩略图": "サムネイルを隠す", "显示缩略图": "サムネイルを表示",
               "顺时针旋转 90°": "時計回りに 90° 回転", "原比例": "元の比率", "缩放比例（点击选择预设）": "ズーム倍率（クリックでプリセット）",
               "米": "m", "像素": "ピクセル", "bit/通道": "bit/チャンネル", "镜头": "レンズ", "闪光灯": "ストロボ", "自动": "自動", "手动": "マニュアル",
               "数字化时间": "デジタル化日時", "张图片": "枚",
               "未闪光": "発光なし", "闪光": "発光", "闪光（未检测到回光）": "発光（戻り光なし）", "强制闪光": "強制発光",
               "强制闪光（已闪光）": "強制発光（発光）", "自动闪光（已闪光）": "自動発光（発光）", "自动闪光（未闪光）": "自動発光（非発光）",
               "无闪光灯功能": "ストロボ機能なし", "防红眼闪光": "赤目軽減発光", "防红眼闪光（未检测到回光）": "赤目軽減発光（戻り光なし）",
               "强制防红眼闪光": "強制赤目軽減発光", "强制闪光 + 防红眼": "強制発光＋赤目軽減", "自动防红眼（已闪光）": "自動赤目軽減（発光）",
               "自动防红眼（未闪光）": "自動赤目軽減（非発光）", "未定义": "未定義", "程序自动": "プログラムAE", "光圈优先": "絞り優先",
               "快门优先": "シャッター優先", "创意程序": "クリエイティブ", "动作程序": "アクション", "人像模式": "ポートレート", "风景模式": "風景",
               "未知": "不明", "平均测光": "平均測光", "中央重点测光": "中央重点測光", "点测光": "スポット測光", "多点测光": "マルチ測光",
               "评价测光": "評価測光", "局部测光": "部分測光", "正常": "正常", "水平翻转": "左右反転", "旋转 180°": "180° 回転",
               "垂直翻转": "上下反転", "镜像并旋转 90°": "鏡像＋90° 回転", "旋转 90°": "90° 回転", "镜像并旋转 270°": "鏡像＋270° 回転", "旋转 270°": "270° 回転",
               "设置": "設定", "通用": "一般", "快捷键": "ショートカット", "隐私与记录": "プライバシーと履歴", "默认背景": "デフォルトの背景",
               "显示缩略图条": "サムネイルバーを表示", "缩略图大小": "サムネイルサイズ", "显示语言": "表示言語",
               "切换语言后设置窗口会关闭，重新打开即可看到新语言。": "言語を切り替えると設定ウィンドウが閉じます。再度開いてください。",
               "记住上次打开的文件夹": "前回のフォルダを記憶", "记录最近打开的文件/文件夹": "最近開いたファイル/フォルダを記録",
               "启动时恢复上次查看的图片": "起動時に前回の画像を復元", "最近记录：%d 条": "最近の記録：%d 件",
               "清空浏览记录": "閲覧履歴を消去", "默认不记录任何浏览路径或历史；只有勾选后才会保存在本机。": "既定では閲覧パスや履歴を記録しません。チェック時のみ本機に保存します。",
               "关于面板": "アプリ情報", "打印…": "プリント…", "导出…": "書き出す…", "导出": "書き出す", "保存…": "保存…",
               "复制到剪贴板": "クリップボードへコピー", "复制为图片": "画像としてコピー", "修改": "変更", "按下新键…": "新しいキーを押す…",
               "重置快捷键": "ショートカットをリセット", "菜单栏显示的快捷键不变；这里修改的是应用内按键。": "メニューバーのショートカットは変わりません。ここではアプリ内キーを変更します。",
               "恢复默认设置": "デフォルトに戻す", "菜单栏会显示自定义按键；⌘ 快捷键保持不变。": "メニューバーにカスタムキーが表示されます。⌘ ショートカットは変わりません。", "文件夹已空": "フォルダは空です", "外观": "外観", "浅色": "ライト", "深色": "ダーク"],
        "en": ["原图": "Original", "秒": "s", "隐藏缩略图": "Hide Thumbnails", "显示缩略图": "Show Thumbnails",
               "顺时针旋转 90°": "Rotate Clockwise 90°", "原比例": "Original Size", "缩放比例（点击选择预设）": "Zoom (click for presets)",
               "米": "m", "像素": "pixels", "bit/通道": "bit/channel", "镜头": "Lens", "闪光灯": "Flash", "自动": "Auto", "手动": "Manual",
               "数字化时间": "Digitized", "张图片": "images",
               "未闪光": "Did not fire", "闪光": "Fired", "闪光（未检测到回光）": "Fired, no return light", "强制闪光": "Forced flash",
               "强制闪光（已闪光）": "Forced flash, fired", "自动闪光（已闪光）": "Auto flash, fired", "自动闪光（未闪光）": "Auto flash, did not fire",
               "无闪光灯功能": "No flash function", "防红眼闪光": "Red-eye reduction", "防红眼闪光（未检测到回光）": "Red-eye reduction, no return light",
               "强制防红眼闪光": "Forced red-eye reduction", "强制闪光 + 防红眼": "Forced flash + red-eye", "自动防红眼（已闪光）": "Auto red-eye, fired",
               "自动防红眼（未闪光）": "Auto red-eye, did not fire", "未定义": "Undefined", "程序自动": "Program AE", "光圈优先": "Aperture priority",
               "快门优先": "Shutter priority", "创意程序": "Creative program", "动作程序": "Action program", "人像模式": "Portrait", "风景模式": "Landscape",
               "未知": "Unknown", "平均测光": "Average", "中央重点测光": "Center-weighted", "点测光": "Spot", "多点测光": "Multi-point",
               "评价测光": "Evaluative", "局部测光": "Partial", "正常": "Normal", "水平翻转": "Flip horizontal", "旋转 180°": "Rotate 180°",
               "垂直翻转": "Flip vertical", "镜像并旋转 90°": "Mirror + rotate 90°", "旋转 90°": "Rotate 90°", "镜像并旋转 270°": "Mirror + rotate 270°", "旋转 270°": "Rotate 270°",
               "设置": "Settings", "通用": "General", "隐私与记录": "Privacy & Records", "默认背景": "Default Background",
               "显示缩略图条": "Show thumbnail bar", "缩略图大小": "Thumbnail size", "显示语言": "Display language",
               "切换语言后设置窗口会关闭，重新打开即可看到新语言。": "Changing the language closes this window; reopen it to see the new language.",
               "记住上次打开的文件夹": "Remember last folder", "记录最近打开的文件/文件夹": "Record recently opened files/folders",
               "启动时恢复上次查看的图片": "Restore last viewed image on launch", "最近记录：%d 条": "Recent records: %d",
               "清空浏览记录": "Clear browsing records", "默认不记录任何浏览路径或历史；只有勾选后才会保存在本机。": "By default no browsing paths or history are recorded. They are stored locally only when enabled.",
               "关于面板": "About panel", "打印…": "Print…", "导出…": "Export…", "导出": "Export", "保存…": "Save…",
               "复制到剪贴板": "Copy to Clipboard", "复制为图片": "Copy as Image", "快捷键": "Shortcuts", "修改": "Change", "按下新键…": "Press a new key…",
               "重置快捷键": "Reset shortcuts", "菜单栏显示的快捷键不变；这里修改的是应用内按键。": "Menu shortcuts stay unchanged; this changes in-app keys.",
               "恢复默认设置": "Reset to Defaults", "菜单栏会显示自定义按键；⌘ 快捷键保持不变。": "Menu bar will show custom keys; ⌘ shortcuts stay unchanged.", "文件夹已空": "Folder is empty", "外观": "Appearance", "浅色": "Light", "深色": "Dark"],
        "ru": ["原图": "Оригинал", "秒": "с", "隐藏缩略图": "Скрыть миниатюры", "显示缩略图": "Показать миниатюры",
               "顺时针旋转 90°": "Повернуть по часовой на 90°", "原比例": "Исходный размер", "缩放比例（点击选择预设）": "Масштаб (нажмите для пресетов)",
               "米": "м", "像素": "пикс.", "bit/通道": "бит/канал", "镜头": "Объектив", "闪光灯": "Вспышка", "自动": "Авто", "手动": "Вручную",
               "数字化时间": "Оцифровано", "张图片": "изображений",
               "未闪光": "Не сработала", "闪光": "Сработала", "闪光（未检测到回光）": "Сработала, без отражения", "强制闪光": "Принудительная вспышка",
               "强制闪光（已闪光）": "Принудительная, сработала", "自动闪光（已闪光）": "Авто, сработала", "自动闪光（未闪光）": "Авто, не сработала",
               "无闪光灯功能": "Без вспышки", "防红眼闪光": "Подавление эффекта красных глаз", "防红眼闪光（未检测到回光）": "Подавление красных глаз, без отражения",
               "强制防红眼闪光": "Принудительное подавление красных глаз", "强制闪光 + 防红眼": "Принудительная вспышка + красные глаза",
               "自动防红眼（已闪光）": "Авто красные глаза, сработала", "自动防红眼（未闪光）": "Авто красные глаза, не сработала",
               "未定义": "Не задано", "程序自动": "Программный AE", "光圈优先": "Приоритет диафрагмы", "快门优先": "Приоритет выдержки",
               "创意程序": "Творческая программа", "动作程序": "Спортивная программа", "人像模式": "Портрет", "风景模式": "Пейзаж",
               "未知": "Неизвестно", "平均测光": "Средний", "中央重点测光": "Центрально-взвешенный", "点测光": "Точечный", "多点测光": "Многоточечный",
               "评价测光": "Оценочный", "局部测光": "Частичный", "正常": "Нормально", "水平翻转": "Отразить по горизонтали", "旋转 180°": "Поворот 180°",
               "垂直翻转": "Отразить по вертикали", "镜像并旋转 90°": "Зеркало + поворот 90°", "旋转 90°": "Поворот 90°", "镜像并旋转 270°": "Зеркало + поворот 270°", "旋转 270°": "Поворот 270°",
               "设置": "Настройки", "通用": "Общие", "隐私与记录": "Конфиденциальность и записи", "默认背景": "Фон по умолчанию",
               "显示缩略图条": "Показывать панель миниатюр", "缩略图大小": "Размер миниатюр", "显示语言": "Язык интерфейса",
               "切换语言后设置窗口会关闭，重新打开即可看到新语言。": "После смены языка окно настроек закроется — откройте его снова.",
               "记住上次打开的文件夹": "Запоминать последнюю папку", "记录最近打开的文件/文件夹": "Записывать недавние файлы/папки",
               "启动时恢复上次查看的图片": "Восстанавливать последнее изображение при запуске", "最近记录：%d 条": "Недавние записи: %d",
               "清空浏览记录": "Очистить историю просмотров", "默认不记录任何浏览路径或历史；只有勾选后才会保存在本机。": "По умолчанию пути и история не записываются. Они сохраняются локально только при включении.",
               "关于面板": "О программе", "打印…": "Печать…", "导出…": "Экспорт…", "导出": "Экспорт", "保存…": "Сохранить…",
               "复制到剪贴板": "Копировать в буфер", "复制为图片": "Копировать как изображение",
               "快捷键": "Горячие клавиши", "修改": "Изменить", "按下新键…": "Нажмите новую клавишу…",
               "重置快捷键": "Сбросить горячие клавиши", "菜单栏显示的快捷键不变；这里修改的是应用内按键。": "Сочетания в меню не меняются; здесь настраиваются клавиши приложения.",
               "恢复默认设置": "Сбросить настройки", "菜单栏会显示自定义按键；⌘ 快捷键保持不变。": "В меню отображаются пользовательские клавиши; сочетания ⌘ не меняются.", "文件夹已空": "Папка пуста", "外观": "Оформление", "浅色": "Светлая", "深色": "Тёмная"],
    ]

    private static let translations: [String: [String: String]] = [
        "zh-Hant": [
            "关于 看图": "關於 看圖", "隐藏 看图": "隱藏 看圖", "退出 看图": "結束 看圖",
            "文件": "檔案", "显示": "顯示", "打开文件…": "開啟檔案…", "打开目录…": "開啟資料夾…",
            "另存为…": "另存為…", "复制为 PNG": "拷貝為 PNG", "复制为 JPEG": "拷貝為 JPEG",
            "关闭": "關閉", "显示简介": "顯示簡介", "信息浮层 (I)": "資訊浮層 (I)",
            "放大": "放大", "缩小": "縮小", "适应窗口": "符合視窗", "实际大小 (100%)": "實際大小 (100%)",
            "向左旋转 90°": "向左旋轉 90°", "向右旋转 90°": "向右旋轉 90°", "背景": "背景",
            "自动（透明图用棋盘格）": "自動（透明圖用棋盤格）", "白色": "白色", "黑色": "黑色", "棋盘格": "棋盤格",
            "缩略图": "縮圖", "点击图片左右边缘翻页": "點擊圖片左右邊緣翻頁",
            "全屏时自动隐藏控制条": "全螢幕時自動隱藏控制列", "幻灯片播放 / 暂停": "幻燈片播放 / 暫停",
            "幻灯片间隔": "幻燈片間隔", "全屏": "全螢幕", "上一张": "上一張", "下一张": "下一張",
            "在访达中显示": "在 Finder 中顯示", "复制图片": "拷貝圖片", "复制路径": "拷貝路徑",
            "复制全部信息": "拷貝全部資訊", "复制版本信息": "拷貝版本資訊", "好": "好", "取消": "取消",
            "另存为": "另存為", "质量": "品質", "按宽高": "依寬高", "按百分比": "依百分比", "像素": "像素",
            "锁定长宽比": "鎖定長寬比", "保留 EXIF 拍摄信息": "保留 EXIF 拍攝資訊",
            "移除 GPS 位置": "移除 GPS 位置", "预计约": "預計約", "按 I 关闭": "按 I 關閉",
            "无 EXIF 信息": "無 EXIF 資訊", "看图": "看圖", "轻量本地图片浏览": "輕量本地圖片瀏覽",
            "关闭窗口": "關閉視窗", "也可以把图片或文件夹拖进窗口": "也可以把圖片或資料夾拖進視窗",
            "← → 切换图片    F 全屏    Esc 退出": "← → 切換圖片    F 全螢幕    Esc 結束",
            "[ ] 旋转    滚轮缩放    双击 适应/1:1    ⌘T 缩略图    ⌘I 简介": "[ ] 旋轉    滾輪縮放    雙擊 符合/1:1    ⌘T 縮圖    ⌘I 簡介",
            "关于": "關於", "版本": "版本", "构建时间": "建置時間", "提交": "提交",
            "在浏览器中打开 GitHub": "在瀏覽器中開啟 GitHub", "选择一张或多张图片": "選擇一張或多張圖片",
            "选择一个图片文件夹（自动包含所有子目录）": "選擇圖片資料夾（自動包含所有子資料夾）",
            "路径不存在：": "路徑不存在：", "这个文件夹（含子目录）里没有找到可显示的图片：": "此資料夾（含子資料夾）中找不到可顯示的圖片：",
            "选中的文件里没有可显示的图片。": "選取的檔案中沒有可顯示的圖片。",
            "简介": "簡介", "大小": "大小", "修改日期": "修改日期", "创建日期": "建立日期",
            "位置": "位置", "图像": "影像", "尺寸": "尺寸", "格式": "格式", "色彩空间": "色彩空間",
            "位深": "位元深度", "EXIF / 拍摄信息": "EXIF / 拍攝資訊", "GPS 信息": "GPS 資訊",
            "纬度": "緯度", "经度": "經度", "海拔": "海拔", "GPS 时间": "GPS 時間",
            "相机品牌": "相機品牌", "相机型号": "相機型號", "软件": "軟體", "拍摄时间": "拍攝時間",
            "快门速度": "快門速度", "光圈 (F)": "光圈 (F)", "焦距 (mm)": "焦距 (mm)",
            "等效焦距 (mm)": "等效焦距 (mm)", "曝光补偿": "曝光補償", "曝光程序": "曝光程式",
            "测光模式": "測光模式", "闪光": "閃光", "白平衡": "白平衡", "方向": "方向",
            "语言": "語言", "跟随系统": "跟隨系統",
        ],
        "ja": [
            "关于 看图": "PicView について", "隐藏 看图": "PicView を隠す", "退出 看图": "PicView を終了",
            "文件": "ファイル", "显示": "表示", "打开文件…": "ファイルを開く…", "打开目录…": "フォルダを開く…",
            "另存为…": "名前を付けて保存…", "复制为 PNG": "PNG としてコピー", "复制为 JPEG": "JPEG としてコピー",
            "关闭": "閉じる", "显示简介": "情報を表示", "信息浮层 (I)": "情報オーバーレイ (I)",
            "放大": "拡大", "缩小": "縮小", "适应窗口": "ウィンドウに合わせる", "实际大小 (100%)": "実際のサイズ (100%)",
            "向左旋转 90°": "左に 90° 回転", "向右旋转 90°": "右に 90° 回転", "背景": "背景",
            "自动（透明图用棋盘格）": "自動（透過画像はチェッカー）", "白色": "白", "黑色": "黒", "棋盘格": "チェッカー",
            "缩略图": "サムネイル", "点击图片左右边缘翻页": "画像の左右端をクリックでページ送り",
            "全屏时自动隐藏控制条": "フルスクリーン時にコントロールを自動非表示",
            "幻灯片播放 / 暂停": "スライドショー 再生 / 一時停止", "幻灯片间隔": "スライドショー間隔",
            "全屏": "フルスクリーン", "上一张": "前へ", "下一张": "次へ",
            "在访达中显示": "Finder に表示", "复制图片": "画像をコピー", "复制路径": "パスをコピー",
            "复制全部信息": "すべての情報をコピー", "复制版本信息": "バージョン情報をコピー",
            "好": "OK", "取消": "キャンセル", "另存为": "保存", "质量": "画質",
            "按宽高": "サイズ指定", "按百分比": "パーセント指定", "像素": "px", "锁定长宽比": "縦横比を固定",
            "保留 EXIF 拍摄信息": "EXIF 情報を保持", "移除 GPS 位置": "GPS 位置を削除", "预计约": "推定",
            "按 I 关闭": "I で閉じる", "无 EXIF 信息": "EXIF 情報なし", "看图": "PicView",
            "轻量本地图片浏览": "軽量ローカル画像ビューア", "关闭窗口": "ウィンドウを閉じる",
            "也可以把图片或文件夹拖进窗口": "画像やフォルダをウィンドウにドラッグできます",
            "← → 切换图片    F 全屏    Esc 退出": "← → 画像切替    F フルスクリーン    Esc 終了",
            "[ ] 旋转    滚轮缩放    双击 适应/1:1    ⌘T 缩略图    ⌘I 简介": "[ ] 回転    スクロールで拡大縮小    ダブルクリック フィット/1:1    ⌘T サムネイル    ⌘I 情報",
            "关于": "このアプリについて", "版本": "バージョン", "构建时间": "ビルド日時", "提交": "コミット",
            "在浏览器中打开 GitHub": "ブラウザで GitHub を開く", "选择一张或多张图片": "画像を選択",
            "选择一个图片文件夹（自动包含所有子目录）": "画像フォルダを選択（サブフォルダも含む）",
            "路径不存在：": "パスが存在しません：", "这个文件夹（含子目录）里没有找到可显示的图片：": "このフォルダ（サブフォルダ含む）に表示できる画像がありません：",
            "选中的文件里没有可显示的图片。": "選択したファイルに表示できる画像がありません。",
            "简介": "情報", "大小": "サイズ", "修改日期": "変更日", "创建日期": "作成日",
            "位置": "場所", "图像": "画像", "尺寸": "サイズ", "格式": "形式", "色彩空间": "色空間",
            "位深": "ビット深度", "EXIF / 拍摄信息": "EXIF / 撮影情報", "GPS 信息": "GPS 情報",
            "纬度": "緯度", "经度": "経度", "海拔": "高度", "GPS 时间": "GPS 時刻",
            "相机品牌": "カメラメーカー", "相机型号": "カメラモデル", "软件": "ソフトウェア", "拍摄时间": "撮影日時",
            "快门速度": "シャッタースピード", "光圈 (F)": "絞り (F)", "焦距 (mm)": "焦点距離 (mm)",
            "等效焦距 (mm)": "35mm 換算 (mm)", "曝光补偿": "露出補正", "曝光程序": "露出プログラム",
            "测光模式": "測光モード", "闪光": "ストロボ", "白平衡": "ホワイトバランス", "方向": "向き",
            "语言": "言語", "跟随系统": "システム設定",
        ],
        "en": [
            "关于 看图": "About PicView", "隐藏 看图": "Hide PicView", "退出 看图": "Quit PicView",
            "文件": "File", "显示": "View", "打开文件…": "Open File…", "打开目录…": "Open Folder…",
            "另存为…": "Save As…", "复制为 PNG": "Copy as PNG", "复制为 JPEG": "Copy as JPEG",
            "关闭": "Close", "显示简介": "Show Info", "信息浮层 (I)": "Info Overlay (I)",
            "放大": "Zoom In", "缩小": "Zoom Out", "适应窗口": "Fit to Window", "实际大小 (100%)": "Actual Size (100%)",
            "向左旋转 90°": "Rotate Left 90°", "向右旋转 90°": "Rotate Right 90°", "背景": "Background",
            "自动（透明图用棋盘格）": "Auto (checkerboard for transparency)", "白色": "White", "黑色": "Black", "棋盘格": "Checkerboard",
            "缩略图": "Thumbnails", "点击图片左右边缘翻页": "Click image edges to turn pages",
            "全屏时自动隐藏控制条": "Auto-hide controls in full screen",
            "幻灯片播放 / 暂停": "Slideshow Play / Pause", "幻灯片间隔": "Slideshow Interval", "全屏": "Full Screen",
            "上一张": "Previous", "下一张": "Next", "在访达中显示": "Reveal in Finder",
            "复制图片": "Copy Image", "复制路径": "Copy Path", "复制全部信息": "Copy All Info",
            "复制版本信息": "Copy Version Info", "好": "OK", "取消": "Cancel", "另存为": "Save As",
            "质量": "Quality", "按宽高": "By Size", "按百分比": "By Percent", "像素": "px",
            "锁定长宽比": "Lock aspect ratio", "保留 EXIF 拍摄信息": "Keep EXIF metadata",
            "移除 GPS 位置": "Remove GPS location", "预计约": "Estimated", "按 I 关闭": "Press I to close",
            "无 EXIF 信息": "No EXIF metadata", "看图": "PicView", "轻量本地图片浏览": "Lightweight local image viewer",
            "关闭窗口": "Close Window", "也可以把图片或文件夹拖进窗口": "You can also drag images or folders into the window",
            "← → 切换图片    F 全屏    Esc 退出": "← → Switch images    F Full screen    Esc Quit",
            "[ ] 旋转    滚轮缩放    双击 适应/1:1    ⌘T 缩略图    ⌘I 简介": "[ ] Rotate    Scroll to zoom    Double-click Fit/1:1    ⌘T Thumbnails    ⌘I Info",
            "关于": "About", "版本": "Version", "构建时间": "Build time", "提交": "Commit",
            "在浏览器中打开 GitHub": "Open GitHub in browser", "选择一张或多张图片": "Choose one or more images",
            "选择一个图片文件夹（自动包含所有子目录）": "Choose an image folder (includes subfolders)",
            "路径不存在：": "Path does not exist:", "这个文件夹（含子目录）里没有找到可显示的图片：": "No displayable images in this folder (including subfolders):",
            "选中的文件里没有可显示的图片。": "No displayable images in the selection.",
            "简介": "Info", "大小": "Size", "修改日期": "Modified", "创建日期": "Created",
            "位置": "Location", "图像": "Image", "尺寸": "Dimensions", "格式": "Format", "色彩空间": "Color Space",
            "位深": "Bit Depth", "EXIF / 拍摄信息": "EXIF / Capture", "GPS 信息": "GPS",
            "纬度": "Latitude", "经度": "Longitude", "海拔": "Altitude", "GPS 时间": "GPS Time",
            "相机品牌": "Camera Make", "相机型号": "Camera Model", "软件": "Software", "拍摄时间": "Captured",
            "快门速度": "Shutter", "光圈 (F)": "Aperture (F)", "焦距 (mm)": "Focal Length (mm)",
            "等效焦距 (mm)": "35mm Equivalent (mm)", "曝光补偿": "Exposure Bias", "曝光程序": "Exposure Program",
            "测光模式": "Metering", "闪光": "Flash", "白平衡": "White Balance", "方向": "Orientation",
            "语言": "Language", "跟随系统": "System",
        ],
        "ru": [
            "关于 看图": "О программе PicView", "隐藏 看图": "Скрыть PicView", "退出 看图": "Завершить PicView",
            "文件": "Файл", "显示": "Вид", "打开文件…": "Открыть файл…", "打开目录…": "Открыть папку…",
            "另存为…": "Сохранить как…", "复制为 PNG": "Копировать как PNG", "复制为 JPEG": "Копировать как JPEG",
            "关闭": "Закрыть", "显示简介": "Показать информацию", "信息浮层 (I)": "Слой информации (I)",
            "放大": "Увеличить", "缩小": "Уменьшить", "适应窗口": "Вписать в окно", "实际大小 (100%)": "Реальный размер (100%)",
            "向左旋转 90°": "Повернуть влево на 90°", "向右旋转 90°": "Повернуть вправо на 90°", "背景": "Фон",
            "自动（透明图用棋盘格）": "Авто (шахматка для прозрачности)", "白色": "Белый", "黑色": "Чёрный", "棋盘格": "Шахматка",
            "缩略图": "Миниатюры", "点击图片左右边缘翻页": "Клик по краям изображения для перелистывания",
            "全屏时自动隐藏控制条": "Скрывать панели в полноэкранном режиме",
            "幻灯片播放 / 暂停": "Слайд-шоу: играть / пауза", "幻灯片间隔": "Интервал слайд-шоу",
            "全屏": "Полный экран", "上一张": "Предыдущее", "下一张": "Следующее",
            "在访达中显示": "Показать в Finder", "复制图片": "Копировать изображение", "复制路径": "Копировать путь",
            "复制全部信息": "Копировать всю информацию", "复制版本信息": "Копировать сведения о версии",
            "好": "OK", "取消": "Отмена", "另存为": "Сохранить как", "质量": "Качество",
            "按宽高": "По размеру", "按百分比": "По процентам", "像素": "пикс.", "锁定长宽比": "Сохранять пропорции",
            "保留 EXIF 拍摄信息": "Сохранять EXIF", "移除 GPS 位置": "Удалить GPS-координаты",
            "预计约": "Около", "按 I 关闭": "Нажмите I, чтобы закрыть", "无 EXIF 信息": "Нет EXIF",
            "看图": "PicView", "轻量本地图片浏览": "Лёгкий локальный просмотрщик изображений",
            "关闭窗口": "Закрыть окно", "也可以把图片或文件夹拖进窗口": "Можно перетащить изображения или папки в окно",
            "← → 切换图片    F 全屏    Esc 退出": "← → Переключение    F Полный экран    Esc Выход",
            "[ ] 旋转    滚轮缩放    双击 适应/1:1    ⌘T 缩略图    ⌘I 简介": "[ ] Поворот    Колесо — масштаб    Двойной клик Fit/1:1    ⌘T Миниатюры    ⌘I Информация",
            "关于": "О программе", "版本": "Версия", "构建时间": "Время сборки", "提交": "Коммит",
            "在浏览器中打开 GitHub": "Открыть GitHub в браузере", "选择一张或多张图片": "Выберите изображения",
            "选择一个图片文件夹（自动包含所有子目录）": "Выберите папку с изображениями (включая подпапки)",
            "路径不存在：": "Путь не существует:", "这个文件夹（含子目录）里没有找到可显示的图片：": "В этой папке (включая подпапки) нет изображений:",
            "选中的文件里没有可显示的图片。": "В выбранных файлах нет изображений.",
            "简介": "Информация", "大小": "Размер", "修改日期": "Изменён", "创建日期": "Создан",
            "位置": "Расположение", "图像": "Изображение", "尺寸": "Размеры", "格式": "Формат", "色彩空间": "Цветовое пространство",
            "位深": "Глубина цвета", "EXIF / 拍摄信息": "EXIF / Съёмка", "GPS 信息": "GPS",
            "纬度": "Широта", "经度": "Долгота", "海拔": "Высота", "GPS 时间": "Время GPS",
            "相机品牌": "Марка камеры", "相机型号": "Модель камеры", "软件": "Программа", "拍摄时间": "Снято",
            "快门速度": "Выдержка", "光圈 (F)": "Диафрагма (F)", "焦距 (mm)": "Фокусное расстояние (мм)",
            "等效焦距 (mm)": "Эквивалент 35 мм (мм)", "曝光补偿": "Экспокоррекция", "曝光程序": "Программа экспозиции",
            "测光模式": "Режим замера", "闪光": "Вспышка", "白平衡": "Баланс белого", "方向": "Ориентация",
            "语言": "Язык", "跟随系统": "Системный",
        ],
    ]
}

func L(_ key: String) -> String { Localization.t(key) }

func localizedImageCount(_ count: Int) -> String {
    switch Localization.resolved {
    case .zhHans: return "\(count) 张图片"
    case .zhHant: return "\(count) 張圖片"
    case .ja: return "\(count) 枚"
    case .en: return count == 1 ? "1 image" : "\(count) images"
    case .ru:
        let mod10 = count % 10
        let mod100 = count % 100
        let word: String
        if mod10 == 1 && mod100 != 11 { word = "изображение" }
        else if (2...4).contains(mod10) && !(12...14).contains(mod100) { word = "изображения" }
        else { word = "изображений" }
        return "\(count) \(word)"
    case .system:
        return "\(count) \(L("张图片"))"
    }
}

func localizedBytes(_ bytes: Int64) -> String {
    if bytes < 1000 {
        let unit: String
        switch Localization.resolved {
        case .zhHans: unit = "字节"
        case .zhHant: unit = "位元組"
        case .ja: unit = "バイト"
        case .ru: unit = "байт"
        default: unit = "bytes"
        }
        return "\(bytes) \(unit)"
    }
    let units = ["KB", "MB", "GB", "TB"]
    var value = Double(bytes) / 1000
    var index = 0
    while value >= 1000, index < units.count - 1 {
        value /= 1000
        index += 1
    }
    return String(format: "%.1f %@", value, units[index])
}

// MARK: - 键盘动作

enum KeyAction: Equatable {
    case previous, next, quit, fullscreen, ignored
    case zoomIn, zoomOut, fitToWindow, actualSize
    case rotateLeft, rotateRight
    case toggleThumbnails, showInfo, toggleInfoOverlay
}

func keyAction(forKeyCode code: UInt16) -> KeyAction {
    if let custom = ShortcutStore.shared.keyCode(forKeyCode: code) { return custom }
    if ShortcutStore.shared.isRemappedDefault(code) { return .ignored }
    switch code {
    case 123, 126: return .previous       // ← / ↑
    case 124, 125: return .next           // → / ↓
    case 49:       return .next           // 空格 = 下一张
    case 53:       return .quit           // Esc
    case 3:        return .fullscreen     // F
    case 24, 69:   return .zoomIn         // = / 小键盘 +
    case 27, 78:   return .zoomOut        // - / 小键盘 -
    case 29:       return .fitToWindow    // 0
    case 18, 83:   return .actualSize     // 1 / 小键盘 1
    case 33:       return .rotateLeft     // [
    case 30, 15:   return .rotateRight    // ] / r
    case 17:       return .toggleThumbnails // t
    case 34:       return .toggleInfoOverlay // i 信息浮层
    default:       return .ignored
    }
}

// MARK: - 递归扫描

/// 递归扫描目录下所有图片（符号链接/隐藏文件/包内容跳过）。
/// 顺序：当前目录的图片按自然序在前，之后按自然序逐个进入子目录，递归。
/// 读取 EXIF 方向已归正的 NSImage（显示、缩略图、复制、另存为、打印共用）
func nsImageFromCGImage(_ cgImage: CGImage) -> NSImage {
    // 显式用 1x NSBitmapImageRep：macOS 27 的 NSImage(cgImage:size:) 会返回
    // NSCGImageSnapshotRep，pixelsWide 变成 2×CGImage，导致“100% = 1 像素 : 1 点”失真。
    let rep = NSBitmapImageRep(cgImage: cgImage)
    rep.size = NSSize(width: cgImage.width, height: cgImage.height)
    let image = NSImage(size: rep.size)
    image.addRepresentation(rep)
    return image
}

func loadOrientedImage(from source: CGImageSource, index: Int = 0) -> NSImage? {
    guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, index, nil) else { return nil }
        return nsImageFromCGImage(cgImage)
    }
    let orientation = (properties[kCGImagePropertyOrientation] as? UInt32) ?? 1
    if orientation == 1, let cgImage = CGImageSourceCreateImageAtIndex(source, index, nil) {
        return nsImageFromCGImage(cgImage)
    }
    let pixelWidth = (properties[kCGImagePropertyPixelWidth] as? Int) ?? 0
    let pixelHeight = (properties[kCGImagePropertyPixelHeight] as? Int) ?? 0
    let maxPixel = max(pixelWidth, pixelHeight, 1)
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
        return nil
    }
    return nsImageFromCGImage(cgImage)
}

func loadOrientedPreview(at url: URL, maxPixel: Int) -> NSImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceSubsampleFactor: 4,
    ]
    guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    return nsImageFromCGImage(cgImage)
}

func loadOrientedImage(at url: URL, index: Int = 0) -> NSImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return loadOrientedImage(from: source, index: index)
}

func imageURLs(in directory: URL, recursive: Bool = true) -> [URL] {
    var urls: [URL] = []
    collectImages(in: directory, into: &urls, recursive: recursive)
    // 浏览顺序与缩略图清单统一按「文件名」自然排序（同名的按路径稳定排序）
    return urls.sorted { lhs, rhs in
        let comparison = lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent)
        if comparison == .orderedSame {
            return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
        }
        return comparison == .orderedAscending
    }
}

private func collectImages(in directory: URL, into urls: inout [URL], recursive: Bool) {
    let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
    guard let entries = try? FileManager.default.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: keys,
        options: [.skipsHiddenFiles]
    ) else { return }

    // localizedStandardCompare = Finder 式自然排序（IMG_2 在 IMG_10 前）
    let sorted = entries.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

    var subdirectories: [URL] = []
    for url in sorted {
        guard let values = try? url.resourceValues(forKeys: Set(keys)),
              values.isSymbolicLink != true
        else { continue }

        if values.isRegularFile == true {
            if supportedImageExtensions.contains(url.pathExtension.lowercased()) {
                urls.append(url)
            }
        } else if values.isDirectory == true, values.isPackage != true {
            subdirectories.append(url)
        }
    }
    guard recursive else { return }
    for subdirectory in subdirectories {
        collectImages(in: subdirectory, into: &urls, recursive: true)
    }
}

/// 动图/多帧文件（GIF/APNG/WebP…）的帧数
func frameCount(of url: URL) -> Int {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return 0 }
    return CGImageSourceGetCount(source)
}

// MARK: - 浏览状态

final class ViewerModel {
    private(set) var files: [URL] = []
    private(set) var index = 0

    var count: Int { files.count }
    var isLoaded: Bool { !files.isEmpty }
    var current: URL? { isLoaded ? files[index] : nil }
    var positionText: String { isLoaded ? "\(index + 1)/\(files.count)" : "0/0" }

    func reset(_ urls: [URL], selecting target: URL? = nil) {
        files = urls
        index = 0
        guard let target else { return }
        let path = target.standardizedFileURL.path
        if let found = files.firstIndex(where: { $0.standardizedFileURL.path == path }) {
            index = found
        }
    }

    func select(_ newIndex: Int) {
        guard isLoaded else { return }
        index = ((newIndex % files.count) + files.count) % files.count
    }

    @discardableResult
    func next() -> URL? {
        guard isLoaded else { return nil }
        if index < files.count - 1 { index += 1 }      // 末尾停住，不循环
        return current
    }

    @discardableResult
    func previous() -> URL? {
        guard isLoaded else { return nil }
        if index > 0 { index -= 1 }                     // 开头停住，不循环
        return current
    }
}

// MARK: - 显示视图

enum CanvasBackgroundStyle: Int, CaseIterable {
    case white, black, checker
}

/// 图片画布：缩放（100% = 1 图片像素 : 1 屏幕点）、旋转动画、拖动、拖出文件、点击边缘翻页、棋盘格背景
final class ImageCanvasView: NSView, NSDraggingSource {
    var image: NSImage? { didSet { needsDisplay = true } }
    /// 大图渐进加载时：预览图较小，但逻辑像素尺寸仍按原图计算
    var imagePixelSizeOverride: NSSize?
    var handleKeyDown: ((UInt16) -> Bool)?
    var contextMenuProvider: (() -> NSMenu?)?
    var onEdgeClick: ((CGFloat) -> Void)?
    var onZoomChanged: (() -> Void)?
    var backgroundStyle: CanvasBackgroundStyle = .white { didSet { needsDisplay = true } }
    /// 当前图片的文件 URL（用于拖出到访达/其他 App）
    var dragFileURL: URL?

    private(set) var quarterTurns = 0
    /// 绘制用的角度（四分之一圈，可为小数以做旋转动画）
    private var displayQuarterTurns: CGFloat = 0
    /// nil 表示“适应窗口”；否则为实际缩放（1.0 = 100%，图片像素 : 屏幕点 1:1）
    private var freeScale: CGFloat?
    private(set) var panOffset: NSPoint = .zero
    private var dragOrigin: NSPoint?
    private var mouseDownPoint: NSPoint?
    private var didDrag = false
    private var isDraggingOut = false
    private var rotationTimer: Timer?
    private var zoomTimer: Timer?

    /// 缩放范围：固定 2%~800%，但如果“适应窗口”本身超出这个范围（极小图/超大图），
    /// 放宽到 fit 的 0.5x ~ 2x，保证在 fit 下放大/缩小方向始终正确。
    private var allowedScaleRange: ClosedRange<CGFloat> {
        let fit = fitScale
        let lower = min(0.02, fit / 2)
        let upper = max(8, fit * 2)
        return lower...upper
    }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    // MARK: 尺寸与缩放

    var imagePixelSize: NSSize {
        if let imagePixelSizeOverride, imagePixelSizeOverride.width > 0, imagePixelSizeOverride.height > 0 {
            return imagePixelSizeOverride
        }
        guard let image else { return .zero }
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.size
    }

    /// 旋转后的包围盒尺寸（考虑动画中的小数角度）
    private func boundingSize(_ size: NSSize) -> NSSize {
        let angle = displayQuarterTurns * .pi / 2
        let cosA = abs(cos(angle))
        let sinA = abs(sin(angle))
        return NSSize(width: size.width * cosA + size.height * sinA,
                     height: size.width * sinA + size.height * cosA)
    }

    private var fitScale: CGFloat {
        let size = boundingSize(imagePixelSize)
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return 1 }
        return min(bounds.width / size.width, bounds.height / size.height)
    }

    var currentScale: CGFloat { freeScale ?? fitScale }
    var isFitMode: Bool { freeScale == nil }
    var zoomPercentage: Int { max(1, Int((currentScale * 100).rounded())) }
    var hasRunningAnimationForTesting: Bool { zoomTimer != nil || rotationTimer != nil }

    // 供自检读取
    var panForTesting: NSPoint { panOffset }
    var isUsingPixelSizeOverrideForTesting: Bool { imagePixelSizeOverride != nil }
    var drawnSizeForTesting: NSSize { boundingDrawSize(scale: currentScale) }
    var displayAngleForTesting: CGFloat { displayQuarterTurns }

    private func stopAnimations() {
        rotationTimer?.invalidate()
        rotationTimer = nil
        zoomTimer?.invalidate()
        zoomTimer = nil
        // 如果旋转动画被打断，立即归位到最近的 90° 整数倍（避免停在斜角）
        displayQuarterTurns = CGFloat(quarterTurns)
        needsDisplay = true
    }

    func resetView() {
        stopAnimations()
        freeScale = nil
        quarterTurns = 0
        displayQuarterTurns = 0
        panOffset = .zero
        needsDisplay = true
        onZoomChanged?()
    }

    /// 立即适应窗口（启动/加载时用）
    func fitToWindow() {
        stopAnimations()
        freeScale = nil
        panOffset = .zero
        needsDisplay = true
        onZoomChanged?()
    }

    /// 立即实际大小（1 图片像素 = 1 屏幕点，100%）
    func actualSize() {
        stopAnimations()
        freeScale = 1
        panOffset = .zero
        needsDisplay = true
        onZoomChanged?()
    }

    /// 平滑过渡到适应窗口（工具栏/菜单按钮）
    func fitSmoothly() {
        animateScale(to: fitScale, fitModeAtEnd: true)
    }

    /// 平滑过渡到 100%
    func actualSizeSmoothly() {
        animateScale(to: 1, fitModeAtEnd: false)
    }

    func toggleFitAndActual() {
        if isFitMode { actualSizeSmoothly() } else { fitSmoothly() }
    }

    func zoom(by factor: CGFloat) {
        zoom(to: currentScale * factor, anchor: nil)
    }

    /// 平滑放大/缩小（工具栏/键盘步进用）
    func zoomSmoothly(by factor: CGFloat) {
        animateScale(to: currentScale * factor, fitModeAtEnd: false)
    }

    /// 平滑缩放到指定比例（百分比菜单用）
    func zoomSmoothly(to target: CGFloat) {
        animateScale(to: target, fitModeAtEnd: false)
    }

    private func animateScale(to target: CGFloat, fitModeAtEnd: Bool) {
        guard image != nil else { return }
        stopAnimations()
        let range = allowedScaleRange
        let targetScale = min(max(target, range.lowerBound), range.upperBound)
        let startScale = currentScale
        guard abs(targetScale - startScale) > 0.0001 else { return }
        let startPan = panOffset
        let ratio = targetScale / startScale
        var endPan = NSPoint(x: startPan.x * ratio, y: startPan.y * ratio)   // 以窗口中心为锚
        let drawSizeAtEnd = boundingDrawSize(scale: targetScale)
        if drawSizeAtEnd.width <= bounds.width { endPan.x = 0 }
        else { let limit = (drawSizeAtEnd.width - bounds.width) / 2; endPan.x = min(max(endPan.x, -limit), limit) }
        if drawSizeAtEnd.height <= bounds.height { endPan.y = 0 }
        else { let limit = (drawSizeAtEnd.height - bounds.height) / 2; endPan.y = min(max(endPan.y, -limit), limit) }

        // 系统“减少动态效果”：直接跳到目标，不跑 60fps 动画
        if UITheme.shouldReduceMotion {
            freeScale = fitModeAtEnd ? nil : targetScale
            panOffset = endPan
            needsDisplay = true
            onZoomChanged?()
            return
        }

        let startTime = Date()
        let duration = 0.16
        zoomTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let progress = min(1, Date().timeIntervalSince(startTime) / duration)
            let eased = 1 - pow(1 - progress, 3)
            let scale = startScale + (targetScale - startScale) * CGFloat(eased)
            self.freeScale = scale
            self.panOffset = NSPoint(x: startPan.x + (endPan.x - startPan.x) * CGFloat(eased),
                                     y: startPan.y + (endPan.y - startPan.y) * CGFloat(eased))
            if progress >= 1 {
                timer.invalidate()
                self.zoomTimer = nil
                self.panOffset = endPan
                if fitModeAtEnd { self.freeScale = nil }
            }
            self.needsDisplay = true
            self.onZoomChanged?()
        }
    }

    func zoom(to newScale: CGFloat, anchor: NSPoint?) {
        // 滚轮/捏合/立即缩放时打断之前的平滑缩放动画，避免动画把比例拉回旧目标
        zoomTimer?.invalidate()
        zoomTimer = nil
        let oldScale = currentScale
        let range = allowedScaleRange
        let clamped = min(max(newScale, range.lowerBound), range.upperBound)
        guard abs(clamped - oldScale) > 0.0001 else { return }
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let anchorPoint = anchor ?? center
        let ratio = clamped / oldScale
        panOffset.x = (anchorPoint.x - center.x) - ((anchorPoint.x - center.x) - panOffset.x) * ratio
        panOffset.y = (anchorPoint.y - center.y) - ((anchorPoint.y - center.y) - panOffset.y) * ratio
        freeScale = clamped
        panOffset = clampedPan(for: boundingDrawSize(scale: clamped))
        needsDisplay = true
        onZoomChanged?()
    }

    func rotate(clockwise: Bool) {
        guard image != nil else { return }
        stopAnimations()
        quarterTurns = (quarterTurns + (clockwise ? 3 : 1)) % 4
        let target = displayQuarterTurns + (clockwise ? -1.0 : 1.0)
        let start = displayQuarterTurns
        if UITheme.shouldReduceMotion {
            displayQuarterTurns = CGFloat(quarterTurns)
            panOffset = clampedPan(for: boundingDrawSize(scale: currentScale))
            needsDisplay = true
            onZoomChanged?()
            return
        }
        let startTime = Date()
        let duration = 0.18
        rotationTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let progress = min(1, Date().timeIntervalSince(startTime) / duration)
            let eased = 1 - pow(1 - progress, 3)
            self.displayQuarterTurns = start + (target - start) * CGFloat(eased)
            if progress >= 1 {
                timer.invalidate()
                self.rotationTimer = nil
                self.displayQuarterTurns = CGFloat(self.quarterTurns)
            }
            // 旋转过程中保持缩放/位置，仅重新夹紧平移
            self.panOffset = self.clampedPan(for: self.boundingDrawSize(scale: self.currentScale))
            self.needsDisplay = true
            self.onZoomChanged?()
        }
    }

    func applyPanForTesting(_ pan: NSPoint) {
        panOffset = pan
        panOffset = clampedPan(for: boundingDrawSize(scale: currentScale))
        needsDisplay = true
    }

    private func imageDrawSize(scale: CGFloat) -> NSSize {
        let size = imagePixelSize
        return NSSize(width: size.width * scale, height: size.height * scale)
    }

    /// 夹紧平移/计算边界时用旋转后的包围盒
    private func boundingDrawSize(scale: CGFloat) -> NSSize {
        let size = boundingSize(imagePixelSize)
        return NSSize(width: size.width * scale, height: size.height * scale)
    }

    private func clampedPan(for size: NSSize) -> NSPoint {
        var pan = panOffset
        if size.width <= bounds.width {
            pan.x = 0
        } else {
            let limit = (size.width - bounds.width) / 2
            pan.x = min(max(pan.x, -limit), limit)
        }
        if size.height <= bounds.height {
            pan.y = 0
        } else {
            let limit = (size.height - bounds.height) / 2
            pan.y = min(max(pan.y, -limit), limit)
        }
        return pan
    }

    // MARK: 绘制

    override func draw(_ dirtyRect: NSRect) {
        drawBackground(in: dirtyRect)
        guard let image, image.size.width > 0, image.size.height > 0 else { return }

        let scale = currentScale
        let size = imageDrawSize(scale: scale)
        panOffset = clampedPan(for: boundingDrawSize(scale: scale))

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: bounds.midX + panOffset.x, y: bounds.midY + panOffset.y)
        context.rotate(by: displayQuarterTurns * .pi / 2)
        image.draw(
            in: NSRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height),
            from: .zero, operation: .sourceOver, fraction: 1
        )
        context.restoreGState()
    }

    /// 棋盘格图案（缓存成 pattern color，避免每帧画几千个小方块）
    private var checkerPatternColor: NSColor?

    private func rebuildCheckerPatternIfNeeded() {
        guard checkerPatternColor == nil else { return }
        let tile: CGFloat = 12
        let size = NSSize(width: tile * 2, height: tile * 2)
        let image = NSImage(size: size)
        image.lockFocus()
        UITheme.Colors.checkerLight.setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
        UITheme.Colors.checkerDark.setFill()
        NSBezierPath(rect: NSRect(x: tile, y: 0, width: tile, height: tile)).fill()
        NSBezierPath(rect: NSRect(x: 0, y: tile, width: tile, height: tile)).fill()
        image.unlockFocus()
        checkerPatternColor = NSColor(patternImage: image)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        checkerPatternColor = nil
        needsDisplay = true
    }

    private func drawBackground(in rect: NSRect) {
        switch backgroundStyle {
        case .white:
            NSColor.white.setFill()
            rect.fill()
        case .black:
            NSColor.black.setFill()
            rect.fill()
        case .checker:
            rebuildCheckerPatternIfNeeded()
            checkerPatternColor?.setFill()
            NSBezierPath(rect: rect).fill()
        }
    }

    // MARK: 鼠标

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            toggleFitAndActual()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        dragOrigin = point
        mouseDownPoint = point
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin, let start = mouseDownPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        let distance = hypot(point.x - start.x, point.y - start.y)

        // 适应窗口下（或按住 Option）拖动 = 把文件拖出去；放大时拖动 = 平移
        if distance > 4, !isDraggingOut, let url = dragFileURL,
           isFitMode || event.modifierFlags.contains(.option) {
            isDraggingOut = true
            didDrag = true
            let preview = image ?? NSImage(size: NSSize(width: 96, height: 96))
            let frame = NSRect(x: start.x - 48, y: start.y - 48, width: 96, height: 96)
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(frame, contents: preview)
            beginDraggingSession(with: [item], event: event, source: self)
            dragOrigin = nil
            return
        }
        if distance > 3 { didDrag = true }
        panOffset.x += point.x - origin.x
        panOffset.y += point.y - origin.y
        dragOrigin = point
        panOffset = clampedPan(for: boundingDrawSize(scale: currentScale))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if !didDrag, !isDraggingOut, let start = mouseDownPoint, bounds.width > 0 {
            onEdgeClick?(start.x / bounds.width)
        }
        dragOrigin = nil
        mouseDownPoint = nil
        didDrag = false
    }

    // MARK: 拖出文件（NSDraggingSource）

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDraggingOut = false
        dragOrigin = nil
        mouseDownPoint = nil
        didDrag = false
    }

    private var canPan: Bool {
        let size = boundingDrawSize(scale: currentScale)
        return size.width > bounds.width + 0.5 || size.height > bounds.height + 0.5
    }

    private func panByGesture(dx: CGFloat, dy: CGFloat) {
        guard canPan else { return }
        panOffset.x += dx
        panOffset.y += dy
        panOffset = clampedPan(for: boundingDrawSize(scale: currentScale))
        needsDisplay = true
    }

    func panByGestureForTesting(dx: CGFloat, dy: CGFloat) {
        panByGesture(dx: dx, dy: dy)
    }

    override func scrollWheel(with event: NSEvent) {
        guard image != nil else { return }
        if event.hasPreciseScrollingDeltas {
            // 触控板双指滚动：仅在放大后平移；未放大时由捏合缩放负责
            if currentScale > fitScale * 1.001 {
                panByGesture(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
            }
            return
        }
        // 鼠标滚轮：保持滚轮缩放
        let delta = event.scrollingDeltaY * 3
        zoom(to: currentScale * (1 + delta * 0.01), anchor: convert(event.locationInWindow, from: nil))
    }

    override func magnify(with event: NSEvent) {
        zoom(to: currentScale * (1 + event.magnification), anchor: convert(event.locationInWindow, from: nil))
    }

    override func keyDown(with event: NSEvent) {
        if handleKeyDown?(event.keyCode) == true { return }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?()
    }
}

// MARK: - 底部缩略图条

final class ThumbnailStripView: NSView {
    var onSelect: ((Int) -> Void)?
    var onSizeChanged: (() -> Void)?
    var selectedIndex = 0 {
        didSet {
            if selectedIndex != oldValue {
                needsDisplay = true
                updateAccessibilityDescription()
            }
        }
    }

    private(set) var urls: [URL] = []
    private(set) var itemSize: CGFloat = 62
    private let gap: CGFloat = 8
    private let padding: CGFloat = 10
    private var thumbnails: [Int: NSImage] = [:]
    private var pending: Set<Int> = []
    private var generation = 0
    private var trackingArea: NSTrackingArea?

    var loadedThumbnailCount: Int { thumbnails.count }
    var contentWidth: CGFloat {
        padding * 2 + CGFloat(urls.count) * itemSize + CGFloat(max(urls.count - 1, 0)) * gap
    }
    private var stride: CGFloat { itemSize + gap }

    func setURLs(_ urls: [URL]) {
        generation += 1
        self.urls = urls
        thumbnails.removeAll()
        pending.removeAll()
        selectedIndex = 0
        updateAccessibilityDescription()
        needsDisplay = true
    }

    /// ⌘+滚轮 调整缩略图大小
    func adjustItemSize(by delta: CGFloat) {
        let newSize = min(max(itemSize + delta, 40), 120)
        guard abs(newSize - itemSize) > 0.1 else { return }
        itemSize = newSize
        generation += 1
        thumbnails.removeAll()
        pending.removeAll()
        needsDisplay = true
        onSizeChanged?()
    }

    func itemRect(_ index: Int) -> NSRect {
        NSRect(x: padding + CGFloat(index) * stride, y: padding, width: itemSize, height: itemSize)
    }

    func refreshAppearance() {
        layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.thumbnailBackground)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func scrollToSelected(center: Bool = true) {
        guard urls.indices.contains(selectedIndex), let scrollView = enclosingScrollView else { return }
        let rect = itemRect(selectedIndex).insetBy(dx: -gap * 2, dy: 0)
        if center {
            let clip = scrollView.contentView
            let maxX = max(0, bounds.width - clip.bounds.width)
            var targetX = min(max(rect.midX - clip.bounds.width / 2, 0), maxX)
            if selectedIndex == 0 { targetX = 0 }       // 第一张始终靠左显示，不居中
            clip.scroll(to: NSPoint(x: targetX, y: 0))
            scrollView.reflectScrolledClipView(clip)
        } else {
            _ = scrollToVisible(rect)
        }
    }

    private func updateAccessibilityDescription() {
        let count = urls.count
        setAccessibilityLabel(count == 0 ? L("缩略图条") : "\(L("缩略图条")) \(count) \(L("张图片"))，\(L("当前第")) \(selectedIndex + 1) \(L("张"))")
        setAccessibilityHelp(L("点击切换图片，⌘T 隐藏缩略图条"))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !urls.isEmpty else { return }
        let first = max(0, Int((dirtyRect.minX - padding) / stride) - 1)
        let last = min(urls.count - 1, Int((dirtyRect.maxX - padding) / stride) + 1)
        guard first <= last else { return }

        for index in first...last {
            let rect = itemRect(index)
            UITheme.Colors.thumbnailBackground.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()

            if let image = thumbnails[index] {
                image.draw(in: ThumbnailStripView.aspectFit(image.size, in: rect.insetBy(dx: 3, dy: 3)),
                           from: .zero, operation: .sourceOver, fraction: 1)
            } else {
                requestThumbnail(index)
            }

            if index == selectedIndex {
                NSColor.controlAccentColor.setStroke()
                let border = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
                border.lineWidth = 2.5
                border.stroke()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = Int((point.x - padding) / stride)
        guard urls.indices.contains(index) else { return }
        onSelect?(index)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            adjustItemSize(by: event.scrollingDeltaY > 0 ? 6 : -6)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = Int((point.x - padding) / stride)
        toolTip = urls.indices.contains(index) ? urls[index].lastPathComponent : nil
    }

    private func requestThumbnail(_ index: Int) {
        guard !pending.contains(index) else { return }
        pending.insert(index)
        let url = urls[index]
        let token = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let cgImage = ThumbnailStripView.thumbnailCGImage(for: url)
            DispatchQueue.main.async {
                guard let self, token == self.generation else { return }
                self.pending.remove(index)
                if let cgImage {
                    self.thumbnails[index] = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                    if self.thumbnails.count > 400 {
                        let keep = (self.selectedIndex - 150)...(self.selectedIndex + 150)
                        self.thumbnails = self.thumbnails.filter { keep.contains($0.key) }
                    }
                    self.setNeedsDisplay(self.itemRect(index))
                }
            }
        }
    }

    private static func thumbnailCGImage(for url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 180,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func aspectFit(_ size: NSSize, in rect: NSRect) -> NSRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        return NSRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }
}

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

        slideshowButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "幻灯片")
        slideshowButton.isBordered = false
        slideshowButton.target = self
        slideshowButton.action = #selector(slideshowClicked)
        slideshowButton.toolTip = "幻灯片播放 / 暂停 ⌘⇧P"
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

// MARK: - 动图播放

/// 自绘逐帧播放：直接用 ImageIO 按帧延时替换图像，保证 GIF/APNG 动图会动，且按需解码省内存。
final class FrameAnimator {
    private weak var imageView: ImageCanvasView?
    private var source: CGImageSource?
    private var frameIndex = 0
    private var generation = 0

    func attach(_ view: ImageCanvasView) { imageView = view }

    func stop() {
        generation += 1
        source = nil
    }

    @discardableResult
    func play(_ url: URL) -> Bool {
        stop()
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 1 else { return false }
        self.source = source
        frameIndex = 0
        showCurrentFrame()
        scheduleNext(after: frameDelay(at: 0, in: source))
        return true
    }

    private func scheduleNext(after delay: TimeInterval) {
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, gen == self.generation, let source = self.source else { return }
            self.frameIndex = (self.frameIndex + 1) % CGImageSourceGetCount(source)
            self.showCurrentFrame()
            self.scheduleNext(after: self.frameDelay(at: self.frameIndex, in: source))
        }
    }

    private func showCurrentFrame() {
        guard let source,
              let image = loadOrientedImage(from: source, index: frameIndex)
        else { return }
        imageView?.image = image
    }

    private func frameDelay(at index: Int, in source: CGImageSource) -> TimeInterval {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }
        let candidates: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
        ]
        for (dictionaryKey, unclampedKey, delayKey) in candidates {
            guard let dictionary = properties[dictionaryKey] as? [CFString: Any] else { continue }
            if let delay = dictionary[unclampedKey] as? Double, delay > 0 { return max(delay, 0.02) }
            if let delay = dictionary[delayKey] as? Double, delay > 0 { return max(delay, 0.02) }
        }
        return 0.1
    }
}

// MARK: - 窗口根视图（白底、接收拖拽）

final class RootView: NSView {
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)
        registerForDraggedTypes([.fileURL])
    }

    func refreshAppearance() {
        layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
        onAppearanceChanged?()
    }

    var onAppearanceChanged: (() -> Void)?
    var onClose: (() -> Void)?

    required init?(coder: NSCoder) { fatalError("不支持从 nib 加载") }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {                       // 欢迎页按 Esc 退出
            NSApp.terminate(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }
}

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

// MARK: - 控制器

// MARK: - 另存为 / 复制为图片（压缩）

enum SaveCopyFormat: Int {
    case jpeg = 0
    case png = 1

    var utType: UTType { self == .jpeg ? .jpeg : .png }
    var fileExtension: String { self == .jpeg ? "jpg" : "png" }
    var displayName: String { self == .jpeg ? "JPEG" : "PNG" }
}

final class SaveCopyPanelController: NSObject, NSTextFieldDelegate {
    private let parentWindow: NSWindow
    private let sourceURL: URL
    private let sourceImage: NSImage
    private let sourceCGImage: CGImage
    private let sourceProperties: [CFString: Any]
    private let originalSize: NSSize

    private var format: SaveCopyFormat = .jpeg
    private var quality: CGFloat = 0.85
    private var mode = 0                     // 0 = 按宽高，1 = 按百分比
    private var targetWidth: Int
    private var targetHeight: Int
    private var percent: CGFloat = 100
    private var aspectLocked = true
    private var preserveEXIF = true
    private var removeGPS = false
    private var estimateGeneration = 0
    private var estimateWorkItem: DispatchWorkItem?

    var onClose: (() -> Void)?

    private var formatControl: NSSegmentedControl!
    private var qualitySlider: NSSlider!
    private var qualityValueLabel: NSTextField!
    private var qualityRow: NSStackView!
    private var modeControl: NSSegmentedControl!
    private var widthField: NSTextField!
    private var heightField: NSTextField!
    private var lockCheck: NSButton!
    private var sizeRow: NSStackView!
    private var sizeContainer: NSStackView!
    private var percentSlider: NSSlider!
    private var percentValueLabel: NSTextField!
    private var percentContainer: NSStackView!
    private var preserveCheck: NSButton!
    private var gpsCheck: NSButton!
    private var estimateLabel: NSTextField!
    private let panel: NSPanel

    init?(parentWindow: NSWindow, sourceURL: URL, sourceImage: NSImage) {
        guard let cgImage = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        self.parentWindow = parentWindow
        self.sourceURL = sourceURL
        self.sourceImage = sourceImage
        self.sourceCGImage = cgImage
        self.originalSize = NSSize(width: cgImage.width, height: cgImage.height)
        self.targetWidth = max(1, cgImage.width)
        self.targetHeight = max(1, cgImage.height)

        if let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            self.sourceProperties = properties
        } else {
            self.sourceProperties = [:]
        }

        self.panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 360),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.title = L("导出")
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false

        buildUI()
    }

    // MARK: 界面

    private func buildUI() {
        let width: CGFloat = 440
        let height: CGFloat = 430
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        content.wantsLayer = true
        content.layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)

        let title = UITheme.label(L("导出"), font: UITheme.Fonts.title, color: UITheme.Colors.textPrimary)
        let fileName = UITheme.label(sourceURL.lastPathComponent, font: UITheme.Fonts.body, color: UITheme.Colors.textSecondary)
        let originalInfo = UITheme.label(
            "\(L("原图")) \(Int(originalSize.width)) × \(Int(originalSize.height)) · \(byteText(for: sourceURL))",
            font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary
        )

        formatControl = NSSegmentedControl(labels: ["JPEG", "PNG"], trackingMode: .selectOne,
                                          target: self, action: #selector(formatChanged))
        formatControl.selectedSegment = 0
        formatControl.font = UITheme.Fonts.body
        formatControl.segmentStyle = .rounded
        formatControl.setAccessibilityLabel(L("导出格式"))
        formatControl.translatesAutoresizingMaskIntoConstraints = false

        qualitySlider = NSSlider(value: 85, minValue: 1, maxValue: 100, target: self, action: #selector(qualityChanged))
        qualitySlider.setAccessibilityLabel(L("质量"))
        qualitySlider.translatesAutoresizingMaskIntoConstraints = false
        qualitySlider.widthAnchor.constraint(equalToConstant: 220).isActive = true
        qualityValueLabel = UITheme.label("85", font: UITheme.Fonts.number, color: UITheme.Colors.textSecondary)
        qualityValueLabel.alignment = .right
        qualityValueLabel.widthAnchor.constraint(equalToConstant: 34).isActive = true
        let qualityTitle = UITheme.label(L("质量"), font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        qualityRow = NSStackView(views: [qualityTitle, qualitySlider, qualityValueLabel])
        qualityRow.orientation = .horizontal
        qualityRow.alignment = .centerY
        qualityRow.spacing = UITheme.Spacing.s

        modeControl = NSSegmentedControl(labels: [L("按宽高"), L("按百分比")], trackingMode: .selectOne,
                                         target: self, action: #selector(modeChanged))
        modeControl.selectedSegment = 0
        modeControl.font = UITheme.Fonts.body
        modeControl.segmentStyle = .rounded
        modeControl.setAccessibilityLabel(L("缩放方式"))
        modeControl.translatesAutoresizingMaskIntoConstraints = false

        widthField = makeNumberField("\(targetWidth)")
        heightField = makeNumberField("\(targetHeight)")
        lockCheck = NSButton(checkboxWithTitle: L("锁定长宽比"), target: self, action: #selector(lockChanged))
        lockCheck.state = .on
        lockCheck.font = UITheme.Fonts.caption
        let times = UITheme.label("×", font: UITheme.Fonts.body, color: UITheme.Colors.textTertiary)
        let pixelLabel = UITheme.label(L("像素"), font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        sizeRow = NSStackView(views: [widthField, times, heightField, pixelLabel, lockCheck])
        sizeRow.orientation = .horizontal
        sizeRow.alignment = .centerY
        sizeRow.spacing = UITheme.Spacing.s
        sizeContainer = NSStackView(views: [sizeRow])
        sizeContainer.orientation = .vertical
        sizeContainer.alignment = .centerX

        percentSlider = NSSlider(value: 100, minValue: 1, maxValue: 100, target: self, action: #selector(percentChanged))
        percentSlider.setAccessibilityLabel(L("缩放百分比"))
        percentSlider.translatesAutoresizingMaskIntoConstraints = false
        percentSlider.widthAnchor.constraint(equalToConstant: 260).isActive = true
        percentValueLabel = UITheme.label("100%", font: UITheme.Fonts.number, color: UITheme.Colors.textSecondary)
        percentValueLabel.alignment = .right
        percentValueLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let percentRow = NSStackView(views: [percentSlider, percentValueLabel])
        percentRow.orientation = .horizontal
        percentRow.alignment = .centerY
        percentRow.spacing = UITheme.Spacing.s
        percentContainer = NSStackView(views: [percentRow])
        percentContainer.orientation = .vertical
        percentContainer.alignment = .centerX
        percentContainer.isHidden = true

        preserveCheck = NSButton(checkboxWithTitle: L("保留 EXIF 拍摄信息"), target: self, action: #selector(metaChanged))
        preserveCheck.state = .on
        preserveCheck.font = UITheme.Fonts.caption
        gpsCheck = NSButton(checkboxWithTitle: L("移除 GPS 位置"), target: self, action: #selector(metaChanged))
        gpsCheck.state = .off
        gpsCheck.font = UITheme.Fonts.caption
        let metaRow = NSStackView(views: [preserveCheck, gpsCheck])
        metaRow.orientation = .horizontal
        metaRow.alignment = .centerY
        metaRow.spacing = UITheme.Spacing.l

        estimateLabel = UITheme.label("\(L("预计约")) …", font: UITheme.Fonts.body, color: UITheme.Colors.textSecondary)

        let cancelButton = UITheme.softButton(title: L("取消"), target: self, action: #selector(cancelClicked))
        let copyButton = UITheme.softButton(title: L("复制到剪贴板"), target: self, action: #selector(copyClicked))
        let saveButton = UITheme.primaryButton(title: L("保存…"), target: self, action: #selector(saveClicked))
        let buttonRow = NSStackView(views: [cancelButton, copyButton, saveButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = UITheme.Spacing.s
        buttonRow.alignment = .centerY

        var arranged: [NSView] = [title, fileName, originalInfo, formatControl, qualityRow, modeControl,
                                  sizeContainer, percentContainer, metaRow, estimateLabel, buttonRow]
        if let preserve = preserveCheck { _ = preserve } // keep compiler quiet about ordering
        arranged = arranged.filter { view in
            !(view === percentContainer && percentContainer.isHidden)
        }
        // 百分比容器即使隐藏也保留在 stack 中（isHidden 由 NSStackView 自动收起）
        let stack = NSStackView(views: [title, fileName, originalInfo, formatControl, qualityRow, modeControl,
                                        sizeContainer, percentContainer, metaRow, estimateLabel, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = UITheme.Spacing.m
        stack.setCustomSpacing(UITheme.Spacing.xs, after: title)
        stack.setCustomSpacing(2, after: fileName)
        stack.setCustomSpacing(UITheme.Spacing.l, after: originalInfo)
        stack.setCustomSpacing(UITheme.Spacing.l, after: buttonRow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24),
        ])
        panel.contentView = content
    }

    private func makeNumberField(_ string: String) -> NSTextField {
        let field = NSTextField(string: string)
        field.font = UITheme.Fonts.body
        field.alignment = .center
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 64).isActive = true
        field.heightAnchor.constraint(equalToConstant: 24).isActive = true
        field.isEditable = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        return field
    }

    // MARK: 展示 / 关闭

    func present() {
        parentWindow.beginSheet(panel)
        updateEstimate()
    }

    private func close() {
        if panel.sheetParent != nil {
            parentWindow.endSheet(panel)
        }
        panel.orderOut(nil)
        onClose?()
    }

    @objc private func cancelClicked() { close() }

    // MARK: 参数联动

    @objc private func formatChanged() {
        format = SaveCopyFormat(rawValue: formatControl.selectedSegment) ?? .jpeg
        qualityRow.isHidden = format == .png
        updateEstimate()
    }

    @objc private func qualityChanged() {
        quality = CGFloat(qualitySlider.doubleValue / 100)
        qualityValueLabel.stringValue = "\(Int(qualitySlider.doubleValue.rounded()))"
        updateEstimate()
    }

    @objc private func modeChanged() {
        mode = modeControl.selectedSegment
        sizeContainer.isHidden = mode == 1
        percentContainer.isHidden = mode == 0
        updateEstimate()
    }

    @objc private func percentChanged() {
        percent = CGFloat(percentSlider.doubleValue)
        percentValueLabel.stringValue = "\(Int(percent.rounded()))%"
        updateEstimate()
    }

    @objc private func lockChanged() {
        aspectLocked = lockCheck.state == .on
        if aspectLocked { syncHeightFromWidth() }
    }

    @objc private func metaChanged() {
        preserveEXIF = preserveCheck.state == .on
        removeGPS = gpsCheck.state == .on
        updateEstimate()
    }

    private func syncHeightFromWidth() {
        let ratio = originalSize.height / max(originalSize.width, 1)
        targetHeight = max(1, min(Int(originalSize.height), Int((CGFloat(targetWidth) * ratio).rounded())))
        heightField.stringValue = "\(targetHeight)"
    }

    private func clampTargets() {
        targetWidth = max(1, min(Int(originalSize.width), targetWidth))
        targetHeight = max(1, min(Int(originalSize.height), targetHeight))
        widthField.stringValue = "\(targetWidth)"
        heightField.stringValue = "\(targetHeight)"
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === widthField {
            targetWidth = Int(field.stringValue) ?? targetWidth
            clampTargets()
            if aspectLocked { syncHeightFromWidth() }
        } else if field === heightField {
            targetHeight = Int(field.stringValue) ?? targetHeight
            clampTargets()
            if aspectLocked {
                let ratio = originalSize.width / max(originalSize.height, 1)
                targetWidth = max(1, min(Int(originalSize.width), Int((CGFloat(targetHeight) * ratio).rounded())))
                widthField.stringValue = "\(targetWidth)"
            }
        }
        updateEstimate()
    }

    // MARK: 目标尺寸 / 预计大小

    func currentTargetSize() -> NSSize {
        if mode == 1 {
            let scale = max(0.01, percent / 100)
            return NSSize(width: max(1, (originalSize.width * scale).rounded()),
                          height: max(1, (originalSize.height * scale).rounded()))
        }
        return NSSize(width: targetWidth, height: targetHeight)
    }

    private func updateEstimate() {
        estimateWorkItem?.cancel()
        estimateGeneration += 1
        let generation = estimateGeneration
        let target = currentTargetSize()
        let format = self.format
        let quality = self.quality
        estimateLabel.stringValue = "\(L("预计约")) …"

        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            DispatchQueue.global(qos: .utility).async {
                let data = Self.encodeData(cgImage: self.sourceCGImage, targetSize: target,
                                           format: format, quality: quality,
                                           properties: self.exportProperties(targetSize: target))
                let size = data?.count
                DispatchQueue.main.async {
                    guard generation == self.estimateGeneration else { return }
                    if let size {
                        self.estimateLabel.stringValue = "\(L("预计约")) \(localizedBytes(Int64(size)))"
                    } else {
                        self.estimateLabel.stringValue = "\(L("预计约")) —"
                    }
                }
            }
        }
        estimateWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    // MARK: 保存

    @objc private func copyClicked() {
        let format = self.format
        let quality = self.quality
        let target = currentTargetSize()
        let properties = exportProperties(targetSize: target)
        let data = Self.encodeData(cgImage: sourceCGImage, targetSize: target, format: format,
                                   quality: quality, properties: properties)
        if let data {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            let type: NSPasteboard.PasteboardType = format == .png
                ? .png
                : NSPasteboard.PasteboardType(UTType.jpeg.identifier)
            pasteboard.setData(data, forType: type)
        }
        close()
    }

    @objc private func saveClicked() {
        parentWindow.endSheet(panel)
        panel.orderOut(nil)

        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [format.utType]
        savePanel.canCreateDirectories = true
        savePanel.nameFieldStringValue = sourceURL.deletingPathExtension().lastPathComponent
            + "-副本." + format.fileExtension
        savePanel.directoryURL = sourceURL.deletingLastPathComponent()
        savePanel.beginSheetModal(for: parentWindow) { [weak self] response in
            guard let self else { return }
            guard response == .OK, let url = savePanel.url else {
                self.onClose?()
                return
            }
            self.write(to: url)
        }
    }

    private func write(to url: URL) {
        let target = currentTargetSize()
        let format = self.format
        let quality = self.quality
        let properties = exportProperties(targetSize: target)
        let source = sourceCGImage
        DispatchQueue.global(qos: .userInitiated).async {
            let data = Self.encodeData(cgImage: source, targetSize: target, format: format,
                                       quality: quality, properties: properties)
            DispatchQueue.main.async {
                if let data { try? data.write(to: url) }
                self.onClose?()
            }
        }
    }

    private func exportProperties(targetSize: NSSize) -> [CFString: Any]? {
        guard preserveEXIF else { return nil }
        var properties = sourceProperties
        properties[kCGImagePropertyOrientation] = 1
        properties[kCGImagePropertyPixelWidth] = Int(targetSize.width.rounded())
        properties[kCGImagePropertyPixelHeight] = Int(targetSize.height.rounded())
        if removeGPS { properties.removeValue(forKey: kCGImagePropertyGPSDictionary) }
        return properties
    }

    // MARK: 编码

    static func encodeData(cgImage: CGImage, targetSize: NSSize, format: SaveCopyFormat,
                           quality: CGFloat, properties: [CFString: Any]?) -> Data? {
        let width = max(1, Int(targetSize.width.rounded()))
        let height = max(1, Int(targetSize.height.rounded()))
        let scaled: CGImage
        if width == cgImage.width, height == cgImage.height {
            scaled = cgImage
        } else {
            let colorSpace = cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return nil
            }
            context.interpolationQuality = .high
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let image = context.makeImage() else { return nil }
            scaled = image
        }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, format.utType.identifier as CFString, 1, nil
        ) else { return nil }

        var options: [CFString: Any] = [:]
        if format == .jpeg {
            options[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(destination, scaled,
                                   (options.merging(properties ?? [:]) { _, new in new }) as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private func byteText(for url: URL) -> String {
        let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        if let size = (attributes[.size] as? NSNumber)?.int64Value {
            return localizedBytes(size)
        }
        return "—"
    }

    // MARK: 自检辅助

    var estimatedSizeTextForTesting: String { estimateLabel?.stringValue ?? "" }
    var targetSizeForTesting: NSSize { currentTargetSize() }
    var panelForTesting: NSPanel { panel }
    var formatForTesting: SaveCopyFormat { format }
    func cancelForTesting() { close() }
    func copyForTesting() { copyClicked() }

    func setPercentForTesting(_ value: CGFloat) {
        modeControl.selectedSegment = 1
        mode = 1
        sizeContainer.isHidden = true
        percentContainer.isHidden = false
        percentSlider.doubleValue = Double(value)
        percentChanged()
    }

    func setFormatForTesting(_ newFormat: SaveCopyFormat) {
        formatControl.selectedSegment = newFormat.rawValue
        formatChanged()
    }

    func setWidthForTesting(_ value: Int) {
        targetWidth = value
        clampTargets()
        if aspectLocked { syncHeightFromWidth() }
        updateEstimate()
    }
}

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

            label.cell?.backgroundStyle = .light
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

// MARK: - 设置持久化（只存设置；浏览记录需显式开启）

final class SettingsStore {
    static let shared = SettingsStore()

    private enum Key {
        static let appearance = "local.picview.settings.appearance"
        static let background = "local.picview.settings.background"
        static let thumbnails = "local.picview.settings.thumbnails"
        static let thumbnailSize = "local.picview.settings.thumbnailSize"
        static let slideshowInterval = "local.picview.settings.slideshowInterval"
        static let autoHideControls = "local.picview.settings.autoHideControls"
        static let rememberLastFolder = "local.picview.settings.rememberLastFolder"
        static let rememberRecentFiles = "local.picview.settings.rememberRecentFiles"
        static let restoreLastImage = "local.picview.settings.restoreLastImage"
        static let lastFolder = "local.picview.records.lastFolder"
        static let lastImage = "local.picview.records.lastImage"
        static let recentFiles = "local.picview.records.recentFiles"
    }

    private let defaults = UserDefaults.standard

    var backgroundStyle: CanvasBackgroundStyle? {
        get {
            guard let raw = defaults.string(forKey: Key.background) else { return nil }
            switch raw {
            case "white": return .white
            case "black": return .black
            case "checker": return .checker
            default: return nil
            }
        }
        set {
            if let newValue { defaults.set(["white": "white", "black": "black", "checker": "checker"][newValue.rawName], forKey: Key.background) }
            else { defaults.removeObject(forKey: Key.background) }
        }
    }

    var appearance: AppAppearance {
        get {
            guard let raw = defaults.object(forKey: Key.appearance) as? Int,
                  let value = AppAppearance(rawValue: raw) else { return .system }
            return value
        }
        set { defaults.set(newValue.rawValue, forKey: Key.appearance) }
    }

    var thumbnailsEnabled: Bool {
        get { defaults.object(forKey: Key.thumbnails) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.thumbnails) }
    }

    var thumbnailSize: CGFloat {
        get {
            let value = defaults.double(forKey: Key.thumbnailSize)
            return value > 0 ? CGFloat(value) : 62
        }
        set { defaults.set(Double(newValue), forKey: Key.thumbnailSize) }
    }

    var slideshowInterval: TimeInterval {
        get {
            let value = defaults.double(forKey: Key.slideshowInterval)
            return value > 0 ? value : 5
        }
        set { defaults.set(newValue, forKey: Key.slideshowInterval) }
    }

    var autoHideControls: Bool {
        get { defaults.object(forKey: Key.autoHideControls) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.autoHideControls) }
    }

    var rememberLastFolder: Bool {
        get { defaults.bool(forKey: Key.rememberLastFolder) }
        set {
            defaults.set(newValue, forKey: Key.rememberLastFolder)
            if !newValue { defaults.removeObject(forKey: Key.lastFolder) }
        }
    }

    var rememberRecentFiles: Bool {
        get { defaults.bool(forKey: Key.rememberRecentFiles) }
        set {
            defaults.set(newValue, forKey: Key.rememberRecentFiles)
            if !newValue { defaults.removeObject(forKey: Key.recentFiles) }
        }
    }

    var restoreLastImage: Bool {
        get { defaults.bool(forKey: Key.restoreLastImage) }
        set {
            defaults.set(newValue, forKey: Key.restoreLastImage)
            if !newValue { defaults.removeObject(forKey: Key.lastImage) }
        }
    }

    var lastFolderPath: String? { defaults.string(forKey: Key.lastFolder) }
    var lastImagePath: String? { defaults.string(forKey: Key.lastImage) }
    var recentFileCount: Int { (defaults.array(forKey: Key.recentFiles) as? [String])?.count ?? 0 }

    func recordOpen(folder: URL, file: URL) {
        if rememberLastFolder || restoreLastImage {
            defaults.set(folder.path, forKey: Key.lastFolder)
        }
        if restoreLastImage {
            defaults.set(file.path, forKey: Key.lastImage)
        }
        if rememberRecentFiles {
            var list = defaults.array(forKey: Key.recentFiles) as? [String] ?? []
            list.removeAll { $0 == file.path }
            list.insert(file.path, at: 0)
            if list.count > 10 { list = Array(list.prefix(10)) }
            defaults.set(list, forKey: Key.recentFiles)
        }
    }

    func resetAllSettings() {
        for key in [Key.appearance, Key.background, Key.thumbnails, Key.thumbnailSize, Key.slideshowInterval,
                    Key.autoHideControls, Key.rememberLastFolder, Key.rememberRecentFiles,
                    Key.restoreLastImage, Key.lastFolder, Key.lastImage, Key.recentFiles] {
            defaults.removeObject(forKey: key)
        }
    }

    func resetAllForTesting() { resetAllSettings() }

    func clearBrowsingRecords() {
        defaults.removeObject(forKey: Key.lastFolder)
        defaults.removeObject(forKey: Key.lastImage)
        defaults.removeObject(forKey: Key.recentFiles)
    }
}

private extension CanvasBackgroundStyle {
    var rawName: String {
        switch self {
        case .white: return "white"
        case .black: return "black"
        case .checker: return "checker"
        }
    }
}

// MARK: - 设置窗口

final class SettingsWindowController: NSObject {
    private let panel: NSPanel
    private let store = SettingsStore.shared
    private var tabButtons: [NSButton] = []
    private let contentContainer = NSView()
    private var selectedTab = 0

    var onApply: (() -> Void)?
    var onLanguageChanged: (() -> Void)?
    var onShortcutsChanged: (() -> Void)?
    var onAppearanceChanged: (() -> Void)?
    var onClose: (() -> Void)?

    override init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.title = L("设置")
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false

        panel.minSize = NSSize(width: 640, height: 520)
        panel.center()
        buildShell()
        select(tab: 0)
    }

    func show() {
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func closeWindow() {
        panel.orderOut(nil)
        onClose?()
    }

    private func buildShell() {
        let root = NSView(frame: panel.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 720, height: 560))
        root.wantsLayer = true
        root.layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)

        let sidebar = NSStackView()
        sidebar.orientation = .vertical
        sidebar.alignment = .leading
        sidebar.spacing = UITheme.Spacing.xs
        sidebar.translatesAutoresizingMaskIntoConstraints = false

        let titles = [L("通用"), L("快捷键"), L("语言"), L("隐私与记录")]
        for (index, title) in titles.enumerated() {
            let button = NSButton(title: title, target: self, action: #selector(tabClicked(_:)))
            button.tag = index
            button.isBordered = false
            button.font = UITheme.Fonts.body
            button.contentTintColor = UITheme.Colors.textSecondary
            button.alignment = .left
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(equalToConstant: 30).isActive = true
            sidebar.addArrangedSubview(button)
            tabButtons.append(button)
        }

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        let footer = UITheme.label("PicView \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))",
                                   font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        footer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sidebar)
        root.addSubview(contentContainer)
        root.addSubview(footer)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor, constant: 28),
            sidebar.widthAnchor.constraint(equalToConstant: 150),
            contentContainer.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: 24),
            contentContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
            contentContainer.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            contentContainer.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            footer.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
        panel.contentView = root
    }

    @objc private func tabClicked(_ sender: NSButton) {
        select(tab: sender.tag)
    }

    func applyThemeBackground() {
        panel.contentView?.layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)
        panel.contentView?.needsDisplay = true
    }

    private func select(tab: Int) {
        selectedTab = tab
        for (index, button) in tabButtons.enumerated() {
            button.contentTintColor = index == tab ? UITheme.Colors.accent : UITheme.Colors.textSecondary
            button.font = index == tab ? UITheme.Fonts.section : UITheme.Fonts.body
        }
        contentContainer.subviews.forEach { $0.removeFromSuperview() }
        let page: NSView
        switch tab {
        case 0: page = makeGeneralPage()
        case 1: page = makeShortcutPage()
        case 2: page = makeLanguagePage()
        default: page = makePrivacyPage()
        }
        page.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            page.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            page.bottomAnchor.constraint(lessThanOrEqualTo: contentContainer.bottomAnchor),
        ])
    }

    // MARK: 通用

    private func makeGeneralPage() -> NSView {
        let title = UITheme.label(L("通用"), font: UITheme.Fonts.title, color: UITheme.Colors.textPrimary)
        title.alignment = .left

        let background = NSSegmentedControl(labels: [L("自动"), L("白色"), L("黑色"), L("棋盘格")],
                                            trackingMode: .selectOne, target: self, action: #selector(backgroundChanged(_:)))
        background.font = UITheme.Fonts.body
        background.segmentStyle = .rounded
        switch store.backgroundStyle {
        case .white: background.selectedSegment = 1
        case .black: background.selectedSegment = 2
        case .checker: background.selectedSegment = 3
        default: background.selectedSegment = 0
        }
        background.setAccessibilityLabel(L("默认背景"))
        backgroundControlForTesting = background
        let backgroundRow = formRow(L("默认背景"), background)

        let appearance = NSSegmentedControl(labels: [L("跟随系统"), L("浅色"), L("深色")],
                                            trackingMode: .selectOne, target: self, action: #selector(appearanceChanged(_:)))
        appearance.font = UITheme.Fonts.body
        appearance.segmentStyle = .rounded
        appearance.selectedSegment = store.appearance.rawValue
        appearance.setAccessibilityLabel(L("外观"))
        let appearanceRow = formRow(L("外观"), appearance)

        let thumbnails = NSButton(checkboxWithTitle: L("显示缩略图条"), target: self, action: #selector(thumbnailsChanged))
        thumbnails.state = store.thumbnailsEnabled ? .on : .off
        thumbnails.font = UITheme.Fonts.body
        thumbnails.setAccessibilityLabel(L("显示缩略图条"))

        let thumbnailSlider = NSSlider(value: Double(store.thumbnailSize), minValue: 40, maxValue: 120,
                                       target: self, action: #selector(thumbnailSizeChanged))
        thumbnailSizeLabel = UITheme.label("\(Int(store.thumbnailSize)) pt", font: UITheme.Fonts.number, color: UITheme.Colors.textSecondary)
        thumbnailSizeLabel.alignment = .right
        thumbnailSizeLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true
        thumbnailSlider.setAccessibilityLabel(L("缩略图大小"))
        thumbnailSlider.translatesAutoresizingMaskIntoConstraints = false
        thumbnailSlider.widthAnchor.constraint(equalToConstant: 220).isActive = true
        let thumbnailSizeRow = formRow(L("缩略图大小"), NSStackView(views: [thumbnailSlider, thumbnailSizeLabel]))

        let interval = NSPopUpButton(frame: .zero, pullsDown: false)
        for value in [3.0, 5.0, 10.0] {
            interval.addItem(withTitle: "\(Int(value)) \(L("秒"))")
        }
        if let index = [3.0, 5.0, 10.0].firstIndex(of: store.slideshowInterval) { interval.selectItem(at: index) }
        interval.target = self
        interval.action = #selector(intervalChanged)
        interval.font = UITheme.Fonts.body
        interval.setAccessibilityLabel(L("幻灯片间隔"))
        let intervalRow = formRow(L("幻灯片间隔"), interval)

        let autoHide = NSButton(checkboxWithTitle: L("全屏时自动隐藏控制条"), target: self, action: #selector(autoHideChanged))
        autoHide.state = store.autoHideControls ? .on : .off
        autoHide.font = UITheme.Fonts.body

        let reset = UITheme.softButton(title: L("恢复默认设置"), target: self, action: #selector(resetAllSettings))
        let stack = NSStackView(views: [title, appearanceRow, backgroundRow, thumbnails, thumbnailSizeRow, intervalRow, autoHide, reset])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = UITheme.Spacing.l
        stack.setCustomSpacing(UITheme.Spacing.xl, after: title)
        return stack
    }

    @objc private func backgroundChanged(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 1: store.backgroundStyle = .white
        case 2: store.backgroundStyle = .black
        case 3: store.backgroundStyle = .checker
        default: store.backgroundStyle = nil
        }
        onApply?()
    }

    @objc private func thumbnailsChanged(_ sender: NSButton) {
        store.thumbnailsEnabled = sender.state == .on
        onApply?()
    }

    @objc private func thumbnailSizeChanged(_ sender: NSSlider) {
        store.thumbnailSize = CGFloat(sender.doubleValue)
        thumbnailSizeLabel?.stringValue = "\(Int(sender.doubleValue)) pt"
        onApply?()
    }

    @objc private func appearanceChanged(_ sender: NSSegmentedControl) {
        guard let value = AppAppearance(rawValue: sender.selectedSegment) else { return }
        store.appearance = value
        onAppearanceChanged?()
        panel.appearance = nil
        applyThemeBackground()
        select(tab: selectedTab)
    }

    @objc private func resetAllSettings() {
        store.resetAllSettings()
        ShortcutStore.shared.reset()
        onAppearanceChanged?()
        applyThemeBackground()
        onShortcutsChanged?()
        onApply?()
        select(tab: 0)
    }

    func resetAllSettingsForTesting() { resetAllSettings() }

    func setAppearanceForTesting(_ value: AppAppearance) {
        store.appearance = value
        onAppearanceChanged?()
        panel.appearance = nil
        applyThemeBackground()
        select(tab: selectedTab)
        select(tab: 0)
    }

    @objc private func intervalChanged(_ sender: NSPopUpButton) {
        let values: [TimeInterval] = [3, 5, 10]
        let index = max(0, min(values.count - 1, sender.indexOfSelectedItem))
        store.slideshowInterval = values[index]
        onApply?()
    }

    @objc private func autoHideChanged(_ sender: NSButton) {
        store.autoHideControls = sender.state == .on
        onApply?()
    }

    // MARK: 快捷键

    private var recordingAction: ShortcutAction?
    private var shortcutMonitor: Any?

    private func makeShortcutPage() -> NSView {
        let title = UITheme.label(L("快捷键"), font: UITheme.Fonts.title, color: UITheme.Colors.textPrimary)
        title.alignment = .left
        var rows: [NSView] = []
        for (index, action) in ShortcutAction.allCases.enumerated() {
            let name = UITheme.label(action.title, font: UITheme.Fonts.body, color: UITheme.Colors.textPrimary)
            name.alignment = .left
            name.widthAnchor.constraint(equalToConstant: 170).isActive = true
            let key = UITheme.label(ShortcutStore.keyName(ShortcutStore.shared.keyCode(for: action)),
                                    font: UITheme.Fonts.number, color: UITheme.Colors.textSecondary)
            key.alignment = .center
            key.widthAnchor.constraint(equalToConstant: 76).isActive = true
            let button = UITheme.softButton(title: L("修改"), target: self, action: #selector(recordShortcut(_:)))
            button.tag = index
            let row = NSStackView(views: [name, key, button])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = UITheme.Spacing.m
            rows.append(row)
        }
        let reset = UITheme.softButton(title: L("重置快捷键"), target: self, action: #selector(resetShortcuts))
        let hint = UITheme.label(L("菜单栏会显示自定义按键；⌘ 快捷键保持不变。"),
                                 font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        hint.alignment = .left
        var arranged: [NSView] = [title]
        arranged.append(contentsOf: rows)
        arranged.append(contentsOf: [reset, hint])
        let stack = NSStackView(views: arranged)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = UITheme.Spacing.s
        stack.setCustomSpacing(UITheme.Spacing.xl, after: title)
        stack.setCustomSpacing(UITheme.Spacing.l, after: rows.last ?? title)
        return stack
    }

    @objc private func recordShortcut(_ sender: NSButton) {
        let actions = ShortcutAction.allCases
        guard actions.indices.contains(sender.tag) else { return }
        recordingAction = actions[sender.tag]
        sender.title = L("按下新键…")
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let action = self.recordingAction else { return event }
            self.finishRecording(action: action, keyCode: event.keyCode)
            return nil
        }
    }

    private func finishRecording(action: ShortcutAction, keyCode: UInt16) {
        if let monitor = shortcutMonitor {
            NSEvent.removeMonitor(monitor)
            shortcutMonitor = nil
        }
        recordingAction = nil
        if keyCode == 53 {                    // Esc 取消
            select(tab: 1)
            return
        }
        if !ShortcutStore.shared.setKeyCode(keyCode, for: action) {
            NSSound.beep()
        }
        onShortcutsChanged?()
        select(tab: 1)
    }

    @objc private func resetShortcuts() {
        ShortcutStore.shared.reset()
        onShortcutsChanged?()
        select(tab: 1)
    }

    // MARK: 语言

    private func makeLanguagePage() -> NSView {
        let title = UITheme.label(L("语言"), font: UITheme.Fonts.title, color: UITheme.Colors.textPrimary)
        title.alignment = .left
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: AppLanguage.allCases.map { $0 == .system ? L("跟随系统") : $0.displayName })
        if let index = AppLanguage.allCases.firstIndex(of: Localization.selected) { popup.selectItem(at: index) }
        popup.target = self
        popup.action = #selector(languageChanged)
        popup.font = UITheme.Fonts.body
        popup.setAccessibilityLabel(L("显示语言"))
        let row = formRow(L("显示语言"), popup)
        let hint = UITheme.label(L("切换语言后设置窗口会关闭，重新打开即可看到新语言。"),
                                 font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        hint.alignment = .left
        let stack = NSStackView(views: [title, row, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = UITheme.Spacing.l
        stack.setCustomSpacing(UITheme.Spacing.xl, after: title)
        return stack
    }

    @objc private func languageChanged(_ sender: NSPopUpButton) {
        let languages = AppLanguage.allCases
        guard languages.indices.contains(sender.indexOfSelectedItem) else { return }
        Localization.set(languages[sender.indexOfSelectedItem])
        closeWindow()
        onLanguageChanged?()
    }

    // MARK: 隐私与记录

    private func makePrivacyPage() -> NSView {
        let title = UITheme.label(L("隐私与记录"), font: UITheme.Fonts.title, color: UITheme.Colors.textPrimary)
        title.alignment = .left

        let rememberFolder = NSButton(checkboxWithTitle: L("记住上次打开的文件夹"), target: self, action: #selector(privacyChanged(_:)))
        rememberFolder.tag = 0
        rememberFolder.state = store.rememberLastFolder ? .on : .off
        rememberFolder.font = UITheme.Fonts.body

        let recent = NSButton(checkboxWithTitle: L("记录最近打开的文件/文件夹"), target: self, action: #selector(privacyChanged(_:)))
        recent.tag = 1
        recent.state = store.rememberRecentFiles ? .on : .off
        recent.font = UITheme.Fonts.body

        let restore = NSButton(checkboxWithTitle: L("启动时恢复上次查看的图片"), target: self, action: #selector(privacyChanged(_:)))
        restore.tag = 2
        restore.state = store.restoreLastImage ? .on : .off
        restore.font = UITheme.Fonts.body

        countLabel = UITheme.label(localizedRecentCountText(), font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        countLabel?.alignment = .left

        let clear = UITheme.softButton(title: L("清空浏览记录"), target: self, action: #selector(clearRecords))
        let hint = UITheme.label(L("默认不记录任何浏览路径或历史；只有勾选后才会保存在本机。"),
                                 font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        hint.alignment = .left
        let stack = NSStackView(views: [title, rememberFolder, recent, restore, countLabel!, clear, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = UITheme.Spacing.m
        stack.setCustomSpacing(UITheme.Spacing.xl, after: title)
        return stack
    }

    private var countLabel: NSTextField?
    private var thumbnailSizeLabel: NSTextField!

    private func localizedRecentCountText() -> String {
        let format = L("最近记录：%d 条")
        return String(format: format, store.recentFileCount)
    }

    @objc private func privacyChanged(_ sender: NSButton) {
        switch sender.tag {
        case 0: store.rememberLastFolder = sender.state == .on
        case 1: store.rememberRecentFiles = sender.state == .on
        default: store.restoreLastImage = sender.state == .on
        }
        countLabel?.stringValue = localizedRecentCountText()
        onApply?()
    }

    @objc private func clearRecords() {
        store.clearBrowsingRecords()
        countLabel?.stringValue = localizedRecentCountText()
        onApply?()
    }

    // MARK: 自检辅助

    var panelForTesting: NSPanel { panel }
    var tabCountForTesting: Int { tabButtons.count }
    func selectTabForTesting(_ index: Int) { select(tab: index) }

    private weak var backgroundControlForTesting: NSSegmentedControl?

    func setBackgroundForTesting(_ segment: Int) {
        guard let control = backgroundControlForTesting else { return }
        control.selectedSegment = segment
        backgroundChanged(control)
    }

    private func findSegmentedControl(in view: NSView) -> NSSegmentedControl? {
        if let control = view as? NSSegmentedControl { return control }
        for subview in view.subviews {
            if let control = findSegmentedControl(in: subview) { return control }
        }
        return nil
    }

    // MARK: 布局辅助

    private func formRow(_ label: String, _ control: NSView) -> NSStackView {
        let name = UITheme.label(label, font: UITheme.Fonts.body, color: UITheme.Colors.textPrimary)
        name.alignment = .left
        name.widthAnchor.constraint(equalToConstant: 150).isActive = true
        let row = NSStackView(views: [name, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = UITheme.Spacing.m
        return row
    }
}

// MARK: - 自定义快捷键（应用内按键，单键录制）

enum ShortcutAction: String, CaseIterable {
    case previous, next, zoomIn, zoomOut, fit, actual
    case rotateLeft, rotateRight, thumbnails, infoOverlay, fullscreen

    var keyAction: KeyAction {
        switch self {
        case .previous: return .previous
        case .next: return .next
        case .zoomIn: return .zoomIn
        case .zoomOut: return .zoomOut
        case .fit: return .fitToWindow
        case .actual: return .actualSize
        case .rotateLeft: return .rotateLeft
        case .rotateRight: return .rotateRight
        case .thumbnails: return .toggleThumbnails
        case .infoOverlay: return .toggleInfoOverlay
        case .fullscreen: return .fullscreen
        }
    }

    var defaultKeyCode: UInt16 {
        switch self {
        case .previous: return 123
        case .next: return 124
        case .zoomIn: return 24
        case .zoomOut: return 27
        case .fit: return 29
        case .actual: return 18
        case .rotateLeft: return 33
        case .rotateRight: return 30
        case .thumbnails: return 17
        case .infoOverlay: return 34
        case .fullscreen: return 3
        }
    }

    var title: String {
        switch self {
        case .previous: return L("上一张")
        case .next: return L("下一张")
        case .zoomIn: return L("放大")
        case .zoomOut: return L("缩小")
        case .fit: return L("适应窗口")
        case .actual: return L("实际大小 (100%)")
        case .rotateLeft: return L("向左旋转 90°")
        case .rotateRight: return L("向右旋转 90°")
        case .thumbnails: return L("缩略图")
        case .infoOverlay: return L("信息浮层 (I)")
        case .fullscreen: return L("全屏")
        }
    }
}

final class ShortcutStore {
    static let shared = ShortcutStore()
    private let preferenceKey = "local.picview.shortcuts"
    private let defaults = UserDefaults.standard

    private var overrides: [String: Int] {
        get { defaults.dictionary(forKey: preferenceKey) as? [String: Int] ?? [:] }
        set { defaults.set(newValue, forKey: preferenceKey) }
    }

    func keyCode(for action: ShortcutAction) -> UInt16 {
        if let raw = overrides[action.rawValue] { return UInt16(raw) }
        return action.defaultKeyCode
    }

    func keyCode(forKeyCode code: UInt16) -> KeyAction? {
        for action in ShortcutAction.allCases where keyCode(for: action) == code {
            return action.keyAction
        }
        return nil
    }

    func setKeyCode(_ code: UInt16, for action: ShortcutAction) -> Bool {
        for other in ShortcutAction.allCases where other != action && keyCode(for: other) == code {
            return false
        }
        var map = overrides
        if code == action.defaultKeyCode { map.removeValue(forKey: action.rawValue) }
        else { map[action.rawValue] = Int(code) }
        overrides = map
        return true
    }

    func reset() {
        defaults.removeObject(forKey: preferenceKey)
    }

    func hasOverrides() -> Bool { !overrides.isEmpty }

    func hasOverride(for action: ShortcutAction) -> Bool {
        overrides[action.rawValue] != nil
    }

    func isRemappedDefault(_ code: UInt16) -> Bool {
        ShortcutAction.allCases.contains { action in
            overrides[action.rawValue] != nil && action.defaultKeyCode == code
        }
    }

    func conflict(for code: UInt16, excluding action: ShortcutAction) -> ShortcutAction? {
        ShortcutAction.allCases.first { $0 != action && keyCode(for: $0) == code }
    }

    static func keyName(_ code: UInt16) -> String {
        let letters: [UInt16: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 19: "2", 20: "3",
            21: "4", 22: "6", 23: "5", 25: "9", 26: "7", 28: "8", 31: "O", 32: "U", 35: "P",
            37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N",
            46: "M", 47: ".", 50: "`",
        ]
        if let letter = letters[code] { return letter }
        switch code {
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 49: return "Space"
        case 53: return "Esc"
        case 36: return "↩"
        case 48: return "⇥"
        case 51: return "⌫"
        case 18: return "1"
        case 29: return "0"
        case 27: return "-"
        case 24: return "="
        case 3: return "F"
        case 15: return "R"
        case 17: return "T"
        case 30: return "]"
        case 33: return "["
        case 34: return "I"
        case 32: return "U"
        default:
            if code >= 0 && code <= 127, let scalar = UnicodeScalar(Int(code) + 32) {
                let candidate = String(Character(scalar)).uppercased()
                if candidate.count == 1 { return candidate }
            }
            return "Key \(code)"
        }
    }
}

// MARK: - 当前文件夹监听（FSEvents，自动刷新缩略图/文件列表）

final class DirectoryWatcher {
    private var stream: FSEventStreamRef?
    private var debounceWork: DispatchWorkItem?
    var onChange: (() -> Void)?

    func watch(_ url: URL) {
        stop()
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            watcher.scheduleChange()
        }
        let paths = [url.path] as CFArray
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(nil, callback, &context, paths,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                               0.25, flags) else { return }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        FSEventStreamStart(stream)
    }

    func stop() {
        debounceWork?.cancel()
        debounceWork = nil
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    private func scheduleChange() {
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange?() }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    deinit { stop() }
}

// MARK: - 打印视图（只负责把图片等比放进纸张，设置交给系统面板）

final class PrintableImageView: NSView {
    var image: NSImage?
    var quarterTurns = 0

    override var isFlipped: Bool { false }

    var printedImageSize: NSSize {
        guard let image else { return .zero }
        return quarterTurns % 2 == 0
            ? image.size
            : NSSize(width: image.size.height, height: image.size.width)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        guard let image, let context = NSGraphicsContext.current?.cgContext,
              image.size.width > 0, image.size.height > 0 else { return }
        let target = printedImageSize
        let scale = min(bounds.width / target.width, bounds.height / target.height)
        let width = image.size.width * scale
        let height = image.size.height * scale
        context.saveGState()
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: CGFloat(quarterTurns) * .pi / 2)
        image.draw(in: NSRect(x: -width / 2, y: -height / 2, width: width, height: height),
                   from: .zero, operation: .sourceOver, fraction: 1)
        context.restoreGState()
    }
}

final class ViewerController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let model = ViewerModel()
    private var window: NSWindow?
    private var rootView: RootView?
    private var welcomeView: WelcomeView?
    private var canvas: ImageCanvasView?
    private var thumbnailScrollView: NSScrollView?
    private var thumbnailStrip: ThumbnailStripView?
    private var thumbnailMenuItem: NSMenuItem?
    private var thumbnailsEnabled = true
    private var canvasBottomToStrip: NSLayoutConstraint!
    private var canvasBottomToRoot: NSLayoutConstraint!
    private var infoPanel: NSPanel?
    private var aboutPanel: NSPanel?
    private var saveCopyController: SaveCopyPanelController?
    private var settingsWindow: SettingsWindowController?
    private let directoryWatcher = DirectoryWatcher()
    private var watchedDirectory: URL?
    private var watchedRecursive = false
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var infoOverlay: InfoOverlayView?
    private var infoOverlayVisible = false
    private var infoOverlayMenuItem: NSMenuItem?
    private var fullscreenHideTimer: Timer?
    private var fullscreenEventMonitor: Any?
    private var controlsHidden = false
    private var autoHideControls = true
    private var autoHideMenuItem: NSMenuItem?
    private var infoTextView: NSTextView?
    private var directory: URL?
    private let cache = NSCache<NSURL, NSImage>()   // 只留最近几张，避免大目录吃内存
    private let animator = FrameAnimator()

    private var zoomToolbar: ZoomToolbarView?
    private var toolbarBottomToStrip: NSLayoutConstraint!
    private var toolbarBottomToRoot: NSLayoutConstraint!
    private var loadingSpinner: NSProgressIndicator?
    private var spinnerWorkItem: DispatchWorkItem?
    private var backgroundPreference: CanvasBackgroundStyle?      // nil = 自动
    private var backgroundMenuItems: [NSMenuItem] = []
    private var edgePagingMenuItem: NSMenuItem?
    private var edgePagingEnabled = true
    private var imageLoadToken = CancellationToken()
    private var preloadToken = CancellationToken()
    private var currentIsPreview = false
    private var isLoadingFullResolution = false
    private var currentImagePixelSize = NSSize.zero
    private var currentHasAlpha = false

    private var slideshowTimer: Timer?
    private var slideshowActive = false
    private var slideshowPaused = false
    private var slideshowInterval: TimeInterval = 5
    private let slideshowIntervalOptions: [TimeInterval] = [3, 5, 10]
    private var slideshowMenuItem: NSMenuItem?
    private var slideshowIntervalItems: [NSMenuItem] = []

    private let thumbnailBarHeight: CGFloat = 84

    // MARK: 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        cache.countLimit = 4
        cache.totalCostLimit = 512 * 1024 * 1024      // 最多约 512MB 解码图，防大图叠加吃内存
        applyAppearanceSetting()
        buildMenu()
        showWindowIfNeeded()        // 直接打开程序：显示白色欢迎页（不自动弹选择框）

        if let path = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) {
            load(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        } else {
            restoreLastSessionIfNeeded()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count == 1 {
            load(urls[0])
        } else {
            openFiles(urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // 明确关闭 macOS 的「窗口恢复」：不把上次打开的内容/窗口写进 Saved State
    func applicationShouldSaveSecureApplicationState(_ app: NSApplication) -> Bool { false }
    func applicationShouldRestoreSecureApplicationState(_ app: NSApplication) -> Bool { false }

    func windowDidResize(_ notification: Notification) {
        updateThumbnailLayout()
        updateToolbar()          // 适应窗口模式下百分比会随窗口变化
        if let width = window?.contentView?.bounds.width {
            zoomToolbar?.setCompactWidth(width)
        }
    }

    func windowWillClose(_ notification: Notification) {
        animator.stop()
        slideshowTimer?.invalidate()
        slideshowTimer = nil
        NSApp.terminate(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window else { return }
        if model.isLoaded, let canvas {
            if window.firstResponder !== canvas { window.makeFirstResponder(canvas) }
        } else if let root = rootView, window.firstResponder !== root {
            window.makeFirstResponder(root)
        }
    }

    // MARK: 外观

    private func applyAppearanceSetting() {
        NSApp.appearance = SettingsStore.shared.appearance.nsAppearance
        refreshThemeSurfaces()
    }

    private func refreshThemeSurfaces() {
        window?.backgroundColor = UITheme.Colors.background
        rootView?.refreshAppearance()
        welcomeView?.refreshAppearance()
        thumbnailStrip?.refreshAppearance()
        infoOverlay?.refreshAppearance()
        // 缓存的关于/简介面板会保留创建时的颜色，外观切换时丢弃，下次按新外观重建
        if aboutPanel != nil {
            aboutPanel?.orderOut(nil)
            aboutPanel = nil
        }
        if infoPanel != nil {
            infoPanel?.orderOut(nil)
            infoPanel = nil
        }
        applyBackgroundPreference()
        updateToolbar()
        updateInfoOverlay()
    }

    // MARK: 窗口与布局

    private func showWindowIfNeeded() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "看图"
        window.backgroundColor = UITheme.Colors.background

        window.isRestorable = false
        window.minSize = NSSize(width: 640, height: 460)
        window.tabbingMode = .disallowed
        window.delegate = self
        window.center()

        let root = RootView(frame: .zero)
        root.onDropURLs = { [weak self] urls in self?.openDropped(urls) }
        root.onAppearanceChanged = { [weak self] in self?.refreshThemeSurfaces() }

        let welcome = WelcomeView()

        let canvas = ImageCanvasView(frame: .zero)
        canvas.contextMenuProvider = { [weak self] in self?.makeContextMenu() }
        canvas.handleKeyDown = { [weak self] code in self?.handleKey(code) ?? false }
        canvas.isHidden = true

        let strip = ThumbnailStripView(frame: .zero)
        strip.onSelect = { [weak self] index in self?.jump(to: index) }
        strip.onSizeChanged = { [weak self] in
            self?.updateThumbnailLayout()
            self?.thumbnailStrip?.scrollToSelected()
            if let size = self?.thumbnailStrip?.itemSize { SettingsStore.shared.thumbnailSize = size }
        }

        canvas.onZoomChanged = { [weak self] in
            self?.updateToolbar()
            self?.updateInfoOverlay()
            self?.maybeLoadFullResolution()
        }
        canvas.onEdgeClick = { [weak self] fraction in
            guard let self, self.edgePagingEnabled else { return }
            if fraction < 0.33 { self.previousAction() }
            else if fraction > 0.67 { self.nextAction() }
        }

        let toolbar = ZoomToolbarView()
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        toolbar.isHidden = true
        toolbar.onZoomOut = { [weak self] in self?.zoomOutAction() }
        toolbar.onZoomIn = { [weak self] in self?.zoomInAction() }
        toolbar.onFit = { [weak self] in self?.fitAction() }
        toolbar.onActual = { [weak self] in self?.actualSizeAction() }
        toolbar.onRotateLeft = { [weak self] in self?.rotateLeftAction() }
        toolbar.onRotateRight = { [weak self] in self?.rotateRightAction() }
        toolbar.onToggleThumbnails = { [weak self] in self?.toggleThumbnailsAction() }
        toolbar.onToggleSlideshow = { [weak self] in self?.toggleSlideshowAction() }
        toolbar.onToggleInfoOverlay = { [weak self] in self?.toggleInfoOverlay() }
        toolbar.onPercentMenu = { [weak self] button in self?.showZoomMenu(relativeTo: button) }

        let infoOverlay = InfoOverlayView()
        infoOverlay.translatesAutoresizingMaskIntoConstraints = false
        infoOverlay.isHidden = true

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true
        spinner.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView(frame: .zero)
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .allowed
        scroll.drawsBackground = true
        scroll.backgroundColor = UITheme.Colors.card
        scroll.documentView = strip
        scroll.isHidden = true

        for subview in [canvas, scroll, infoOverlay, toolbar, welcome, spinner] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: root.topAnchor),

            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scroll.heightAnchor.constraint(equalToConstant: thumbnailBarHeight),

            welcome.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            welcome.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            welcome.topAnchor.constraint(equalTo: root.topAnchor),
            welcome.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            toolbar.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 34),

            spinner.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: canvas.centerYAnchor),

            infoOverlay.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            infoOverlay.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
        ])

        canvasBottomToStrip = canvas.bottomAnchor.constraint(equalTo: scroll.topAnchor)
        canvasBottomToRoot = canvas.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        canvasBottomToRoot.isActive = true

        toolbarBottomToStrip = toolbar.bottomAnchor.constraint(equalTo: scroll.topAnchor, constant: -12)
        toolbarBottomToRoot = toolbar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
        toolbarBottomToRoot.isActive = true

        window.contentView = root
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        self.window = window
        self.rootView = root
        self.welcomeView = welcome
        self.canvas = canvas
        self.thumbnailScrollView = scroll
        self.thumbnailStrip = strip
        self.zoomToolbar = toolbar
        self.infoOverlay = infoOverlay
        self.loadingSpinner = spinner
        self.animator.attach(canvas)

        directoryWatcher.onChange = { [weak self] in self?.refreshWatchedDirectory() }
        observeMemoryPressure()

        let saved = SettingsStore.shared
        backgroundPreference = saved.backgroundStyle
        thumbnailsEnabled = saved.thumbnailsEnabled
        slideshowInterval = saved.slideshowInterval
        autoHideControls = saved.autoHideControls
        strip.adjustItemSize(by: saved.thumbnailSize - strip.itemSize)
        autoHideMenuItem?.state = autoHideControls ? .on : .off
        updateSlideshowUI()
        toolbar.setCompactWidth(window.contentView?.bounds.width ?? window.frame.width)

        window.makeFirstResponder(root)
    }

    private func showWelcome() {
        showWindowIfNeeded()
        animator.stop()
        canvas?.image = nil
        canvas?.isHidden = true
        canvas?.resetView()
        welcomeView?.isHidden = false
        stopWatching()
        infoOverlayVisible = false
        updateInfoOverlay()
        window?.title = L("看图")
        window?.subtitle = ""
        updateThumbnailVisibility()
        window?.makeFirstResponder(rootView)
    }

    private func showImage() {
        showWindowIfNeeded()          // 打开方式的事件可能在窗口创建前到达，必须先建窗口再切显隐
        welcomeView?.isHidden = true
        canvas?.isHidden = false
        window?.makeFirstResponder(canvas)
    }

    // MARK: 打开

    /// 命令行 / Finder「打开方式」入口：目录 → 递归打开；文件 → 打开其所在文件夹
    private func load(_ target: URL) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory) else {
            alert("\(L("路径不存在："))\n\(target.path)")
            return
        }
        if isDirectory.boolValue {
            openDirectory(target)
        } else {
            openFiles([target])
        }
    }

    private func openDirectory(_ url: URL) {
        let files = imageURLs(in: url)
        guard !files.isEmpty else {
            alert("\(L("这个文件夹（含子目录）里没有找到可显示的图片："))\n\(url.path)")
            return
        }
        directory = url
        present(files, selecting: nil, subtitle: url.path)
        startWatching(url, recursive: true)
    }

    /// 打开若干图片文件（菜单「打开文件…」/ 拖拽文件）
    /// - 只选一张：浏览它所在文件夹（不递归）并定位到该图
    /// - 选多张：就在所选图片之间切换
    private func openFiles(_ urls: [URL]) {
        var isDirectory: ObjCBool = false
        let files = urls.filter { url in
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                && !isDirectory.boolValue
                && supportedImageExtensions.contains(url.pathExtension.lowercased())
        }.sorted { lhs, rhs in
            let comparison = lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent)
            if comparison == .orderedSame {
                return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
            }
            return comparison == .orderedAscending
        }

        guard !files.isEmpty else {
            alert(L("选中的文件里没有可显示的图片。"))
            return
        }

        if files.count == 1, let single = files.first {
            let folder = single.deletingLastPathComponent()
            let siblings = imageURLs(in: folder, recursive: false)
            directory = folder
            present(siblings.isEmpty ? [single] : siblings, selecting: single, subtitle: folder.path)
            startWatching(folder, recursive: false)
        } else {
            stopWatching()
            present(files, selecting: nil, subtitle: localizedImageCount(files.count))
        }
    }

    private func openDropped(_ urls: [URL]) {
        var directories: [URL] = []
        var files: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
                if isDirectory.boolValue { directories.append(url) } else { files.append(url) }
            }
        }
        if let firstDirectory = directories.first {
            openDirectory(firstDirectory)
        } else {
            openFiles(files)
        }
    }

    private func present(_ files: [URL], selecting target: URL?, subtitle: String?) {
        guard !files.isEmpty else { return }
        stopSlideshow()
        model.reset(files, selecting: target)
        showImage()
        window?.subtitle = subtitle ?? ""
        thumbnailStrip?.setURLs(model.files)
        updateThumbnailLayout()
        updateThumbnailVisibility()
        displayCurrent()
    }

    // MARK: 显示

    // MARK: 显示

    private func displayCurrent() {
        guard let url = model.current else { return }
        imageLoadToken.cancel()
        imageLoadToken = CancellationToken()
        let token = imageLoadToken
        currentIsPreview = false
        isLoadingFullResolution = false
        canvas?.imagePixelSizeOverride = nil
        hideLoading()
        canvas?.dragFileURL = url
        SettingsStore.shared.recordOpen(folder: url.deletingLastPathComponent(), file: url)
        canvas?.resetView()
        currentImagePixelSize = pixelSize(of: url)
        currentHasAlpha = imageHasAlpha(url)
        applyBackgroundPreference()

        let title = "\(url.lastPathComponent)  —  \(model.positionText)"
        window?.title = title
        canvas?.setAccessibilityElement(true)
        canvas?.setAccessibilityRole(.image)
        canvas?.setAccessibilityLabel("\(url.lastPathComponent)，\(Int(currentImagePixelSize.width))×\(Int(currentImagePixelSize.height)) 像素")
        canvas?.setAccessibilityHelp(L("双击切换适应窗口/1:1，滚轮缩放，方向键切换图片"))
        updateToolbar()

        if frameCount(of: url) > 1 {          // 动图（多帧）交给逐帧播放
            animator.play(url)
            finishDisplayUpdate()
            return
        }

        animator.stop()

        if let cached = cache.object(forKey: url as NSURL) {
            canvas?.image = cached
            finishDisplayUpdate()
            return
        }

        canvas?.image = nil
        showLoadingSoon()

        let isHugeImage = currentImagePixelSize.width * currentImagePixelSize.height > 40_000_000
        if isHugeImage {
            // 超大图：先快速显示降采样预览；用户放大到 >50% 时再后台解码全图
            DispatchQueue.global(qos: .userInitiated).async {
                guard !token.isCancelled else { return }
                let preview = loadOrientedPreview(at: url, maxPixel: 2048)
                DispatchQueue.main.async { [weak self] in
                    guard let self, token === self.imageLoadToken, self.model.current == url else { return }
                    self.hideLoading()
                    guard let preview else { return }
                    self.canvas?.imagePixelSizeOverride = self.currentImagePixelSize
                    self.canvas?.image = preview
                    self.currentIsPreview = true
                    self.window?.title = title
                    self.updateToolbar()
                }
            }
            finishDisplayUpdate()
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            guard !token.isCancelled else { return }
            let image = loadOrientedImage(at: url)
            _ = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)   // 强制解码，避免主线程卡顿
            DispatchQueue.main.async { [weak self] in
                guard let self, token === self.imageLoadToken, self.model.current == url else { return }
                self.hideLoading()
                if let image {
                    self.cacheImage(image, for: url)
                    self.canvas?.image = image
                    self.window?.title = title
                } else {
                    self.window?.title = "无法显示 \(url.lastPathComponent)  —  \(self.model.positionText)"
                }
                self.updateToolbar()
            }
        }
        finishDisplayUpdate()
    }

    private func maybeLoadFullResolution() {
        // >80MP 的图即使放大也保持降采样预览，避免单张图占用数百 MB 内存
        guard currentIsPreview, !isLoadingFullResolution,
              currentImagePixelSize.width * currentImagePixelSize.height <= 80_000_000,
              let url = model.current,
              let scale = canvas?.currentScale, scale > 0.5 else { return }
        isLoadingFullResolution = true
        let token = imageLoadToken
        showLoadingSoon()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self, !token.isCancelled else { return }
            let image = loadOrientedImage(at: url)
            _ = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            DispatchQueue.main.async {
                guard token === self.imageLoadToken, self.model.current == url else { return }
                self.hideLoading()
                self.isLoadingFullResolution = false
                guard let image else { return }
                self.currentIsPreview = false
                self.cacheImage(image, for: url)
                self.canvas?.imagePixelSizeOverride = nil
                self.canvas?.image = image
                self.updateToolbar()
            }
        }
    }

    var isPreviewingForTesting: Bool { currentIsPreview }

    func applyAppearanceForTesting(_ value: AppAppearance) {
        NSApp.appearance = value.nsAppearance
        refreshThemeSurfaces()
    }

    var isDarkForTesting: Bool { UITheme.isDark }

    private func finishDisplayUpdate() {
        syncThumbnailSelection()
        refreshInfoPanelIfVisible()
        updateToolbar()
        updateInfoOverlay()
        preloadNeighbors()
    }

    private func showLoadingSoon() {
        spinnerWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, let spinner = self.loadingSpinner else { return }
            spinner.isHidden = false
            spinner.startAnimation(nil)
        }
        spinnerWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    private func hideLoading() {
        spinnerWorkItem?.cancel()
        spinnerWorkItem = nil
        loadingSpinner?.stopAnimation(nil)
        loadingSpinner?.isHidden = true
    }

    // MARK: 信息浮层

    @objc private func toggleInfoOverlayAction() { toggleInfoOverlay() }

    private func toggleInfoOverlay() {
        guard model.isLoaded else { return }
        infoOverlayVisible.toggle()
        updateInfoOverlay()
    }

    private func updateInfoOverlay() {
        guard let overlay = infoOverlay else { return }
        guard infoOverlayVisible, model.isLoaded, let url = model.current else {
            overlay.isHidden = true
            infoOverlayMenuItem?.state = .off
            zoomToolbar?.setInfoOverlayState(visible: false)
            return
        }
        let pixelSize = currentImagePixelSize
        let zoom = canvas?.zoomPercentage ?? 100
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
        let sizeText = bytes.map { localizedBytes($0.int64Value) } ?? "—"
        let meta = "\(Int(pixelSize.width))×\(Int(pixelSize.height)) · \(zoom)% · \(sizeText)"
        overlay.update(name: url.lastPathComponent, meta: meta, exif: exifSummary(for: url))
        overlay.isHidden = false
        window?.contentView?.layoutSubtreeIfNeeded()
        infoOverlayMenuItem?.state = .on
        zoomToolbar?.setInfoOverlayState(visible: true)
    }

    private func exifSummary(for url: URL) -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return ""
        }
        var parts: [String] = []
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let make = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespaces)
        let model = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespaces)
        if let make, let model { parts.append("\(make) \(model)") }
        else if let model { parts.append(model) }
        else if let make { parts.append(make) }
        if let fNumber = exif[kCGImagePropertyExifFNumber] as? Double, fNumber > 0 {
            parts.append(String(format: "f/%.1f", fNumber))
        }
        if let exposure = exif[kCGImagePropertyExifExposureTime] as? Double, exposure > 0 {
            if exposure < 1 { parts.append("1/\(Int((1 / exposure).rounded())) \(L("秒"))") }
            else { parts.append(String(format: "%.1f %@", exposure, L("秒"))) }
        }
        if let isoArray = exif[kCGImagePropertyExifISOSpeedRatings] as? [Int], let iso = isoArray.first {
            parts.append("ISO \(iso)")
        }
        if let date = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            parts.append(date.replacingOccurrences(of: ":", with: "-"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: 全屏自动隐藏

    @objc private func toggleAutoHideAction() {
        autoHideControls.toggle()
        SettingsStore.shared.autoHideControls = autoHideControls
        autoHideMenuItem?.state = autoHideControls ? .on : .off
        if autoHideControls, let window, window.styleMask.contains(.fullScreen) {
            scheduleFullscreenHide()
        } else {
            showControls()
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        installFullscreenMonitor()
        if autoHideControls { scheduleFullscreenHide() }
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        removeFullscreenMonitor()
        controlsHidden = false
        fullscreenHideTimer?.invalidate()
        fullscreenHideTimer = nil
        updateThumbnailVisibility()
        updateToolbar()
    }

    private func installFullscreenMonitor() {
        guard fullscreenEventMonitor == nil else { return }
        fullscreenEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]
        ) { [weak self] event in
            self?.fullscreenActivity()
            return event
        }
    }

    private func removeFullscreenMonitor() {
        if let monitor = fullscreenEventMonitor {
            NSEvent.removeMonitor(monitor)
            fullscreenEventMonitor = nil
        }
    }

    private func fullscreenActivity() {
        if controlsHidden { showControls() }
        if autoHideControls, let window, window.styleMask.contains(.fullScreen) {
            scheduleFullscreenHide()
        }
    }

    private func scheduleFullscreenHide() {
        guard autoHideControls, let window, window.styleMask.contains(.fullScreen) else { return }
        fullscreenHideTimer?.invalidate()
        fullscreenHideTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { [weak self] _ in
            self?.hideControlsNow()
        }
    }

    private func hideControlsNow() {
        guard !controlsHidden else { return }
        controlsHidden = true
        fullscreenHideTimer?.invalidate()
        fullscreenHideTimer = nil
        NSCursor.setHiddenUntilMouseMoves(true)
        updateThumbnailVisibility()
        updateToolbar()
    }

    private func showControls() {
        controlsHidden = false
        updateThumbnailVisibility()
        updateToolbar()
        if autoHideControls, let window, window.styleMask.contains(.fullScreen) {
            scheduleFullscreenHide()
        }
    }

    // 自检钩子
    func hideControlsForTesting() { hideControlsNow() }
    func showControlsForTesting() { showControls() }
    var controlsHiddenForTesting: Bool { controlsHidden }

    private func updateToolbar() {
        guard let toolbar = zoomToolbar else { return }
        let visible = model.isLoaded && canvas?.isHidden == false
        toolbar.isHidden = !visible || controlsHidden
        guard visible else { return }
        toolbar.update(percentage: canvas?.zoomPercentage ?? 100,
                       pixelSize: currentImagePixelSize,
                       thumbnailsVisible: !(thumbnailScrollView?.isHidden ?? true))
        toolbar.setSlideshowState(active: slideshowActive, paused: slideshowPaused)
        toolbar.setInfoOverlayState(visible: infoOverlayVisible)
        if controlsHidden { toolbar.isHidden = true }
    }

    /// 预加载前后各一张，翻页时更快出图
    private func preloadNeighbors() {
        guard model.count > 1 else { return }
        preloadToken.cancel()
        preloadToken = CancellationToken()
        let token = preloadToken
        let count = model.count
        for offset in [-1, 1] {
            let index = (model.index + offset + count) % count
            guard index != model.index else { continue }
            let url = model.files[index]
            if cache.object(forKey: url as NSURL) != nil { continue }
            if !shouldPreload(url) { continue }
            DispatchQueue.global(qos: .utility).async {
                guard !token.isCancelled else { return }
                let image = loadOrientedImage(at: url)
                _ = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                DispatchQueue.main.async { [weak self] in
                    guard let self, token === self.preloadToken, let image,
                          self.cache.object(forKey: url as NSURL) == nil else { return }
                    self.cacheImage(image, for: url)
                }
            }
        }
    }

    private func pixelSize(of url: URL) -> NSSize {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = properties[kCGImagePropertyPixelWidth] as? Int,
              var height = properties[kCGImagePropertyPixelHeight] as? Int else { return .zero }
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32) ?? 1
        if (5...8).contains(Int(orientation)) { swap(&width, &height) }
        return NSSize(width: width, height: height)
    }

    private func imageHasAlpha(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return false
        }
        if let hasAlpha = properties[kCGImagePropertyHasAlpha] as? Bool { return hasAlpha }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return false }
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    private func applyBackgroundPreference() {
        let style: CanvasBackgroundStyle
        if let preference = backgroundPreference {
            style = preference
        } else {
            // 自动：透明图用棋盘格；不透明图在深色外观下用黑底，浅色用白底
            style = currentHasAlpha ? .checker : (UITheme.isDark ? .black : .white)
        }
        canvas?.backgroundStyle = style
        updateBackgroundMenuState()
    }

    private func updateBackgroundMenuState() {
        for (index, item) in backgroundMenuItems.enumerated() {
            let selected: Bool
            if index == 0 {
                selected = backgroundPreference == nil
            } else {
                selected = backgroundPreference?.rawValue == index - 1
            }
            item.state = selected ? .on : .off
        }
    }

    // MARK: 幻灯片

    @objc private func toggleSlideshowAction() {
        guard model.isLoaded else { return }
        if !slideshowActive {
            slideshowActive = true
            slideshowPaused = false
            scheduleSlideshow()
        } else if slideshowPaused {
            slideshowPaused = false
            scheduleSlideshow()
        } else {
            slideshowPaused = true
            slideshowTimer?.invalidate()
            slideshowTimer = nil
        }
        updateSlideshowUI()
    }

    private func startSlideshow(interval: TimeInterval) {
        guard model.isLoaded else { return }
        slideshowInterval = interval
        slideshowActive = true
        slideshowPaused = false
        scheduleSlideshow()
        updateSlideshowUI()
    }

    private func scheduleSlideshow() {
        slideshowTimer?.invalidate()
        slideshowTimer = nil
        guard slideshowActive, !slideshowPaused else { return }
        slideshowTimer = Timer.scheduledTimer(withTimeInterval: slideshowInterval, repeats: true) { [weak self] _ in
            guard let self, self.slideshowActive, !self.slideshowPaused else { return }
            guard self.model.index < self.model.count - 1 else {
                self.stopSlideshow()                    // 播到最后一张停止，不回到第一张
                return
            }
            self.model.next()
            self.displayCurrent()
        }
    }

    private func stopSlideshow() {
        slideshowTimer?.invalidate()
        slideshowTimer = nil
        slideshowActive = false
        slideshowPaused = false
        updateSlideshowUI()
    }

    private func updateSlideshowUI() {
        slideshowMenuItem?.state = (slideshowActive && !slideshowPaused) ? .on : .off
        for item in slideshowIntervalItems {
            item.state = abs(slideshowInterval - TimeInterval(item.tag)) < 0.01 ? .on : .off
        }
        updateToolbar()
    }

    @objc private func slideshowIntervalAction(_ sender: NSMenuItem) {
        slideshowInterval = TimeInterval(sender.tag)
        SettingsStore.shared.slideshowInterval = slideshowInterval
        if slideshowActive { scheduleSlideshow() }
        updateSlideshowUI()
    }

    private func jump(to index: Int) {
        guard model.isLoaded else { return }
        model.select(index)
        displayCurrent()
    }

    /// NSOpenPanel 会把上次浏览目录写进 NSOSPLastRootDirectory，这里在面板关闭后清掉，避免留下浏览路径
    private func clearOpenPanelHistory() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            UserDefaults.standard.removeObject(forKey: "NSOSPLastRootDirectory")
        }
    }

    private func alert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = L("看图")
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: L("好"))
        alert.runModal()
    }

    // MARK: 缩略图条

    private func updateThumbnailLayout() {
        guard let strip = thumbnailStrip, let scroll = thumbnailScrollView else { return }
        let height = max(scroll.contentSize.height, thumbnailBarHeight)
        let width = max(strip.contentWidth, scroll.contentSize.width)
        strip.frame = NSRect(x: 0, y: 0, width: width, height: height)
    }

    // MARK: 文件夹监听 / 内存压力

    private func startWatching(_ url: URL, recursive: Bool) {
        watchedDirectory = url
        watchedRecursive = recursive
        directoryWatcher.watch(url)
    }

    private func stopWatching() {
        watchedDirectory = nil
        directoryWatcher.stop()
    }

    private func refreshWatchedDirectory() {
        guard let directory = watchedDirectory, model.isLoaded else { return }
        let newFiles = imageURLs(in: directory, recursive: watchedRecursive)
        guard !newFiles.isEmpty else {
            stopWatching()
            model.reset([], selecting: nil)
            thumbnailStrip?.setURLs([])
            canvas?.image = nil
            animator.stop()
            showWelcome()
            window?.subtitle = L("文件夹已空")
            return
        }
        let currentPath = model.current?.standardizedFileURL.path
        let fallbackIndex = min(model.index, newFiles.count - 1)
        let target = currentPath.flatMap { path in
            newFiles.first { $0.standardizedFileURL.path == path }
        } ?? newFiles[fallbackIndex]
        let oldCurrent = model.current?.standardizedFileURL.path
        model.reset(newFiles, selecting: target)
        thumbnailStrip?.setURLs(model.files)
        updateThumbnailLayout()
        updateThumbnailVisibility()
        if model.current?.standardizedFileURL.path != oldCurrent {
            displayCurrent()
        } else {
            window?.title = "\(model.current?.lastPathComponent ?? "")  —  \(model.positionText)"
            syncThumbnailSelection()
            updateInfoOverlay()
        }
    }

    private func observeMemoryPressure() {
        guard memoryPressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.cache.removeAllObjects()
            self.preloadToken.cancel()
        }
        source.resume()
        memoryPressureSource = source
    }

    private func cacheImage(_ image: NSImage, for url: URL) {
        let pixels = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh } ?? 0
        cache.setObject(image, forKey: url as NSURL, cost: max(pixels, 1) * 4)
    }

    private func shouldPreload(_ url: URL) -> Bool {
        let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        if let size = (attributes[.size] as? NSNumber)?.int64Value, size > 60 * 1024 * 1024 { return false }
        let pixels = pixelSize(of: url)
        if pixels.width * pixels.height > 30_000_000 { return false }
        return true
    }

    // 自检钩子
    var watchedDirectoryForTesting: URL? { watchedDirectory }
    func refreshWatchedDirectoryForTesting() { refreshWatchedDirectory() }

    private func updateThumbnailVisibility() {
        guard let scroll = thumbnailScrollView else { return }
        let show = thumbnailsEnabled && model.count > 1 && model.isLoaded
        scroll.isHidden = !show
        if show {
            canvasBottomToRoot.isActive = false
            canvasBottomToStrip.isActive = true
            toolbarBottomToRoot.isActive = false
            toolbarBottomToStrip.isActive = true
            updateThumbnailLayout()
        } else {
            canvasBottomToStrip.isActive = false
            canvasBottomToRoot.isActive = true
            toolbarBottomToStrip.isActive = false
            toolbarBottomToRoot.isActive = true
        }
        if controlsHidden { scroll.isHidden = true }
        thumbnailMenuItem?.state = thumbnailsEnabled ? .on : .off
        window?.contentView?.layoutSubtreeIfNeeded()
        updateToolbar()
    }

    private func syncThumbnailSelection() {
        guard let strip = thumbnailStrip else { return }
        strip.selectedIndex = model.index
        guard thumbnailScrollView?.isHidden == false else { return }
        DispatchQueue.main.async { strip.scrollToSelected() }
    }

    private func setThumbnailsEnabled(_ enabled: Bool) {
        thumbnailsEnabled = enabled
        SettingsStore.shared.thumbnailsEnabled = enabled
        updateThumbnailVisibility()
    }

    // MARK: 简介

    // MARK: 关于

    private var bundleShortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.5.0"
    }

    private var bundleBuildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "10"
    }

    private var buildTimeText: String {
        (Bundle.main.object(forInfoDictionaryKey: "PicViewBuildTime") as? String) ?? "开发构建"
    }

    private var gitCommitText: String {
        (Bundle.main.object(forInfoDictionaryKey: "PicViewGitCommit") as? String) ?? ""
    }

    private var gitHubURLString: String {
        (Bundle.main.object(forInfoDictionaryKey: "PicViewGitHub") as? String) ?? "https://github.com/vulcasa/"
    }

    private func versionLineText(_ version: String, _ build: String) -> String {
        Localization.isChinese
            ? "\(L("版本")) \(version)（build \(build)）"
            : "\(L("版本")) \(version) (build \(build))"
    }

    private func labelLineText(_ label: String, _ value: String) -> String {
        Localization.isChinese ? "\(label)：\(value)" : "\(label): \(value)"
    }

    private func versionSummaryText() -> String {
        let appName = (Localization.resolved == .zhHans || Localization.resolved == .zhHant) ? "看图 PicView" : "PicView"
        var lines = [
            appName,
            versionLineText(bundleShortVersion, bundleBuildNumber),
            labelLineText(L("构建时间"), buildTimeText),
            "GitHub：\(gitHubURLString)",
        ]
        if !gitCommitText.isEmpty, gitCommitText != "unknown" {
            lines.insert(labelLineText(L("提交"), gitCommitText), at: 3)
        }
        return lines.joined(separator: "\n")
    }

    @objc private func showSettingsAction() {
        if settingsWindow == nil {
            let controller = SettingsWindowController()
            controller.onApply = { [weak self] in self?.applySettingsChange() }
            controller.onLanguageChanged = { [weak self] in
                self?.settingsWindow = nil
                self?.rebuildLocalizedUI()
            }
            controller.onShortcutsChanged = { [weak self] in self?.buildMenu() }
            controller.onClose = { [weak self] in self?.settingsWindow = nil }
            controller.onAppearanceChanged = { [weak self] in
                self?.applyAppearanceSetting()
                self?.refreshThemeSurfaces()
            }
            settingsWindow = controller
        }
        settingsWindow?.show()
    }

    private func applySettingsChange() {
        let settings = SettingsStore.shared
        backgroundPreference = settings.backgroundStyle
        thumbnailsEnabled = settings.thumbnailsEnabled
        slideshowInterval = settings.slideshowInterval
        autoHideControls = settings.autoHideControls
        autoHideMenuItem?.state = autoHideControls ? .on : .off
        thumbnailsButtonState()
        if let strip = thumbnailStrip, abs(strip.itemSize - settings.thumbnailSize) > 0.5 {
            strip.adjustItemSize(by: settings.thumbnailSize - strip.itemSize)
        }
        applyBackgroundPreference()
        updateThumbnailVisibility()
        updateSlideshowUI()
    }

    private func thumbnailsButtonState() {
        thumbnailMenuItem?.state = thumbnailsEnabled ? .on : .off
    }

    private func restoreLastSessionIfNeeded() {
        let settings = SettingsStore.shared
        if settings.restoreLastImage, let path = settings.lastImagePath,
           FileManager.default.fileExists(atPath: path) {
            load(URL(fileURLWithPath: path))
            return
        }
        if settings.rememberLastFolder, let path = settings.lastFolderPath {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                openDirectory(URL(fileURLWithPath: path))
            }
        }
    }

    @objc private func languageMenuAction(_ sender: NSMenuItem) {
        guard let language = AppLanguage(rawValue: sender.tag) else { return }
        Localization.set(language)
        rebuildLocalizedUI()
    }

    private func rebuildLocalizedUI() {
        settingsWindow?.closeWindow()
        settingsWindow = nil
        buildMenu()
        welcomeView?.applyLanguage()
        zoomToolbar?.applyLanguage()
        infoOverlay?.applyLanguage()
        aboutPanel?.orderOut(nil)
        aboutPanel = nil
        if model.isLoaded {
            updateThumbnailVisibility()
            updateToolbar()
            updateSlideshowUI()
            updateBackgroundMenuState()
            updateInfoOverlay()
            refreshInfoPanelIfVisible()
            window?.title = "\(model.current?.lastPathComponent ?? "")  —  \(model.positionText)"
        } else {
            window?.title = L("看图")
        }
    }

    @objc private func showAboutAction() {
        if let aboutPanel {
            aboutPanel.makeKeyAndOrderFront(nil)
            return
        }

        let width: CGFloat = UITheme.Size.panelWidth
        let height: CGFloat = 448
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = L("关于")
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false

        panel.center()

        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        content.wantsLayer = true
        content.layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)

        let iconView = NSImageView()
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 96).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let appName = (Localization.resolved == .zhHans || Localization.resolved == .zhHant)
            ? "看图 PicView" : "PicView"
        let nameLabel = UITheme.label(appName, font: UITheme.Fonts.display, color: UITheme.Colors.textPrimary)
        let versionLabel = UITheme.label(versionLineText(bundleShortVersion, bundleBuildNumber),
                                         font: UITheme.Fonts.body, color: UITheme.Colors.textSecondary)
        let buildLabel = UITheme.label(labelLineText(L("构建时间"), buildTimeText),
                                       font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)

        let githubButton = NSButton(title: gitHubURLString.replacingOccurrences(of: "https://", with: ""),
                                    target: self, action: #selector(openGitHubAction))
        githubButton.isBordered = false
        githubButton.font = UITheme.Fonts.body
        githubButton.contentTintColor = UITheme.Colors.accent
        githubButton.toolTip = L("在浏览器中打开 GitHub")
        githubButton.translatesAutoresizingMaskIntoConstraints = false

        let copyButton = UITheme.softButton(title: L("复制版本信息"), target: self, action: #selector(copyVersionInfoAction))
        let okButton = UITheme.primaryButton(title: L("好"), target: self, action: #selector(closeAboutAction))
        let buttonRow = NSStackView(views: [copyButton, okButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = UITheme.Spacing.s
        buttonRow.alignment = .centerY

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(equalToConstant: 240).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true

        var arranged: [NSView] = [iconView, nameLabel, versionLabel, buildLabel]
        if !gitCommitText.isEmpty, gitCommitText != "unknown" {
            arranged.append(UITheme.label(labelLineText(L("提交"), gitCommitText), font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary))
        }
        arranged.append(contentsOf: [divider, githubButton, buttonRow])

        let stack = NSStackView(views: arranged)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = UITheme.Spacing.s
        stack.setCustomSpacing(UITheme.Spacing.l, after: iconView)
        stack.setCustomSpacing(UITheme.Spacing.xs, after: nameLabel)
        stack.setCustomSpacing(2, after: versionLabel)
        stack.setCustomSpacing(UITheme.Spacing.l, after: divider)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor, constant: -8),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: width - 48),
        ])
        panel.contentView = content
        aboutPanel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func openGitHubAction() {
        guard let url = URL(string: gitHubURLString) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func copyVersionInfoAction() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(versionSummaryText(), forType: .string)
    }

    @objc private func closeAboutAction() {
        aboutPanel?.orderOut(nil)
    }

    private func showInfo() {
        guard let url = model.current else { return }
        if infoPanel == nil { createInfoPanel() }
        refreshInfoPanel(url: url)
        infoPanel?.makeKeyAndOrderFront(nil)
    }

    private func refreshInfoPanelIfVisible() {
        guard let panel = infoPanel, panel.isVisible, let url = model.current else { return }
        refreshInfoPanel(url: url)
    }

    private func createInfoPanel() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 580),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = L("简介")
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false

        panel.isRestorable = false
        panel.center()

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 470, height: 580))
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.backgroundColor = .white
        textView.textContainerInset = NSSize(width: 16, height: 16)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 470, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = NSSize(width: 0, height: 580)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 470, height: 540))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .white
        scroll.documentView = textView
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let copyButton = UITheme.softButton(title: L("复制全部信息"), target: self, action: #selector(copyInfoAction))

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 470, height: 580))
        container.addSubview(scroll)
        container.addSubview(copyButton)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: copyButton.topAnchor, constant: -8),
            copyButton.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            copyButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
        ])
        panel.contentView = container

        infoPanel = panel
        infoTextView = textView
    }

    private func refreshInfoPanel(url: URL) {
        infoTextView?.textStorage?.setAttributedString(infoText(for: url))
        infoPanel?.title = "\(L("简介")) — \(url.lastPathComponent)"
    }

    private func infoText(for url: URL) -> NSAttributedString {
        let text = NSMutableAttributedString(string: "")
        let titleFont = UITheme.Fonts.title
        let headerFont = UITheme.Fonts.section
        let bodyFont = UITheme.Fonts.body
        let labelColor = UITheme.Colors.textPrimary
        let valueColor = UITheme.Colors.textSecondary
        let headerColor = UITheme.Colors.textPrimary

        func paragraph(_ spacing: CGFloat) -> NSParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = spacing
            style.tabStops = [NSTextTab(textAlignment: .left, location: 92)]
            style.defaultTabInterval = 92
            return style
        }
        func append(_ string: String, font: NSFont, color: NSColor, spacing: CGFloat = 1) {
            text.append(NSAttributedString(string: string + "\n", attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph(spacing),
            ]))
        }
        func header(_ title: String) { append(L(title), font: headerFont, color: headerColor, spacing: 5) }
        func row(_ label: String, _ value: String) {
            let style = paragraph(1)
            text.append(NSAttributedString(string: L(label) + "\t", attributes: [
                .font: bodyFont, .foregroundColor: labelColor, .paragraphStyle: style,
            ]))
            text.append(NSAttributedString(string: L(value) + "\n", attributes: [
                .font: bodyFont, .foregroundColor: valueColor, .paragraphStyle: style,
            ]))
        }

        append(url.lastPathComponent, font: titleFont, color: UITheme.Colors.textPrimary, spacing: 12)

        let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        header("文件")
        if let size = (attributes[.size] as? NSNumber)?.int64Value {
            row("大小", localizedBytes(size))
        }
        if let modified = attributes[.modificationDate] as? Date { row("修改日期", formattedDate(modified)) }
        if let created = attributes[.creationDate] as? Date { row("创建日期", formattedDate(created)) }
        row("位置", url.deletingLastPathComponent().path)

        header("图像")
        var pixelWidth: Int?
        var pixelHeight: Int?
        var formatName: String?
        var colorModel: String?
        var colorProfile: String?
        var depth: Int?
        var dpiWidth: Double?
        var dpiHeight: Double?
        var exifTiffRows: [(String, String)] = []
        var gpsInfoRows: [(String, String)] = []
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            if let type = CGImageSourceGetType(source) { formatName = imageFormatName(type as String) }
            if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int
                pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int
                colorModel = properties[kCGImagePropertyColorModel] as? String
                colorProfile = properties[kCGImagePropertyProfileName] as? String
                depth = properties[kCGImagePropertyDepth] as? Int
                dpiWidth = properties[kCGImagePropertyDPIWidth] as? Double
                dpiHeight = properties[kCGImagePropertyDPIHeight] as? Double
                if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                    exifTiffRows.append(contentsOf: tiffRows(from: tiff))
                }
                if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                    exifTiffRows.append(contentsOf: exifRows(from: exif))
                }
                if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] {
                    gpsInfoRows = gpsRows(from: gps)
                }
            }
        }
        if var pixelWidth, var pixelHeight {
            let orientation = (propertiesOrientation(for: url))
            if (5...8).contains(Int(orientation)) { swap(&pixelWidth, &pixelHeight) }
            row(L("尺寸"), "\(pixelWidth) × \(pixelHeight) \(L("像素"))")
        }
        if let formatName { row("格式", formatName) }
        if let colorModel {
            let value = colorProfile.map {
                Localization.isChinese ? "\(colorModel)（\($0)）" : "\(colorModel) (\($0))"
            } ?? colorModel
            row("色彩空间", value)
        }
        if let depth { row(L("位深"), "\(depth) \(L("bit/通道"))") }
        if let dpiWidth, let dpiHeight, dpiWidth > 0, dpiHeight > 0 {
            row("DPI", String(format: "%.0f × %.0f", dpiWidth, dpiHeight))
        }

        if exifTiffRows.isEmpty {
            row("EXIF", "无 EXIF 信息")
        } else {
            append("", font: bodyFont, color: .clear, spacing: 0)
            header("EXIF / 拍摄信息")
            for (label, value) in exifTiffRows { row(label, value) }
        }
        if !gpsInfoRows.isEmpty {
            append("", font: bodyFont, color: .clear, spacing: 0)
            header("GPS 信息")
            for (label, value) in gpsInfoRows { row(label, value) }
        }
        return text
    }

    private func gpsRows(from gps: [CFString: Any]) -> [(String, String)] {
        var rows: [(String, String)] = []
        func coordinate(latitude: Bool) -> String? {
            let valueKey = latitude ? kCGImagePropertyGPSLatitude : kCGImagePropertyGPSLongitude
            let refKey = latitude ? kCGImagePropertyGPSLatitudeRef : kCGImagePropertyGPSLongitudeRef
            guard let value = gps[valueKey] as? Double,
                  let ref = gps[refKey] as? String else { return nil }
            let sign = (ref == "S" || ref == "W") ? -1.0 : 1.0
            return String(format: "%.6f°", value * sign)
        }
        if let latitude = coordinate(latitude: true) { rows.append(("纬度", latitude)) }
        if let longitude = coordinate(latitude: false) { rows.append(("经度", longitude)) }
        if let altitude = gps[kCGImagePropertyGPSAltitude] as? Double {
            rows.append((L("海拔"), String(format: "%.1f %@", altitude, L("米"))))
        }
        if let stamp = gps[kCGImagePropertyGPSTimeStamp] as? String {
            rows.append(("GPS 时间", stamp))
        }
        return rows
    }

    func infoSummary(for url: URL) -> String { infoText(for: url).string }

    private func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private func propertiesOrientation(for url: URL) -> UInt32 {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let orientation = properties[kCGImagePropertyOrientation] as? UInt32 else { return 1 }
        return orientation
    }

    private func imageFormatName(_ type: String) -> String {
        switch type {
        case "public.jpeg": return "JPEG"
        case "public.png": return "PNG"
        case "com.compuserve.gif": return "GIF"
        case "public.heic", "public.heif": return "HEIC"
        case "org.webmproject.webp": return "WebP"
        case "public.avif": return "AVIF"
        case "public.tiff": return "TIFF"
        case "com.microsoft.bmp": return "BMP"
        default: return UTType(type)?.localizedDescription ?? type
        }
    }

    private let exifLabels: [CFString: String] = [
        kCGImagePropertyExifDateTimeOriginal: "拍摄时间",
        kCGImagePropertyExifDateTimeDigitized: "数字化时间",
        kCGImagePropertyExifFNumber: "光圈 (F)",
        kCGImagePropertyExifExposureTime: "快门速度",
        kCGImagePropertyExifISOSpeedRatings: "ISO",
        kCGImagePropertyExifFocalLength: "焦距 (mm)",
        kCGImagePropertyExifFocalLenIn35mmFilm: "等效焦距 (mm)",
        kCGImagePropertyExifLensModel: "镜头",
        kCGImagePropertyExifExposureBiasValue: "曝光补偿",
        kCGImagePropertyExifFlash: "闪光灯",
        kCGImagePropertyExifExposureProgram: "曝光程序",
        kCGImagePropertyExifWhiteBalance: "白平衡",
        kCGImagePropertyExifMeteringMode: "测光模式",
    ]

    private let exifOrder: [CFString] = [
        kCGImagePropertyExifDateTimeOriginal,
        kCGImagePropertyExifDateTimeDigitized,
        kCGImagePropertyExifExposureTime,
        kCGImagePropertyExifFNumber,
        kCGImagePropertyExifISOSpeedRatings,
        kCGImagePropertyExifFocalLength,
        kCGImagePropertyExifFocalLenIn35mmFilm,
        kCGImagePropertyExifLensModel,
        kCGImagePropertyExifExposureBiasValue,
        kCGImagePropertyExifFlash,
        kCGImagePropertyExifExposureProgram,
        kCGImagePropertyExifWhiteBalance,
        kCGImagePropertyExifMeteringMode,
    ]

    private func exifRows(from dictionary: [CFString: Any]) -> [(String, String)] {
        var rows: [(String, String)] = []
        for key in exifOrder {
            if let value = dictionary[key] {
                rows.append((exifLabels[key] ?? (key as String), exifValueText(key, value)))
            }
        }
        let rest = dictionary
            .filter {
                $0.key != kCGImagePropertyExifMakerNote
                    && $0.key != kCGImagePropertyExifUserComment
                    && $0.key != kCGImagePropertyExifPixelXDimension
                    && $0.key != kCGImagePropertyExifPixelYDimension
            }
            .filter { !exifOrder.contains($0.key) }
            .sorted { ($0.key as String) < ($1.key as String) }
        for (key, value) in rest { rows.append((key as String, exifValueText(key, value))) }
        return rows
    }

    private func tiffRows(from dictionary: [CFString: Any]) -> [(String, String)] {
        let labels: [CFString: String] = [
            kCGImagePropertyTIFFMake: "相机品牌",
            kCGImagePropertyTIFFModel: "相机型号",
            kCGImagePropertyTIFFDateTime: "文件修改时间",
            kCGImagePropertyTIFFSoftware: "软件",
            kCGImagePropertyTIFFOrientation: "方向",
        ]
        let order: [CFString] = [
            kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFDateTime,
            kCGImagePropertyTIFFSoftware, kCGImagePropertyTIFFOrientation,
        ]
        var rows: [(String, String)] = []
        for key in order {
            if let value = dictionary[key] { rows.append((labels[key] ?? (key as String), exifValueText(key, value))) }
        }
        return rows
    }

    private func exifValueText(_ key: CFString, _ value: Any) -> String {
        switch key {
        case kCGImagePropertyExifExposureTime:
            if let seconds = (value as? NSNumber)?.doubleValue, seconds > 0 {
                if seconds >= 1 { return String(format: "%.1f 秒", seconds) }
                return "1/\(Int((1 / seconds).rounded())) \(L("秒"))"
            }
        case kCGImagePropertyExifFNumber:
            if let f = (value as? NSNumber)?.doubleValue { return String(format: "f/%.1f", f) }
        case kCGImagePropertyExifFocalLength, kCGImagePropertyExifFocalLenIn35mmFilm:
            if let f = (value as? NSNumber)?.doubleValue { return String(format: "%.0f mm", f) }
        case kCGImagePropertyExifExposureBiasValue:
            if let ev = (value as? NSNumber)?.doubleValue { return String(format: "%+.1f EV", ev) }
        case kCGImagePropertyExifFlash:
            if let code = (value as? NSNumber)?.intValue { return Self.flashText(code) }
        case kCGImagePropertyExifExposureProgram:
            if let code = (value as? NSNumber)?.intValue { return Self.exposureProgramText(code) }
        case kCGImagePropertyExifWhiteBalance:
            if let code = (value as? NSNumber)?.intValue { return code == 0 ? "自动" : "手动" }
        case kCGImagePropertyExifMeteringMode:
            if let code = (value as? NSNumber)?.intValue { return Self.meteringText(code) }
        case kCGImagePropertyTIFFOrientation:
            if let code = (value as? NSNumber)?.intValue { return Self.orientationText(code) }
        default:
            break
        }
        return valueText(value)
    }

    private static func flashText(_ code: Int) -> String {
        switch code {
        case 0x00: return "未闪光"
        case 0x01: return "闪光"
        case 0x05: return "闪光（未检测到回光）"
        case 0x07, 0x09: return "强制闪光"
        case 0x10: return "强制闪光（已闪光）"
        case 0x18: return "自动闪光（已闪光）"
        case 0x19: return "自动闪光（未闪光）"
        case 0x20: return "无闪光灯功能"
        case 0x41: return "防红眼闪光"
        case 0x45: return "防红眼闪光（未检测到回光）"
        case 0x47, 0x49: return "强制防红眼闪光"
        case 0x50: return "强制闪光 + 防红眼"
        case 0x58: return "自动防红眼（已闪光）"
        case 0x59: return "自动防红眼（未闪光）"
        default: return "\(code)"
        }
    }

    private static func exposureProgramText(_ code: Int) -> String {
        switch code {
        case 0: return "未定义"
        case 1: return "手动"
        case 2: return "程序自动"
        case 3: return "光圈优先"
        case 4: return "快门优先"
        case 5: return "创意程序"
        case 6: return "动作程序"
        case 7: return "人像模式"
        case 8: return "风景模式"
        default: return "\(code)"
        }
    }

    private static func meteringText(_ code: Int) -> String {
        switch code {
        case 0: return "未知"
        case 1: return "平均测光"
        case 2: return "中央重点测光"
        case 3: return "点测光"
        case 4: return "多点测光"
        case 5: return "评价测光"
        case 6: return "局部测光"
        default: return "\(code)"
        }
    }

    private static func orientationText(_ code: Int) -> String {
        switch code {
        case 1: return "正常"
        case 2: return "水平翻转"
        case 3: return "旋转 180°"
        case 4: return "垂直翻转"
        case 5: return "镜像并旋转 90°"
        case 6: return "旋转 90°"
        case 7: return "镜像并旋转 270°"
        case 8: return "旋转 270°"
        default: return "\(code)"
        }
    }

    private func valueText(_ value: Any) -> String {
        if let number = value as? NSNumber {
            let double = number.doubleValue
            if double == double.rounded() && abs(double) < 1e15 { return String(Int(double)) }
            return String(format: "%g", double)
        }
        if let array = value as? [Any] { return array.map { valueText($0) }.joined(separator: ", ") }
        if let data = value as? Data { return "\(data.count) 字节数据" }
        if let dictionary = value as? [CFString: Any] {
            return dictionary.map { "\($0.key): \(valueText($0.value))" }.joined(separator: "; ")
        }
        return "\(value)"
    }

    // MARK: 键盘

    private func handleKey(_ code: UInt16) -> Bool {
        switch keyAction(forKeyCode: code) {
        case .next:
            guard model.isLoaded else { return false }
            if slideshowActive {
                toggleSlideshowAction()
                return true
            }
            model.next()
            displayCurrent()
            return true
        case .previous:
            guard model.isLoaded else { return false }
            model.previous()
            displayCurrent()
            return true
        case .fullscreen:
            window?.toggleFullScreen(nil)
            return true
        case .quit:
            if let window, window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)     // 全屏时 Esc 先退全屏
            } else if slideshowActive {
                stopSlideshow()                  // 播放中 Esc 先停止幻灯片
            } else {
                NSApp.terminate(nil)
            }
            return true
        case .zoomIn:
            canvas?.zoomSmoothly(by: 1.25)
            return true
        case .zoomOut:
            canvas?.zoomSmoothly(by: 1 / 1.25)
            return true
        case .fitToWindow:
            canvas?.fitSmoothly()
            return true
        case .actualSize:
            canvas?.actualSizeSmoothly()
            return true
        case .rotateLeft:
            canvas?.rotate(clockwise: false)
            return true
        case .rotateRight:
            canvas?.rotate(clockwise: true)
            return true
        case .toggleThumbnails:
            setThumbnailsEnabled(!thumbnailsEnabled)
            return true
        case .showInfo:
            showInfo()
            return true
        case .toggleInfoOverlay:
            toggleInfoOverlay()
            return true
        case .ignored:
            return false
        }
    }

    // MARK: 菜单校验

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(previousAction):
            return model.isLoaded && model.index > 0
        case #selector(nextAction):
            return model.isLoaded && model.index < model.count - 1
        case #selector(showExportAction), #selector(printAction), #selector(showInfoAction),
             #selector(toggleInfoOverlayAction), #selector(zoomInAction), #selector(zoomOutAction),
             #selector(fitAction), #selector(actualSizeAction), #selector(zoomPresetAction(_:)),
             #selector(rotateLeftAction), #selector(rotateRightAction), #selector(toggleThumbnailsAction),
             #selector(toggleSlideshowAction), #selector(backgroundAction(_:)), #selector(revealInFinderAction),
             #selector(copyImageAction), #selector(copyPathAction):
            return model.isLoaded
        default:
            return true
        }
    }

    // MARK: 右键菜单

    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        let items: [(String, Selector)] = [
            (L("显示简介"), #selector(showInfoAction)),
        ]
        for (title, action) in items {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for (title, action) in [(L("上一张"), #selector(previousAction)), (L("下一张"), #selector(nextAction))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for (title, action) in [(L("适应窗口"), #selector(fitAction)), (L("顺时针旋转 90°"), #selector(rotateRightAction))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        let thumbItem = NSMenuItem(title: thumbnailsEnabled ? L("隐藏缩略图") : L("显示缩略图"),
                                   action: #selector(toggleThumbnailsAction), keyEquivalent: "")
        thumbItem.target = self
        menu.addItem(thumbItem)
        menu.addItem(.separator())
        for (title, action) in [
            (L("在访达中显示"), #selector(revealInFinderAction)),
            (L("复制为图片"), #selector(copyImageAction)),
            (L("复制路径"), #selector(copyPathAction)),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    // MARK: 菜单

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let aboutItem = NSMenuItem(title: L("关于 看图"), action: #selector(showAboutAction), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)

        let settingsItem = NSMenuItem(title: L("设置") + "…", action: #selector(showSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        let languageItem = NSMenuItem(title: L("语言"), action: nil, keyEquivalent: "")
        let languageMenu = NSMenu(title: L("语言"))
        for language in AppLanguage.allCases {
            let item = NSMenuItem(title: language == .system ? L("跟随系统") : language.displayName,
                                  action: #selector(languageMenuAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = language.rawValue
            item.state = Localization.selected == language ? .on : .off
            languageMenu.addItem(item)
        }
        languageItem.submenu = languageMenu
        appMenu.addItem(languageItem)

        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("隐藏 看图"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("退出 看图"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: L("文件"))
        let openFileItem = NSMenuItem(title: L("打开文件…"), action: #selector(openFileAction), keyEquivalent: "o")
        openFileItem.target = self
        let openDirectoryItem = NSMenuItem(title: L("打开目录…"), action: #selector(openDirectoryAction), keyEquivalent: "o")
        openDirectoryItem.keyEquivalentModifierMask = [.command, .shift]
        openDirectoryItem.target = self
        let closeItem = NSMenuItem(title: L("关闭"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(openFileItem)
        fileMenu.addItem(openDirectoryItem)
        fileMenu.addItem(.separator())

        let exportItem = NSMenuItem(title: L("导出…"), action: #selector(showExportAction), keyEquivalent: "e")
        exportItem.keyEquivalentModifierMask = [.command, .shift]
        exportItem.target = self
        fileMenu.addItem(exportItem)
        let printItem = NSMenuItem(title: L("打印…"), action: #selector(printAction), keyEquivalent: "p")
        printItem.target = self
        fileMenu.addItem(printItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(closeItem)
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: L("显示"))

        func add(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target ?? self
            viewMenu.addItem(item)
        }

        add(L("显示简介"), #selector(showInfoAction), "i")
        let infoOverlayItem = NSMenuItem(title: L("信息浮层 (I)"), action: #selector(toggleInfoOverlayAction), keyEquivalent: "")
        infoOverlayItem.target = self
        viewMenu.addItem(infoOverlayItem)
        infoOverlayMenuItem = infoOverlayItem
        viewMenu.addItem(.separator())
        add(L("放大"), #selector(zoomInAction), "+")
        add(L("缩小"), #selector(zoomOutAction), "-")
        add(L("适应窗口"), #selector(fitAction), "0")
        add(L("实际大小 (100%)"), #selector(actualSizeAction), "1")
        viewMenu.addItem(.separator())
        add(L("向左旋转 90°"), #selector(rotateLeftAction), "r", [.command, .shift])
        add(L("向右旋转 90°"), #selector(rotateRightAction), "r")
        viewMenu.addItem(.separator())
        let backgroundItem = NSMenuItem(title: L("背景"), action: nil, keyEquivalent: "")
        let backgroundMenu = NSMenu(title: "背景")
        let backgroundEntries: [(String, Int)] = [
             (L("自动（透明图用棋盘格）"), -1), (L("白色"), 0), (L("黑色"), 1), (L("棋盘格"), 2),
        ]
        backgroundMenuItems = backgroundEntries.map { title, tag in
            let item = NSMenuItem(title: title, action: #selector(backgroundAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            backgroundMenu.addItem(item)
            return item
        }
        backgroundItem.submenu = backgroundMenu
        viewMenu.addItem(backgroundItem)

        let thumbItem = NSMenuItem(title: L("缩略图"), action: #selector(toggleThumbnailsAction), keyEquivalent: "t")
        thumbItem.target = self
        viewMenu.addItem(thumbItem)
        thumbnailMenuItem = thumbItem

        let edgeItem = NSMenuItem(title: L("点击图片左右边缘翻页"), action: #selector(toggleEdgePagingAction), keyEquivalent: "")
        edgeItem.target = self
        edgeItem.state = edgePagingEnabled ? .on : .off
        viewMenu.addItem(edgeItem)
        edgePagingMenuItem = edgeItem

        let autoHideItem = NSMenuItem(title: L("全屏时自动隐藏控制条"), action: #selector(toggleAutoHideAction), keyEquivalent: "")
        autoHideItem.target = self
        autoHideItem.state = autoHideControls ? .on : .off
        viewMenu.addItem(autoHideItem)
        autoHideMenuItem = autoHideItem
        viewMenu.addItem(.separator())

        let slideshowItem = NSMenuItem(title: L("幻灯片播放 / 暂停"), action: #selector(toggleSlideshowAction), keyEquivalent: "p")
        slideshowItem.keyEquivalentModifierMask = [.command, .shift]
        slideshowItem.target = self
        viewMenu.addItem(slideshowItem)
        slideshowMenuItem = slideshowItem

        let intervalItem = NSMenuItem(title: L("幻灯片间隔"), action: nil, keyEquivalent: "")
        let intervalMenu = NSMenu(title: L("幻灯片间隔"))
        slideshowIntervalItems = slideshowIntervalOptions.map { seconds in
            let item = NSMenuItem(title: "\(Int(seconds)) \(L("秒"))", action: #selector(slideshowIntervalAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(seconds)
            item.state = abs(seconds - slideshowInterval) < 0.01 ? .on : .off
            intervalMenu.addItem(item)
            return item
        }
        intervalItem.submenu = intervalMenu
        viewMenu.addItem(intervalItem)

        add(L("全屏"), #selector(toggleFullscreenAction), "f", [.command, .control])
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // 自定义快捷键在菜单标题后显示（⌘ 菜单快捷键保持原样）
        let shortcutSelectors: [Selector: ShortcutAction] = [
            #selector(zoomInAction): .zoomIn, #selector(zoomOutAction): .zoomOut,
            #selector(fitAction): .fit, #selector(actualSizeAction): .actual,
            #selector(rotateLeftAction): .rotateLeft, #selector(rotateRightAction): .rotateRight,
            #selector(toggleThumbnailsAction): .thumbnails, #selector(toggleInfoOverlayAction): .infoOverlay,
            #selector(toggleSlideshowAction): .previous, // 仅占位，不含幻灯片
        ]
        if let viewMenu = mainMenu.items.first(where: { $0.submenu?.title == L("显示") })?.submenu {
            for item in viewMenu.items {
                guard let action = item.action, let shortcutAction = shortcutSelectors[action],
                      shortcutAction != .previous,
                      ShortcutStore.shared.hasOverride(for: shortcutAction) else { continue }
                if !item.title.contains("  ") {
                    item.title += "  \(ShortcutStore.keyName(ShortcutStore.shared.keyCode(for: shortcutAction)))"
                }
            }
        }

        NSApp.mainMenu = mainMenu
    }

    // MARK: 菜单 / 右键动作

    @objc private func openFileAction() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.prompt = "打开"
        panel.message = "选择一张或多张图片"
        panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        let response = panel.runModal()
        clearOpenPanelHistory()
        guard response == .OK else { return }
        openFiles(panel.urls)
    }

    @objc private func openDirectoryAction() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "打开"
        panel.message = "选择一个图片文件夹（自动包含所有子目录）"
        panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        let response = panel.runModal()
        clearOpenPanelHistory()
        guard response == .OK, let url = panel.url else { return }
        openDirectory(url)
    }

    @objc private func previousAction() {
        guard model.isLoaded else { return }
        model.previous()
        displayCurrent()
    }

    @objc private func nextAction() {
        guard model.isLoaded else { return }
        model.next()
        displayCurrent()
    }

    @objc private func zoomInAction() { canvas?.zoomSmoothly(by: 1.25) }
    @objc private func zoomOutAction() { canvas?.zoomSmoothly(by: 1 / 1.25) }
    @objc private func fitAction() { canvas?.fitSmoothly() }
    @objc private func actualSizeAction() { canvas?.actualSizeSmoothly() }

    /// 点击百分比按钮弹出的缩放预设菜单
    private func showZoomMenu(relativeTo button: NSButton) {
        let entries: [(String, CGFloat?)] = [
            (L("适应窗口"), nil), ("50%", 0.5),
            (Localization.isChinese ? "100%（\(L("原比例"))）" : "100% (\(L("原比例")))", 1),
            ("200%", 2), ("400%", 4),
        ]
        let menu = NSMenu()
        for (index, entry) in entries.enumerated() {
            let item = NSMenuItem(title: entry.0, action: #selector(zoomPresetAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button)
    }

    @objc private func zoomPresetAction(_ sender: NSMenuItem) {
        switch sender.tag {
        case 0: canvas?.fitSmoothly()
        case 1: canvas?.zoomSmoothly(to: 0.5)
        case 2: canvas?.actualSizeSmoothly()
        case 3: canvas?.zoomSmoothly(to: 2)
        default: canvas?.zoomSmoothly(to: 4)
        }
    }

    @objc private func backgroundAction(_ sender: NSMenuItem) {
        switch sender.tag {
        case -1: backgroundPreference = nil
        case 0: backgroundPreference = .white
        case 1: backgroundPreference = .black
        case 2: backgroundPreference = .checker
        default: break
        }
        SettingsStore.shared.backgroundStyle = backgroundPreference
        applyBackgroundPreference()
    }

    @objc private func toggleEdgePagingAction() {
        edgePagingEnabled.toggle()
        edgePagingMenuItem?.state = edgePagingEnabled ? .on : .off
    }
    @objc private func rotateLeftAction() { canvas?.rotate(clockwise: false) }
    @objc private func rotateRightAction() { canvas?.rotate(clockwise: true) }
    @objc private func toggleThumbnailsAction() { setThumbnailsEnabled(!thumbnailsEnabled) }
    @objc private func showInfoAction() { showInfo() }
    @objc private func toggleFullscreenAction() { window?.toggleFullScreen(nil) }

    @objc private func revealInFinderAction() {
        guard let url = model.current else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func copyImageAction() {
        guard let url = model.current else { return }
        let image = cache.object(forKey: url as NSURL) ?? loadOrientedImage(at: url)
        guard let image else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
    }

    @objc private func copyPathAction() {
        guard let url = model.current else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
    }

    // MARK: 另存为 / 复制为图片

    // MARK: 打印（只调系统打印面板）

    @objc private func printAction() {
        guard let window, let (printView, printInfo) = makePrintView() else { return }
        let operation = NSPrintOperation(view: printView, printInfo: printInfo)
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.run()
    }

    private func makePrintView() -> (NSView, NSPrintInfo)? {
        guard let url = model.current,
              let image = cache.object(forKey: url as NSURL) ?? loadOrientedImage(at: url) else {
            return nil
        }
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        let pageBounds = info.imageablePageBounds
        let view = PrintableImageView(frame: NSRect(x: 0, y: 0, width: max(pageBounds.width, 1), height: max(pageBounds.height, 1)))
        view.image = image
        view.quarterTurns = canvas?.quarterTurns ?? 0
        return (view, info)
    }

    func printViewForTesting() -> PrintableImageView? {
        makePrintView()?.0 as? PrintableImageView
    }

    @objc private func showExportAction() {
        guard let window, let url = model.current else { return }
        guard let image = cache.object(forKey: url as NSURL) ?? loadOrientedImage(at: url),
              let controller = SaveCopyPanelController(parentWindow: window, sourceURL: url, sourceImage: image)
        else {
            NSSound.beep()
            return
        }
        saveCopyController = controller
        controller.onClose = { [weak self] in self?.saveCopyController = nil }
        controller.present()
    }

    @objc private func copyInfoAction() {
        guard let infoTextView else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(infoTextView.string, forType: .string)
    }

    // MARK: 打开方式自检（--opentest：模拟 LaunchServices 发来的 open 事件，验证不会停在欢迎页）

    func runOpenTest(target: URL) -> Int {
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print("\(condition ? "PASS" : "FAIL")  \(label)")
            if !condition { failures += 1 }
        }

        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory)
        let hasImages = isDirectory.boolValue ? !imageURLs(in: target).isEmpty
                                              : supportedImageExtensions.contains(target.pathExtension.lowercased())
        guard exists, hasImages else {
            print("FAIL  路径不存在或没有图片：\(target.path)")
            return 1
        }

        buildMenu()
        // 不先建窗口：模拟 Finder「打开方式」在 applicationDidFinishLaunching 之前送入 open 事件
        application(NSApplication.shared, open: [target])

        guard let window, let welcome = welcomeView, let canvas, model.isLoaded else {
            print("FAIL  打开后图片列表未就绪（可能仍停在欢迎页）")
            return 1
        }
        check(welcome.isHidden, "打开方式打开后欢迎页已隐藏")
        check(!canvas.isHidden, "图片画布可见")
        if isDirectory.boolValue {
            check(window.subtitle == target.path, "窗口副标题显示打开的目录")
        } else {
            check(window.title.contains(target.lastPathComponent), "窗口标题显示打开的文件")
        }
        // 图片现在是后台解码，等它加载完成再断言
        let deadline = Date().addingTimeInterval(2.0)
        while canvas.image == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        check(canvas.image != nil, "画布已加载图片内容")

        print(failures == 0 ? "OPENTEST OK" : "OPENTEST FAILED（\(failures) 项）")
        return failures == 0 ? 0 : 1
    }

    // MARK: 键盘链路自检（--keytest：真实窗口事件分发，验证 ←/→ 真的会切图）

    func runKeyTest(folder: URL) -> Int {
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print("\(condition ? "PASS" : "FAIL")  \(label)")
            if !condition { failures += 1 }
        }

        // 先预检，避免空目录/坏路径触发 NSAlert 模态框把自检卡住
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue,
              !imageURLs(in: folder).isEmpty else {
            print("FAIL  目录不存在或没有图片：\(folder.path)")
            return 1
        }

        openDirectory(folder)
        guard let window, let view = canvas, model.isLoaded else {
            print("FAIL  窗口/图片列表未就绪")
            return 1
        }
        check(window.firstResponder === view, "图片画布是第一响应者")
        check(window.title.contains("1/\(model.count)"), "初始显示第 1 张")

        func sendKey(_ keyCode: UInt16) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: keyCode
            ) else { return }
            window.sendEvent(event)
        }

        sendKey(124)
        check(model.index == 1, "→ 切到第 2 张")
        sendKey(123)
        check(model.index == 0, "← 回到第 1 张")
        sendKey(123)
        check(model.index == 0, "第 1 张再按 ← 停在第 1 张（不循环）")
        model.select(model.count - 1)
        sendKey(124)
        check(model.index == model.count - 1, "末张再按 → 停在末张（不循环）")
        check(window.title.contains("\(model.index + 1)/\(model.count)"), "窗口标题随切换同步更新")

        print(failures == 0 ? "KEYTEST OK" : "KEYTEST FAILED（\(failures) 项）")
        return failures == 0 ? 0 : 1
    }

    // MARK: 离线截图（--snapshot：把欢迎页/浏览页渲染成 PNG，便于无屏幕录制权限时检查外观）

    func runSnapshot(outputDirectory: String, fixture: URL) -> Int {
        buildMenu()
        showWindowIfNeeded()
        guard let window, let content = window.contentView else {
            print("FAIL  窗口未建立")
            return 1
        }
        window.makeKeyAndOrderFront(nil)
        let output = URL(fileURLWithPath: outputDirectory)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let modes: [(String, AppAppearance)] = [("light", .light), ("dark", .dark)]
        for (folder, appearance) in modes {
            applyAppearanceForTesting(appearance)
            let dir = output.appendingPathComponent(folder)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            func captureView(_ view: NSView, _ name: String) {
                view.layoutSubtreeIfNeeded()
                view.display()
                if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        try? data.write(to: dir.appendingPathComponent(name))
                    }
                }
            }
            func capture(_ name: String) { captureView(content, name) }

            showWelcome()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            capture("welcome.png")

            showAboutAction()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if let aboutContent = aboutPanel?.contentView {
                captureView(aboutContent, "about.png")
            }
            closeAboutAction()

            openDirectory(fixture)
            let deadline = Date().addingTimeInterval(1.2)
            while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            capture("browse.png")

            _ = handleKey(34)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            capture("overlay.png")
            _ = handleKey(34)

            showSettingsAction()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if let settingsContent = settingsWindow?.panelForTesting.contentView {
                captureView(settingsContent, "settings.png")
            }
            settingsWindow?.closeWindow()

            rotateRightAction()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            capture("rotated.png")
            rotateLeftAction()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))

            showExportAction()
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            if let saveContent = saveCopyController?.panelForTesting.contentView {
                captureView(saveContent, "export.png")
            }
            saveCopyController?.cancelForTesting()
        }

        print("已输出：\(output.path)/light|dark/{welcome,about,browse,overlay,settings,rotated,export}.png")
        return 0
    }

    // MARK: 快速自检（--smoke：日常改动 L0 门禁，约 20 条断言）

    func runSmokeTest(fixture: URL) -> Int {
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print("\(condition ? "PASS" : "FAIL")  \(label)")
            if !condition { failures += 1 }
        }
        func settle(_ seconds: TimeInterval) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
        guard !imageURLs(in: fixture).isEmpty else {
            print("FAIL  没有图片样本：\(fixture.path)")
            return 1
        }
        Localization.setForTesting(.zhHans)
        applyAppearanceForTesting(.light)
        buildMenu()
        showWindowIfNeeded()
        guard let window, let welcome = welcomeView, let canvas, let toolbar = zoomToolbar,
              let scroll = thumbnailScrollView else {
            print("FAIL  窗口未建立")
            return 1
        }
        check(!welcome.isHidden && canvas.isHidden, "欢迎页")
        check(window.title == "看图", "欢迎页标题")

        openDirectory(fixture)
        let deadline = Date().addingTimeInterval(6.0)
        while canvas.image == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        check(model.isLoaded && !canvas.isHidden, "打开目录")
        check(canvas.image != nil, "图片加载")
        if currentImagePixelSize.width * currentImagePixelSize.height > 40_000_000 {
            check(canvas.isUsingPixelSizeOverrideForTesting && isPreviewingForTesting, "超大图降采样预览")
        }
        check(!scroll.isHidden || model.count == 1, "缩略图条")
        check(!toolbar.isHidden, "工具栏")

        if model.count > 1 {
            let first = model.index
            model.next()
            displayCurrent()
            check(model.index == first + 1, "下一张")
            model.previous()
            displayCurrent()
            check(model.index == first, "上一张")
            let imageDeadline = Date().addingTimeInterval(6.0)
            while canvas.image == nil && Date() < imageDeadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }

        fitAction()
        settle(0.25)
        let fitPercent = canvas.zoomPercentage
        zoomInAction()
        settle(0.25)
        check(canvas.zoomPercentage >= fitPercent, "缩放")
        if canvas.isUsingPixelSizeOverrideForTesting {
            // 大图预览状态不触发 1:1 全量解码，避免 smoke 本身过慢/抢内存
            check(canvas.zoomPercentage > 0, "大图预览缩放可用")
        } else {
            actualSizeAction()
            settle(0.25)
            check(canvas.zoomPercentage == 100, "1:1")
        }

        _ = handleKey(34)
        settle(0.1)
        check(infoOverlay?.isHidden == false, "信息浮层开")
        _ = handleKey(34)
        check(infoOverlay?.isHidden == true, "信息浮层关")

        showSettingsAction()
        settle(0.1)
        check(settingsWindow?.panelForTesting.isVisible == true, "设置窗口")
        settingsWindow?.closeWindow()

        showExportAction()
        settle(0.1)
        check(saveCopyController != nil, "导出面板")
        saveCopyController?.cancelForTesting()

        Localization.setForTesting(.en)
        rebuildLocalizedUI()
        check(NSApp.mainMenu?.items.first?.submenu?.items.map(\.title).contains("About PicView") == true, "语言切换")
        Localization.setForTesting(.zhHans)
        rebuildLocalizedUI()

        print(failures == 0 ? "SMOKE OK" : "SMOKE FAILED（\(failures) 项）")
        return failures == 0 ? 0 : 1
    }

    // MARK: 界面自检（--uitest：欢迎页/菜单/打开后的状态/缩放旋转/缩略图/简介）

    func runUITest(fixture: URL) -> Int {
        applyAppearanceForTesting(.light)
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print("\(condition ? "PASS" : "FAIL")  \(label)")
            if !condition { failures += 1 }
        }
        func isWhite(_ color: CGColor?) -> Bool {
            guard let color, let rgb = NSColor(cgColor: color)?.usingColorSpace(.deviceRGB) else { return false }
            return abs(rgb.redComponent - 1) < 0.02 && abs(rgb.greenComponent - 1) < 0.02 && abs(rgb.blueComponent - 1) < 0.02
        }
        func settle(_ seconds: TimeInterval) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
        Localization.setForTesting(.zhHans)

        // 先预检，避免空目录/坏路径触发 NSAlert 模态框把自检卡住
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fixture.path, isDirectory: &isDirectory),
              isDirectory.boolValue,
              !imageURLs(in: fixture).isEmpty else {
            print("FAIL  目录不存在或没有图片：\(fixture.path)")
            return 1
        }

        buildMenu()                    // 自检模式不经过 applicationDidFinishLaunching，先建菜单
        showWindowIfNeeded()
        guard let window, let root = rootView, let welcome = welcomeView,
              let canvas, let scroll = thumbnailScrollView, let strip = thumbnailStrip,
              let toolbar = zoomToolbar else {
            print("FAIL  窗口未建立")
            return 1
        }

        check(!welcome.isHidden && canvas.isHidden, "启动显示欢迎页（不是直接弹选择框）")
        check(window.title == "看图", "欢迎页窗口标题为「看图」")
        check(isWhite(root.layer?.backgroundColor), "根视图白色背景")
        check(isWhite(welcome.layer?.backgroundColor), "欢迎页白色背景")
        check(window.firstResponder === root, "欢迎页第一响应者为根视图（Esc 可退出）")
        check(scroll.isHidden, "欢迎页不显示缩略图条")
        check(toolbar.isHidden, "欢迎页不显示缩放工具栏")

        let appMenu = NSApp.mainMenu?.items.first?.submenu
        let appTitles = appMenu?.items.map(\.title) ?? []
        check(appTitles.contains("关于 看图"), "应用菜单包含「关于 看图」")
        showAboutAction()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        check(aboutPanel != nil && aboutPanel?.isVisible == true, "关于面板可打开")
        let aboutSummary = versionSummaryText()
        check(aboutSummary.contains(bundleShortVersion) && aboutSummary.contains(bundleBuildNumber),
              "关于包含版本号与构建号（\(bundleShortVersion)/\(bundleBuildNumber)）")
        check(aboutSummary.contains(buildTimeText) && buildTimeText != "dev" && buildTimeText != "开发构建",
              "关于包含构建时间（\(buildTimeText)）")
        check(aboutSummary.contains("github.com/vulcasa"), "关于包含 GitHub 链接")
        copyVersionInfoAction()
        check(NSPasteboard.general.string(forType: .string)?.contains("PicView") == true, "复制版本信息写入剪贴板")
        closeAboutAction()
        check(aboutPanel?.isVisible == false, "关于面板可关闭")

        check(appTitles.contains("设置…"), "应用菜单包含「设置…」")
        let welcomeViewMenu = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "显示" })?.submenu
        let welcomeExportItem = (NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "文件" })?.submenu?.items ?? []).first { $0.title == "导出…" }
        if let welcomeExportItem {
            check(!validateMenuItem(welcomeExportItem), "欢迎页「导出…」置灰")
        }
        if let welcomeViewMenu, let zoomItem = welcomeViewMenu.items.first(where: { $0.title == "放大" }) {
            check(!validateMenuItem(zoomItem), "欢迎页「放大」置灰")
        }
        showSettingsAction()
        settle(0.1)
        check(settingsWindow != nil && settingsWindow?.panelForTesting.isVisible == true, "设置窗口可打开")
        check(settingsWindow?.tabCountForTesting == 4, "设置窗口为 4 页（关于入口已合并）")
        for tab in 0..<4 { settingsWindow?.selectTabForTesting(tab) }
        let closingSettings = settingsWindow
        closingSettings?.closeWindow()
        settle(0.05)
        check(closingSettings?.panelForTesting.isVisible == false, "设置窗口可关闭")
        check(settingsWindow == nil, "关闭设置后释放窗口引用")

        let settings = SettingsStore.shared
        let originalBackground = settings.backgroundStyle
        showSettingsAction()
        settle(0.05)
        settingsWindow?.selectTabForTesting(0)
        settingsWindow?.setBackgroundForTesting(2)
        settle(0.05)
        check(canvas.backgroundStyle == .black && settings.backgroundStyle == .black, "设置页默认背景控件生效")
        settingsWindow?.setBackgroundForTesting(3)
        check(settingsWindow != nil, "背景测试钩子支持棋盘格（外观控件不误选）")
        settingsWindow?.setBackgroundForTesting(0)
        settle(0.05)
        check(canvas.backgroundStyle == .white || canvas.backgroundStyle == .checker, "设置页默认背景可切回自动")
        settingsWindow?.closeWindow()
        settings.backgroundStyle = originalBackground
        applySettingsChange()

        let originalThumbnails = settings.thumbnailsEnabled
        settings.thumbnailsEnabled = false
        applySettingsChange()
        check(scroll.isHidden, "设置隐藏缩略图条生效")
        settings.thumbnailsEnabled = originalThumbnails
        applySettingsChange()

        settings.rememberLastFolder = true
        settings.rememberRecentFiles = true
        let sampleFile = model.current ?? fixture.appendingPathComponent("01 root.png")
        settings.recordOpen(folder: fixture, file: sampleFile)
        check(settings.lastFolderPath != nil, "开启后记录上次文件夹")
        check(settings.recentFileCount > 0, "开启后记录最近打开")
        settings.clearBrowsingRecords()
        check(settings.lastFolderPath == nil && settings.recentFileCount == 0, "清空浏览记录生效")
        settings.resetAllForTesting()

        let shortcuts = ShortcutStore.shared
        shortcuts.reset()
        check(keyAction(forKeyCode: 24) == .zoomIn, "默认快捷键正常")
        check(shortcuts.setKeyCode(120, for: .zoomIn), "自定义快捷键可设置")
        check(keyAction(forKeyCode: 120) == .zoomIn, "自定义快捷键生效")
        check(keyAction(forKeyCode: 24) == .ignored, "旧快捷键已失效")
        check(!shortcuts.setKeyCode(123, for: .next), "快捷键冲突被拒绝")
        shortcuts.reset()
        check(keyAction(forKeyCode: 24) == .zoomIn && keyAction(forKeyCode: 120) == .ignored, "重置快捷键恢复默认")
        shortcuts.setKeyCode(40, for: .zoomIn)
        buildMenu()
        let zoomMenuTitle = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "显示" })?.submenu?.items.first(where: { $0.action == #selector(zoomInAction) })?.title ?? ""
        check(zoomMenuTitle.contains("K"), "自定义快捷键同步显示在菜单（\(zoomMenuTitle)）")
        showSettingsAction()
        settingsWindow?.resetAllSettingsForTesting()
        settle(0.05)
        let resetMenuTitle = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "显示" })?.submenu?.items.first(where: { $0.action == #selector(zoomInAction) })?.title ?? ""
        check(!resetMenuTitle.contains("K"), "恢复默认设置后菜单快捷键同步清除")
        settingsWindow?.closeWindow()
        shortcuts.reset()
        buildMenu()

        let documentTypes = Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        let declaredTypes = documentTypes.compactMap { $0["LSItemContentTypes"] as? [String] }.flatMap { $0 }
        check(declaredTypes.contains("public.image"), "Info.plist 声明可打开图片文件（public.image，会出现在「打开方式」里）")
        check(declaredTypes.contains("public.folder"), "Info.plist 声明可打开文件夹（public.folder）")
        check(documentTypes.allSatisfy { ($0["CFBundleTypeRole"] as? String) == "Viewer" }, "文档类型角色均为 Viewer（不抢默认程序）")

        let fileMenu = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "文件" })?.submenu
        let fileTitles = (fileMenu?.items.map(\.title) ?? []).filter { !$0.isEmpty }
        check(fileTitles == ["打开文件…", "打开目录…", "导出…", "打印…", "关闭"],
              "文件菜单：打开文件… / 打开目录… / 导出… / 打印… / 关闭")

        let viewMenu = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "显示" })?.submenu
        let viewTitles = (viewMenu?.items.map(\.title) ?? []).filter { !$0.isEmpty }
        for required in ["显示简介", "信息浮层 (I)", "放大", "缩小", "适应窗口", "实际大小 (100%)", "向左旋转 90°", "向右旋转 90°", "背景", "缩略图", "点击图片左右边缘翻页", "全屏时自动隐藏控制条", "全屏"] {
            check(viewTitles.contains(required), "显示菜单包含「\(required)」")
        }

        openDirectory(fixture)
        check(!canvas.isHidden && welcome.isHidden, "打开目录后切换到图片视图")
        check(model.isLoaded && window.title.contains("1/\(model.count)"), "窗口标题显示 1/N")
        check(window.subtitle == fixture.path, "副标题显示目录路径")
        if model.count > 1 {
            check(!scroll.isHidden, "打开目录后底部显示缩略图条")
            check(strip.urls.count == model.count, "缩略图数量与图片数量一致（\(strip.urls.count)）")
        } else {
            print("SKIP  单图目录，跳过缩略图条断言")
        }
        check(window.firstResponder === canvas, "图片画布是第一响应者")
        check(!toolbar.isHidden, "打开图片后显示底部缩放工具栏")
        let toolbarLabels = toolbar.accessibilityLabelsForTesting
        check(toolbarLabels.count >= 8 && toolbarLabels.allSatisfy { !$0.isEmpty }, "工具栏控件有 VoiceOver 标签")
        check((canvas.accessibilityLabel() ?? "").contains(model.current?.lastPathComponent ?? ""), "画布 VoiceOver 标签含文件名")
        check((welcome.accessibilityLabel() ?? "").contains("看图"), "欢迎页 VoiceOver 标签")
        check((thumbnailStrip?.accessibilityLabel() ?? "").contains("缩略图条"), "缩略图条初始 VoiceOver 标签")
        func resolvedBackgroundBrightness() -> CGFloat {
            var value: CGFloat = 0
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                value = UITheme.Colors.background.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0
            }
            return value
        }
        applyAppearanceForTesting(.dark)
        check(isDarkForTesting, "暗色模式切换生效")
        let darkBrightness = resolvedBackgroundBrightness()
        check(darkBrightness < 0.3, "暗色主题背景为深色（\(String(format: "%.2f", darkBrightness))）")
        SettingsStore.shared.appearance = .dark
        check(SettingsStore.shared.appearance == .dark, "外观设置持久化（深色）")
        SettingsStore.shared.appearance = .system
        check(SettingsStore.shared.appearance == .system, "外观设置持久化（跟随系统）")
        applyAppearanceForTesting(.light)
        check(!isDarkForTesting, "浅色模式恢复生效")
        let lightBrightness = resolvedBackgroundBrightness()
        check(lightBrightness > 0.8, "浅色主题背景为浅色（\(String(format: "%.2f", lightBrightness))）")
        toolbar.setCompactWidth(600)
        check(toolbar.compactStateForTesting.sizeHidden && toolbar.compactStateForTesting.rotateHidden,
              "窄窗时工具栏收起尺寸/旋转")
        toolbar.setCompactWidth(1180)
        check(!toolbar.compactStateForTesting.sizeHidden && !toolbar.compactStateForTesting.rotateHidden,
              "宽窗恢复工具栏完整按钮")

        let imageDeadline = Date().addingTimeInterval(1.2)
        while canvas.image == nil && Date() < imageDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        check(canvas.image != nil, "图片通过后台解码加载完成")
        if let exportItem = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "文件" })?.submenu?.items.first(where: { $0.title == "导出…" }) {
            check(validateMenuItem(exportItem), "有图时「导出…」可用")
        }
        check(toolbar.sizeText.contains("×"), "工具栏显示图片像素尺寸（\(toolbar.sizeText)）")
        check(canvas.imagePixelSize.width == currentImagePixelSize.width &&
              canvas.imagePixelSize.height == currentImagePixelSize.height,
              "画布像素尺寸与 ImageIO 一致（\(Int(canvas.imagePixelSize.width))×\(Int(canvas.imagePixelSize.height))）")
        check(toolbar.percentageText == "\(canvas.zoomPercentage)%", "工具栏百分比与画布一致（\(toolbar.percentageText)）")
        check(canvas.dragFileURL == model.current, "画布已关联当前文件 URL（可拖到访达/其他 App）")

        _ = handleKey(34)
        settle(0.1)
        check(infoOverlay?.isHidden == false, "按 I 打开信息浮层")
        let overlayText = infoOverlay?.textForTesting ?? ""
        check(overlayText.contains("×") && overlayText.contains("%"), "信息浮层包含尺寸与缩放百分比")
        _ = handleKey(34)
        check(infoOverlay?.isHidden == true, "再按 I 关闭信息浮层")

        hideControlsForTesting()
        check(toolbar.isHidden && scroll.isHidden, "全屏空闲时控制条可隐藏")
        showControlsForTesting()
        check(!toolbar.isHidden && !controlsHiddenForTesting, "鼠标/按键活动后控制条恢复")

        if model.count > 1 {
            strip.display()                              // 触发一次绘制，启动缩略图异步加载
            let deadline = Date().addingTimeInterval(0.8)
            while strip.loadedThumbnailCount == 0 && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            check(strip.loadedThumbnailCount > 0, "缩略图实际加载完成（\(strip.loadedThumbnailCount) 张）")
        }

        // 缩放：100% = 1 图片像素 : 1 屏幕点（带平滑动画，断言前先等动画结束）
        fitAction()
        settle(0.3)
        check(canvas.isFitMode, "适应窗口模式")
        let fitPercent = canvas.zoomPercentage
        zoomInAction()
        settle(0.3)
        check(canvas.zoomPercentage > fitPercent, "放大后百分比变大（\(canvas.zoomPercentage)%）")
        check(toolbar.percentageText == "\(canvas.zoomPercentage)%", "工具栏百分比同步（\(toolbar.percentageText)）")
        actualSizeAction()
        settle(0.3)
        check(canvas.zoomPercentage == 100, "1:1 实际大小为 100%")
        check(abs(canvas.drawnSizeForTesting.width - currentImagePixelSize.width) <= 1 &&
              abs(canvas.drawnSizeForTesting.height - currentImagePixelSize.height) <= 1,
              "1:1 绘制尺寸等于像素尺寸（\(Int(canvas.drawnSizeForTesting.width))×\(Int(canvas.drawnSizeForTesting.height))）")

        _ = handleKey(34)
        settle(0.1)
        check(infoOverlay?.textForTesting.contains("100%") == true, "信息浮层百分比随缩放更新")
        _ = handleKey(34)
        canvas.toggleFitAndActual()
        settle(0.35)
        check(canvas.isFitMode, "双击（toggle）切回适应窗口")
        canvas.toggleFitAndActual()
        settle(0.35)
        check(canvas.zoomPercentage == 100, "再次双击切到 100%")

        // 旋转：带动画，且保持当前缩放（不再重置 zoom）
        canvas.zoomSmoothly(to: 2)
        settle(0.3)
        let beforeRotatePercent = canvas.zoomPercentage
        rotateRightAction()
        settle(0.3)
        check(canvas.quarterTurns == 3, "顺时针旋转 90°（y-up 下用 3/4 圈 = -90°）")
        check(canvas.zoomPercentage == beforeRotatePercent, "旋转后保持当前缩放（\(canvas.zoomPercentage)%）")
        rotateLeftAction()
        settle(0.3)
        check(canvas.quarterTurns == 0, "逆时针转回 0°")

        // 动画中断：旋转中途按适应窗口，角度必须归位到 90° 的整数倍（不能停在斜角）
        rotateRightAction()
        settle(0.05)
        fitAction()
        settle(0.3)
        check(canvas.quarterTurns == 3, "旋转动画被打断后逻辑角度正确")
        let interruptedAngle = canvas.displayAngleForTesting
        check(abs(interruptedAngle.rounded() - interruptedAngle) < 0.001,
              "旋转动画被打断后停在 90° 整数倍（\(interruptedAngle)）")
        rotateLeftAction()
        settle(0.3)

        // 缩放动画中立即缩放（等价滚轮）不应被动画覆盖
        fitAction()
        settle(0.3)
        zoomInAction()
        settle(0.02)
        canvas.zoom(to: 1.0, anchor: nil)
        settle(0.3)
        check(abs(canvas.zoomPercentage - 100) <= 1,
              "缩放动画中立即缩放不被覆盖（\(canvas.zoomPercentage)%）")
        fitAction()
        settle(0.3)

        // 平移边界
        canvas.zoom(to: 4, anchor: nil)
        canvas.applyPanForTesting(NSPoint(x: 99999, y: 99999))
        let drawn = canvas.drawnSizeForTesting
        let limitX = max(0, (drawn.width - canvas.bounds.width) / 2) + 1
        let limitY = max(0, (drawn.height - canvas.bounds.height) / 2) + 1
        check(abs(canvas.panForTesting.x) <= limitX && abs(canvas.panForTesting.y) <= limitY,
              "放大后拖动有边界限制")

        // 背景切换
        let autoBackground = NSMenuItem()
        autoBackground.tag = -1
        backgroundAction(autoBackground)
        check(canvas.backgroundStyle == (currentHasAlpha ? .checker : .white),
              "自动背景：透明图棋盘格、普通图白色")
        let checkerBackground = NSMenuItem()
        checkerBackground.tag = 2
        backgroundAction(checkerBackground)
        check(canvas.backgroundStyle == .checker, "手动切换棋盘格背景")
        let whiteBackground = NSMenuItem()
        whiteBackground.tag = 0
        backgroundAction(whiteBackground)
        check(canvas.backgroundStyle == .white, "手动切换白色背景")

        // 点击左右边缘翻页（单图目录没有上一张/下一张，跳过）
        // 减少动态效果 + 触控板双指平移
        UITheme.reduceMotionOverride = true
        actualSizeAction()
        check(canvas.zoomPercentage == 100 && !canvas.hasRunningAnimationForTesting, "减少动态效果时缩放无动画")
        UITheme.reduceMotionOverride = nil
        canvas.zoomSmoothly(to: 50)
        settle(0.35)
        canvas.panByGestureForTesting(dx: 40, dy: 20)
        let panned = canvas.panForTesting
        check(abs(panned.x) > 0 || abs(panned.y) > 0, "放大后双指平移生效")
        fitAction()
        settle(0.25)

        if model.count > 1 {
            edgePagingEnabled = true
            model.select(0)
            displayCurrent()
            let startIndex = model.index
            canvas.onEdgeClick?(0.1)
            check(model.index == startIndex, "第一张点左边缘停住（不循环）")
            model.select(1)
            displayCurrent()
            canvas.onEdgeClick?(0.1)
            check(model.index == 0, "点击左边缘切到上一张")
            canvas.onEdgeClick?(0.9)
            check(model.index == 1, "点击右边缘切回下一张")
        } else {
            print("SKIP  单图目录，跳过边缘翻页断言")
        }

        if model.count > 1 {
            let context = makeContextMenu()
            if let previousItem = context.items.first(where: { $0.title == "上一张" }),
               let nextItem = context.items.first(where: { $0.title == "下一张" }) {
                model.select(0)
                displayCurrent()
                check(!validateMenuItem(previousItem), "首张时「上一张」菜单置灰")
                check(validateMenuItem(nextItem), "首张时「下一张」菜单可用")
                model.select(model.count - 1)
                displayCurrent()
                check(!validateMenuItem(nextItem), "末张时「下一张」菜单置灰")
                model.select(0)
                displayCurrent()
            }
        }

        // 缩略图大小调节（⌘+滚轮）
        let sizeBefore = strip.itemSize
        strip.adjustItemSize(by: 10)
        check(strip.itemSize > sizeBefore, "⌘+滚轮可调整缩略图大小（\(strip.itemSize)pt）")
        strip.adjustItemSize(by: -10)

        // 复位到自动背景，避免后续截图受手动设置影响
        backgroundAction(autoBackground)

        if model.count > 1 {
            setThumbnailsEnabled(false)
            check(scroll.isHidden, "隐藏缩略图生效")
            setThumbnailsEnabled(true)
            check(!scroll.isHidden, "显示缩略图生效")
        }

        if model.count > 2 {
            jump(to: 2)
            check(model.index == 2 && window.title.contains("3/\(model.count)"), "跳转到第 3 张")
            check(strip.selectedIndex == 2, "缩略图选中项同步到第 3 张")
        }

        if let current = model.current {
            let info = infoText(for: current).string
            for keyword in ["大小", "尺寸", "修改日期", "创建日期", "色彩空间", "位深", "EXIF"] {
                check(info.contains(keyword), "简介包含「\(keyword)」")
            }
        }
        check(makeContextMenu().items.first?.title == "显示简介", "右键菜单第一项为「显示简介」")
        let contextTitles = makeContextMenu().items.map(\.title)
        for required in ["在访达中显示", "复制为图片", "复制路径"] {
            check(contextTitles.contains(required), "右键菜单包含「\(required)」")
        }
        if let current = model.current {
            copyPathAction()
            check(NSPasteboard.general.string(forType: .string) == current.path, "复制路径写入剪贴板")
            copyImageAction()
            let pastedTypes = NSPasteboard.general.types ?? []
            check(pastedTypes.contains(.tiff) || pastedTypes.contains(.png),
                  "复制图片写入剪贴板（\(pastedTypes.map(\.rawValue))）")
        }

        // 幻灯片：开始 / 空格暂停 / 继续 / 到最后一张自动停止（单图目录跳过）
        if model.count > 1 {
            model.select(0)
            displayCurrent()
            startSlideshow(interval: 0.5)
            check(slideshowActive && !slideshowPaused, "幻灯片开始播放")
            _ = handleKey(49)                   // 空格 = 暂停
            check(slideshowPaused, "空格暂停幻灯片")
            let pausedIndex = model.index
            settle(0.7)
            check(model.index == pausedIndex, "暂停后不再自动切图")
            _ = handleKey(49)                   // 空格 = 继续
            check(slideshowActive && !slideshowPaused, "空格继续幻灯片")
            settle(0.8)
            check(model.index != pausedIndex, "继续后自动切到下一张")
            stopSlideshow()
            check(!slideshowActive, "幻灯片已停止")

            model.select(model.count - 1)
            displayCurrent()
            startSlideshow(interval: 0.15)
            settle(0.45)
            check(!slideshowActive, "播到最后一张自动停止（不循环）")
            check(model.index == model.count - 1, "最后一张不会循环回第一张")
        } else {
            print("SKIP  单图目录，跳过幻灯片断言")
        }

        // 另存为压缩面板 / 复制为图片
        showExportAction()
        settle(0.1)
        check(saveCopyController != nil && saveCopyController?.panelForTesting.sheetParent != nil, "导出面板可打开")
        if let target = saveCopyController?.targetSizeForTesting {
            check(abs(target.width - currentImagePixelSize.width) <= 1 && abs(target.height - currentImagePixelSize.height) <= 1,
                  "导出默认目标尺寸 = 原尺寸（\(Int(target.width))×\(Int(target.height))）")
        }
        saveCopyController?.setPercentForTesting(50)
        if let half = saveCopyController?.targetSizeForTesting {
            check(abs(half.width - currentImagePixelSize.width / 2) <= 1 &&
                  abs(half.height - currentImagePixelSize.height / 2) <= 1,
                  "百分比模式 50% 目标尺寸正确（\(Int(half.width))×\(Int(half.height))）")
        }
        saveCopyController?.setFormatForTesting(.png)
        check(saveCopyController?.formatForTesting == .png, "导出可切换 PNG")
        let estimateDeadline = Date().addingTimeInterval(3.0)
        while (saveCopyController?.estimatedSizeTextForTesting.contains("…") ?? true) && Date() < estimateDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let estimateText = saveCopyController?.estimatedSizeTextForTesting ?? ""
        check(estimateText.contains("预计约") && !estimateText.contains("…"), "导出显示预计大小（\(estimateText)）")

        // 编码结果尺寸/格式校验
        if let sourceImage = canvas.image,
           let sourceCG = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let target = NSSize(width: 80, height: 60)
            for format in [SaveCopyFormat.jpeg, SaveCopyFormat.png] {
                if let data = SaveCopyPanelController.encodeData(cgImage: sourceCG, targetSize: target,
                                                                 format: format, quality: 0.8, properties: nil),
                   let encodedSource = CGImageSourceCreateWithData(data as CFData, nil),
                   let props = CGImageSourceCopyPropertiesAtIndex(encodedSource, 0, nil) as? [CFString: Any],
                   let width = props[kCGImagePropertyPixelWidth] as? Int,
                   let height = props[kCGImagePropertyPixelHeight] as? Int {
                    check(width == 80 && height == 60, "压缩编码尺寸正确（\(format.displayName) \(width)×\(height)）")
                    if let type = CGImageSourceGetType(encodedSource) as String? {
                        check(type.contains(format == .png ? "png" : "jpeg"), "压缩编码格式正确（\(type)）")
                    }
                } else {
                    check(false, "压缩编码失败（\(format.displayName)）")
                }
            }
        }
        saveCopyController?.cancelForTesting()
        settle(0.1)
        check(saveCopyController == nil, "取消另存为关闭面板")

        showExportAction()
        settle(0.1)
        saveCopyController?.setFormatForTesting(.png)
        saveCopyController?.copyForTesting()
        settle(0.1)
        check(NSPasteboard.general.data(forType: .png) != nil, "导出面板复制到剪贴板（PNG）")
        check(saveCopyController == nil, "复制后导出面板关闭")

        if let printView = printViewForTesting(), let printImage = printView.image {
            check(printView.frame.width > 0 && printView.frame.height > 0, "打印视图可创建")
            let imageRatio = printImage.size.width / max(printImage.size.height, 1)
            let pageRatio = printView.frame.width / max(printView.frame.height, 1)
            check(imageRatio > 0 && pageRatio > 0, "打印视图/图片比例有效")
            rotateRightAction()
            let rotatedPrint = printViewForTesting()
            check(rotatedPrint?.quarterTurns == 3, "打印视图使用当前旋转角度")
            if let rotatedPrint {
                check(abs(rotatedPrint.printedImageSize.width - printImage.size.height) <= 1 &&
                      abs(rotatedPrint.printedImageSize.height - printImage.size.width) <= 1,
                      "打印方向随当前旋转 90° 交换宽高")
            }
            rotateLeftAction()
        } else {
            check(false, "打印视图可创建")
        }

        showInfo()
        check(infoPanel != nil && infoPanel?.title.contains(model.current?.lastPathComponent ?? "") == true, "简介面板可打开")
        copyInfoAction()
        let copiedInfo = NSPasteboard.general.string(forType: .string) ?? ""
        check(copiedInfo.contains("色彩空间") && copiedInfo.contains("修改日期"), "复制全部信息写入剪贴板")
        infoPanel?.orderOut(nil)

        if let first = model.files.first {
            openFiles([first])
            check(model.isLoaded && window.title.contains("1/\(model.count)"), "打开单个文件后定位到该图（同目录浏览）")
        }
        if model.files.count > 1 {
            openFiles([model.files[0], model.files[1]])
            check(model.count == 2 && window.subtitle == "2 张图片", "多选文件时只在这两张之间切换")
            check(watchedDirectoryForTesting == nil, "多选打开时不监听目录")
        }

        // 文件夹监听 / 自动刷新
        let watchDir = FileManager.default.temporaryDirectory.appendingPathComponent("picview-watch-\(getpid())")
        try? FileManager.default.removeItem(at: watchDir)
        try? FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)
        let available = imageURLs(in: fixture)
        guard let watchSource = available.first else {
            print("SKIP  没有可用于文件夹监听测试的样本")
            return failures == 0 ? 0 : 1
        }
        let watchA = watchDir.appendingPathComponent("watch-a.png")
        let watchB = watchDir.appendingPathComponent("watch-b.jpg")
        let watchC = watchDir.appendingPathComponent("watch-c.png")
        try? FileManager.default.copyItem(at: watchSource, to: watchA)
        try? FileManager.default.copyItem(at: watchSource, to: watchB)

        openDirectory(watchDir)
        settle(0.3)
        check(model.count == 2 && watchedDirectoryForTesting != nil, "打开文件夹后开始监听目录")
        let watchedCurrent = model.current
        try? FileManager.default.copyItem(at: watchSource, to: watchC)
        let watchDeadline = Date().addingTimeInterval(2.0)
        while model.count < 3 && Date() < watchDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        check(model.count == 3, "FSEvents 新增图片自动刷新（\(model.count)）")
        refreshWatchedDirectoryForTesting()
        check(model.count == 3, "手动刷新仍保持 3 张")
        if let watchedCurrent {
            try? FileManager.default.removeItem(at: watchedCurrent)
            refreshWatchedDirectoryForTesting()
            check(model.count == 2 && model.current != nil, "删除当前图片后列表刷新且不空")
        }
        for remaining in imageURLs(in: watchDir) {
            try? FileManager.default.removeItem(at: remaining)
        }
        refreshWatchedDirectoryForTesting()
        check(!model.isLoaded && welcome.isHidden == false, "文件夹清空后回到欢迎页")
        check(window.subtitle == "文件夹已空", "空文件夹提示")
        try? FileManager.default.removeItem(at: watchDir)
        openDirectory(fixture)
        settle(0.2)

        // 多语言切换
        Localization.setForTesting(.en)
        rebuildLocalizedUI()
        let enAppTitles = NSApp.mainMenu?.items.first?.submenu?.items.map(\.title) ?? []
        let enFileTitles = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "File" })?.submenu?.items.map(\.title) ?? []
        check(enAppTitles.contains("About PicView"), "English：应用菜单已切换")
        check(enFileTitles.contains("Open File…"), "English：文件菜单已切换")
        check(welcomeView?.localizedTitleForTesting == "PicView", "English：欢迎页标题已切换")
        check(versionSummaryText().contains("Version"), "English：关于版本行已切换")
        Localization.setForTesting(.ja)
        rebuildLocalizedUI()
        let jaFileTitles = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "ファイル" })?.submenu?.items.map(\.title) ?? []
        check(jaFileTitles.contains("プリント…"), "日本語：打印菜单已翻译")
        Localization.setForTesting(.zhHant)
        rebuildLocalizedUI()
        let hantFileTitles = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "檔案" })?.submenu?.items.map(\.title) ?? []
        check(hantFileTitles.contains("列印…"), "繁體中文：打印菜单已翻译")
        Localization.setForTesting(.zhHans)
        rebuildLocalizedUI()
        let zhTitles = NSApp.mainMenu?.items.first?.submenu?.items.map(\.title) ?? []
        check(zhTitles.contains("关于 看图"), "切回简体中文：应用菜单恢复")
        check(welcomeView?.localizedTitleForTesting == "看图", "切回简体中文：欢迎页标题恢复")

        print(failures == 0 ? "UITEST OK" : "UITEST FAILED（\(failures) 项）")
        return failures == 0 ? 0 : 1
    }
}

// MARK: - 命令行自检（不影响正常使用）

private func argument(after flag: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return (args[i + 1] as NSString).expandingTildeInPath
}

private func runScan() {
    guard let path = argument(after: "--scan") else {
        FileHandle.standardError.write("用法: PicView --scan <目录>\n".data(using: .utf8)!)
        exit(2)
    }
    let urls = imageURLs(in: URL(fileURLWithPath: path))
    print("count=\(urls.count)")
    for (i, url) in urls.enumerated() { print("\(i + 1)\t\(url.path)") }
}

private func runSelfTest() {
    guard let path = argument(after: "--selftest") else {
        FileHandle.standardError.write("用法: PicView --selftest <目录>\n".data(using: .utf8)!)
        exit(2)
    }
    var failures = 0
    func check(_ condition: Bool, _ label: String) {
        print("\(condition ? "PASS" : "FAIL")  \(label)")
        if !condition { failures += 1 }
    }

    let urls = imageURLs(in: URL(fileURLWithPath: path))
    check(!urls.isEmpty, "递归扫描到图片（\(urls.count) 张）")

    // 顺序检查：全部图片（含子目录）按文件名自然排序，与底部缩略图清单一致
    let names = urls.map(\.lastPathComponent)
    let namesSorted = names == names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    check(namesSorted, "全部图片按文件名自然排序（与缩略图清单一致，共 \(urls.count) 张）")

    check(keyAction(forKeyCode: 123) == .previous, "← 映射为上一张")
    check(keyAction(forKeyCode: 124) == .next, "→ 映射为下一张")
    check(keyAction(forKeyCode: 53) == .quit, "Esc 退出")

    var decodable = 0
    for url in urls where NSImage(contentsOf: url) != nil { decodable += 1 }
    check(decodable == urls.count, "全部图片可解码（\(decodable)/\(urls.count)）")

    let gifs = urls.filter { $0.pathExtension.lowercased() == "gif" }
    if gifs.isEmpty {
        print("SKIP  没有 GIF 样本，跳过动图帧检查")
    } else {
        for gif in gifs {
            let frames = frameCount(of: gif)
            check(frames > 1, "GIF 为动图（\(frames) 帧）：\(gif.lastPathComponent)")
            if let source = CGImageSourceCreateWithURL(gif as CFURL, nil) {
                var decoded = 0
                for index in 0..<frames where CGImageSourceCreateImageAtIndex(source, index, nil) != nil {
                    decoded += 1
                }
                check(decoded == frames, "动图逐帧可解码（\(decoded)/\(frames)）：\(gif.lastPathComponent)")
            } else {
                check(false, "动图帧源可读取：\(gif.lastPathComponent)")
            }
        }
    }

    // 动图实际播放：起 0.8s runloop，观察 imageView 是否被换成多帧不同图像
    if let gif = gifs.first {
        let view = ImageCanvasView(frame: NSRect(x: 0, y: 0, width: 64, height: 64))
        let animator = FrameAnimator()
        animator.attach(view)
        animator.play(gif)
        var seenFrames: Set<ObjectIdentifier> = []
        let deadline = Date().addingTimeInterval(0.8)
        while Date() < deadline {
            if let image = view.image { seenFrames.insert(ObjectIdentifier(image)) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        animator.stop()
        check(seenFrames.count > 1, "动图实际播放出多帧（0.8s 内 \(seenFrames.count) 帧）")
    }

    let model = ViewerModel()
    model.reset(urls)
    let first = model.current
    model.next()
    check(model.current != nil && model.current != first, "next 切到下一张")
    model.previous()
    check(model.current == first, "previous 回到首张")
    model.previous()
    check(model.current == first, "first 上一张停住（不循环）")
    model.select(model.count - 1)
    let last = model.current
    model.next()
    check(model.current == last, "last 下一张停住（不循环）")

    print(failures == 0 ? "SELFTEST OK" : "SELFTEST FAILED（\(failures) 项）")
    exit(failures == 0 ? 0 : 1)
}

// MARK: - 入口

if CommandLine.arguments.contains("--scan") {
    runScan()
    exit(0)
}
if CommandLine.arguments.contains("--selftest") {
    runSelfTest()
    exit(0)
}
if CommandLine.arguments.contains("--keytest") {
    _ = NSApplication.shared
    guard let path = argument(after: "--keytest") else {
        FileHandle.standardError.write("用法: PicView --keytest <目录>\n".data(using: .utf8)!)
        exit(2)
    }
    let keyTestController = ViewerController()
    exit(Int32(keyTestController.runKeyTest(folder: URL(fileURLWithPath: path))))
}
if let snapshotIndex = CommandLine.arguments.firstIndex(of: "--snapshot") {
    _ = NSApplication.shared
    let out = CommandLine.arguments.count > snapshotIndex + 1 ? CommandLine.arguments[snapshotIndex + 1] : "/tmp/picview-snapshot"
    let fixture = CommandLine.arguments.count > snapshotIndex + 2 ? CommandLine.arguments[snapshotIndex + 2] : out
    let snapshotController = ViewerController()
    exit(Int32(snapshotController.runSnapshot(outputDirectory: out, fixture: URL(fileURLWithPath: (fixture as NSString).expandingTildeInPath))))
}
if CommandLine.arguments.contains("--info") {
    _ = NSApplication.shared
    guard let path = argument(after: "--info") else {
        FileHandle.standardError.write("用法: PicView --info <图片文件>\n".data(using: .utf8)!)
        exit(2)
    }
    let infoController = ViewerController()
    print(infoController.infoSummary(for: URL(fileURLWithPath: path)))
    exit(0)
}
if CommandLine.arguments.contains("--opentest") {
    _ = NSApplication.shared
    guard let path = argument(after: "--opentest") else {
        FileHandle.standardError.write("用法: PicView --opentest <图片或目录>\n".data(using: .utf8)!)
        exit(2)
    }
    let openTestController = ViewerController()
    exit(Int32(openTestController.runOpenTest(target: URL(fileURLWithPath: path))))
}
if CommandLine.arguments.contains("--smoke") {
    _ = NSApplication.shared
    guard let path = argument(after: "--smoke") else {
        FileHandle.standardError.write("用法: PicView --smoke <目录>\n".data(using: .utf8)!)
        exit(2)
    }
    let smokeController = ViewerController()
    exit(Int32(smokeController.runSmokeTest(fixture: URL(fileURLWithPath: path))))
}
if CommandLine.arguments.contains("--uitest") {
    _ = NSApplication.shared
    guard let path = argument(after: "--uitest") else {
        FileHandle.standardError.write("用法: PicView --uitest <目录>\n".data(using: .utf8)!)
        exit(2)
    }
    let uiTestController = ViewerController()
    exit(Int32(uiTestController.runUITest(fixture: URL(fileURLWithPath: path))))
}

UserDefaults.standard.register(defaults: [
    "NSQuitAlwaysKeepsWindows": false,        // 不恢复上次窗口
    "ApplePersistenceIgnoreState": true,      // 不写窗口状态
])

let application = NSApplication.shared
let controller = ViewerController()
application.delegate = controller
application.setActivationPolicy(.regular)
application.run()
