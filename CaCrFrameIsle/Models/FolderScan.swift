import Foundation

/// 在后台逐个解析书签、读取当前层级。只有仍有效的窗口请求可以提交结果。
struct FolderScan: Sendable {
    let library: MediaLibrary
    var updates: [SavedFolder] = []
    var aliases: [UUID: UUID] = [:]
    var arrivals = Set<URL>()
    var departures = Set<URL>()

    static func read(
        _ request: BrowserModel.OpenRequest, known: [SavedFolder], bookmarks: FolderBookmarks
    ) async throws -> Self {
        if let previous = request.refreshing, !previous.combined {
            var result = try await Self(library: MediaLibrary.read(request.urls, refreshing: previous))
            if request.automatic {
                var removed = Set(previous.items.map(\.url))
                for item in result.library.items {
                    try Task.checkCancellation()
                    if removed.remove(item.url) == nil, item.kind == .photo, item.cloud == .local {
                        result.arrivals.insert(item.url)
                    }
                }
                result.departures = removed
            }
            return result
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
        var result = try scan(
            targets, known: known, picked: picked, bookmarks: bookmarks, id: request.refreshing?.id)
        if request.restoring, result.library.items.isEmpty, targets.count == 1, known.count > 1 {
            let others = known.filter { $0.id != targets.first?.id && result.aliases[$0.id] == nil }
            let fallback = try scan(others, known: others, picked: [:], bookmarks: bookmarks, id: nil)
            result = Self(
                library: fallback.library, updates: result.updates + fallback.updates,
                aliases: result.aliases.merging(fallback.aliases) { first, _ in first })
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
        _ targets: [SavedFolder], known: [SavedFolder], picked: [String: URL], bookmarks: FolderBookmarks,
        id: UUID?
    ) throws -> Self {
        var updates = [SavedFolder]()
        var items = [MediaItem]()
        var seen = [String: Int]()
        var aliases = [UUID: UUID]()
        var folder: URL?
        for var entry in targets {
            try Task.checkCancellation()
            entry.issue = nil
            do {
                let (url, renew) = try resolve(entry, picked: picked, bookmarks: bookmarks)
                let access = MediaFile(url)
                let path = url.standardizedFileURL.path
                if let index = seen[path] {
                    aliases[entry.id] = updates[index].id
                    let needsBookmark = updates[index].issue == saveIssue || picked[entry.path] != nil
                    let candidate = validBookmark(entry, access: access, renew: renew, bookmarks: bookmarks)
                    if needsBookmark, let bookmark = candidate {
                        updates[index].bookmark = bookmark
                        if updates[index].issue == saveIssue { updates[index].issue = nil }
                    }
                    continue
                }
                let files = try MediaLibrary.contents(of: access)
                seen[path] = updates.count
                entry.path = path
                entry.directoryID = SavedFolder.identity(of: url)
                if let bookmark = validBookmark(entry, access: access, renew: renew, bookmarks: bookmarks) {
                    entry.bookmark = bookmark
                } else {
                    entry.issue = saveIssue
                }
                if files.isEmpty && entry.issue == nil { entry.issue = "当前层级没有图片或视频" }
                items += files
                folder = url
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                entry.issue = "无法访问，请连接磁盘或重新添加"
            }
            updates.append(entry)
        }
        try Task.checkCancellation()
        let combined = updates.count > 1
        let library = MediaLibrary(
            id: id ?? UUID(), items: items, folder: combined ? nil : folder, combined: combined)
        var result = Self(library: library, updates: updates, aliases: aliases)
        result.checkMoves(known: known, bookmarks: bookmarks)
        return result
    }

    private static let saveIssue = "无法保存授权，请重新添加"

    private static func validBookmark(
        _ entry: SavedFolder, access: MediaFile, renew: Bool, bookmarks: FolderBookmarks
    ) -> Data? {
        if !renew { return entry.bookmark }
        return try? withExtendedLifetime(access) { try bookmarks.create(access.url) }
    }

    // 单独打开已移动的目录时，只复核与新路径冲突的那个书签，不扫描其他目录。
    private mutating func checkMoves(known: [SavedFolder], bookmarks: FolderBookmarks) {
        for index in updates.indices {
            let entry = updates[index]
            guard let original = known.first(where: { $0.id == entry.id }), original.path != entry.path,
                let other = known.first(where: { $0.path == entry.path }), aliases[other.id] == nil
            else { continue }
            if let scanned = updates.first(where: { $0.id == other.id }) {
                if scanned.path == entry.path { updates[index] = original }
                continue
            }
            guard let (url, stale) = try? Self.resolve(other, picked: [:], bookmarks: bookmarks),
                url.standardizedFileURL.path == entry.path
            else {
                updates[index] = original
                continue
            }
            aliases[other.id] = entry.id
            if entry.issue == Self.saveIssue && !stale {
                updates[index].bookmark = other.bookmark
                updates[index].issue = nil
            }
        }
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
