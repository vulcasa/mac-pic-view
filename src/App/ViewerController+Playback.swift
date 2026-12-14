import AppKit

extension ViewerController {
    // MARK: 信息浮层

    @objc func toggleInfoOverlayAction() { toggleInfoOverlay() }

    func toggleInfoOverlay() {
        guard model.isLoaded else { return }
        infoOverlayVisible.toggle()
        updateInfoOverlay()
    }

    func updateInfoOverlay() {
        guard let overlay = infoOverlay else { return }
        guard infoOverlayVisible, model.isLoaded, let url = model.current else {
            overlay.isHidden = true
            infoOverlayMenuItem?.state = .off
            zoomToolbar?.setInfoOverlayState(visible: false)
            return
        }
        let pixelSize = currentImagePixelSize
        let zoom = canvas?.zoomPercentage ?? 100
        let info = currentMetadata ?? metadata(for: url)
        let sizeText = info.fileSize.map { localizedBytes($0) } ?? "—"
        let meta = "\(Int(pixelSize.width))×\(Int(pixelSize.height)) · \(zoom)% · \(sizeText)"
        overlay.update(name: url.lastPathComponent, meta: meta, exif: info.formattedExifSummary())
        overlay.isHidden = false
        window?.contentView?.layoutSubtreeIfNeeded()
        infoOverlayMenuItem?.state = .on
        zoomToolbar?.setInfoOverlayState(visible: true)
    }

    // MARK: 全屏自动隐藏

    @objc func toggleAutoHideAction() {
        autoHideControls.toggle()
        SettingsStore.shared.autoHideControls = autoHideControls
        autoHideMenuItem?.state = autoHideControls ? .on : .off
        if autoHideControls, let window, window.styleMask.contains(.fullScreen) {
            scheduleFullscreenHide()
        } else {
            showControls()
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        installFullscreenMonitor()
        if autoHideControls { scheduleFullscreenHide() }
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        removeFullscreenMonitor()
        controlsHidden = false
        fullscreenHideTimer?.invalidate()
        fullscreenHideTimer = nil
        updateThumbnailVisibility()
        updateToolbar()
    }

    func installFullscreenMonitor() {
        guard fullscreenEventMonitor == nil else { return }
        fullscreenEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]
        ) { [weak self] event in
            self?.fullscreenActivity()
            return event
        }
    }

    func removeFullscreenMonitor() {
        if let monitor = fullscreenEventMonitor {
            NSEvent.removeMonitor(monitor)
            fullscreenEventMonitor = nil
        }
    }

    func fullscreenActivity() {
        if controlsHidden { showControls() }
        if autoHideControls, let window, window.styleMask.contains(.fullScreen) {
            scheduleFullscreenHide()
        }
    }

    func scheduleFullscreenHide() {
        guard autoHideControls, let window, window.styleMask.contains(.fullScreen) else { return }
        fullscreenHideTimer?.invalidate()
        fullscreenHideTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { [weak self] _ in
            self?.hideControlsNow()
        }
    }

    func hideControlsNow() {
        guard !controlsHidden else { return }
        controlsHidden = true
        fullscreenHideTimer?.invalidate()
        fullscreenHideTimer = nil
        NSCursor.setHiddenUntilMouseMoves(true)
        updateThumbnailVisibility()
        updateToolbar()
    }

    func showControls() {
        controlsHidden = false
        updateThumbnailVisibility()
        updateToolbar()
        if autoHideControls, let window, window.styleMask.contains(.fullScreen) {
            scheduleFullscreenHide()
        }
    }

    // 自检钩子
    func hideControlsForTesting() { hideControlsNow() }
    func showControlsForTesting() { showControls() }
    var controlsHiddenForTesting: Bool { controlsHidden }

    func updateToolbar() {
        guard let toolbar = zoomToolbar else { return }
        let visible = model.isLoaded && canvas?.isHidden == false
        toolbar.isHidden = !visible || controlsHidden
        guard visible else { return }
        toolbar.update(percentage: canvas?.zoomPercentage ?? 100,
                       pixelSize: currentImagePixelSize,
                       thumbnailsVisible: !(thumbnailScrollView?.isHidden ?? true))
        toolbar.setSlideshowState(active: slideshowActive, paused: slideshowPaused)
        toolbar.setInfoOverlayState(visible: infoOverlayVisible)
        if controlsHidden { toolbar.isHidden = true }
    }


    func applyBackgroundPreference() {
        let style: CanvasBackgroundStyle
        if let preference = backgroundPreference {
            style = preference
        } else {
            // 自动：透明图用棋盘格；不透明图在深色外观下用黑底，浅色用白底
            style = currentHasAlpha ? .checker : (UITheme.isDark ? .black : .white)
        }
        canvas?.backgroundStyle = style
        updateBackgroundMenuState()
    }

    func updateBackgroundMenuState() {
        for (index, item) in backgroundMenuItems.enumerated() {
            let selected: Bool
            if index == 0 {
                selected = backgroundPreference == nil
            } else {
                selected = backgroundPreference?.rawValue == index - 1
            }
            item.state = selected ? .on : .off
        }
    }

    // MARK: 幻灯片

    @objc func toggleSlideshowAction() {
        guard model.isLoaded else { return }
        if !slideshowActive {
            slideshowActive = true
            slideshowPaused = false
            scheduleSlideshow()
        } else if slideshowPaused {
            slideshowPaused = false
            scheduleSlideshow()
        } else {
            slideshowPaused = true
            slideshowTimer?.invalidate()
            slideshowTimer = nil
        }
        updateSlideshowUI()
    }

    func startSlideshow(interval: TimeInterval) {
        guard model.isLoaded else { return }
        slideshowInterval = interval
        slideshowActive = true
        slideshowPaused = false
        scheduleSlideshow()
        updateSlideshowUI()
    }

    func scheduleSlideshow() {
        slideshowTimer?.invalidate()
        slideshowTimer = nil
        guard slideshowActive, !slideshowPaused else { return }
        slideshowTimer = Timer.scheduledTimer(withTimeInterval: slideshowInterval, repeats: true) { [weak self] _ in
            guard let self, self.slideshowActive, !self.slideshowPaused else { return }
            guard self.model.index < self.model.count - 1 else {
                self.stopSlideshow()                    // 播到最后一张停止，不回到第一张
                return
            }
            self.model.next()
            self.displayCurrent()
        }
    }

    func stopSlideshow() {
        slideshowTimer?.invalidate()
        slideshowTimer = nil
        slideshowActive = false
        slideshowPaused = false
        updateSlideshowUI()
    }

    func updateSlideshowUI() {
        slideshowMenuItem?.state = (slideshowActive && !slideshowPaused) ? .on : .off
        for item in slideshowIntervalItems {
            item.state = abs(slideshowInterval - TimeInterval(item.tag)) < 0.01 ? .on : .off
        }
        updateToolbar()
    }

    @objc func slideshowIntervalAction(_ sender: NSMenuItem) {
        slideshowInterval = TimeInterval(sender.tag)
        SettingsStore.shared.slideshowInterval = slideshowInterval
        if slideshowActive { scheduleSlideshow() }
        updateSlideshowUI()
    }

    func jump(to index: Int) {
        guard model.isLoaded else { return }
        model.select(index)
        displayCurrent()
    }

    /// NSOpenPanel 会把上次浏览目录写进 NSOSPLastRootDirectory，这里在面板关闭后清掉，避免留下浏览路径
    func clearOpenPanelHistory() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            UserDefaults.standard.removeObject(forKey: "NSOSPLastRootDirectory")
        }
    }

    func alert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = L("看图")
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: L("好"))
        alert.runModal()
    }

    // MARK: 缩略图条

    func updateThumbnailLayout() {
        guard let strip = thumbnailStrip, let scroll = thumbnailScrollView else { return }
        let height = max(scroll.contentSize.height, thumbnailBarHeight)
        let width = max(strip.contentWidth, scroll.contentSize.width)
        strip.frame = NSRect(x: 0, y: 0, width: width, height: height)
    }

    // MARK: 文件夹监听 / 内存压力

    func startWatching(_ url: URL, recursive: Bool) {
        watchedDirectory = url
        watchedRecursive = recursive
        refreshGeneration += 1
        directoryWatcher.watch(url)
    }

    func stopWatching() {
        watchedDirectory = nil
        refreshGeneration += 1
        directoryWatcher.stop()
    }

    /// FSEvents 真实变更在后台扫描目录，避免大目录或网络盘刷新阻塞主线程
    func refreshWatchedDirectoryAsync() {
        guard let directory = watchedDirectory, model.isLoaded else { return }
        let recursive = watchedRecursive
        refreshGeneration += 1
        let gen = refreshGeneration
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let newFiles = imageURLs(in: directory, recursive: recursive)
            DispatchQueue.main.async { [weak self] in
                guard let self, gen == self.refreshGeneration,
                      self.watchedDirectory == directory, self.model.isLoaded else { return }
                self.applyRefreshedFiles(newFiles)
            }
        }
    }

    func refreshWatchedDirectory() {
        guard let directory = watchedDirectory, model.isLoaded else { return }
        let newFiles = imageURLs(in: directory, recursive: watchedRecursive)
        applyRefreshedFiles(newFiles)
    }

    func applyRefreshedFiles(_ newFiles: [URL]) {
        metadataCache.removeAll(keepingCapacity: true)
        guard !newFiles.isEmpty else {
            stopWatching()
            model.reset([], selecting: nil)
            thumbnailStrip?.setURLs([])
            canvas?.image = nil
            animator.stop()
            showWelcome()
            window?.subtitle = L("文件夹已空")
            return
        }
        let currentPath = model.current?.standardizedFileURL.path
        let fallbackIndex = min(model.index, newFiles.count - 1)
        let target = currentPath.flatMap { path in
            newFiles.first { $0.standardizedFileURL.path == path }
        } ?? newFiles[fallbackIndex]
        let oldCurrent = model.current?.standardizedFileURL.path
        model.reset(newFiles, selecting: target)
        thumbnailStrip?.setURLs(model.files)
        updateThumbnailLayout()
        updateThumbnailVisibility()
        if model.current?.standardizedFileURL.path != oldCurrent {
            displayCurrent()
        } else {
            window?.title = "\(model.current?.lastPathComponent ?? "")  —  \(model.positionText)"
            syncThumbnailSelection()
            updateInfoOverlay()
        }
    }

    func observeMemoryPressure() {
        guard memoryPressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.cache.removeAllObjects()
            self.metadataCache.removeAll(keepingCapacity: false)
            self.thumbnailStrip?.clearCache()
            self.preloadToken.cancel()
        }
        source.resume()
        memoryPressureSource = source
    }

    func cacheImage(_ image: NSImage, for url: URL) {
        let pixels = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh } ?? 0
        cache.setObject(image, forKey: url as NSURL, cost: max(pixels, 1) * 4)
    }

    // 自检钩子
    var watchedDirectoryForTesting: URL? { watchedDirectory }
    func refreshWatchedDirectoryForTesting() { refreshWatchedDirectory() }

    func updateThumbnailVisibility() {
        guard let scroll = thumbnailScrollView else { return }
        let show = thumbnailsEnabled && model.count > 1 && model.isLoaded && !controlsHidden
        scroll.isHidden = !show
        if show {
            canvasBottomToRoot.isActive = false
            canvasBottomToStrip.isActive = true
            toolbarBottomToRoot.isActive = false
            toolbarBottomToStrip.isActive = true
            updateThumbnailLayout()
        } else {
            canvasBottomToStrip.isActive = false
            canvasBottomToRoot.isActive = true
            toolbarBottomToStrip.isActive = false
            toolbarBottomToRoot.isActive = true
        }
        thumbnailMenuItem?.state = thumbnailsEnabled ? .on : .off
        window?.contentView?.layoutSubtreeIfNeeded()
        updateToolbar()
    }

    func syncThumbnailSelection() {
        guard let strip = thumbnailStrip else { return }
        strip.selectedIndex = model.index
        guard thumbnailScrollView?.isHidden == false else { return }
        DispatchQueue.main.async { strip.scrollToSelected() }
    }

    func setThumbnailsEnabled(_ enabled: Bool) {
        thumbnailsEnabled = enabled
        SettingsStore.shared.thumbnailsEnabled = enabled
        updateThumbnailVisibility()
    }

    // MARK: 简介


    // MARK: 设置与多语言

    @objc func showSettingsAction() {
        if settingsWindow == nil {
            let controller = SettingsWindowController()
            controller.onApply = { [weak self] in self?.applySettingsChange() }
            controller.onLanguageChanged = { [weak self] in
                self?.settingsWindow = nil
                self?.rebuildLocalizedUI()
            }
            controller.onShortcutsChanged = { [weak self] in self?.buildMenu() }
            controller.onClose = { [weak self] in self?.settingsWindow = nil }
            controller.onAppearanceChanged = { [weak self] in
                self?.applyAppearanceSetting()
                self?.refreshThemeSurfaces()
            }
            settingsWindow = controller
        }
        settingsWindow?.show()
    }

    func applySettingsChange() {
        let settings = SettingsStore.shared
        backgroundPreference = settings.backgroundStyle
        thumbnailsEnabled = settings.thumbnailsEnabled
        slideshowInterval = settings.slideshowInterval
        autoHideControls = settings.autoHideControls
        autoHideMenuItem?.state = autoHideControls ? .on : .off
        thumbnailsButtonState()
        if let strip = thumbnailStrip, abs(strip.itemSize - settings.thumbnailSize) > 0.5 {
            strip.adjustItemSize(by: settings.thumbnailSize - strip.itemSize)
        }
        applyBackgroundPreference()
        updateThumbnailVisibility()
        updateSlideshowUI()
    }

    func thumbnailsButtonState() {
        thumbnailMenuItem?.state = thumbnailsEnabled ? .on : .off
    }


    @objc func languageMenuAction(_ sender: NSMenuItem) {
        guard let language = AppLanguage(rawValue: sender.tag) else { return }
        Localization.set(language)
        rebuildLocalizedUI()
    }

    func rebuildLocalizedUI() {
        settingsWindow?.closeWindow()
        settingsWindow = nil
        buildMenu()
        welcomeView?.applyLanguage()
        zoomToolbar?.applyLanguage()
        infoOverlay?.applyLanguage()
        aboutController.invalidate()
        if model.isLoaded {
            updateThumbnailVisibility()
            updateToolbar()
            updateSlideshowUI()
            updateBackgroundMenuState()
            updateInfoOverlay()
            refreshInfoPanelIfVisible()
            window?.title = "\(model.current?.lastPathComponent ?? "")  —  \(model.positionText)"
        } else {
            window?.title = L("看图")
        }
    }

}
