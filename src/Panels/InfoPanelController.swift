import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 图片元数据（文件/图像/EXIF/TIFF/GPS）格式化器，供简介面板与 `--info` CLI 共用
enum ImageInfoFormatter {
    private static let infoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    private static let exifLabels: [CFString: String] = [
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

    private static let exifOrder: [CFString] = [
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

    static func plainSummary(for url: URL) -> String {
        attributedInfo(for: url).string
    }

    static func attributedInfo(for url: URL) -> NSAttributedString {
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
            text.append(NSAttributedString(string: value + "\n", attributes: [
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
        var orientation: UInt32 = 1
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
                orientation = (properties[kCGImagePropertyOrientation] as? UInt32) ?? 1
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
            row("EXIF", L("无 EXIF 信息"))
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

    private static func gpsRows(from gps: [CFString: Any]) -> [(String, String)] {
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

    private static func formattedDate(_ date: Date) -> String {
        infoDateFormatter.string(from: date)
    }

    private static func imageFormatName(_ type: String) -> String {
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

    private static func exifRows(from dictionary: [CFString: Any]) -> [(String, String)] {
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

    private static func tiffRows(from dictionary: [CFString: Any]) -> [(String, String)] {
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

    private static func exifValueText(_ key: CFString, _ value: Any) -> String {
        switch key {
        case kCGImagePropertyExifExposureTime:
            if let seconds = (value as? NSNumber)?.doubleValue, seconds > 0 {
                if seconds >= 1 { return String(format: "%.1f %@", seconds, L("秒")) }
                return "1/\(Int((1 / seconds).rounded())) \(L("秒"))"
            }
        case kCGImagePropertyExifFNumber:
            if let f = (value as? NSNumber)?.doubleValue { return String(format: "f/%.1f", f) }
        case kCGImagePropertyExifFocalLength, kCGImagePropertyExifFocalLenIn35mmFilm:
            if let f = (value as? NSNumber)?.doubleValue { return String(format: "%.0f mm", f) }
        case kCGImagePropertyExifExposureBiasValue:
            if let ev = (value as? NSNumber)?.doubleValue { return String(format: "%+.1f EV", ev) }
        case kCGImagePropertyExifFlash:
            if let code = (value as? NSNumber)?.intValue { return L(flashText(code)) }
        case kCGImagePropertyExifExposureProgram:
            if let code = (value as? NSNumber)?.intValue { return L(exposureProgramText(code)) }
        case kCGImagePropertyExifWhiteBalance:
            if let code = (value as? NSNumber)?.intValue { return code == 0 ? L("自动") : L("手动") }
        case kCGImagePropertyExifMeteringMode:
            if let code = (value as? NSNumber)?.intValue { return L(meteringText(code)) }
        case kCGImagePropertyTIFFOrientation:
            if let code = (value as? NSNumber)?.intValue { return L(orientationText(code)) }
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

    private static func valueText(_ value: Any) -> String {
        if let number = value as? NSNumber {
            let double = number.doubleValue
            if double == double.rounded() && abs(double) < 1e15 { return String(Int(double)) }
            return String(format: "%g", double)
        }
        if let array = value as? [Any] { return array.map { valueText($0) }.joined(separator: ", ") }
        if let data = value as? Data { return "\(data.count) \(L("字节数据"))" }
        if let dictionary = value as? [CFString: Any] {
            return dictionary.map { "\($0.key): \(valueText($0.value))" }.joined(separator: "; ")
        }
        return "\(value)"
    }
}

/// 简介浮动面板控制器
final class InfoPanelController: NSObject {
    private(set) var panel: NSPanel?
    private(set) var textView: NSTextView?

    func show(for url: URL) {
        if panel == nil { createPanel() }
        refresh(url: url)
        panel?.makeKeyAndOrderFront(nil)
    }

    func refreshIfVisible(for url: URL) {
        guard let panel, panel.isVisible else { return }
        refresh(url: url)
    }

    func invalidate() {
        panel?.orderOut(nil)
        panel = nil
        textView = nil
    }

    @objc func copyAllInfo() {
        guard let textView else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(textView.string, forType: .string)
    }

    private func createPanel() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 580),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = L("简介")
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = UITheme.Colors.background
        panel.isRestorable = false
        panel.center()

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 470, height: 580))
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.backgroundColor = UITheme.Colors.background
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
        scroll.backgroundColor = UITheme.Colors.background
        scroll.documentView = textView
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let copyButton = UITheme.softButton(title: L("复制全部信息"), target: self, action: #selector(copyAllInfo))

        let container = ThemedBackgroundView(frame: NSRect(x: 0, y: 0, width: 470, height: 580))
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

        self.panel = panel
        self.textView = textView
    }

    private func refresh(url: URL) {
        textView?.textStorage?.setAttributedString(ImageInfoFormatter.attributedInfo(for: url))
        panel?.title = "\(L("简介")) — \(url.lastPathComponent)"
    }
}
