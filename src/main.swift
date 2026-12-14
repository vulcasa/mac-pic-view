import AppKit

#if INCLUDE_SELFTEST
if CommandLine.arguments.contains("--scan") {
    runScan()
    exit(0)
}
if CommandLine.arguments.contains("--selftest") {
    runSelfTest()
    exit(0)
}
if CommandLine.arguments.contains("--keytest") {
    _ = NSApplication.shared
    guard let path = selfTestArgument(after: "--keytest") else {
        FileHandle.standardError.write("用法: PicView --keytest <目录>\n".data(using: .utf8)!)
        exit(2)
    }
    let keyTestController = ViewerController()
    exit(Int32(keyTestController.runKeyTest(folder: URL(fileURLWithPath: path))))
}
if let snapshotIndex = CommandLine.arguments.firstIndex(of: "--snapshot") {
    _ = NSApplication.shared
    let out = CommandLine.arguments.count > snapshotIndex + 1 ? CommandLine.arguments[snapshotIndex + 1] : "/tmp/picview-snapshot"
    let fixture = CommandLine.arguments.count > snapshotIndex + 2 ? CommandLine.arguments[snapshotIndex + 2] : out
    let snapshotController = ViewerController()
    exit(Int32(snapshotController.runSnapshot(outputDirectory: out, fixture: URL(fileURLWithPath: (fixture as NSString).expandingTildeInPath))))
}
if CommandLine.arguments.contains("--info") {
    _ = NSApplication.shared
    guard let path = selfTestArgument(after: "--info") else {
        FileHandle.standardError.write("用法: PicView --info <图片文件>\n".data(using: .utf8)!)
        exit(2)
    }
    let infoController = ViewerController()
    print(infoController.infoSummary(for: URL(fileURLWithPath: path)))
    exit(0)
}
if CommandLine.arguments.contains("--opentest") {
    _ = NSApplication.shared
    guard let path = selfTestArgument(after: "--opentest") else {
        FileHandle.standardError.write("用法: PicView --opentest <图片或目录>\n".data(using: .utf8)!)
        exit(2)
    }
    let openTestController = ViewerController()
    exit(Int32(openTestController.runOpenTest(target: URL(fileURLWithPath: path))))
}
if CommandLine.arguments.contains("--smoke") {
    _ = NSApplication.shared
    guard let path = selfTestArgument(after: "--smoke") else {
        FileHandle.standardError.write("用法: PicView --smoke <目录>\n".data(using: .utf8)!)
        exit(2)
    }
    let smokeController = ViewerController()
    exit(Int32(smokeController.runSmokeTest(fixture: URL(fileURLWithPath: path))))
}
if CommandLine.arguments.contains("--uitest") {
    _ = NSApplication.shared
    guard let path = selfTestArgument(after: "--uitest") else {
        FileHandle.standardError.write("用法: PicView --uitest <目录>\n".data(using: .utf8)!)
        exit(2)
    }
    let uiTestController = ViewerController()
    exit(Int32(uiTestController.runUITest(fixture: URL(fileURLWithPath: path))))
}
#endif

UserDefaults.standard.register(defaults: [
    "NSQuitAlwaysKeepsWindows": false,        // 不恢复上次窗口
    "ApplePersistenceIgnoreState": true,      // 不写窗口状态
])

let application = NSApplication.shared
let controller = ViewerController()
application.delegate = controller
application.setActivationPolicy(.regular)
application.run()
