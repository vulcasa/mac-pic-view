import AppKit
import ImageIO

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
    private let decodeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "local.picview.thumbnails"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 4
        return queue
    }()

    var loadedThumbnailCount: Int { thumbnails.count }
    var contentWidth: CGFloat {
        padding * 2 + CGFloat(urls.count) * itemSize + CGFloat(max(urls.count - 1, 0)) * gap
    }
    private var stride: CGFloat { itemSize + gap }

    func setURLs(_ urls: [URL]) {
        generation += 1
        decodeQueue.cancelAllOperations()
        self.urls = urls
        thumbnails.removeAll()
        pending.removeAll()
        selectedIndex = 0
        updateAccessibilityDescription()
        needsDisplay = true
    }

    /// 内存压力时清理已缓存的缩略图（不重置当前列表，下次绘制按需重解）
    func clearCache() {
        generation += 1
        decodeQueue.cancelAllOperations()
        thumbnails.removeAll()
        pending.removeAll()
        needsDisplay = true
    }

    /// ⌘+滚轮 调整缩略图大小（缩略图固定按 180px 生成，缩放条尺寸无需清空重解）
    func adjustItemSize(by delta: CGFloat) {
        let newSize = min(max(itemSize + delta, 40), 120)
        guard abs(newSize - itemSize) > 0.1 else { return }
        itemSize = newSize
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
        let op = BlockOperation()
        op.addExecutionBlock { [weak self, weak op] in
            guard op?.isCancelled != true else { return }
            let cgImage = ThumbnailStripView.thumbnailCGImage(for: url)
            guard op?.isCancelled != true else { return }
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
        decodeQueue.addOperation(op)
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

