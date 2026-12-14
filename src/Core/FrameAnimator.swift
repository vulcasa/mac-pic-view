import AppKit
import ImageIO

// MARK: - 动图播放

/// 自绘逐帧播放：在串行后台队列用 ImageIO 按帧延时解码并回主线程替换图像，支持 GIF/APNG/动态 WebP。
final class FrameAnimator {
    private weak var imageView: ImageCanvasView?
    private let decodeQueue = DispatchQueue(label: "local.picview.animator", qos: .userInitiated)
    private var generation = 0

    func attach(_ view: ImageCanvasView) { imageView = view }

    func stop() {
        generation += 1
    }

    @discardableResult
    func play(_ url: URL) -> Bool {
        stop()
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              isAnimatedImage(from: source) else { return false }
        let count = CGImageSourceGetCount(source)
        let gen = generation
        decodeAndDisplay(index: 0, count: count, generation: gen, source: source)
        return true
    }

    private func decodeAndDisplay(index: Int, count: Int, generation gen: Int, source: CGImageSource) {
        let start = Date()
        decodeQueue.async { [weak self] in
            guard let self else { return }
            let image = loadOrientedImage(from: source, index: index)
            _ = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            let delay = Self.frameDelay(at: index, in: source)
            let elapsed = Date().timeIntervalSince(start)
            let remaining = max(0.01, delay - elapsed)
            DispatchQueue.main.async { [weak self] in
                guard let self, gen == self.generation else { return }
                if let image {
                    self.imageView?.image = image
                }
                let nextIndex = (index + 1) % count
                DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
                    guard let self, gen == self.generation else { return }
                    self.decodeAndDisplay(index: nextIndex, count: count, generation: gen, source: source)
                }
            }
        }
    }

    static func frameDelay(at index: Int, in source: CGImageSource) -> TimeInterval {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }
        let candidates: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
        ]
        for (dictionaryKey, unclampedKey, delayKey) in candidates {
            guard let dictionary = properties[dictionaryKey] as? [CFString: Any] else { continue }
            if let delay = dictionary[unclampedKey] as? Double, delay > 0 { return max(delay, 0.02) }
            if let delay = dictionary[delayKey] as? Double, delay > 0 { return max(delay, 0.02) }
        }
        return 0.1
    }
}

