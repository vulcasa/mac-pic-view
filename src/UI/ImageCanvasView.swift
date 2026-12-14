import AppKit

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
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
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
        zoomTimer = timer
        RunLoop.main.add(timer, forMode: .common)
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
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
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
        rotationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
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

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        panOffset = clampedPan(for: boundingDrawSize(scale: currentScale))
    }

    override func draw(_ dirtyRect: NSRect) {
        drawBackground(in: dirtyRect)
        guard let image, image.size.width > 0, image.size.height > 0 else { return }

        let scale = currentScale
        let size = imageDrawSize(scale: scale)
        let effectivePan = clampedPan(for: boundingDrawSize(scale: scale))

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: bounds.midX + effectivePan.x, y: bounds.midY + effectivePan.y)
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
        let lightCG = UITheme.cgColor(UITheme.Colors.checkerLight)
        let darkCG = UITheme.cgColor(UITheme.Colors.checkerDark)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(lightCG)
            ctx.fill(rect)
            ctx.setFillColor(darkCG)
            ctx.fill(CGRect(x: tile, y: 0, width: tile, height: tile))
            ctx.fill(CGRect(x: 0, y: tile, width: tile, height: tile))
            return true
        }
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

