import AppKit
import ImageIO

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


func frameCount(of url: URL) -> Int {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return 0 }
    return CGImageSourceGetCount(source)
}

/// 精准判断是否为动图（排除多页 TIFF、多分辨率 ICO/ICNS、多层 HEIC/PSD 等静态多帧文件）
func isAnimatedImage(from source: CGImageSource) -> Bool {
    guard CGImageSourceGetCount(source) > 1 else { return false }
    let animatedTypes: Set<String> = [
        "com.compuserve.gif",
        "public.png",
        "org.webmproject.webp",
        "public.heics",
    ]
    if let type = CGImageSourceGetType(source) as String?, animatedTypes.contains(type) {
        return true
    }
    return false
}

func isAnimatedImage(at url: URL) -> Bool {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
    return isAnimatedImage(from: source)
}

/// 单次 ImageIO + 文件属性读取的轻量元数据快照，避免切图与缩放动画时主线程反复读盘
struct ImageMetadata {
    let pixelSize: NSSize
    let orientation: UInt32
    let hasAlpha: Bool
    let isAnimated: Bool
    let fileSize: Int64?
    let camera: String?
    let fNumber: Double?
    let exposureTime: Double?
    let iso: Int?
    let dateOriginal: String?

    static func load(at url: URL) -> ImageMetadata {
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return ImageMetadata(pixelSize: .zero, orientation: 1, hasAlpha: false, isAnimated: false,
                                 fileSize: fileSize, camera: nil, fNumber: nil, exposureTime: nil,
                                 iso: nil, dateOriginal: nil)
        }
        let animated = isAnimatedImage(from: source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return ImageMetadata(pixelSize: .zero, orientation: 1, hasAlpha: false, isAnimated: animated,
                                 fileSize: fileSize, camera: nil, fNumber: nil, exposureTime: nil,
                                 iso: nil, dateOriginal: nil)
        }
        var width = (properties[kCGImagePropertyPixelWidth] as? Int) ?? 0
        var height = (properties[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32) ?? 1
        if (5...8).contains(Int(orientation)) { swap(&width, &height) }
        // 仅读取属性标记，绝不在主线程全量解码整张图像
        let hasAlpha = (properties[kCGImagePropertyHasAlpha] as? Bool) ?? false

        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let make = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespaces)
        let model = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespaces)
        let camera: String?
        if let make, !make.isEmpty, let model, !model.isEmpty {
            camera = model.hasPrefix(make) ? model : "\(make) \(model)"
        } else if let model, !model.isEmpty {
            camera = model
        } else if let make, !make.isEmpty {
            camera = make
        } else {
            camera = nil
        }
        let fNumber = (exif[kCGImagePropertyExifFNumber] as? Double).flatMap { $0 > 0 ? $0 : nil }
        let exposureTime = (exif[kCGImagePropertyExifExposureTime] as? Double).flatMap { $0 > 0 ? $0 : nil }
        let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first
        let dateOriginal = exif[kCGImagePropertyExifDateTimeOriginal] as? String

        return ImageMetadata(
            pixelSize: NSSize(width: width, height: height),
            orientation: orientation,
            hasAlpha: hasAlpha,
            isAnimated: animated,
            fileSize: fileSize,
            camera: camera,
            fNumber: fNumber,
            exposureTime: exposureTime,
            iso: iso,
            dateOriginal: dateOriginal
        )
    }

    func formattedExifSummary() -> String {
        var parts: [String] = []
        if let camera { parts.append(camera) }
        if let fNumber { parts.append(String(format: "f/%.1f", fNumber)) }
        if let exposureTime {
            if exposureTime < 1 {
                parts.append("1/\(Int((1 / exposureTime).rounded())) \(L("秒"))")
            } else {
                parts.append(String(format: "%.1f %@", exposureTime, L("秒")))
            }
        }
        if let iso { parts.append("ISO \(iso)") }
        if let dateOriginal {
            parts.append(dateOriginal.replacingOccurrences(of: ":", with: "-"))
        }
        return parts.joined(separator: " · ")
    }
}

