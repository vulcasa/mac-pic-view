import Foundation

// MARK: - 支持的图片扩展名（ImageIO 能解码的常见格式）

let supportedImageExtensions: Set<String> = [
    "jpg", "jpeg", "jpe", "png", "gif", "bmp", "dib",
    "tif", "tiff", "heic", "heif", "webp", "avif",
    "ico", "icns", "psd", "tga", "jp2", "j2k", "exr", "hdr", "dng",
]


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

    var subdirectories: [URL] = []
    for url in entries {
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
