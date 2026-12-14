import AppKit

/// 关于面板控制器：负责展示版本、构建号、构建时间、GitHub 链接与复制版本信息
final class AboutPanelController: NSObject {
    private(set) var panel: NSPanel?

    var bundleShortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.3.0"
    }

    var bundleBuildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "30"
    }

    var buildTimeText: String {
        (Bundle.main.object(forInfoDictionaryKey: "PicViewBuildTime") as? String) ?? "开发构建"
    }

    private var gitCommitText: String {
        (Bundle.main.object(forInfoDictionaryKey: "PicViewGitCommit") as? String) ?? ""
    }

    private var gitHubURLString: String {
        (Bundle.main.object(forInfoDictionaryKey: "PicViewGitHub") as? String) ?? "https://github.com/vulcasa/mac-pic-view"
    }

    private func versionLineText(_ version: String, _ build: String) -> String {
        Localization.isChinese
            ? "\(L("版本")) \(version)（build \(build)）"
            : "\(L("版本")) \(version) (build \(build))"
    }

    private func labelLineText(_ label: String, _ value: String) -> String {
        Localization.isChinese ? "\(label)：\(value)" : "\(label): \(value)"
    }

    func versionSummaryText() -> String {
        let appName = (Localization.resolved == .zhHans || Localization.resolved == .zhHant) ? "看图 PicView" : "PicView"
        var lines = [
            appName,
            versionLineText(bundleShortVersion, bundleBuildNumber),
            labelLineText(L("构建时间"), buildTimeText),
            labelLineText("GitHub", gitHubURLString),
        ]
        if !gitCommitText.isEmpty, gitCommitText != "unknown" {
            lines.insert(labelLineText(L("提交"), gitCommitText), at: 3)
        }
        return lines.joined(separator: "\n")
    }

    func show() {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }

        let width: CGFloat = UITheme.Size.panelWidth
        let height: CGFloat = 448
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = L("关于")
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.center()

        let content = ThemedBackgroundView(frame: NSRect(x: 0, y: 0, width: width, height: height))

        let iconView = NSImageView()
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 96).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let appName = (Localization.resolved == .zhHans || Localization.resolved == .zhHant)
            ? "看图 PicView" : "PicView"
        let nameLabel = UITheme.label(appName, font: UITheme.Fonts.display, color: UITheme.Colors.textPrimary)
        let versionLabel = UITheme.label(versionLineText(bundleShortVersion, bundleBuildNumber),
                                         font: UITheme.Fonts.body, color: UITheme.Colors.textSecondary)
        let buildLabel = UITheme.label(labelLineText(L("构建时间"), buildTimeText),
                                       font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary)

        let githubButton = NSButton(title: gitHubURLString.replacingOccurrences(of: "https://", with: ""),
                                    target: self, action: #selector(openGitHubAction))
        githubButton.isBordered = false
        githubButton.font = UITheme.Fonts.body
        githubButton.contentTintColor = UITheme.Colors.accent
        githubButton.toolTip = L("在浏览器中打开 GitHub")
        githubButton.translatesAutoresizingMaskIntoConstraints = false

        let copyButton = UITheme.softButton(title: L("复制版本信息"), target: self, action: #selector(copyVersionInfoAction))
        let okButton = UITheme.primaryButton(title: L("好"), target: self, action: #selector(closeAboutAction))
        let buttonRow = NSStackView(views: [copyButton, okButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = UITheme.Spacing.s
        buttonRow.alignment = .centerY

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(equalToConstant: 240).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true

        var arranged: [NSView] = [iconView, nameLabel, versionLabel, buildLabel]
        if !gitCommitText.isEmpty, gitCommitText != "unknown" {
            arranged.append(UITheme.label(labelLineText(L("提交"), gitCommitText), font: UITheme.Fonts.caption, color: UITheme.Colors.textTertiary))
        }
        arranged.append(contentsOf: [divider, githubButton, buttonRow])

        let stack = NSStackView(views: arranged)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = UITheme.Spacing.s
        stack.setCustomSpacing(UITheme.Spacing.l, after: iconView)
        stack.setCustomSpacing(UITheme.Spacing.xs, after: nameLabel)
        stack.setCustomSpacing(2, after: versionLabel)
        stack.setCustomSpacing(UITheme.Spacing.l, after: divider)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor, constant: -8),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: width - 48),
        ])
        panel.contentView = content
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.orderOut(nil)
    }

    func invalidate() {
        panel?.orderOut(nil)
        panel = nil
    }

    @objc func openGitHubAction() {
        guard let url = URL(string: gitHubURLString) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc func copyVersionInfoAction() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(versionSummaryText(), forType: .string)
    }

    @objc func closeAboutAction() {
        close()
    }
}
