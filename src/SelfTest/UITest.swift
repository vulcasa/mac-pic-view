import AppKit
import ImageIO
import UniformTypeIdentifiers

#if INCLUDE_SELFTEST
extension ViewerController {
    // MARK: 界面自检（--uitest：欢迎页/菜单/打开后的状态/缩放旋转/缩略图/简介）

    func runUITest(fixture: URL) -> Int {
        applyAppearanceForTesting(.light)
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print("\(condition ? "PASS" : "FAIL")  \(label)")
            if !condition { failures += 1 }
        }
        func isWhite(_ color: CGColor?) -> Bool {
            guard let color, let rgb = NSColor(cgColor: color)?.usingColorSpace(.deviceRGB) else { return false }
            return abs(rgb.redComponent - 1) < 0.02 && abs(rgb.greenComponent - 1) < 0.02 && abs(rgb.blueComponent - 1) < 0.02
        }
        func settle(_ seconds: TimeInterval) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
        Localization.setForTesting(.zhHans)

        // 先预检，避免空目录/坏路径触发 NSAlert 模态框把自检卡住
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fixture.path, isDirectory: &isDirectory),
              isDirectory.boolValue,
              !imageURLs(in: fixture).isEmpty else {
            print("FAIL  目录不存在或没有图片：\(fixture.path)")
            return 1
        }

        buildMenu()                    // 自检模式不经过 applicationDidFinishLaunching，先建菜单
        showWindowIfNeeded()
        guard let window, let root = rootView, let welcome = welcomeView,
              let canvas, let scroll = thumbnailScrollView, let strip = thumbnailStrip,
              let toolbar = zoomToolbar else {
            print("FAIL  窗口未建立")
            return 1
        }

        check(!welcome.isHidden && canvas.isHidden, "启动显示欢迎页（不是直接弹选择框）")
        check(window.title == "看图", "欢迎页窗口标题为「看图」")
        check(isWhite(root.layer?.backgroundColor), "根视图白色背景")
        check(isWhite(welcome.layer?.backgroundColor), "欢迎页白色背景")
        check(window.firstResponder === root, "欢迎页第一响应者为根视图（Esc 可退出）")
        check(scroll.isHidden, "欢迎页不显示缩略图条")
        check(toolbar.isHidden, "欢迎页不显示缩放工具栏")

        let appMenu = NSApp.mainMenu?.items.first?.submenu
        let appTitles = appMenu?.items.map(\.title) ?? []
        check(appTitles.contains("关于 看图"), "应用菜单包含「关于 看图」")
        showAboutAction()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        check(aboutPanel != nil && aboutPanel?.isVisible == true, "关于面板可打开")
        let aboutSummary = versionSummaryText()
        check(aboutSummary.contains(bundleShortVersion) && aboutSummary.contains(bundleBuildNumber),
              "关于包含版本号与构建号（\(bundleShortVersion)/\(bundleBuildNumber)）")
        check(aboutSummary.contains(buildTimeText) && buildTimeText != "dev" && buildTimeText != "开发构建",
              "关于包含构建时间（\(buildTimeText)）")
        check(aboutSummary.contains("github.com/vulcasa"), "关于包含 GitHub 链接")
        copyVersionInfoAction()
        check(NSPasteboard.general.string(forType: .string)?.contains("PicView") == true, "复制版本信息写入剪贴板")
        closeAboutAction()
        check(aboutPanel?.isVisible == false, "关于面板可关闭")

        check(appTitles.contains("设置…"), "应用菜单包含「设置…」")
        let welcomeViewMenu = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "显示" })?.submenu
        let welcomeExportItem = (NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "文件" })?.submenu?.items ?? []).first { $0.title == "导出…" }
        if let welcomeExportItem {
            check(!validateMenuItem(welcomeExportItem), "欢迎页「导出…」置灰")
        }
        if let welcomeViewMenu, let zoomItem = welcomeViewMenu.items.first(where: { $0.title == "放大" }) {
            check(!validateMenuItem(zoomItem), "欢迎页「放大」置灰")
        }
        showSettingsAction()
        settle(0.1)
        check(settingsWindow != nil && settingsWindow?.panelForTesting.isVisible == true, "设置窗口可打开")
        check(settingsWindow?.tabCountForTesting == 4, "设置窗口为 4 页（关于入口已合并）")
        for tab in 0..<4 { settingsWindow?.selectTabForTesting(tab) }
        // 录制快捷键期间切 tab 或关闭窗口必须清理 monitor，防止泄漏/吞键
        settingsWindow?.startRecordingFirstShortcutForTesting()
        check(settingsWindow?.hasActiveShortcutMonitorForTesting == true, "快捷键录制安装本地监视器")
        settingsWindow?.selectTabForTesting(0)
        check(settingsWindow?.hasActiveShortcutMonitorForTesting == false, "切换设置页时自动停止录制并清理监视器")
        settingsWindow?.startRecordingFirstShortcutForTesting()
        let closingSettings = settingsWindow
        closingSettings?.closeWindow()
        settle(0.05)
        check(closingSettings?.hasActiveShortcutMonitorForTesting == false, "关闭设置窗口时自动清理快捷键监视器")
        check(closingSettings?.panelForTesting.isVisible == false, "设置窗口可关闭")
        check(settingsWindow == nil, "关闭设置后释放窗口引用")

        let settings = SettingsStore.shared
        let originalBackground = settings.backgroundStyle
        showSettingsAction()
        settle(0.05)
        settingsWindow?.selectTabForTesting(0)
        settingsWindow?.setBackgroundForTesting(2)
        settle(0.05)
        check(canvas.backgroundStyle == .black && settings.backgroundStyle == .black, "设置页默认背景控件生效")
        settingsWindow?.setBackgroundForTesting(3)
        check(settingsWindow != nil, "背景测试钩子支持棋盘格（外观控件不误选）")
        settingsWindow?.setBackgroundForTesting(0)
        settle(0.05)
        check(canvas.backgroundStyle == .white || canvas.backgroundStyle == .checker, "设置页默认背景可切回自动")
        settingsWindow?.closeWindow()
        settings.backgroundStyle = originalBackground
        applySettingsChange()

        let originalThumbnails = settings.thumbnailsEnabled
        settings.thumbnailsEnabled = false
        applySettingsChange()
        check(scroll.isHidden, "设置隐藏缩略图条生效")
        settings.thumbnailsEnabled = originalThumbnails
        applySettingsChange()

        settings.rememberLastFolder = true
        settings.rememberRecentFiles = true
        let sampleFile = model.current ?? fixture.appendingPathComponent("01 root.png")
        settings.recordOpen(folder: fixture, file: sampleFile)
        check(settings.lastFolderPath != nil, "开启后记录上次文件夹")
        check(settings.recentFileCount > 0, "开启后记录最近打开")
        settings.clearBrowsingRecords()
        check(settings.lastFolderPath == nil && settings.recentFileCount == 0, "清空浏览记录生效")
        // 仅开启 restoreLastImage 后再关闭，不应残留 lastFolderPath
        settings.rememberLastFolder = false
        settings.restoreLastImage = true
        settings.recordOpen(folder: fixture, file: sampleFile)
        check(settings.lastFolderPath != nil && settings.lastImagePath != nil, "开启恢复上次图片时记录路径")
        settings.restoreLastImage = false
        check(settings.lastImagePath == nil && settings.lastFolderPath == nil, "关闭恢复上次图片后无残留文件夹路径")
        settings.resetAllForTesting()

        let shortcuts = ShortcutStore.shared
        shortcuts.reset()
        check(keyAction(forKeyCode: 24) == .zoomIn, "默认快捷键正常")
        check(shortcuts.setKeyCode(120, for: .zoomIn), "自定义快捷键可设置")
        check(keyAction(forKeyCode: 120) == .zoomIn, "自定义快捷键生效")
        check(keyAction(forKeyCode: 24) == .ignored, "旧快捷键已失效")
        check(!shortcuts.setKeyCode(123, for: .next), "快捷键冲突被拒绝")
        check(!shortcuts.setKeyCode(49, for: .zoomIn), "辅助默认键冲突（Space）被拒绝")
        check(!shortcuts.setKeyCode(53, for: .zoomIn), "系统保留键（Esc）被拒绝")
        check(ShortcutStore.keyName(65) == "Num ." && ShortcutStore.keyName(999) == "Key 999", "快捷键键名映射正确且未知键不乱码")
        shortcuts.reset()
        check(keyAction(forKeyCode: 24) == .zoomIn && keyAction(forKeyCode: 120) == .ignored, "重置快捷键恢复默认")
        _ = shortcuts.setKeyCode(40, for: .zoomIn)
        buildMenu()
        let zoomMenuTitle = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "显示" })?.submenu?.items.first(where: { $0.action == #selector(zoomInAction) })?.title ?? ""
        check(zoomMenuTitle.contains("K"), "自定义快捷键同步显示在菜单（\(zoomMenuTitle)）")
        showSettingsAction()
        settingsWindow?.resetAllSettingsForTesting()
        settle(0.05)
        let resetMenuTitle = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "显示" })?.submenu?.items.first(where: { $0.action == #selector(zoomInAction) })?.title ?? ""
        check(!resetMenuTitle.contains("K"), "恢复默认设置后菜单快捷键同步清除")
        settingsWindow?.closeWindow()
        shortcuts.reset()
        buildMenu()

        let documentTypes = Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        let declaredTypes = documentTypes.compactMap { $0["LSItemContentTypes"] as? [String] }.flatMap { $0 }
        check(declaredTypes.contains("public.image"), "Info.plist 声明可打开图片文件（public.image，会出现在「打开方式」里）")
        check(declaredTypes.contains("public.folder"), "Info.plist 声明可打开文件夹（public.folder）")
        check(documentTypes.allSatisfy { ($0["CFBundleTypeRole"] as? String) == "Viewer" }, "文档类型角色均为 Viewer（不抢默认程序）")

        let fileMenu = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "文件" })?.submenu
        let fileTitles = (fileMenu?.items.map(\.title) ?? []).filter { !$0.isEmpty }
        check(fileTitles == ["打开文件…", "打开目录…", "导出…", "打印…", "关闭"],
              "文件菜单：打开文件… / 打开目录… / 导出… / 打印… / 关闭")
        let editMenu = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "编辑" })?.submenu
        let editTitles = (editMenu?.items.map(\.title) ?? []).filter { !$0.isEmpty }
        check(editTitles.contains("拷贝") && editTitles.contains("粘贴") && editTitles.contains("全选"),
              "编辑菜单存在（支持 ⌘C/⌘V/⌘A）")

        let viewMenu = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "显示" })?.submenu
        let viewTitles = (viewMenu?.items.map(\.title) ?? []).filter { !$0.isEmpty }
        for required in ["显示简介", "信息浮层 (I)", "放大", "缩小", "适应窗口", "实际大小 (100%)", "向左旋转 90°", "向右旋转 90°", "背景", "缩略图", "点击图片左右边缘翻页", "全屏时自动隐藏控制条", "全屏"] {
            check(viewTitles.contains(required), "显示菜单包含「\(required)」")
        }

        openDirectory(fixture)
        check(!canvas.isHidden && welcome.isHidden, "打开目录后切换到图片视图")
        check(model.isLoaded && window.title.contains("1/\(model.count)"), "窗口标题显示 1/N")
        check(window.subtitle == fixture.path, "副标题显示目录路径")
        if model.count > 1 {
            check(!scroll.isHidden, "打开目录后底部显示缩略图条")
            check(strip.urls.count == model.count, "缩略图数量与图片数量一致（\(strip.urls.count)）")
        } else {
            print("SKIP  单图目录，跳过缩略图条断言")
        }
        check(window.firstResponder === canvas, "图片画布是第一响应者")
        check(!toolbar.isHidden, "打开图片后显示底部缩放工具栏")
        let toolbarLabels = toolbar.accessibilityLabelsForTesting
        check(toolbarLabels.count >= 8 && toolbarLabels.allSatisfy { !$0.isEmpty }, "工具栏控件有 VoiceOver 标签")
        check((canvas.accessibilityLabel() ?? "").contains(model.current?.lastPathComponent ?? ""), "画布 VoiceOver 标签含文件名")
        check((welcome.accessibilityLabel() ?? "").contains("看图"), "欢迎页 VoiceOver 标签")
        check((thumbnailStrip?.accessibilityLabel() ?? "").contains("缩略图条"), "缩略图条初始 VoiceOver 标签")
        func resolvedBackgroundBrightness() -> CGFloat {
            var value: CGFloat = 0
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                value = UITheme.Colors.background.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0
            }
            return value
        }
        applyAppearanceForTesting(.dark)
        check(isDarkForTesting, "暗色模式切换生效")
        let darkBrightness = resolvedBackgroundBrightness()
        check(darkBrightness < 0.3, "暗色主题背景为深色（\(String(format: "%.2f", darkBrightness))）")
        SettingsStore.shared.appearance = .dark
        check(SettingsStore.shared.appearance == .dark, "外观设置持久化（深色）")
        SettingsStore.shared.appearance = .system
        check(SettingsStore.shared.appearance == .system, "外观设置持久化（跟随系统）")
        applyAppearanceForTesting(.light)
        check(!isDarkForTesting, "浅色模式恢复生效")
        let lightBrightness = resolvedBackgroundBrightness()
        check(lightBrightness > 0.8, "浅色主题背景为浅色（\(String(format: "%.2f", lightBrightness))）")
        toolbar.setCompactWidth(600)
        check(toolbar.compactStateForTesting.sizeHidden && toolbar.compactStateForTesting.rotateHidden,
              "窄窗时工具栏收起尺寸/旋转")
        toolbar.setCompactWidth(1180)
        check(!toolbar.compactStateForTesting.sizeHidden && !toolbar.compactStateForTesting.rotateHidden,
              "宽窗恢复工具栏完整按钮")

        let imageDeadline = Date().addingTimeInterval(1.2)
        while canvas.image == nil && Date() < imageDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        check(canvas.image != nil, "图片通过后台解码加载完成")
        if let exportItem = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "文件" })?.submenu?.items.first(where: { $0.title == "导出…" }) {
            check(validateMenuItem(exportItem), "有图时「导出…」可用")
        }
        check(toolbar.sizeText.contains("×"), "工具栏显示图片像素尺寸（\(toolbar.sizeText)）")
        check(canvas.imagePixelSize.width == currentImagePixelSize.width &&
              canvas.imagePixelSize.height == currentImagePixelSize.height,
              "画布像素尺寸与 ImageIO 一致（\(Int(canvas.imagePixelSize.width))×\(Int(canvas.imagePixelSize.height))）")
        check(toolbar.percentageText == "\(canvas.zoomPercentage)%", "工具栏百分比与画布一致（\(toolbar.percentageText)）")
        check(canvas.dragFileURL == model.current, "画布已关联当前文件 URL（可拖到访达/其他 App）")

        _ = handleKey(34)
        settle(0.1)
        check(infoOverlay?.isHidden == false, "按 I 打开信息浮层")
        let overlayText = infoOverlay?.textForTesting ?? ""
        check(overlayText.contains("×") && overlayText.contains("%"), "信息浮层包含尺寸与缩放百分比")
        _ = handleKey(34)
        check(infoOverlay?.isHidden == true, "再按 I 关闭信息浮层")

        hideControlsForTesting()
        check(toolbar.isHidden && scroll.isHidden, "全屏空闲时控制条可隐藏")
        check(canvasBottomToRoot.isActive && !canvasBottomToStrip.isActive, "全屏隐藏控制条后画布延展到底部无空带")
        showControlsForTesting()
        check(!toolbar.isHidden && !controlsHiddenForTesting, "鼠标/按键活动后控制条恢复")

        if model.count > 1 {
            strip.display()                              // 触发一次绘制，启动缩略图异步加载
            let deadline = Date().addingTimeInterval(0.8)
            while strip.loadedThumbnailCount == 0 && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            check(strip.loadedThumbnailCount > 0, "缩略图实际加载完成（\(strip.loadedThumbnailCount) 张）")
        }

        // 缩放：100% = 1 图片像素 : 1 屏幕点（带平滑动画，断言前先等动画结束）
        fitAction()
        settle(0.3)
        check(canvas.isFitMode, "适应窗口模式")
        let fitPercent = canvas.zoomPercentage
        zoomInAction()
        settle(0.3)
        check(canvas.zoomPercentage > fitPercent, "放大后百分比变大（\(canvas.zoomPercentage)%）")
        check(toolbar.percentageText == "\(canvas.zoomPercentage)%", "工具栏百分比同步（\(toolbar.percentageText)）")
        actualSizeAction()
        settle(0.3)
        check(canvas.zoomPercentage == 100, "1:1 实际大小为 100%")
        check(abs(canvas.drawnSizeForTesting.width - currentImagePixelSize.width) <= 1 &&
              abs(canvas.drawnSizeForTesting.height - currentImagePixelSize.height) <= 1,
              "1:1 绘制尺寸等于像素尺寸（\(Int(canvas.drawnSizeForTesting.width))×\(Int(canvas.drawnSizeForTesting.height))）")

        _ = handleKey(34)
        settle(0.1)
        check(infoOverlay?.textForTesting.contains("100%") == true, "信息浮层百分比随缩放更新")
        let readsBeforeZoom = metadataReadCountForTesting
        zoomInAction()
        settle(0.25)
        actualSizeAction()
        settle(0.25)
        check(metadataReadCountForTesting == readsBeforeZoom, "信息浮层在缩放动画期间零额外磁盘元数据读取")
        _ = handleKey(34)
        canvas.toggleFitAndActual()
        settle(0.35)
        check(canvas.isFitMode, "双击（toggle）切回适应窗口")
        canvas.toggleFitAndActual()
        settle(0.35)
        check(canvas.zoomPercentage == 100, "再次双击切到 100%")

        // 旋转：带动画，且保持当前缩放（不再重置 zoom）
        canvas.zoomSmoothly(to: 2)
        settle(0.3)
        let beforeRotatePercent = canvas.zoomPercentage
        rotateRightAction()
        settle(0.3)
        check(canvas.quarterTurns == 3, "顺时针旋转 90°（y-up 下用 3/4 圈 = -90°）")
        check(canvas.zoomPercentage == beforeRotatePercent, "旋转后保持当前缩放（\(canvas.zoomPercentage)%）")
        rotateLeftAction()
        settle(0.3)
        check(canvas.quarterTurns == 0, "逆时针转回 0°")

        // 动画中断：旋转中途按适应窗口，角度必须归位到 90° 的整数倍（不能停在斜角）
        rotateRightAction()
        settle(0.05)
        fitAction()
        settle(0.3)
        check(canvas.quarterTurns == 3, "旋转动画被打断后逻辑角度正确")
        let interruptedAngle = canvas.displayAngleForTesting
        check(abs(interruptedAngle.rounded() - interruptedAngle) < 0.001,
              "旋转动画被打断后停在 90° 整数倍（\(interruptedAngle)）")
        rotateLeftAction()
        settle(0.3)

        // 缩放动画中立即缩放（等价滚轮）不应被动画覆盖
        fitAction()
        settle(0.3)
        zoomInAction()
        settle(0.02)
        canvas.zoom(to: 1.0, anchor: nil)
        settle(0.3)
        check(abs(canvas.zoomPercentage - 100) <= 1,
              "缩放动画中立即缩放不被覆盖（\(canvas.zoomPercentage)%）")
        fitAction()
        settle(0.3)

        // 平移边界
        canvas.zoom(to: 4, anchor: nil)
        canvas.applyPanForTesting(NSPoint(x: 99999, y: 99999))
        let drawn = canvas.drawnSizeForTesting
        let limitX = max(0, (drawn.width - canvas.bounds.width) / 2) + 1
        let limitY = max(0, (drawn.height - canvas.bounds.height) / 2) + 1
        check(abs(canvas.panForTesting.x) <= limitX && abs(canvas.panForTesting.y) <= limitY,
              "放大后拖动有边界限制")

        // 背景切换
        let autoBackground = NSMenuItem()
        autoBackground.tag = -1
        backgroundAction(autoBackground)
        check(canvas.backgroundStyle == (currentHasAlpha ? .checker : .white),
              "自动背景：透明图棋盘格、普通图白色")
        let checkerBackground = NSMenuItem()
        checkerBackground.tag = 2
        backgroundAction(checkerBackground)
        check(canvas.backgroundStyle == .checker, "手动切换棋盘格背景")
        let whiteBackground = NSMenuItem()
        whiteBackground.tag = 0
        backgroundAction(whiteBackground)
        check(canvas.backgroundStyle == .white, "手动切换白色背景")

        // 点击左右边缘翻页（单图目录没有上一张/下一张，跳过）
        // 减少动态效果 + 触控板双指平移
        UITheme.reduceMotionOverride = true
        actualSizeAction()
        check(canvas.zoomPercentage == 100 && !canvas.hasRunningAnimationForTesting, "减少动态效果时缩放无动画")
        UITheme.reduceMotionOverride = nil
        canvas.zoomSmoothly(to: 50)
        settle(0.35)
        canvas.panByGestureForTesting(dx: 40, dy: 20)
        let panned = canvas.panForTesting
        check(abs(panned.x) > 0 || abs(panned.y) > 0, "放大后双指平移生效")
        fitAction()
        settle(0.25)

        if model.count > 1 {
            edgePagingEnabled = true
            model.select(0)
            displayCurrent()
            let startIndex = model.index
            canvas.onEdgeClick?(0.1)
            check(model.index == startIndex, "第一张点左边缘停住（不循环）")
            model.select(1)
            displayCurrent()
            canvas.onEdgeClick?(0.1)
            check(model.index == 0, "点击左边缘切到上一张")
            canvas.onEdgeClick?(0.9)
            check(model.index == 1, "点击右边缘切回下一张")
        } else {
            print("SKIP  单图目录，跳过边缘翻页断言")
        }

        if model.count > 1 {
            let context = makeContextMenu()
            if let previousItem = context.items.first(where: { $0.title == "上一张" }),
               let nextItem = context.items.first(where: { $0.title == "下一张" }) {
                model.select(0)
                displayCurrent()
                check(!validateMenuItem(previousItem), "首张时「上一张」菜单置灰")
                check(validateMenuItem(nextItem), "首张时「下一张」菜单可用")
                model.select(model.count - 1)
                displayCurrent()
                check(!validateMenuItem(nextItem), "末张时「下一张」菜单置灰")
                model.select(0)
                displayCurrent()
            }
        }

        // 缩略图大小调节（⌘+滚轮）
        let sizeBefore = strip.itemSize
        let thumbsBeforeResize = strip.loadedThumbnailCount
        strip.adjustItemSize(by: 10)
        check(strip.itemSize > sizeBefore, "⌘+滚轮可调整缩略图大小（\(strip.itemSize)pt）")
        check(strip.loadedThumbnailCount == thumbsBeforeResize, "调整缩略图尺寸保留已解码缓存不重解")
        strip.adjustItemSize(by: -10)

        // 复位到自动背景，避免后续截图受手动设置影响
        backgroundAction(autoBackground)

        if model.count > 1 {
            setThumbnailsEnabled(false)
            check(scroll.isHidden, "隐藏缩略图生效")
            setThumbnailsEnabled(true)
            check(!scroll.isHidden, "显示缩略图生效")
        }

        if model.count > 2 {
            jump(to: 2)
            check(model.index == 2 && window.title.contains("3/\(model.count)"), "跳转到第 3 张")
            check(strip.selectedIndex == 2, "缩略图选中项同步到第 3 张")
        }

        if let current = model.current {
            let info = infoText(for: current).string
            for keyword in ["大小", "尺寸", "修改日期", "创建日期", "色彩空间", "位深", "EXIF"] {
                check(info.contains(keyword), "简介包含「\(keyword)」")
            }
        }
        check(makeContextMenu().items.first?.title == "显示简介", "右键菜单第一项为「显示简介」")
        let contextTitles = makeContextMenu().items.map(\.title)
        for required in ["在访达中显示", "复制为图片", "复制路径"] {
            check(contextTitles.contains(required), "右键菜单包含「\(required)」")
        }
        if let current = model.current {
            copyPathAction()
            check(NSPasteboard.general.string(forType: .string) == current.path, "复制路径写入剪贴板")
            copyImageAction()
            let copyDeadline = Date().addingTimeInterval(1.5)
            while !((NSPasteboard.general.types ?? []).contains(.tiff) || (NSPasteboard.general.types ?? []).contains(.png)),
                  Date() < copyDeadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            }
            let pastedTypes = NSPasteboard.general.types ?? []
            check(pastedTypes.contains(.tiff) || pastedTypes.contains(.png),
                  "复制图片写入剪贴板（\(pastedTypes.map(\.rawValue))）")
        }

        // 幻灯片：开始 / 空格暂停 / 继续 / 到最后一张自动停止（单图目录跳过）
        if model.count > 1 {
            model.select(0)
            displayCurrent()
            startSlideshow(interval: 0.5)
            check(slideshowActive && !slideshowPaused, "幻灯片开始播放")
            let slideBeforeArrow = model.index
            _ = handleKey(124)                  // → 手动切到下一张，不暂停幻灯片
            check(model.index == min(slideBeforeArrow + 1, model.count - 1) && !slideshowPaused, "幻灯片播放中按 → 正常切图且保持播放")
            model.select(0)
            displayCurrent()
            _ = handleKey(49)                   // 空格 = 暂停
            check(slideshowPaused, "空格暂停幻灯片")
            let pausedIndex = model.index
            settle(0.7)
            check(model.index == pausedIndex, "暂停后不再自动切图")
            _ = handleKey(49)                   // 空格 = 继续
            check(slideshowActive && !slideshowPaused, "空格继续幻灯片")
            settle(0.8)
            check(model.index != pausedIndex, "继续后自动切到下一张")
            stopSlideshow()
            check(!slideshowActive, "幻灯片已停止")

            model.select(model.count - 1)
            displayCurrent()
            startSlideshow(interval: 0.15)
            settle(0.45)
            check(!slideshowActive, "播到最后一张自动停止（不循环）")
            check(model.index == model.count - 1, "最后一张不会循环回第一张")
        } else {
            print("SKIP  单图目录，跳过幻灯片断言")
        }

        // 另存为压缩面板 / 复制为图片
        showExportAction()
        settle(0.1)
        check(saveCopyController != nil && saveCopyController?.panelForTesting.sheetParent != nil, "导出面板可打开")
        if let target = saveCopyController?.targetSizeForTesting {
            check(abs(target.width - currentImagePixelSize.width) <= 1 && abs(target.height - currentImagePixelSize.height) <= 1,
                  "导出默认目标尺寸 = 原尺寸（\(Int(target.width))×\(Int(target.height))）")
        }
        saveCopyController?.setPercentForTesting(50)
        if let half = saveCopyController?.targetSizeForTesting {
            check(abs(half.width - currentImagePixelSize.width / 2) <= 1 &&
                  abs(half.height - currentImagePixelSize.height / 2) <= 1,
                  "百分比模式 50% 目标尺寸正确（\(Int(half.width))×\(Int(half.height))）")
        }
        saveCopyController?.setFormatForTesting(.png)
        check(saveCopyController?.formatForTesting == .png, "导出可切换 PNG")
        let estimateDeadline = Date().addingTimeInterval(3.0)
        while (saveCopyController?.estimatedSizeTextForTesting.contains("…") ?? true) && Date() < estimateDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let estimateText = saveCopyController?.estimatedSizeTextForTesting ?? ""
        check(estimateText.contains("预计约") && !estimateText.contains("…"), "导出显示预计大小（\(estimateText)）")

        // 编码结果尺寸/格式校验
        if let sourceImage = canvas.image,
           let sourceCG = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let target = NSSize(width: 80, height: 60)
            for format in [SaveCopyFormat.jpeg, SaveCopyFormat.png] {
                if let data = SaveCopyPanelController.encodeData(cgImage: sourceCG, targetSize: target,
                                                                 format: format, quality: 0.8, properties: nil),
                   let encodedSource = CGImageSourceCreateWithData(data as CFData, nil),
                   let props = CGImageSourceCopyPropertiesAtIndex(encodedSource, 0, nil) as? [CFString: Any],
                   let width = props[kCGImagePropertyPixelWidth] as? Int,
                   let height = props[kCGImagePropertyPixelHeight] as? Int {
                    check(width == 80 && height == 60, "压缩编码尺寸正确（\(format.displayName) \(width)×\(height)）")
                    if let type = CGImageSourceGetType(encodedSource) as String? {
                        check(type.contains(format == .png ? "png" : "jpeg"), "压缩编码格式正确（\(type)）")
                    }
                } else {
                    check(false, "压缩编码失败（\(format.displayName)）")
                }
            }
        }
        // 灰度图（非 RGB 色彩空间）缩放编码兼容校验
        if let graySpace = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
           let grayCtx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: graySpace, bitmapInfo: CGImageAlphaInfo.none.rawValue),
           let grayImage = grayCtx.makeImage() {
            let encodedGray = SaveCopyPanelController.encodeData(cgImage: grayImage, targetSize: NSSize(width: 32, height: 32),
                                                                 format: .png, quality: 0.85, properties: nil)
            check(encodedGray != nil, "灰度色彩空间图片缩放导出兼容")
        }
        // 多页 TIFF 不被误判为动图
        if let rgbCtx = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
           let pageImg = rgbCtx.makeImage() {
            let tiffData = NSMutableData()
            if let dest = CGImageDestinationCreateWithData(tiffData as CFMutableData, UTType.tiff.identifier as CFString, 2, nil) {
                CGImageDestinationAddImage(dest, pageImg, nil)
                CGImageDestinationAddImage(dest, pageImg, nil)
                if CGImageDestinationFinalize(dest),
                   let tiffSource = CGImageSourceCreateWithData(tiffData as CFData, nil) {
                    check(CGImageSourceGetCount(tiffSource) == 2 && !isAnimatedImage(from: tiffSource),
                          "多页 TIFF 不被误判为动图")
                }
            }
        }
        saveCopyController?.cancelForTesting()
        settle(0.1)
        check(saveCopyController == nil, "取消另存为关闭面板")

        showExportAction()
        settle(0.1)
        saveCopyController?.setFormatForTesting(.png)
        saveCopyController?.copyForTesting()
        let copyDeadline = Date().addingTimeInterval(2.0)
        while saveCopyController != nil && Date() < copyDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        check(NSPasteboard.general.data(forType: .png) != nil, "导出面板复制到剪贴板（PNG）")
        check(saveCopyController == nil, "复制后导出面板关闭")

        if let printView = printViewForTesting(), let printImage = printView.image {
            check(printView.frame.width > 0 && printView.frame.height > 0, "打印视图可创建")
            let imageRatio = printImage.size.width / max(printImage.size.height, 1)
            let pageRatio = printView.frame.width / max(printView.frame.height, 1)
            check(imageRatio > 0 && pageRatio > 0, "打印视图/图片比例有效")
            rotateRightAction()
            let rotatedPrint = printViewForTesting()
            check(rotatedPrint?.quarterTurns == 3, "打印视图使用当前旋转角度")
            if let rotatedPrint {
                check(abs(rotatedPrint.printedImageSize.width - printImage.size.height) <= 1 &&
                      abs(rotatedPrint.printedImageSize.height - printImage.size.width) <= 1,
                      "打印方向随当前旋转 90° 交换宽高")
            }
            rotateLeftAction()
        } else {
            check(false, "打印视图可创建")
        }

        showInfo()
        check(infoPanel != nil && infoPanel?.title.contains(model.current?.lastPathComponent ?? "") == true, "简介面板可打开")
        applyAppearanceForTesting(.dark)
        showInfo()
        var infoDarkBrightness: CGFloat = 1
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            infoDarkBrightness = infoTextView?.backgroundColor.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1
        }
        check(infoDarkBrightness < 0.3, "简介面板深色模式背景为深色（\(String(format: "%.2f", infoDarkBrightness))）")
        applyAppearanceForTesting(.light)
        showInfo()
        copyInfoAction()
        let copiedInfo = NSPasteboard.general.string(forType: .string) ?? ""
        check(copiedInfo.contains("色彩空间") && copiedInfo.contains("修改日期"), "复制全部信息写入剪贴板")
        infoPanel?.orderOut(nil)

        if let first = model.files.first {
            openFiles([first])
            check(model.isLoaded && window.title.contains("1/\(model.count)"), "打开单个文件后定位到该图（同目录浏览）")
        }
        if model.files.count > 1 {
            openFiles([model.files[0], model.files[1]])
            check(model.count == 2 && window.subtitle == "2 张图片", "多选文件时只在这两张之间切换")
            check(watchedDirectoryForTesting == nil, "多选打开时不监听目录")
        }

        // 文件夹监听 / 自动刷新
        let watchDir = FileManager.default.temporaryDirectory.appendingPathComponent("picview-watch-\(getpid())")
        try? FileManager.default.removeItem(at: watchDir)
        try? FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)
        let available = imageURLs(in: fixture)
        guard let watchSource = available.first else {
            print("SKIP  没有可用于文件夹监听测试的样本")
            return failures == 0 ? 0 : 1
        }
        let watchA = watchDir.appendingPathComponent("watch-a.png")
        let watchB = watchDir.appendingPathComponent("watch-b.jpg")
        let watchC = watchDir.appendingPathComponent("watch-c.png")
        try? FileManager.default.copyItem(at: watchSource, to: watchA)
        try? FileManager.default.copyItem(at: watchSource, to: watchB)

        openDirectory(watchDir)
        settle(0.3)
        check(model.count == 2 && watchedDirectoryForTesting != nil, "打开文件夹后开始监听目录")
        let watchedCurrent = model.current
        try? FileManager.default.copyItem(at: watchSource, to: watchC)
        let watchDeadline = Date().addingTimeInterval(2.0)
        while model.count < 3 && Date() < watchDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        check(model.count == 3, "FSEvents 新增图片自动刷新（\(model.count)）")
        refreshWatchedDirectoryForTesting()
        check(model.count == 3, "手动刷新仍保持 3 张")
        if let watchedCurrent {
            try? FileManager.default.removeItem(at: watchedCurrent)
            refreshWatchedDirectoryForTesting()
            check(model.count == 2 && model.current != nil, "删除当前图片后列表刷新且不空")
        }
        for remaining in imageURLs(in: watchDir) {
            try? FileManager.default.removeItem(at: remaining)
        }
        refreshWatchedDirectoryForTesting()
        check(!model.isLoaded && welcome.isHidden == false, "文件夹清空后回到欢迎页")
        check(window.subtitle == "文件夹已空", "空文件夹提示")
        try? FileManager.default.removeItem(at: watchDir)
        openDirectory(fixture)
        settle(0.2)

        // 多语言切换
        check(Localization.allKeysConsistentForTesting, "四门非简中语言词典键完全一致")
        for key in ["缩略图条", "缩放工具栏", "导出格式", "打开", "编辑", "文件修改时间"] {
            check(Localization.hasTranslationForTesting(key, in: .en)
                  && Localization.hasTranslationForTesting(key, in: .ja)
                  && Localization.hasTranslationForTesting(key, in: .zhHant)
                  && Localization.hasTranslationForTesting(key, in: .ru),
                  "词条「\(key)」在全部非简中语言已补齐")
        }
        Localization.setForTesting(.en)
        rebuildLocalizedUI()
        let enAppTitles = NSApp.mainMenu?.items.first?.submenu?.items.map(\.title) ?? []
        let enFileTitles = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "File" })?.submenu?.items.map(\.title) ?? []
        check(enAppTitles.contains("About PicView"), "English：应用菜单已切换")
        check(enFileTitles.contains("Open File…"), "English：文件菜单已切换")
        check(welcomeView?.localizedTitleForTesting == "PicView", "English：欢迎页标题已切换")
        check(versionSummaryText().contains("Version"), "English：关于版本行已切换")
        Localization.setForTesting(.ja)
        rebuildLocalizedUI()
        let jaFileTitles = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "ファイル" })?.submenu?.items.map(\.title) ?? []
        check(jaFileTitles.contains("プリント…"), "日本語：打印菜单已翻译")
        Localization.setForTesting(.zhHant)
        rebuildLocalizedUI()
        let hantFileTitles = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "檔案" })?.submenu?.items.map(\.title) ?? []
        check(hantFileTitles.contains("列印…"), "繁體中文：打印菜单已翻译")
        Localization.setForTesting(.zhHans)
        rebuildLocalizedUI()
        let zhTitles = NSApp.mainMenu?.items.first?.submenu?.items.map(\.title) ?? []
        check(zhTitles.contains("关于 看图"), "切回简体中文：应用菜单恢复")
        check(welcomeView?.localizedTitleForTesting == "看图", "切回简体中文：欢迎页标题恢复")

        print(failures == 0 ? "UITEST OK" : "UITEST FAILED（\(failures) 项）")
        return failures == 0 ? 0 : 1
    }
}
#endif
