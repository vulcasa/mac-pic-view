import AppKit

#if INCLUDE_SELFTEST
extension ViewerController {
    // MARK: 快速自检（--smoke：日常改动 L0 门禁，约 20 条断言）

    func runSmokeTest(fixture: URL) -> Int {
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print("\(condition ? "PASS" : "FAIL")  \(label)")
            if !condition { failures += 1 }
        }
        func settle(_ seconds: TimeInterval) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
        guard !imageURLs(in: fixture).isEmpty else {
            print("FAIL  没有图片样本：\(fixture.path)")
            return 1
        }
        Localization.setForTesting(.zhHans)
        applyAppearanceForTesting(.light)
        buildMenu()
        showWindowIfNeeded()
        guard let window, let welcome = welcomeView, let canvas, let toolbar = zoomToolbar,
              let scroll = thumbnailScrollView else {
            print("FAIL  窗口未建立")
            return 1
        }
        check(!welcome.isHidden && canvas.isHidden, "欢迎页")
        check(window.title == "看图", "欢迎页标题")

        openDirectory(fixture)
        let deadline = Date().addingTimeInterval(6.0)
        while canvas.image == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        check(model.isLoaded && !canvas.isHidden, "打开目录")
        check(canvas.image != nil, "图片加载")
        if currentImagePixelSize.width * currentImagePixelSize.height > 40_000_000 {
            check(canvas.isUsingPixelSizeOverrideForTesting && isPreviewingForTesting, "超大图降采样预览")
        }
        check(!scroll.isHidden || model.count == 1, "缩略图条")
        check(!toolbar.isHidden, "工具栏")

        if model.count > 1 {
            let first = model.index
            model.next()
            displayCurrent()
            check(model.index == first + 1, "下一张")
            model.previous()
            displayCurrent()
            check(model.index == first, "上一张")
            let imageDeadline = Date().addingTimeInterval(6.0)
            while canvas.image == nil && Date() < imageDeadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }

        fitAction()
        settle(0.25)
        let fitPercent = canvas.zoomPercentage
        zoomInAction()
        settle(0.25)
        check(canvas.zoomPercentage >= fitPercent, "缩放")
        if canvas.isUsingPixelSizeOverrideForTesting {
            // 大图预览状态不触发 1:1 全量解码，避免 smoke 本身过慢/抢内存
            check(canvas.zoomPercentage > 0, "大图预览缩放可用")
        } else {
            actualSizeAction()
            settle(0.25)
            check(canvas.zoomPercentage == 100, "1:1")
        }

        _ = handleKey(34)
        settle(0.1)
        check(infoOverlay?.isHidden == false, "信息浮层开")
        _ = handleKey(34)
        check(infoOverlay?.isHidden == true, "信息浮层关")

        showSettingsAction()
        settle(0.1)
        check(settingsWindow?.panelForTesting.isVisible == true, "设置窗口")
        settingsWindow?.closeWindow()

        showExportAction()
        settle(0.1)
        check(saveCopyController != nil, "导出面板")
        saveCopyController?.cancelForTesting()

        Localization.setForTesting(.en)
        rebuildLocalizedUI()
        check(NSApp.mainMenu?.items.first?.submenu?.items.map(\.title).contains("About PicView") == true, "语言切换")
        Localization.setForTesting(.zhHans)
        rebuildLocalizedUI()

        print(failures == 0 ? "SMOKE OK" : "SMOKE FAILED（\(failures) 项）")
        return failures == 0 ? 0 : 1
    }
}
#endif
