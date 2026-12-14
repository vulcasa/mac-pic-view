import AppKit
import ImageIO

#if INCLUDE_SELFTEST
// MARK: - 命令行自检（不影响正常使用）

func selfTestArgument(after flag: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return (args[i + 1] as NSString).expandingTildeInPath
}

func runScan() {
    guard let path = selfTestArgument(after: "--scan") else {
        FileHandle.standardError.write("用法: PicView --scan <目录>\n".data(using: .utf8)!)
        exit(2)
    }
    let urls = imageURLs(in: URL(fileURLWithPath: path))
    print("count=\(urls.count)")
    for (i, url) in urls.enumerated() { print("\(i + 1)\t\(url.path)") }
}

func runSelfTest() {
    guard let path = selfTestArgument(after: "--selftest") else {
        FileHandle.standardError.write("用法: PicView --selftest <目录>\n".data(using: .utf8)!)
        exit(2)
    }
    var failures = 0
    func check(_ condition: Bool, _ label: String) {
        print("\(condition ? "PASS" : "FAIL")  \(label)")
        if !condition { failures += 1 }
    }

    let urls = imageURLs(in: URL(fileURLWithPath: path))
    check(!urls.isEmpty, "递归扫描到图片（\(urls.count) 张）")

    // 顺序检查：全部图片（含子目录）按文件名自然排序，与底部缩略图清单一致
    let names = urls.map(\.lastPathComponent)
    let namesSorted = names == names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    check(namesSorted, "全部图片按文件名自然排序（与缩略图清单一致，共 \(urls.count) 张）")

    check(keyAction(forKeyCode: 123) == .previous, "← 映射为上一张")
    check(keyAction(forKeyCode: 124) == .next, "→ 映射为下一张")
    check(keyAction(forKeyCode: 53) == .quit, "Esc 退出")

    var decodable = 0
    for url in urls where NSImage(contentsOf: url) != nil { decodable += 1 }
    check(decodable == urls.count, "全部图片可解码（\(decodable)/\(urls.count)）")

    let gifs = urls.filter { $0.pathExtension.lowercased() == "gif" }
    if gifs.isEmpty {
        print("SKIP  没有 GIF 样本，跳过动图帧检查")
    } else {
        for gif in gifs {
            let frames = frameCount(of: gif)
            check(frames > 1, "GIF 为动图（\(frames) 帧）：\(gif.lastPathComponent)")
            if let source = CGImageSourceCreateWithURL(gif as CFURL, nil) {
                var decoded = 0
                for index in 0..<frames where CGImageSourceCreateImageAtIndex(source, index, nil) != nil {
                    decoded += 1
                }
                check(decoded == frames, "动图逐帧可解码（\(decoded)/\(frames)）：\(gif.lastPathComponent)")
            } else {
                check(false, "动图帧源可读取：\(gif.lastPathComponent)")
            }
        }
    }

    // 动图实际播放：起 0.8s runloop，观察 imageView 是否被换成多帧不同图像
    if let gif = gifs.first {
        let view = ImageCanvasView(frame: NSRect(x: 0, y: 0, width: 64, height: 64))
        let animator = FrameAnimator()
        animator.attach(view)
        animator.play(gif)
        var seenFrames: Set<ObjectIdentifier> = []
        let deadline = Date().addingTimeInterval(0.8)
        while Date() < deadline {
            if let image = view.image { seenFrames.insert(ObjectIdentifier(image)) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        animator.stop()
        check(seenFrames.count > 1, "动图实际播放出多帧（0.8s 内 \(seenFrames.count) 帧）")
    }

    let model = ViewerModel()
    model.reset(urls)
    let first = model.current
    model.next()
    check(model.current != nil && model.current != first, "next 切到下一张")
    model.previous()
    check(model.current == first, "previous 回到首张")
    model.previous()
    check(model.current == first, "first 上一张停住（不循环）")
    model.select(model.count - 1)
    let last = model.current
    model.next()
    check(model.current == last, "last 下一张停住（不循环）")

    print(failures == 0 ? "SELFTEST OK" : "SELFTEST FAILED（\(failures) 项）")
    exit(failures == 0 ? 0 : 1)
}
#endif
