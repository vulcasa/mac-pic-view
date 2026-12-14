import AppKit

extension ViewerController {
    // MARK: 键盘

    func handleKey(_ code: UInt16) -> Bool {
        // 幻灯片播放中：空格专门负责暂停/继续，方向键仍可手动切图
        if slideshowActive, code == 49 {
            toggleSlideshowAction()
            return true
        }
        switch keyAction(forKeyCode: code) {
        case .next:
            guard model.isLoaded else { return false }
            model.next()
            displayCurrent()
            if slideshowActive && !slideshowPaused { scheduleSlideshow() }
            return true
        case .previous:
            guard model.isLoaded else { return false }
            model.previous()
            displayCurrent()
            if slideshowActive && !slideshowPaused { scheduleSlideshow() }
            return true
        case .fullscreen:
            window?.toggleFullScreen(nil)
            return true
        case .quit:
            if let window, window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)     // 全屏时 Esc 先退全屏
            } else if slideshowActive {
                stopSlideshow()                  // 播放中 Esc 先停止幻灯片
            } else {
                NSApp.terminate(nil)
            }
            return true
        case .zoomIn:
            canvas?.zoomSmoothly(by: 1.25)
            return true
        case .zoomOut:
            canvas?.zoomSmoothly(by: 1 / 1.25)
            return true
        case .fitToWindow:
            canvas?.fitSmoothly()
            return true
        case .actualSize:
            canvas?.actualSizeSmoothly()
            return true
        case .rotateLeft:
            canvas?.rotate(clockwise: false)
            return true
        case .rotateRight:
            canvas?.rotate(clockwise: true)
            return true
        case .toggleThumbnails:
            setThumbnailsEnabled(!thumbnailsEnabled)
            return true
        case .showInfo:
            showInfo()
            return true
        case .toggleInfoOverlay:
            toggleInfoOverlay()
            return true
        case .ignored:
            return false
        }
    }

    // MARK: 菜单校验

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(previousAction):
            return model.isLoaded && model.index > 0
        case #selector(nextAction):
            return model.isLoaded && model.index < model.count - 1
        case #selector(showExportAction), #selector(printAction), #selector(showInfoAction),
             #selector(toggleInfoOverlayAction), #selector(zoomInAction), #selector(zoomOutAction),
             #selector(fitAction), #selector(actualSizeAction), #selector(zoomPresetAction(_:)),
             #selector(rotateLeftAction), #selector(rotateRightAction), #selector(toggleThumbnailsAction),
             #selector(toggleSlideshowAction), #selector(backgroundAction(_:)), #selector(revealInFinderAction),
             #selector(copyImageAction), #selector(copyPathAction):
            return model.isLoaded
        default:
            return true
        }
    }

    // MARK: 右键菜单

    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        let items: [(String, Selector)] = [
            (L("显示简介"), #selector(showInfoAction)),
        ]
        for (title, action) in items {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for (title, action) in [(L("上一张"), #selector(previousAction)), (L("下一张"), #selector(nextAction))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for (title, action) in [(L("适应窗口"), #selector(fitAction)), (L("顺时针旋转 90°"), #selector(rotateRightAction))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        let thumbItem = NSMenuItem(title: thumbnailsEnabled ? L("隐藏缩略图") : L("显示缩略图"),
                                   action: #selector(toggleThumbnailsAction), keyEquivalent: "")
        thumbItem.target = self
        menu.addItem(thumbItem)
        menu.addItem(.separator())
        for (title, action) in [
            (L("在访达中显示"), #selector(revealInFinderAction)),
            (L("复制为图片"), #selector(copyImageAction)),
            (L("复制路径"), #selector(copyPathAction)),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    // MARK: 菜单

    func buildMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let aboutItem = NSMenuItem(title: L("关于 看图"), action: #selector(showAboutAction), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)

        let settingsItem = NSMenuItem(title: L("设置") + "…", action: #selector(showSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        let languageItem = NSMenuItem(title: L("语言"), action: nil, keyEquivalent: "")
        let languageMenu = NSMenu(title: L("语言"))
        for language in AppLanguage.allCases {
            let item = NSMenuItem(title: language == .system ? L("跟随系统") : language.displayName,
                                  action: #selector(languageMenuAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = language.rawValue
            item.state = Localization.selected == language ? .on : .off
            languageMenu.addItem(item)
        }
        languageItem.submenu = languageMenu
        appMenu.addItem(languageItem)

        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("隐藏 看图"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("退出 看图"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: L("文件"))
        let openFileItem = NSMenuItem(title: L("打开文件…"), action: #selector(openFileAction), keyEquivalent: "o")
        openFileItem.target = self
        let openDirectoryItem = NSMenuItem(title: L("打开目录…"), action: #selector(openDirectoryAction), keyEquivalent: "o")
        openDirectoryItem.keyEquivalentModifierMask = [.command, .shift]
        openDirectoryItem.target = self
        let closeItem = NSMenuItem(title: L("关闭"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(openFileItem)
        fileMenu.addItem(openDirectoryItem)
        fileMenu.addItem(.separator())

        let exportItem = NSMenuItem(title: L("导出…"), action: #selector(showExportAction), keyEquivalent: "e")
        exportItem.keyEquivalentModifierMask = [.command, .shift]
        exportItem.target = self
        fileMenu.addItem(exportItem)
        let printItem = NSMenuItem(title: L("打印…"), action: #selector(printAction), keyEquivalent: "p")
        printItem.target = self
        fileMenu.addItem(printItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(closeItem)
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: L("编辑"))
        editMenu.addItem(withTitle: L("撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: L("重做"), action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L("剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("拷贝"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: L("显示"))

        func add(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target ?? self
            viewMenu.addItem(item)
        }

        add(L("显示简介"), #selector(showInfoAction), "i")
        let infoOverlayItem = NSMenuItem(title: L("信息浮层 (I)"), action: #selector(toggleInfoOverlayAction), keyEquivalent: "")
        infoOverlayItem.target = self
        viewMenu.addItem(infoOverlayItem)
        infoOverlayMenuItem = infoOverlayItem
        viewMenu.addItem(.separator())
        add(L("放大"), #selector(zoomInAction), "+")
        add(L("缩小"), #selector(zoomOutAction), "-")
        add(L("适应窗口"), #selector(fitAction), "0")
        add(L("实际大小 (100%)"), #selector(actualSizeAction), "1")
        viewMenu.addItem(.separator())
        add(L("向左旋转 90°"), #selector(rotateLeftAction), "r", [.command, .shift])
        add(L("向右旋转 90°"), #selector(rotateRightAction), "r")
        viewMenu.addItem(.separator())
        let backgroundItem = NSMenuItem(title: L("背景"), action: nil, keyEquivalent: "")
        let backgroundMenu = NSMenu(title: "背景")
        let backgroundEntries: [(String, Int)] = [
             (L("自动（透明图用棋盘格）"), -1), (L("白色"), 0), (L("黑色"), 1), (L("棋盘格"), 2),
        ]
        backgroundMenuItems = backgroundEntries.map { title, tag in
            let item = NSMenuItem(title: title, action: #selector(backgroundAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            backgroundMenu.addItem(item)
            return item
        }
        backgroundItem.submenu = backgroundMenu
        viewMenu.addItem(backgroundItem)

        let thumbItem = NSMenuItem(title: L("缩略图"), action: #selector(toggleThumbnailsAction), keyEquivalent: "t")
        thumbItem.target = self
        viewMenu.addItem(thumbItem)
        thumbnailMenuItem = thumbItem

        let edgeItem = NSMenuItem(title: L("点击图片左右边缘翻页"), action: #selector(toggleEdgePagingAction), keyEquivalent: "")
        edgeItem.target = self
        edgeItem.state = edgePagingEnabled ? .on : .off
        viewMenu.addItem(edgeItem)
        edgePagingMenuItem = edgeItem

        let autoHideItem = NSMenuItem(title: L("全屏时自动隐藏控制条"), action: #selector(toggleAutoHideAction), keyEquivalent: "")
        autoHideItem.target = self
        autoHideItem.state = autoHideControls ? .on : .off
        viewMenu.addItem(autoHideItem)
        autoHideMenuItem = autoHideItem
        viewMenu.addItem(.separator())

        let slideshowItem = NSMenuItem(title: L("幻灯片播放 / 暂停"), action: #selector(toggleSlideshowAction), keyEquivalent: "p")
        slideshowItem.keyEquivalentModifierMask = [.command, .shift]
        slideshowItem.target = self
        viewMenu.addItem(slideshowItem)
        slideshowMenuItem = slideshowItem

        let intervalItem = NSMenuItem(title: L("幻灯片间隔"), action: nil, keyEquivalent: "")
        let intervalMenu = NSMenu(title: L("幻灯片间隔"))
        slideshowIntervalItems = slideshowIntervalOptions.map { seconds in
            let item = NSMenuItem(title: "\(Int(seconds)) \(L("秒"))", action: #selector(slideshowIntervalAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(seconds)
            item.state = abs(seconds - slideshowInterval) < 0.01 ? .on : .off
            intervalMenu.addItem(item)
            return item
        }
        intervalItem.submenu = intervalMenu
        viewMenu.addItem(intervalItem)

        add(L("全屏"), #selector(toggleFullscreenAction), "f", [.command, .control])
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // 自定义快捷键在菜单标题后显示（⌘ 菜单快捷键保持原样）
        let shortcutSelectors: [Selector: ShortcutAction] = [
            #selector(zoomInAction): .zoomIn, #selector(zoomOutAction): .zoomOut,
            #selector(fitAction): .fit, #selector(actualSizeAction): .actual,
            #selector(rotateLeftAction): .rotateLeft, #selector(rotateRightAction): .rotateRight,
            #selector(toggleThumbnailsAction): .thumbnails, #selector(toggleInfoOverlayAction): .infoOverlay,
        ]
        if let viewMenu = mainMenu.items.first(where: { $0.submenu?.title == L("显示") })?.submenu {
            for item in viewMenu.items {
                guard let action = item.action, let shortcutAction = shortcutSelectors[action],
                      ShortcutStore.shared.hasOverride(for: shortcutAction) else { continue }
                if !item.title.contains("  ") {
                    item.title += "  \(ShortcutStore.keyName(ShortcutStore.shared.keyCode(for: shortcutAction)))"
                }
            }
        }

        NSApp.mainMenu = mainMenu
    }

    // MARK: 菜单 / 右键动作

    @objc func openFileAction() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.prompt = L("打开")
        panel.message = L("选择一张或多张图片")
        panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        let response = panel.runModal()
        clearOpenPanelHistory()
        guard response == .OK else { return }
        openFiles(panel.urls)
    }

    @objc func openDirectoryAction() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("打开")
        panel.message = L("选择一个图片文件夹（自动包含所有子目录）")
        panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        let response = panel.runModal()
        clearOpenPanelHistory()
        guard response == .OK, let url = panel.url else { return }
        openDirectory(url)
    }

    @objc func previousAction() {
        guard model.isLoaded else { return }
        model.previous()
        displayCurrent()
    }

    @objc func nextAction() {
        guard model.isLoaded else { return }
        model.next()
        displayCurrent()
    }

    @objc func zoomInAction() { canvas?.zoomSmoothly(by: 1.25) }
    @objc func zoomOutAction() { canvas?.zoomSmoothly(by: 1 / 1.25) }
    @objc func fitAction() { canvas?.fitSmoothly() }
    @objc func actualSizeAction() { canvas?.actualSizeSmoothly() }

    /// 点击百分比按钮弹出的缩放预设菜单
    func showZoomMenu(relativeTo button: NSButton) {
        let entries: [(String, CGFloat?)] = [
            (L("适应窗口"), nil), ("50%", 0.5),
            (Localization.isChinese ? "100%（\(L("原比例"))）" : "100% (\(L("原比例")))", 1),
            ("200%", 2), ("400%", 4),
        ]
        let menu = NSMenu()
        for (index, entry) in entries.enumerated() {
            let item = NSMenuItem(title: entry.0, action: #selector(zoomPresetAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button)
    }

    @objc func zoomPresetAction(_ sender: NSMenuItem) {
        switch sender.tag {
        case 0: canvas?.fitSmoothly()
        case 1: canvas?.zoomSmoothly(to: 0.5)
        case 2: canvas?.actualSizeSmoothly()
        case 3: canvas?.zoomSmoothly(to: 2)
        default: canvas?.zoomSmoothly(to: 4)
        }
    }

    @objc func backgroundAction(_ sender: NSMenuItem) {
        switch sender.tag {
        case -1: backgroundPreference = nil
        case 0: backgroundPreference = .white
        case 1: backgroundPreference = .black
        case 2: backgroundPreference = .checker
        default: break
        }
        SettingsStore.shared.backgroundStyle = backgroundPreference
        applyBackgroundPreference()
    }

    @objc func toggleEdgePagingAction() {
        edgePagingEnabled.toggle()
        edgePagingMenuItem?.state = edgePagingEnabled ? .on : .off
    }
    @objc func rotateLeftAction() { canvas?.rotate(clockwise: false) }
    @objc func rotateRightAction() { canvas?.rotate(clockwise: true) }
    @objc func toggleThumbnailsAction() { setThumbnailsEnabled(!thumbnailsEnabled) }
    @objc func showInfoAction() { showInfo() }
    @objc func toggleFullscreenAction() { window?.toggleFullScreen(nil) }

    @objc func revealInFinderAction() {
        guard let url = model.current else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func copyImageAction() {
        guard let url = model.current else { return }
        if let ready = cache.object(forKey: url as NSURL) ?? (!currentIsPreview ? canvas?.image : nil) {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.writeObjects([ready])
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let image = loadOrientedImage(at: url) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.model.current == url else { return }
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.writeObjects([image])
            }
        }
    }

    @objc func copyPathAction() {
        guard let url = model.current else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
    }

    // MARK: 另存为 / 复制为图片

    // MARK: 打印（只调系统打印面板）

    @objc func printAction() {
        guard let window, let (printView, printInfo) = makePrintView() else { return }
        let operation = NSPrintOperation(view: printView, printInfo: printInfo)
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    func makePrintView() -> (NSView, NSPrintInfo)? {
        guard let url = model.current,
              let image = cache.object(forKey: url as NSURL) ?? loadOrientedImage(at: url) else {
            return nil
        }
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        let pageBounds = info.imageablePageBounds
        let view = PrintableImageView(frame: NSRect(x: 0, y: 0, width: max(pageBounds.width, 1), height: max(pageBounds.height, 1)))
        view.image = image
        view.quarterTurns = canvas?.quarterTurns ?? 0
        return (view, info)
    }

    func printViewForTesting() -> PrintableImageView? {
        makePrintView()?.0 as? PrintableImageView
    }

    @objc func showExportAction() {
        guard let window, let url = model.current else { return }
        func presentExport(with image: NSImage) {
            guard let controller = SaveCopyPanelController(parentWindow: window, sourceURL: url, sourceImage: image) else {
                NSSound.beep()
                return
            }
            saveCopyController = controller
            controller.onClose = { [weak self] in self?.saveCopyController = nil }
            controller.present()
        }
        if let ready = cache.object(forKey: url as NSURL) ?? (!currentIsPreview ? canvas?.image : nil) {
            presentExport(with: ready)
            return
        }
        showLoadingSoon()
        DispatchQueue.global(qos: .userInitiated).async {
            let image = loadOrientedImage(at: url)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hideLoading()
                guard self.model.current == url, let image else {
                    if self.model.current == url { NSSound.beep() }
                    return
                }
                presentExport(with: image)
            }
        }
    }

}
