import Foundation
import UniformTypeIdentifiers

/// 拖放、文件面板和其他应用打开入口共用的本地文件筛选。
enum ExternalOpen {
    static func accepted(
        _ urls: [URL], fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> [URL] {
        var seen = Set<URL>()
        var result: [URL] = []
        for url in urls {
            guard url.isFileURL else { continue }
            let normalized = url.standardizedFileURL
            guard seen.insert(normalized).inserted, fileExists(normalized) else { continue }
            guard let type = try? normalized.resourceValues(forKeys: [.contentTypeKey]).contentType,
                type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .folder)
            else { continue }
            guard let values = try? normalized.resourceValues(forKeys: [.isSymbolicLinkKey]),
                values.isSymbolicLink != true
            else { continue }
            result.append(normalized)
        }
        return result
    }

    @MainActor static func openInBrowser(_ urls: [URL], browser: BrowserModel) {
        for url in accepted(urls) { browser.openExternal(url) }
    }
}
