import AppKit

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

