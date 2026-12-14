import AppKit
import ImageIO
import UniformTypeIdentifiers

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
    private var copyButton: PillButton!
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
        let content = ThemedBackgroundView(frame: NSRect(x: 0, y: 0, width: width, height: height))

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
        copyButton = UITheme.softButton(title: L("复制到剪贴板"), target: self, action: #selector(copyClicked))
        let saveButton = UITheme.primaryButton(title: L("保存…"), target: self, action: #selector(saveClicked))
        let buttonRow = NSStackView(views: [cancelButton, copyButton, saveButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = UITheme.Spacing.s
        buttonRow.alignment = .centerY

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
        estimateWorkItem?.cancel()
        estimateWorkItem = nil
        estimateGeneration += 1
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
        let trimmed = field.stringValue.trimmingCharacters(in: .whitespaces)
        // 允许用户在输入过程中暂时清空或编辑，不强行覆写当前输入框
        guard let parsed = Int(trimmed), parsed > 0 else { return }
        if field === widthField {
            let clamped = max(1, min(Int(originalSize.width), parsed))
            targetWidth = clamped
            if clamped != parsed { widthField.stringValue = "\(clamped)" }
            if aspectLocked { syncHeightFromWidth() }
        } else if field === heightField {
            let clamped = max(1, min(Int(originalSize.height), parsed))
            targetHeight = clamped
            if clamped != parsed { heightField.stringValue = "\(clamped)" }
            if aspectLocked {
                let ratio = originalSize.width / max(originalSize.height, 1)
                targetWidth = max(1, min(Int(originalSize.width), Int((CGFloat(targetHeight) * ratio).rounded())))
                widthField.stringValue = "\(targetWidth)"
            }
        }
        updateEstimate()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        clampTargets()
        if aspectLocked { syncHeightFromWidth() }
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
        let properties = exportProperties(targetSize: target)
        let source = sourceCGImage
        estimateLabel.stringValue = "\(L("预计约")) …"

        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            DispatchQueue.global(qos: .utility).async {
                let data = Self.encodeData(cgImage: source, targetSize: target,
                                           format: format, quality: quality,
                                           properties: properties)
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
        copyButton?.isEnabled = false
        let format = self.format
        let quality = self.quality
        let target = currentTargetSize()
        let properties = exportProperties(targetSize: target)
        let source = sourceCGImage
        DispatchQueue.global(qos: .userInitiated).async {
            let data = Self.encodeData(cgImage: source, targetSize: target, format: format,
                                       quality: quality, properties: properties)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.copyButton?.isEnabled = true
                if let data {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    let type: NSPasteboard.PasteboardType = format == .png
                        ? .png
                        : NSPasteboard.PasteboardType(UTType.jpeg.identifier)
                    pasteboard.setData(data, forType: type)
                }
                self.close()
            }
        }
    }

    @objc private func saveClicked() {
        estimateWorkItem?.cancel()
        parentWindow.endSheet(panel)
        panel.orderOut(nil)

        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [format.utType]
        savePanel.canCreateDirectories = true
        savePanel.nameFieldStringValue = sourceURL.deletingPathExtension().lastPathComponent
            + "-\(L("副本"))." + format.fileExtension
        savePanel.directoryURL = sourceURL.deletingLastPathComponent()
        savePanel.beginSheetModal(for: parentWindow) { [weak self] response in
            guard let self else { return }
            guard response == .OK, let url = savePanel.url else {
                self.onClose?()
                return
            }
            if url.standardizedFileURL == self.sourceURL.standardizedFileURL {
                self.showExportError(L("不能覆盖原图，请另选文件名或位置。"))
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
            var writeError: Error?
            if let data {
                do {
                    try data.write(to: url, options: .atomic)
                } catch {
                    writeError = error
                }
            }
            DispatchQueue.main.async {
                if data == nil {
                    self.showExportError(L("导出失败："))
                } else if let writeError {
                    self.showExportError("\(L("导出失败："))\n\(writeError.localizedDescription)")
                }
                self.onClose?()
            }
        }
    }

    private func showExportError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = L("导出")
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("好"))
        alert.runModal()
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
            let preferredSpace: CGColorSpace = {
                if let space = cgImage.colorSpace, space.model == .rgb { return space }
                return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            }()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: preferredSpace, bitmapInfo: bitmapInfo)
                ?? CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo)
            guard let context else { return nil }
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
                                   (options.merging(properties ?? [:]) { current, _ in current }) as CFDictionary)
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

