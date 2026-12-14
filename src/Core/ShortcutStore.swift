import Foundation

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

    private static let reservedKeyCodes: Set<UInt16> = [53] // Esc 保留用于退出全屏/退出
    private static let secondaryDefaults: [UInt16: ShortcutAction] = [
        126: .previous,   // ↑
        125: .next,       // ↓
        49: .next,        // Space
        69: .zoomIn,      // Keypad +
        78: .zoomOut,     // Keypad -
        83: .actual,      // Keypad 1
        15: .rotateRight, // R
    ]

    func setKeyCode(_ code: UInt16, for action: ShortcutAction) -> Bool {
        if Self.reservedKeyCodes.contains(code) { return false }
        if conflict(for: code, excluding: action) != nil { return false }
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
        if ShortcutAction.allCases.contains(where: { overrides[$0.rawValue] != nil && $0.defaultKeyCode == code }) {
            return true
        }
        if let owner = Self.secondaryDefaults[code], overrides[owner.rawValue] != nil {
            return true
        }
        return false
    }

    func conflict(for code: UInt16, excluding action: ShortcutAction) -> ShortcutAction? {
        if let primary = ShortcutAction.allCases.first(where: { $0 != action && keyCode(for: $0) == code }) {
            return primary
        }
        if let secondary = Self.secondaryDefaults[code], secondary != action, !hasOverride(for: secondary) {
            return secondary
        }
        return nil
    }

    static func keyName(_ code: UInt16) -> String {
        let names: [UInt16: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
            18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
            27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
            36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
            45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "Esc",
            65: "Num .", 67: "Num *", 69: "Num +", 75: "Num /", 76: "⌤", 78: "Num -", 81: "Num =",
            82: "Num 0", 83: "Num 1", 84: "Num 2", 85: "Num 3", 86: "Num 4", 87: "Num 5",
            88: "Num 6", 89: "Num 7", 91: "Num 8", 92: "Num 9",
            96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
            109: "F10", 111: "F12", 115: "Home", 116: "PgUp", 117: "⌦", 118: "F4",
            119: "End", 120: "F2", 121: "PgDn", 122: "F1",
            123: "←", 124: "→", 125: "↓", 126: "↑",
        ]
        return names[code] ?? "Key \(code)"
    }
}

