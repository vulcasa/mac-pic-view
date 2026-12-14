import Foundation

// MARK: - 浏览状态

final class ViewerModel {
    private(set) var files: [URL] = []
    private(set) var index = 0

    var count: Int { files.count }
    var isLoaded: Bool { !files.isEmpty }
    var current: URL? { isLoaded ? files[index] : nil }
    var positionText: String { isLoaded ? "\(index + 1)/\(files.count)" : "0/0" }

    func reset(_ urls: [URL], selecting target: URL? = nil) {
        files = urls
        index = 0
        guard let target else { return }
        let path = target.standardizedFileURL.path
        if let found = files.firstIndex(where: { $0.standardizedFileURL.path == path }) {
            index = found
        }
    }

    func select(_ newIndex: Int) {
        guard isLoaded else { return }
        index = ((newIndex % files.count) + files.count) % files.count
    }

    @discardableResult
    func next() -> URL? {
        guard isLoaded else { return nil }
        if index < files.count - 1 { index += 1 }      // 末尾停住，不循环
        return current
    }

    @discardableResult
    func previous() -> URL? {
        guard isLoaded else { return nil }
        if index > 0 { index -= 1 }                     // 开头停住，不循环
        return current
    }
}

