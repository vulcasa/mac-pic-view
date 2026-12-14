import AppKit

#if INCLUDE_SELFTEST
extension ViewerController {
    // MARK: 打开方式自检（--opentest：模拟 LaunchServices 发来的 open 事件，验证不会停在欢迎页）

    func runOpenTest(target: URL) -> Int {
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print("\(condition ? "PASS" : "FAIL")  \(label)")
            if !condition { failures += 1 }
        }

        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory)
        let hasImages = isDirectory.boolValue ? !imageURLs(in: target).isEmpty
                                              : supportedImageExtensions.contains(target.pathExtension.lowercased())
        guard exists, hasImages else {
            print("FAIL  路径不存在或没有图片：\(target.path)")
            return 1
        }

        buildMenu()
        // 不先建窗口：模拟 Finder「打开方式」在 applicationDidFinishLaunching 之前送入 open 事件
        application(NSApplication.shared, open: [target])

        guard let window, let welcome = welcomeView, let canvas, model.isLoaded else {
            print("FAIL  打开后图片列表未就绪（可能仍停在欢迎页）")
            return 1
        }
        check(welcome.isHidden, "打开方式打开后欢迎页已隐藏")
        check(!canvas.isHidden, "图片画布可见")
        if isDirectory.boolValue {
            check(window.subtitle == target.path, "窗口副标题显示打开的目录")
        } else {
            check(window.title.contains(target.lastPathComponent), "窗口标题显示打开的文件")
        }
        // 图片现在是后台解码，等它加载完成再断言
        let deadline = Date().addingTimeInterval(2.0)
        while canvas.image == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        check(canvas.image != nil, "画布已加载图片内容")

        print(failures == 0 ? "OPENTEST OK" : "OPENTEST FAILED（\(failures) 项）")
        return failures == 0 ? 0 : 1
    }

    // MARK: 键盘链路自检（--keytest：真实窗口事件分发，验证 ←/→ 真的会切图）

    func runKeyTest(folder: URL) -> Int {
        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print("\(condition ? "PASS" : "FAIL")  \(label)")
            if !condition { failures += 1 }
        }

        // 先预检，避免空目录/坏路径触发 NSAlert 模态框把自检卡住
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue,
              !imageURLs(in: folder).isEmpty else {
            print("FAIL  目录不存在或没有图片：\(folder.path)")
            return 1
        }

        openDirectory(folder)
        guard let window, let view = canvas, model.isLoaded else {
            print("FAIL  窗口/图片列表未就绪")
            return 1
        }
        check(window.firstResponder === view, "图片画布是第一响应者")
        check(window.title.contains("1/\(model.count)"), "初始显示第 1 张")

        func sendKey(_ keyCode: UInt16) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: keyCode
            ) else { return }
            window.sendEvent(event)
        }

        sendKey(124)
        check(model.index == 1, "→ 切到第 2 张")
        sendKey(123)
        check(model.index == 0, "← 回到第 1 张")
        sendKey(123)
        check(model.index == 0, "第 1 张再按 ← 停在第 1 张（不循环）")
        model.select(model.count - 1)
        sendKey(124)
        check(model.index == model.count - 1, "末张再按 → 停在末张（不循环）")
        check(window.title.contains("\(model.index + 1)/\(model.count)"), "窗口标题随切换同步更新")

        print(failures == 0 ? "KEYTEST OK" : "KEYTEST FAILED（\(failures) 项）")
        return failures == 0 ? 0 : 1
    }

    // MARK: 离线截图（--snapshot：把欢迎页/浏览页渲染成 PNG，便于无屏幕录制权限时检查外观）

    func runSnapshot(outputDirectory: String, fixture: URL) -> Int {
        buildMenu()
        showWindowIfNeeded()
        guard let window, let content = window.contentView else {
            print("FAIL  窗口未建立")
            return 1
        }
        window.makeKeyAndOrderFront(nil)
        let output = URL(fileURLWithPath: outputDirectory)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let modes: [(String, AppAppearance)] = [("light", .light), ("dark", .dark)]
        for (folder, appearance) in modes {
            applyAppearanceForTesting(appearance)
            let dir = output.appendingPathComponent(folder)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            func captureView(_ view: NSView, _ name: String) {
                view.layoutSubtreeIfNeeded()
                view.display()
                if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        try? data.write(to: dir.appendingPathComponent(name))
                    }
                }
            }
            func capture(_ name: String) { captureView(content, name) }

            showWelcome()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            capture("welcome.png")

            showAboutAction()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if let aboutContent = aboutPanel?.contentView {
                captureView(aboutContent, "about.png")
            }
            closeAboutAction()

            openDirectory(fixture)
            let deadline = Date().addingTimeInterval(1.2)
            while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            capture("browse.png")

            _ = handleKey(34)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            capture("overlay.png")
            _ = handleKey(34)

            showSettingsAction()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if let settingsContent = settingsWindow?.panelForTesting.contentView {
                captureView(settingsContent, "settings.png")
            }
            settingsWindow?.closeWindow()

            rotateRightAction()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            capture("rotated.png")
            rotateLeftAction()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))

            showExportAction()
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            if let saveContent = saveCopyController?.panelForTesting.contentView {
                captureView(saveContent, "export.png")
            }
            saveCopyController?.cancelForTesting()
        }

        print("已输出：\(output.path)/light|dark/{welcome,about,browse,overlay,settings,rotated,export}.png")
        return 0
    }
}
#endif
