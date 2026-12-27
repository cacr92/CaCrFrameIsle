import Foundation

/// 在后台逐个解析书签、读取当前层级。只有仍有效的窗口请求可以提交结果。
struct FolderScan: Sendable {
    let library: MediaLibrary
    var updates: [SavedFolder] = []

    static func read(
        _ request: BrowserModel.OpenRequest, known: [SavedFolder], bookmarks: FolderBookmarks
    ) async throws -> Self {
        if let previous = request.refreshing, !previous.combined {
            return try await Self(library: MediaLibrary.read(request.urls, refreshing: previous))
        }
        if request.saved == nil && !request.directories && !isDirectory(request.urls.first) {
            return try await Self(library: MediaLibrary.read(request.urls))
        }
        var picked: [String: URL] = [:]
        var targets = request.saved ?? []
        for url in request.urls {
            guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
            let path = url.standardizedFileURL.path
            if picked.updateValue(url, forKey: path) == nil {
                targets.append(known.first { $0.path == path } ?? SavedFolder(url: url))
            }
        }
        if picked.count > 1 {
            let existing = Set(known.map(\.id))
            targets = known + targets.filter { !existing.contains($0.id) }
        }
        var result = try scan(targets, picked: picked, bookmarks: bookmarks, id: request.refreshing?.id)
        if request.restoring, result.library.items.isEmpty, targets.count == 1, known.count > 1 {
            let others = known.filter { $0.id != targets.first?.id }
            let fallback = try scan(others, picked: [:], bookmarks: bookmarks, id: nil)
            result = Self(library: fallback.library, updates: result.updates + fallback.updates)
        }
        return result
    }

    private static func isDirectory(_ url: URL?) -> Bool {
        guard let url, url.isFileURL else { return false }
        let access = MediaFile(url)
        return withExtendedLifetime(access) {
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
    }

    private static func scan(
        _ targets: [SavedFolder], picked: [String: URL], bookmarks: FolderBookmarks, id: UUID?
    ) throws -> Self {
        var updates = [SavedFolder]()
        var items = [MediaItem]()
        var seen = Set<String>()
        var folder: URL?
        for var entry in targets {
            try Task.checkCancellation()
            entry.issue = nil
            do {
                let (url, renew) = try resolve(entry, picked: picked, bookmarks: bookmarks)
                let access = MediaFile(url)
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                let files = try MediaLibrary.contents(of: access)
                entry.path = path
                if renew {
                    do {
                        entry.bookmark = try withExtendedLifetime(access) { try bookmarks.create(url) }
                    } catch {
                        entry.issue = "无法保存授权，请重新添加"
                    }
                }
                if files.isEmpty && entry.issue == nil { entry.issue = "当前层级没有图片或视频" }
                items += files
                if targets.count == 1 { folder = url }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                entry.issue = "无法访问，请连接磁盘或重新添加"
            }
            updates.append(entry)
        }
        try Task.checkCancellation()
        let library = MediaLibrary(id: id ?? UUID(), items: items, folder: folder, combined: targets.count > 1)
        return Self(library: library, updates: updates)
    }

    private static func resolve(
        _ entry: SavedFolder, picked: [String: URL], bookmarks: FolderBookmarks
    ) throws -> (URL, Bool) {
        if let url = picked[entry.path] { return (url, true) }
        guard let data = entry.bookmark else { throw CocoaError(.fileReadNoPermission) }
        let (url, stale) = try bookmarks.resolve(data)
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        return (url, stale || url.standardizedFileURL.path != entry.path)
    }
}
