import Foundation

extension BrowserModel {
    enum Picker {
        case files, folder
    }

    struct OpenRequest: Identifiable, Sendable {
        let id = UUID()
        let urls: [URL]
        var refreshing: MediaLibrary?
        var automatic = false
        var directories = false
        var external = false
        var saved: [SavedFolder]?
        var restoring = false
        var branchPath: String?
        var photo: MediaItem.PreviewID?
    }
}

/// 在后台逐个解析书签、读取目录树。只有仍有效的窗口请求可以提交结果。
struct FolderScan: Sendable {
    let library: MediaLibrary
    var updates: [SavedFolder] = []
    var aliases: [UUID: UUID] = [:]
    var selectionIssue: String?
    var arrivals = Set<URL>()
    var departures = Set<URL>()

    static func read(
        _ request: BrowserModel.OpenRequest, known: [SavedFolder], bookmarks: FolderBookmarks
    ) async throws -> Self {
        if let previous = request.refreshing {
            if previous.combined { return try refresh(previous, known: known, bookmarks: bookmarks) }
            return try await refreshFolder(previous, urls: request.urls, automatic: request.automatic)
        }
        if request.external, request.urls.count > 1 {
            return try await readExternal(request.urls, known: known, bookmarks: bookmarks)
        }
        if request.saved == nil && !request.directories && !isDirectory(request.urls.first) {
            return try await Self(library: MediaLibrary.read(request.urls))
        }
        return try readFolders(request, known: known, bookmarks: bookmarks)
    }

    private static func readFolders(
        _ request: BrowserModel.OpenRequest, known: [SavedFolder], bookmarks: FolderBookmarks,
        includeHistory: Bool = true
    ) throws -> Self {
        let byPath = request.urls.isEmpty ? [:] : Dictionary(uniqueKeysWithValues: known.map { ($0.path, $0) })
        var picked: [String: URL] = [:]
        var targets = request.saved ?? []
        for url in request.urls {
            guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
            let path = url.standardizedFileURL.path
            if picked.updateValue(url, forKey: path) == nil {
                targets.append(byPath[path] ?? SavedFolder(url: url))
            }
        }
        if picked.count == 1, let url = picked.values.first {
            if let moved = movedFolder(at: url, known: known, bookmarks: bookmarks) { targets = [moved] }
        } else if picked.count > 1 && includeHistory {
            // 合并浏览会解析全部已有书签，扫描时按实际路径合并并采用本次授权。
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
        return result.checkingSelection(picked)
    }

    // 单选新路径时不扫描其他目录。文件标识仅用于缩小范围，必须由旧书签确认改名。
    private static func movedFolder(
        at url: URL, known: [SavedFolder], bookmarks: FolderBookmarks
    ) -> SavedFolder? {
        let path = url.standardizedFileURL.path
        guard !known.isEmpty, !known.contains(where: { $0.path == path }) else { return nil }
        let access = MediaFile(url)
        let identity = withExtendedLifetime(access) { SavedFolder.identity(of: url) }
        for var entry in known {
            // 旧版本记录和部分文件系统没有目录标识，仍以无界面、无挂载的解析结果为准。
            if let identity, let previous = entry.directoryID, identity != previous { continue }
            guard let (resolved, _) = try? resolve(entry, picked: [:], bookmarks: bookmarks),
                resolved.standardizedFileURL.path == path
            else { continue }
            entry.path = path
            return entry
        }
        return nil
    }

    // 多选会同时扫描历史目录。只有本次所选目录提供了媒体才切换浏览内容。
    private func checkingSelection(_ picked: [String: URL]) -> Self {
        guard picked.count > 1 else { return self }
        for source in library.sources where !source.contents.items.isEmpty {
            if picked[source.entry.path] != nil { return self }
        }
        let issue = updates.first { picked[$0.path] != nil }?.issue
        return Self(
            library: MediaLibrary(id: library.id, items: [], folder: nil, sources: library.sources),
            updates: updates, aliases: aliases,
            selectionIssue: issue ?? "所选文件夹及其子文件夹中没有可浏览的图片或视频。")
    }

    private static func refreshFolder(
        _ previous: MediaLibrary, urls: [URL], automatic: Bool
    ) async throws -> Self {
        var result = try await Self(library: MediaLibrary.read(urls, refreshing: previous))
        if !automatic { result.selectionIssue = result.library.sources.first?.contents.issue?.rawValue }
        if automatic {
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

    // 仍在列表的来源沿用当前书签。其他窗口移除的目录只使用本窗口持有的访问对象，不再登记。
    private static func refresh(
        _ previous: MediaLibrary, known: [SavedFolder], bookmarks: FolderBookmarks
    ) throws -> Self {
        let registered = Dictionary(uniqueKeysWithValues: known.map { ($0.id, $0) })
        var retained = [UUID: MediaFile]()
        var targets = [SavedFolder]()
        for source in previous.sources {
            if let current = registered[source.entry.id], current.bookmark != nil || source.access == nil {
                targets.append(current)
            } else if let access = source.access {
                targets.append(source.entry)
                retained[source.entry.id] = access
            }
        }
        return try scan(
            targets, known: known, picked: [:], bookmarks: bookmarks, id: previous.id, retained: retained)
    }

    private static func isDirectory(_ url: URL?) -> Bool {
        guard let url, url.isFileURL else { return false }
        let access = MediaFile(url)
        return withExtendedLifetime(access) {
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
    }

    private static func open(
        _ entry: SavedFolder, retained: [UUID: MediaFile], picked: [String: URL], bookmarks: FolderBookmarks
    ) throws -> (MediaFile, Bool) {
        if let access = retained[entry.id] { return (access, false) }
        let (url, renew) = try resolve(entry, picked: picked, bookmarks: bookmarks)
        return (MediaFile(url), renew)
    }

    private static func scan(
        _ targets: [SavedFolder], known: [SavedFolder], picked: [String: URL], bookmarks: FolderBookmarks,
        id: UUID?, retained: [UUID: MediaFile] = [:]
    ) throws -> Self {
        var updates = [SavedFolder]()
        var contents = [UUID: FolderTree.Contents]()
        var seen = [String: Int]()
        var aliases = [UUID: UUID]()
        var accesses = [UUID: MediaFile]()
        for var entry in targets {
            try Task.checkCancellation()
            entry.status = nil
            do {
                let (access, renew) = try open(entry, retained: retained, picked: picked, bookmarks: bookmarks)
                let url = access.url
                let path = url.standardizedFileURL.path
                if let index = seen[path] {
                    if retained[entry.id] != nil || retained[updates[index].id] != nil { continue }
                    aliases[entry.id] = updates[index].id
                    let candidate = validBookmark(entry, access: access, renew: renew, bookmarks: bookmarks)
                    merge(candidate, into: &updates[index], picked: picked[entry.path] != nil)
                    continue
                }
                let files = try MediaLibrary.contents(of: access)
                accesses[entry.id] = access
                seen[path] = updates.count
                entry.path = path
                entry.directoryID = SavedFolder.identity(of: url)
                if let bookmark = validBookmark(entry, access: access, renew: renew, bookmarks: bookmarks) {
                    entry.bookmark = bookmark
                } else {
                    entry.status = .notSaved
                }
                if entry.status == nil { entry.status = files.issue }
                contents[entry.id] = files
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                entry.status = .unavailable
            }
            updates.append(entry)
        }
        try Task.checkCancellation()
        let sources = updates.map {
            MediaLibrary.Source(
                entry: $0, access: accesses[$0.id] ?? retained[$0.id],
                contents: contents[$0.id] ?? FolderTree.Contents())
        }
        let library = MediaLibrary(id: id ?? UUID(), sources: sources)
        updates.removeAll { retained[$0.id] != nil }
        var result = Self(library: library, updates: updates, aliases: aliases)
        result.checkMoves(known: known, bookmarks: bookmarks)
        return result
    }

    private static func merge(_ data: Data?, into entry: inout SavedFolder, picked: Bool) {
        guard let data, entry.status == .notSaved || picked else { return }
        entry.bookmark = data
        if entry.status == .notSaved { entry.status = nil }
    }

    private static func validBookmark(
        _ entry: SavedFolder, access: MediaFile, renew: Bool, bookmarks: FolderBookmarks
    ) -> Data? {
        if !renew { return entry.bookmark }
        return try? withExtendedLifetime(access) { try bookmarks.create(access.url) }
    }

    // 单独打开已移动的目录时，只复核与新路径冲突的那个书签，不扫描其他目录。
    private mutating func checkMoves(known: [SavedFolder], bookmarks: FolderBookmarks) {
        guard !known.isEmpty else { return }
        let originals = Dictionary(uniqueKeysWithValues: known.map { ($0.id, $0) })
        let byPath = Dictionary(uniqueKeysWithValues: known.map { ($0.path, $0) })
        let positions = Dictionary(uniqueKeysWithValues: updates.indices.map { (updates[$0].id, $0) })
        for index in updates.indices {
            let entry = updates[index]
            guard let original = originals[entry.id], original.path != entry.path,
                let other = byPath[entry.path], aliases[other.id] == nil
            else { continue }
            if let position = positions[other.id] {
                if updates[position].path == entry.path { updates[index] = original }
                continue
            }
            guard let (url, stale) = try? Self.resolve(other, picked: [:], bookmarks: bookmarks),
                url.standardizedFileURL.path == entry.path
            else {
                updates[index] = original
                continue
            }
            aliases[other.id] = entry.id
            if entry.status == .notSaved && !stale {
                updates[index].bookmark = other.bookmark
                updates[index].status = nil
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

extension FolderScan {
    private static func readExternal(
        _ urls: [URL], known: [SavedFolder], bookmarks: FolderBookmarks
    ) async throws -> Self {
        var folders = [URL]()
        var files = [URL]()
        for url in urls {
            try Task.checkCancellation()
            if isDirectory(url) { folders.append(url) } else { files.append(url) }
        }
        guard !folders.isEmpty else { return try await Self(library: MediaLibrary.read(files)) }
        let request = BrowserModel.OpenRequest(urls: folders, directories: true)
        let scan = try readFolders(request, known: known, bookmarks: bookmarks, includeHistory: files.isEmpty)
        guard !files.isEmpty else { return scan }

        // 混合选择只展开本批目录。独立文件不登记书签，目录项继续持有原始授权。
        var groups = [String: [MediaItem]]()
        for source in scan.library.sources { groups[source.entry.path] = source.contents.items }
        let direct = try await MediaLibrary.read(files)
        for item in direct.items { groups[item.url.standardizedFileURL.path] = [item] }
        var items = [MediaItem]()
        var seen = Set<String>()
        for url in urls {
            try Task.checkCancellation()
            guard let group = groups.removeValue(forKey: url.standardizedFileURL.path) else { continue }
            for item in group {
                try Task.checkCancellation()
                if seen.insert(item.url.standardizedFileURL.path).inserted { items.append(item) }
            }
        }
        let library = MediaLibrary(id: scan.library.id, items: items, folder: nil, sources: scan.library.sources)
        return Self(library: library, updates: scan.updates, aliases: scan.aliases)
    }
}

extension BrowserModel {
    func reportNoResults(_ scan: FolderScan) {
        let combined = scan.selectionIssue == nil && scan.updates.count > 1
        if combined && scan.updates.contains(where: { $0.status == .unavailable }) {
            reportError("没有可浏览的文件", message: "请查看侧栏中的文件夹状态。重新连接磁盘后，点按文件夹重试。")
        } else if let title = scan.selectionIssue ?? scan.updates.first?.issue {
            let issue = SavedFolder.Issue(rawValue: title) ?? .empty
            reportError(title, message: issue.guidance)
        } else if scan.library.folder != nil || scan.library.combined {
            reportError(SavedFolder.Issue.empty.rawValue, message: SavedFolder.Issue.empty.guidance)
        } else {
            reportError("没有可打开的文件", message: "请选择可读取的图片或视频。")
        }
    }
}

extension MediaLibrary {
    static func read(_ urls: [URL], refreshing previous: Self? = nil) async throws -> Self {
        guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        if let previous {
            guard urls.count == 1, previous.folder == urls.first else { throw CocoaError(.fileReadUnknown) }
        }
        let first = previous?.items.first?.folderAccess ?? MediaFile(urls[0])
        let directory =
            urls.count == 1 && (try? first.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        if previous != nil && !directory { throw CocoaError(.fileReadNoSuchFile) }
        if directory {
            let contents = try contents(of: first)
            let entry = previous?.sources.first?.entry ?? SavedFolder(url: first.url)
            let source = Source(entry: entry, access: first, contents: contents)
            return Self(id: previous?.id ?? UUID(), sources: [source])
        }
        var items: [MediaItem] = []
        var seen = Set<URL>()
        for url in urls {
            try Task.checkCancellation()
            if seen.insert(url).inserted, let item = inspect(url, folder: nil) { items.append(item) }
        }
        try Task.checkCancellation()
        return Self(id: UUID(), items: items, folder: nil)
    }

    // 直接打开的文件只复核这一项。即使原路径变成目录，也不能转入目录扫描。
    func reloading(_ photo: MediaItem.PreviewID, revision: UUID) async -> Self? {
        guard folder == nil, !combined,
            let index = items.firstIndex(where: { $0.previewID == photo }),
            items[index].kind == .photo, items[index].folderAccess == nil, !Task.isCancelled
        else { return nil }
        var url = photo.url
        url.removeAllCachedResourceValues()
        let access = MediaFile(url)
        defer { withExtendedLifetime(access) {} }
        guard let current = Self.inspect(url, folder: nil, revision: revision), current.kind == .photo,
            await current.cloud.canRead(url), !Task.isCancelled
        else { return nil }
        var refreshed = items
        refreshed[index] = current
        return Self(id: id, items: refreshed, folder: nil, sources: sources)
    }
}
