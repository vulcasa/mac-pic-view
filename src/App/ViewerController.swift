import AppKit
import ImageIO
import UniformTypeIdentifiers

final class ViewerController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let model = ViewerModel()
    var window: NSWindow?
    var rootView: RootView?
    var welcomeView: WelcomeView?
    var canvas: ImageCanvasView?
    var thumbnailScrollView: NSScrollView?
    var thumbnailStrip: ThumbnailStripView?
    var thumbnailMenuItem: NSMenuItem?
    var thumbnailsEnabled = true
    var canvasBottomToStrip: NSLayoutConstraint!
    var canvasBottomToRoot: NSLayoutConstraint!
    let infoController = InfoPanelController()
    let aboutController = AboutPanelController()
    var infoPanel: NSPanel? { infoController.panel }
    var aboutPanel: NSPanel? { aboutController.panel }
    var infoTextView: NSTextView? { infoController.textView }
    var saveCopyController: SaveCopyPanelController?
    var settingsWindow: SettingsWindowController?
    let directoryWatcher = DirectoryWatcher()
    var watchedDirectory: URL?
    var watchedRecursive = false
    var refreshGeneration = 0
    var memoryPressureSource: DispatchSourceMemoryPressure?
    var infoOverlay: InfoOverlayView?
    var infoOverlayVisible = false
    var infoOverlayMenuItem: NSMenuItem?
    var fullscreenHideTimer: Timer?
    var fullscreenEventMonitor: Any?
    var controlsHidden = false
    var autoHideControls = true
    var autoHideMenuItem: NSMenuItem?
    var directory: URL?
    let cache = NSCache<NSURL, NSImage>()   // 只留最近几张，避免大目录吃内存
    let animator = FrameAnimator()

    var zoomToolbar: ZoomToolbarView?
    var toolbarBottomToStrip: NSLayoutConstraint!
    var toolbarBottomToRoot: NSLayoutConstraint!
    var loadingSpinner: NSProgressIndicator?
    var spinnerWorkItem: DispatchWorkItem?
    var backgroundPreference: CanvasBackgroundStyle?      // nil = 自动
    var backgroundMenuItems: [NSMenuItem] = []
    var edgePagingMenuItem: NSMenuItem?
    var edgePagingEnabled = true
    var imageLoadToken = CancellationToken()
    var preloadToken = CancellationToken()
    var currentIsPreview = false
    var isLoadingFullResolution = false
    var currentImagePixelSize = NSSize.zero
    var currentHasAlpha = false
    var currentMetadata: ImageMetadata?
    var metadataCache: [URL: ImageMetadata] = [:]
    private(set) var metadataReadCountForTesting = 0

    var slideshowTimer: Timer?
    var slideshowActive = false
    var slideshowPaused = false
    var slideshowInterval: TimeInterval = 5
    let slideshowIntervalOptions: [TimeInterval] = [3, 5, 10]
    var slideshowMenuItem: NSMenuItem?
    var slideshowIntervalItems: [NSMenuItem] = []

    let thumbnailBarHeight: CGFloat = 84

    // MARK: 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        cache.countLimit = 4
        cache.totalCostLimit = 512 * 1024 * 1024      // 最多约 512MB 解码图，防大图叠加吃内存
        applyAppearanceSetting()
        buildMenu()
        showWindowIfNeeded()        // 直接打开程序：显示白色欢迎页（不自动弹选择框）

        if let path = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) {
            load(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        } else {
            restoreLastSessionIfNeeded()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count == 1 {
            load(urls[0])
        } else {
            openFiles(urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // 明确关闭 macOS 的「窗口恢复」：不把上次打开的内容/窗口写进 Saved State
    func applicationShouldSaveSecureApplicationState(_ app: NSApplication) -> Bool { false }
    func applicationShouldRestoreSecureApplicationState(_ app: NSApplication) -> Bool { false }

    func windowDidResize(_ notification: Notification) {
        updateThumbnailLayout()
        updateToolbar()          // 适应窗口模式下百分比会随窗口变化
        if let width = window?.contentView?.bounds.width {
            zoomToolbar?.setCompactWidth(width)
        }
    }

    func windowWillClose(_ notification: Notification) {
        animator.stop()
        slideshowTimer?.invalidate()
        slideshowTimer = nil
        fullscreenHideTimer?.invalidate()
        fullscreenHideTimer = nil
        removeFullscreenMonitor()
        NSApp.terminate(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window else { return }
        if model.isLoaded, let canvas {
            if window.firstResponder !== canvas { window.makeFirstResponder(canvas) }
        } else if let root = rootView, window.firstResponder !== root {
            window.makeFirstResponder(root)
        }
    }

    // MARK: 外观

    func applyAppearanceSetting() {
        NSApp.appearance = SettingsStore.shared.appearance.nsAppearance
        refreshThemeSurfaces()
    }

    func refreshThemeSurfaces() {
        window?.backgroundColor = UITheme.Colors.background
        rootView?.refreshAppearance()
        welcomeView?.refreshAppearance()
        thumbnailStrip?.refreshAppearance()
        infoOverlay?.refreshAppearance()
        // 缓存的关于/简介面板会保留创建时的颜色，外观切换时丢弃，下次按新外观重建
        aboutController.invalidate()
        infoController.invalidate()
        applyBackgroundPreference()
        updateToolbar()
        updateInfoOverlay()
    }

    // MARK: 窗口与布局

    func showWindowIfNeeded() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L("看图")
        window.backgroundColor = UITheme.Colors.background

        window.isRestorable = false
        window.minSize = NSSize(width: 640, height: 460)
        window.tabbingMode = .disallowed
        window.delegate = self
        window.center()

        let root = RootView(frame: .zero)
        root.onDropURLs = { [weak self] urls in self?.openDropped(urls) }
        root.onAppearanceChanged = { [weak self] in self?.refreshThemeSurfaces() }

        let welcome = WelcomeView()

        let canvas = ImageCanvasView(frame: .zero)
        canvas.contextMenuProvider = { [weak self] in self?.makeContextMenu() }
        canvas.handleKeyDown = { [weak self] code in self?.handleKey(code) ?? false }
        canvas.isHidden = true

        let strip = ThumbnailStripView(frame: .zero)
        strip.onSelect = { [weak self] index in self?.jump(to: index) }
        strip.onSizeChanged = { [weak self] in
            self?.updateThumbnailLayout()
            self?.thumbnailStrip?.scrollToSelected()
            if let size = self?.thumbnailStrip?.itemSize { SettingsStore.shared.thumbnailSize = size }
        }

        canvas.onZoomChanged = { [weak self] in
            self?.updateToolbar()
            self?.updateInfoOverlay()
            self?.maybeLoadFullResolution()
        }
        canvas.onEdgeClick = { [weak self] fraction in
            guard let self, self.edgePagingEnabled else { return }
            if fraction < 0.33 { self.previousAction() }
            else if fraction > 0.67 { self.nextAction() }
        }

        let toolbar = ZoomToolbarView()
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        toolbar.isHidden = true
        toolbar.onZoomOut = { [weak self] in self?.zoomOutAction() }
        toolbar.onZoomIn = { [weak self] in self?.zoomInAction() }
        toolbar.onFit = { [weak self] in self?.fitAction() }
        toolbar.onActual = { [weak self] in self?.actualSizeAction() }
        toolbar.onRotateLeft = { [weak self] in self?.rotateLeftAction() }
        toolbar.onRotateRight = { [weak self] in self?.rotateRightAction() }
        toolbar.onToggleThumbnails = { [weak self] in self?.toggleThumbnailsAction() }
        toolbar.onToggleSlideshow = { [weak self] in self?.toggleSlideshowAction() }
        toolbar.onToggleInfoOverlay = { [weak self] in self?.toggleInfoOverlay() }
        toolbar.onPercentMenu = { [weak self] button in self?.showZoomMenu(relativeTo: button) }

        let infoOverlay = InfoOverlayView()
        infoOverlay.translatesAutoresizingMaskIntoConstraints = false
        infoOverlay.isHidden = true

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true
        spinner.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView(frame: .zero)
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .allowed
        scroll.drawsBackground = true
        scroll.backgroundColor = UITheme.Colors.card
        scroll.documentView = strip
        scroll.isHidden = true

        for subview in [canvas, scroll, infoOverlay, toolbar, welcome, spinner] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: root.topAnchor),

            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scroll.heightAnchor.constraint(equalToConstant: thumbnailBarHeight),

            welcome.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            welcome.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            welcome.topAnchor.constraint(equalTo: root.topAnchor),
            welcome.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            toolbar.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 34),

            spinner.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: canvas.centerYAnchor),

            infoOverlay.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            infoOverlay.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
        ])

        canvasBottomToStrip = canvas.bottomAnchor.constraint(equalTo: scroll.topAnchor)
        canvasBottomToRoot = canvas.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        canvasBottomToRoot.isActive = true

        toolbarBottomToStrip = toolbar.bottomAnchor.constraint(equalTo: scroll.topAnchor, constant: -12)
        toolbarBottomToRoot = toolbar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
        toolbarBottomToRoot.isActive = true

        window.contentView = root
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        self.window = window
        self.rootView = root
        self.welcomeView = welcome
        self.canvas = canvas
        self.thumbnailScrollView = scroll
        self.thumbnailStrip = strip
        self.zoomToolbar = toolbar
        self.infoOverlay = infoOverlay
        self.loadingSpinner = spinner
        self.animator.attach(canvas)

        directoryWatcher.onChange = { [weak self] in self?.refreshWatchedDirectoryAsync() }
        observeMemoryPressure()

        let saved = SettingsStore.shared
        backgroundPreference = saved.backgroundStyle
        thumbnailsEnabled = saved.thumbnailsEnabled
        slideshowInterval = saved.slideshowInterval
        autoHideControls = saved.autoHideControls
        strip.adjustItemSize(by: saved.thumbnailSize - strip.itemSize)
        autoHideMenuItem?.state = autoHideControls ? .on : .off
        updateSlideshowUI()
        toolbar.setCompactWidth(window.contentView?.bounds.width ?? window.frame.width)

        window.makeFirstResponder(root)
    }

    func showWelcome() {
        showWindowIfNeeded()
        animator.stop()
        canvas?.image = nil
        canvas?.isHidden = true
        canvas?.resetView()
        welcomeView?.isHidden = false
        stopWatching()
        infoOverlayVisible = false
        updateInfoOverlay()
        window?.title = L("看图")
        window?.subtitle = ""
        updateThumbnailVisibility()
        window?.makeFirstResponder(rootView)
    }

    func showImage() {
        showWindowIfNeeded()          // 打开方式的事件可能在窗口创建前到达，必须先建窗口再切显隐
        welcomeView?.isHidden = true
        canvas?.isHidden = false
        window?.makeFirstResponder(canvas)
    }

    // MARK: 打开

    /// 命令行 / Finder「打开方式」入口：目录 → 递归打开；文件 → 打开其所在文件夹
    func load(_ target: URL) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory) else {
            alert("\(L("路径不存在："))\n\(target.path)")
            return
        }
        if isDirectory.boolValue {
            openDirectory(target)
        } else {
            openFiles([target])
        }
    }

    func openDirectory(_ url: URL, selecting target: URL? = nil) {
        let files = imageURLs(in: url)
        guard !files.isEmpty else {
            alert("\(L("这个文件夹（含子目录）里没有找到可显示的图片："))\n\(url.path)")
            return
        }
        directory = url
        present(files, selecting: target, subtitle: url.path)
        startWatching(url, recursive: true)
    }

    /// 打开若干图片文件（菜单「打开文件…」/ 拖拽文件）
    /// - 只选一张：浏览它所在文件夹（不递归）并定位到该图
    /// - 选多张：就在所选图片之间切换
    func openFiles(_ urls: [URL]) {
        var isDirectory: ObjCBool = false
        let files = urls.filter { url in
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                && !isDirectory.boolValue
                && supportedImageExtensions.contains(url.pathExtension.lowercased())
        }.sorted { lhs, rhs in
            let comparison = lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent)
            if comparison == .orderedSame {
                return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
            }
            return comparison == .orderedAscending
        }

        guard !files.isEmpty else {
            alert(L("选中的文件里没有可显示的图片。"))
            return
        }

        if files.count == 1, let single = files.first {
            let folder = single.deletingLastPathComponent()
            let siblings = imageURLs(in: folder, recursive: false)
            directory = folder
            present(siblings.isEmpty ? [single] : siblings, selecting: single, subtitle: folder.path)
            startWatching(folder, recursive: false)
        } else {
            directory = nil
            stopWatching()
            present(files, selecting: nil, subtitle: localizedImageCount(files.count))
        }
    }

    func openDropped(_ urls: [URL]) {
        var directories: [URL] = []
        var files: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
                if isDirectory.boolValue { directories.append(url) } else { files.append(url) }
            }
        }
        if let firstDirectory = directories.first {
            openDirectory(firstDirectory)
        } else {
            openFiles(files)
        }
    }

    func present(_ files: [URL], selecting target: URL?, subtitle: String?) {
        guard !files.isEmpty else { return }
        stopSlideshow()
        model.reset(files, selecting: target)
        showImage()
        window?.subtitle = subtitle ?? ""
        thumbnailStrip?.setURLs(model.files)
        updateThumbnailLayout()
        updateThumbnailVisibility()
        displayCurrent()
    }

    // MARK: 显示

    func metadata(for url: URL) -> ImageMetadata {
        if let cached = metadataCache[url] { return cached }
        metadataReadCountForTesting += 1
        let loaded = ImageMetadata.load(at: url)
        if metadataCache.count >= 128 { metadataCache.removeAll(keepingCapacity: true) }
        metadataCache[url] = loaded
        return loaded
    }

    func displayCurrent() {
        guard let url = model.current else { return }
        imageLoadToken.cancel()
        imageLoadToken = CancellationToken()
        let token = imageLoadToken
        currentIsPreview = false
        isLoadingFullResolution = false
        canvas?.imagePixelSizeOverride = nil
        hideLoading()
        canvas?.dragFileURL = url
        SettingsStore.shared.recordOpen(folder: directory ?? url.deletingLastPathComponent(), file: url)
        canvas?.resetView()
        let meta = metadata(for: url)
        currentMetadata = meta
        currentImagePixelSize = meta.pixelSize
        currentHasAlpha = meta.hasAlpha
        applyBackgroundPreference()

        let title = "\(url.lastPathComponent)  —  \(model.positionText)"
        window?.title = title
        canvas?.setAccessibilityElement(true)
        canvas?.setAccessibilityRole(.image)
        canvas?.setAccessibilityLabel("\(url.lastPathComponent)，\(Int(currentImagePixelSize.width))×\(Int(currentImagePixelSize.height)) \(L("像素"))")
        canvas?.setAccessibilityHelp(L("双击切换适应窗口/1:1，滚轮缩放，方向键切换图片"))
        updateToolbar()

        if meta.isAnimated {          // 动图（GIF/APNG/WebP）交给逐帧播放
            animator.play(url)
            finishDisplayUpdate()
            return
        }

        animator.stop()

        if let cached = cache.object(forKey: url as NSURL) {
            canvas?.image = cached
            finishDisplayUpdate()
            return
        }

        canvas?.image = nil
        showLoadingSoon()

        let isHugeImage = currentImagePixelSize.width * currentImagePixelSize.height > 40_000_000
        if isHugeImage {
            // 超大图：先快速显示降采样预览；用户放大到 >50% 时再后台解码全图
            DispatchQueue.global(qos: .userInitiated).async {
                guard !token.isCancelled else { return }
                let preview = loadOrientedPreview(at: url, maxPixel: 2048)
                DispatchQueue.main.async { [weak self] in
                    guard let self, token === self.imageLoadToken, self.model.current == url else { return }
                    self.hideLoading()
                    guard let preview else { return }
                    self.canvas?.imagePixelSizeOverride = self.currentImagePixelSize
                    self.canvas?.image = preview
                    self.currentIsPreview = true
                    self.window?.title = title
                    self.updateToolbar()
                }
            }
            finishDisplayUpdate()
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            guard !token.isCancelled else { return }
            let image = loadOrientedImage(at: url)
            _ = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)   // 强制解码，避免主线程卡顿
            DispatchQueue.main.async { [weak self] in
                guard let self, token === self.imageLoadToken, self.model.current == url else { return }
                self.hideLoading()
                if let image {
                    self.cacheImage(image, for: url)
                    self.canvas?.image = image
                    self.window?.title = title
                } else {
                    self.window?.title = "\(L("无法显示")) \(url.lastPathComponent)  —  \(self.model.positionText)"
                }
                self.updateToolbar()
            }
        }
        finishDisplayUpdate()
    }

    func maybeLoadFullResolution() {
        // >80MP 的图即使放大也保持降采样预览，避免单张图占用数百 MB 内存
        guard currentIsPreview, !isLoadingFullResolution,
              currentImagePixelSize.width * currentImagePixelSize.height <= 80_000_000,
              let url = model.current,
              let scale = canvas?.currentScale, scale > 0.5 else { return }
        isLoadingFullResolution = true
        let token = imageLoadToken
        showLoadingSoon()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self, !token.isCancelled else { return }
            let image = loadOrientedImage(at: url)
            _ = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            DispatchQueue.main.async {
                guard token === self.imageLoadToken, self.model.current == url else { return }
                self.hideLoading()
                self.isLoadingFullResolution = false
                guard let image else { return }
                self.currentIsPreview = false
                self.cacheImage(image, for: url)
                self.canvas?.imagePixelSizeOverride = nil
                self.canvas?.image = image
                self.updateToolbar()
            }
        }
    }

    var isPreviewingForTesting: Bool { currentIsPreview }

    func applyAppearanceForTesting(_ value: AppAppearance) {
        NSApp.appearance = value.nsAppearance
        refreshThemeSurfaces()
    }

    var isDarkForTesting: Bool { UITheme.isDark }

    func finishDisplayUpdate() {
        syncThumbnailSelection()
        refreshInfoPanelIfVisible()
        updateToolbar()
        updateInfoOverlay()
        preloadNeighbors()
    }

    func showLoadingSoon() {
        spinnerWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, let spinner = self.loadingSpinner else { return }
            spinner.isHidden = false
            spinner.startAnimation(nil)
        }
        spinnerWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    func hideLoading() {
        spinnerWorkItem?.cancel()
        spinnerWorkItem = nil
        loadingSpinner?.stopAnimation(nil)
        loadingSpinner?.isHidden = true
    }


    /// 预加载前后各一张，翻页时更快出图（文件大小与像素检查也在后台执行，主线程零磁盘 I/O）
    func preloadNeighbors() {
        guard model.count > 1 else { return }
        preloadToken.cancel()
        preloadToken = CancellationToken()
        let token = preloadToken
        let count = model.count
        for offset in [-1, 1] {
            let index = (model.index + offset + count) % count
            guard index != model.index else { continue }
            let url = model.files[index]
            if cache.object(forKey: url as NSURL) != nil { continue }
            DispatchQueue.global(qos: .utility).async {
                guard !token.isCancelled else { return }
                guard Self.shouldPreload(url) else { return }
                guard !token.isCancelled else { return }
                let image = loadOrientedImage(at: url)
                _ = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                DispatchQueue.main.async { [weak self] in
                    guard let self, token === self.preloadToken, let image,
                          self.cache.object(forKey: url as NSURL) == nil else { return }
                    self.cacheImage(image, for: url)
                }
            }
        }
    }

    static func shouldPreload(_ url: URL) -> Bool {
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
        if let fileSize, fileSize > 60 * 1024 * 1024 { return false }
        let meta = ImageMetadata.load(at: url)
        if meta.pixelSize.width * meta.pixelSize.height > 30_000_000 { return false }
        return true
    }


    func restoreLastSessionIfNeeded() {
        let settings = SettingsStore.shared
        if settings.restoreLastImage, let path = settings.lastImagePath,
           FileManager.default.fileExists(atPath: path) {
            let imageURL = URL(fileURLWithPath: path)
            if let folderPath = settings.lastFolderPath {
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: folderPath, isDirectory: &isDirectory),
                   isDirectory.boolValue {
                    let folderURL = URL(fileURLWithPath: folderPath)
                    let folderPrefix = folderURL.standardizedFileURL.path.hasSuffix("/")
                        ? folderURL.standardizedFileURL.path
                        : folderURL.standardizedFileURL.path + "/"
                    if imageURL.standardizedFileURL.path.hasPrefix(folderPrefix) {
                        openDirectory(folderURL, selecting: imageURL)
                        return
                    }
                }
            }
            load(imageURL)
            return
        }
        if settings.rememberLastFolder, let path = settings.lastFolderPath {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                openDirectory(URL(fileURLWithPath: path))
            }
        }
    }


    // MARK: 关于 / 简介转发

    var bundleShortVersion: String { aboutController.bundleShortVersion }
    var bundleBuildNumber: String { aboutController.bundleBuildNumber }
    var buildTimeText: String { aboutController.buildTimeText }
    func versionSummaryText() -> String { aboutController.versionSummaryText() }
    @objc func showAboutAction() { aboutController.show() }
    @objc func copyVersionInfoAction() { aboutController.copyVersionInfoAction() }
    @objc func closeAboutAction() { aboutController.close() }

    func showInfo() {
        guard let url = model.current else { return }
        infoController.show(for: url)
    }

    func refreshInfoPanelIfVisible() {
        guard let url = model.current else { return }
        infoController.refreshIfVisible(for: url)
    }

    func infoText(for url: URL) -> NSAttributedString {
        ImageInfoFormatter.attributedInfo(for: url)
    }

    func infoSummary(for url: URL) -> String {
        ImageInfoFormatter.plainSummary(for: url)
    }

    @objc func copyInfoAction() {
        infoController.copyAllInfo()
    }
}
