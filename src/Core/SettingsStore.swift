import AppKit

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
            if !newValue && !restoreLastImage { defaults.removeObject(forKey: Key.lastFolder) }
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
            if !newValue {
                defaults.removeObject(forKey: Key.lastImage)
                if !rememberLastFolder { defaults.removeObject(forKey: Key.lastFolder) }
            }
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

