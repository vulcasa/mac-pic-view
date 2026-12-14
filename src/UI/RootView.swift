import AppKit

// MARK: - 窗口根视图（白底、接收拖拽）

final class RootView: NSView {
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)
        registerForDraggedTypes([.fileURL])
    }

    func refreshAppearance() {
        layer?.backgroundColor = UITheme.cgColor(UITheme.Colors.background)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
        onAppearanceChanged?()
    }

    var onAppearanceChanged: (() -> Void)?

    required init?(coder: NSCoder) { fatalError("不支持从 nib 加载") }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {                       // 欢迎页按 Esc 退出
            NSApp.terminate(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }
}

