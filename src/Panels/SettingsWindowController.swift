import AppKit

// MARK: - 设置窗口

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let panel: NSPanel
    private let store = SettingsStore.shared
    private var tabButtons: [NSButton] = []
    private let contentContainer = NSView()
    private var selectedTab = 0
    private var didNotifyClose = false

    var onApply: (() -> Void)?
    var onLanguageChanged: (() -> Void)?
    var onShortcutsChanged: (() -> Void)?
    var onAppearanceChanged: (() -> Void)?
    var onClose: (() -> Void)?

    override init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.title = L("设置")
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.delegate = self

        panel.minSize = NSSize(width: 640, height: 520)
        panel.center()
        buildShell()
        select(tab: 0)
    }

    deinit {
        stopShortcutRecording()
    }

    func show() {
        didNotifyClose = false
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func closeWindow() {
        stopShortcutRecording()
        panel.orderOut(nil)
        notifyClosedIfNeeded()
    }

    func windowWillClose(_ notification: Notification) {
        stopShortcutRecording()
        notifyClosedIfNeeded()
    }

    private func notifyClosedIfNeeded() {
        guard !didNotifyClose else { return }
        didNotifyClose = true
        onClose?()
    }

    private func buildShell() {
        let root = NSView(frame: panel.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 720, height: 560))
        root.wantsLayer = true
        root.layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)

        let sidebar = NSStackView()
        sidebar.orientation = .vertical
        sidebar.alignment = .leading
        sidebar.spacing = UITheme.Spacing.xs
        sidebar.translatesAutoresizingMaskIntoConstraints = false

        let titles = [L("通用"), L("快捷键"), L("语言"), L("隐私与记录")]
        for (index, title) in titles.enumerated() {
            let button = NSButton(title: title, target: self, action: #selector(tabClicked(_:)))
            button.tag = index
            button.isBordered = false
            button.font = UITheme.Fonts.body
            button.contentTintColor = UITheme.Colors.textSecondary
            button.alignment = .left
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(equalToConstant: 30).isActive = true
            sidebar.addArrangedSubview(button)
            tabButtons.append(button)
        }

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        let footer = UITheme.label("PicView \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))",
                                   font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        footer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sidebar)
        root.addSubview(contentContainer)
        root.addSubview(footer)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor, constant: 28),
            sidebar.widthAnchor.constraint(equalToConstant: 150),
            contentContainer.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: 24),
            contentContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
            contentContainer.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            contentContainer.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            footer.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
        panel.contentView = root
    }

    @objc private func tabClicked(_ sender: NSButton) {
        select(tab: sender.tag)
    }

    func applyThemeBackground() {
        panel.contentView?.layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)
        panel.contentView?.needsDisplay = true
    }

    private func select(tab: Int) {
        stopShortcutRecording()
        selectedTab = tab
        for (index, button) in tabButtons.enumerated() {
            button.contentTintColor = index == tab ? UITheme.Colors.accent : UITheme.Colors.textSecondary
            button.font = index == tab ? UITheme.Fonts.section : UITheme.Fonts.body
        }
        contentContainer.subviews.forEach { $0.removeFromSuperview() }
        let page: NSView
        switch tab {
        case 0: page = makeGeneralPage()
        case 1: page = makeShortcutPage()
        case 2: page = makeLanguagePage()
        default: page = makePrivacyPage()
        }
        page.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            page.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            page.bottomAnchor.constraint(lessThanOrEqualTo: contentContainer.bottomAnchor),
        ])
    }

    // MARK: 通用

    private func makeGeneralPage() -> NSView {
        let title = UITheme.label(L("通用"), font: UITheme.Fonts.title, color: UITheme.Colors.textPrimary)
        title.alignment = .left

        let background = NSSegmentedControl(labels: [L("自动"), L("白色"), L("黑色"), L("棋盘格")],
                                            trackingMode: .selectOne, target: self, action: #selector(backgroundChanged(_:)))
        background.font = UITheme.Fonts.body
        background.segmentStyle = .rounded
        switch store.backgroundStyle {
        case .white: background.selectedSegment = 1
        case .black: background.selectedSegment = 2
        case .checker: background.selectedSegment = 3
        default: background.selectedSegment = 0
        }
        background.setAccessibilityLabel(L("默认背景"))
        backgroundControlForTesting = background
        let backgroundRow = formRow(L("默认背景"), background)

        let appearance = NSSegmentedControl(labels: [L("跟随系统"), L("浅色"), L("深色")],
                                            trackingMode: .selectOne, target: self, action: #selector(appearanceChanged(_:)))
        appearance.font = UITheme.Fonts.body
        appearance.segmentStyle = .rounded
        appearance.selectedSegment = store.appearance.rawValue
        appearance.setAccessibilityLabel(L("外观"))
        let appearanceRow = formRow(L("外观"), appearance)

        let thumbnails = NSButton(checkboxWithTitle: L("显示缩略图条"), target: self, action: #selector(thumbnailsChanged))
        thumbnails.state = store.thumbnailsEnabled ? .on : .off
        thumbnails.font = UITheme.Fonts.body
        thumbnails.setAccessibilityLabel(L("显示缩略图条"))

        let thumbnailSlider = NSSlider(value: Double(store.thumbnailSize), minValue: 40, maxValue: 120,
                                       target: self, action: #selector(thumbnailSizeChanged))
        thumbnailSizeLabel = UITheme.label("\(Int(store.thumbnailSize)) pt", font: UITheme.Fonts.number, color: UITheme.Colors.textSecondary)
        thumbnailSizeLabel.alignment = .right
        thumbnailSizeLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true
        thumbnailSlider.setAccessibilityLabel(L("缩略图大小"))
        thumbnailSlider.translatesAutoresizingMaskIntoConstraints = false
        thumbnailSlider.widthAnchor.constraint(equalToConstant: 220).isActive = true
        let thumbnailSizeRow = formRow(L("缩略图大小"), NSStackView(views: [thumbnailSlider, thumbnailSizeLabel]))

        let interval = NSPopUpButton(frame: .zero, pullsDown: false)
        for value in [3.0, 5.0, 10.0] {
            interval.addItem(withTitle: "\(Int(value)) \(L("秒"))")
        }
        if let index = [3.0, 5.0, 10.0].firstIndex(of: store.slideshowInterval) { interval.selectItem(at: index) }
        interval.target = self
        interval.action = #selector(intervalChanged)
        interval.font = UITheme.Fonts.body
        interval.setAccessibilityLabel(L("幻灯片间隔"))
        let intervalRow = formRow(L("幻灯片间隔"), interval)

        let autoHide = NSButton(checkboxWithTitle: L("全屏时自动隐藏控制条"), target: self, action: #selector(autoHideChanged))
        autoHide.state = store.autoHideControls ? .on : .off
        autoHide.font = UITheme.Fonts.body

        let reset = UITheme.softButton(title: L("恢复默认设置"), target: self, action: #selector(resetAllSettings))
        let stack = NSStackView(views: [title, appearanceRow, backgroundRow, thumbnails, thumbnailSizeRow, intervalRow, autoHide, reset])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = UITheme.Spacing.l
        stack.setCustomSpacing(UITheme.Spacing.xl, after: title)
        return stack
    }

    @objc private func backgroundChanged(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 1: store.backgroundStyle = .white
        case 2: store.backgroundStyle = .black
        case 3: store.backgroundStyle = .checker
        default: store.backgroundStyle = nil
        }
        onApply?()
    }

    @objc private func thumbnailsChanged(_ sender: NSButton) {
        store.thumbnailsEnabled = sender.state == .on
        onApply?()
    }

    @objc private func thumbnailSizeChanged(_ sender: NSSlider) {
        store.thumbnailSize = CGFloat(sender.doubleValue)
        thumbnailSizeLabel?.stringValue = "\(Int(sender.doubleValue)) pt"
        onApply?()
    }

    @objc private func appearanceChanged(_ sender: NSSegmentedControl) {
        guard let value = AppAppearance(rawValue: sender.selectedSegment) else { return }
        store.appearance = value
        onAppearanceChanged?()
        panel.appearance = nil
        applyThemeBackground()
        select(tab: selectedTab)
    }

    @objc private func resetAllSettings() {
        store.resetAllSettings()
        ShortcutStore.shared.reset()
        onAppearanceChanged?()
        applyThemeBackground()
        onShortcutsChanged?()
        onApply?()
        select(tab: 0)
    }

    func resetAllSettingsForTesting() { resetAllSettings() }

    func setAppearanceForTesting(_ value: AppAppearance) {
        store.appearance = value
        onAppearanceChanged?()
        panel.appearance = nil
        applyThemeBackground()
        select(tab: selectedTab)
        select(tab: 0)
    }

    @objc private func intervalChanged(_ sender: NSPopUpButton) {
        let values: [TimeInterval] = [3, 5, 10]
        let index = max(0, min(values.count - 1, sender.indexOfSelectedItem))
        store.slideshowInterval = values[index]
        onApply?()
    }

    @objc private func autoHideChanged(_ sender: NSButton) {
        store.autoHideControls = sender.state == .on
        onApply?()
    }

    // MARK: 快捷键

    private var recordingAction: ShortcutAction?
    private weak var recordingButton: NSButton?
    private var shortcutMonitor: Any?

    private func stopShortcutRecording() {
        if let monitor = shortcutMonitor {
            NSEvent.removeMonitor(monitor)
            shortcutMonitor = nil
        }
        recordingAction = nil
        if let button = recordingButton {
            button.title = L("修改")
            recordingButton = nil
        }
    }

    var hasActiveShortcutMonitorForTesting: Bool { shortcutMonitor != nil }

    func startRecordingFirstShortcutForTesting() {
        select(tab: 1)
        let dummy = NSButton(title: L("修改"), target: nil, action: nil)
        dummy.tag = 0
        recordShortcut(dummy)
    }

    private func makeShortcutPage() -> NSView {
        let title = UITheme.label(L("快捷键"), font: UITheme.Fonts.title, color: UITheme.Colors.textPrimary)
        title.alignment = .left
        var rows: [NSView] = []
        for (index, action) in ShortcutAction.allCases.enumerated() {
            let name = UITheme.label(action.title, font: UITheme.Fonts.body, color: UITheme.Colors.textPrimary)
            name.alignment = .left
            name.widthAnchor.constraint(equalToConstant: 170).isActive = true
            let key = UITheme.label(ShortcutStore.keyName(ShortcutStore.shared.keyCode(for: action)),
                                    font: UITheme.Fonts.number, color: UITheme.Colors.textSecondary)
            key.alignment = .center
            key.widthAnchor.constraint(equalToConstant: 76).isActive = true
            let button = UITheme.softButton(title: L("修改"), target: self, action: #selector(recordShortcut(_:)))
            button.tag = index
            let row = NSStackView(views: [name, key, button])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = UITheme.Spacing.m
            rows.append(row)
        }
        let reset = UITheme.softButton(title: L("重置快捷键"), target: self, action: #selector(resetShortcuts))
        let hint = UITheme.label(L("菜单栏会显示自定义按键；⌘ 快捷键保持不变。"),
                                 font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        hint.alignment = .left
        var arranged: [NSView] = [title]
        arranged.append(contentsOf: rows)
        arranged.append(contentsOf: [reset, hint])
        let stack = NSStackView(views: arranged)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = UITheme.Spacing.s
        stack.setCustomSpacing(UITheme.Spacing.xl, after: title)
        stack.setCustomSpacing(UITheme.Spacing.l, after: rows.last ?? title)
        return stack
    }

    @objc private func recordShortcut(_ sender: NSButton) {
        let actions = ShortcutAction.allCases
        guard actions.indices.contains(sender.tag) else { return }
        stopShortcutRecording()
        recordingAction = actions[sender.tag]
        recordingButton = sender
        sender.title = L("按下新键…")
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let action = self.recordingAction else { return event }
            // 放行含 ⌘ / ⌃ / ⌥ 的系统快捷键，避免锁死 ⌘W / ⌘Q 等操作
            let blockedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
            if !event.modifierFlags.intersection(blockedModifiers).isEmpty {
                return event
            }
            self.finishRecording(action: action, keyCode: event.keyCode)
            return nil
        }
    }

    private func finishRecording(action: ShortcutAction, keyCode: UInt16) {
        stopShortcutRecording()
        if keyCode == 53 {                    // Esc 取消
            select(tab: 1)
            return
        }
        if !ShortcutStore.shared.setKeyCode(keyCode, for: action) {
            NSSound.beep()
        }
        onShortcutsChanged?()
        select(tab: 1)
    }

    @objc private func resetShortcuts() {
        ShortcutStore.shared.reset()
        onShortcutsChanged?()
        select(tab: 1)
    }

    // MARK: 语言

    private func makeLanguagePage() -> NSView {
        let title = UITheme.label(L("语言"), font: UITheme.Fonts.title, color: UITheme.Colors.textPrimary)
        title.alignment = .left
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: AppLanguage.allCases.map { $0 == .system ? L("跟随系统") : $0.displayName })
        if let index = AppLanguage.allCases.firstIndex(of: Localization.selected) { popup.selectItem(at: index) }
        popup.target = self
        popup.action = #selector(languageChanged)
        popup.font = UITheme.Fonts.body
        popup.setAccessibilityLabel(L("显示语言"))
        let row = formRow(L("显示语言"), popup)
        let hint = UITheme.label(L("切换语言后设置窗口会关闭，重新打开即可看到新语言。"),
                                 font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        hint.alignment = .left
        let stack = NSStackView(views: [title, row, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = UITheme.Spacing.l
        stack.setCustomSpacing(UITheme.Spacing.xl, after: title)
        return stack
    }

    @objc private func languageChanged(_ sender: NSPopUpButton) {
        let languages = AppLanguage.allCases
        guard languages.indices.contains(sender.indexOfSelectedItem) else { return }
        Localization.set(languages[sender.indexOfSelectedItem])
        closeWindow()
        onLanguageChanged?()
    }

    // MARK: 隐私与记录

    private func makePrivacyPage() -> NSView {
        let title = UITheme.label(L("隐私与记录"), font: UITheme.Fonts.title, color: UITheme.Colors.textPrimary)
        title.alignment = .left

        let rememberFolder = NSButton(checkboxWithTitle: L("记住上次打开的文件夹"), target: self, action: #selector(privacyChanged(_:)))
        rememberFolder.tag = 0
        rememberFolder.state = store.rememberLastFolder ? .on : .off
        rememberFolder.font = UITheme.Fonts.body

        let recent = NSButton(checkboxWithTitle: L("记录最近打开的文件/文件夹"), target: self, action: #selector(privacyChanged(_:)))
        recent.tag = 1
        recent.state = store.rememberRecentFiles ? .on : .off
        recent.font = UITheme.Fonts.body

        let restore = NSButton(checkboxWithTitle: L("启动时恢复上次查看的图片"), target: self, action: #selector(privacyChanged(_:)))
        restore.tag = 2
        restore.state = store.restoreLastImage ? .on : .off
        restore.font = UITheme.Fonts.body

        countLabel = UITheme.label(localizedRecentCountText(), font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        countLabel?.alignment = .left

        let clear = UITheme.softButton(title: L("清空浏览记录"), target: self, action: #selector(clearRecords))
        let hint = UITheme.label(L("默认不记录任何浏览路径或历史；只有勾选后才会保存在本机。"),
                                 font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)
        hint.alignment = .left
        let stack = NSStackView(views: [title, rememberFolder, recent, restore, countLabel!, clear, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = UITheme.Spacing.m
        stack.setCustomSpacing(UITheme.Spacing.xl, after: title)
        return stack
    }

    private var countLabel: NSTextField?
    private var thumbnailSizeLabel: NSTextField!

    private func localizedRecentCountText() -> String {
        let format = L("最近记录：%d 条")
        return String(format: format, store.recentFileCount)
    }

    @objc private func privacyChanged(_ sender: NSButton) {
        switch sender.tag {
        case 0: store.rememberLastFolder = sender.state == .on
        case 1: store.rememberRecentFiles = sender.state == .on
        default: store.restoreLastImage = sender.state == .on
        }
        countLabel?.stringValue = localizedRecentCountText()
        onApply?()
    }

    @objc private func clearRecords() {
        store.clearBrowsingRecords()
        countLabel?.stringValue = localizedRecentCountText()
        onApply?()
    }

    // MARK: 自检辅助

    var panelForTesting: NSPanel { panel }
    var tabCountForTesting: Int { tabButtons.count }
    func selectTabForTesting(_ index: Int) { select(tab: index) }

    private weak var backgroundControlForTesting: NSSegmentedControl?

    func setBackgroundForTesting(_ segment: Int) {
        guard let control = backgroundControlForTesting else { return }
        control.selectedSegment = segment
        backgroundChanged(control)
    }

    // MARK: 布局辅助

    private func formRow(_ label: String, _ control: NSView) -> NSStackView {
        let name = UITheme.label(label, font: UITheme.Fonts.body, color: UITheme.Colors.textPrimary)
        name.alignment = .left
        name.widthAnchor.constraint(equalToConstant: 150).isActive = true
        let row = NSStackView(views: [name, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = UITheme.Spacing.m
        return row
    }
}

