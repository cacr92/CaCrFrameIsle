import Foundation

/// 路径只用于标识和展示。重新访问目录必须通过系统书签。
struct SavedFolder: Identifiable, Equatable, Sendable {
    let id: UUID
    var path: String
    var bookmark: Data?
    var issue: String?

    var name: String { (path as NSString).lastPathComponent }
    var parent: String { (path as NSString).deletingLastPathComponent }

    init(url: URL) {
        id = UUID()
        path = url.standardizedFileURL.path
    }

    // 存储格式不依赖 Swift 类型名，Debug 和混淆后的 Release 共用。
    init?(record: [String: Any]) {
        guard let key = record["id"] as? String, let id = UUID(uuidString: key),
            let path = record["path"] as? String, path.hasPrefix("/"),
            let data = record["bookmark"] as? Data, !data.isEmpty
        else { return nil }
        self.id = id
        self.path = path
        bookmark = data
    }

    var record: [String: Any]? {
        guard let bookmark else { return nil }
        return ["id": id.uuidString, "path": path, "bookmark": bookmark]
    }
}

struct FolderBookmarks: Sendable {
    var create: @Sendable (URL) throws -> Data = { url in
        try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }
    var resolve: @Sendable (Data) throws -> (url: URL, stale: Bool) = { data in
        var stale = false
        let url = try URL(
            resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
            bookmarkDataIsStale: &stale)
        return (url, stale)
    }
}

/// 各窗口共享文件夹列表。当前读取的文件、授权、搜索和选中项始终归窗口所有。
@MainActor @Observable
final class FolderCatalog {
    private static let key = "savedFolders.v1"
    private(set) var entries: [SavedFolder] = []
    private(set) var lastFolder: UUID?
    private let defaults: UserDefaults?
    let bookmarks: FolderBookmarks

    init(defaults: UserDefaults? = nil, bookmarks: FolderBookmarks = FolderBookmarks()) {
        self.defaults = defaults
        self.bookmarks = bookmarks
        guard let value = defaults?.dictionary(forKey: Self.key),
            let records = value["folders"] as? [[String: Any]]
        else { return }
        var ids = Set<UUID>()
        var paths = Set<String>()
        entries = records.compactMap(SavedFolder.init).filter {
            ids.insert($0.id).inserted && paths.insert($0.path).inserted
        }
        if let key = value["active"] as? String {
            lastFolder = entries.first { $0.id.uuidString == key }?.id
        }
    }

    func apply(_ scan: FolderScan, basedOn known: [SavedFolder], restoring: Bool) -> Bool {
        guard !scan.updates.isEmpty else { return true }
        // 另一窗口可能已移除或重新授权了正在解析的目录。
        for update in scan.updates {
            if let old = known.first(where: { $0.id == update.id }), !entries.contains(old) { return false }
        }
        for entry in scan.updates {
            if let index = entries.firstIndex(where: { $0.id == entry.id }) {
                entries[index] = entry
            } else if !entries.contains(where: { $0.path == entry.path }) {
                entries.append(entry)
            }
        }
        if !restoring && !scan.library.items.isEmpty {
            lastFolder = scan.library.folder.flatMap { url in
                entries.first { $0.path == url.standardizedFileURL.path }?.id
            }
        }
        save()
        return true
    }

    func remove(_ entry: SavedFolder) {
        entries.removeAll { $0.id == entry.id }
        if lastFolder == entry.id { lastFolder = nil }
        save()
    }

    private func save() {
        guard let defaults else { return }
        if entries.isEmpty {
            defaults.removeObject(forKey: Self.key)
            return
        }
        var value: [String: Any] = ["folders": entries.compactMap(\.record)]
        value["active"] = lastFolder?.uuidString
        defaults.set(value, forKey: Self.key)
    }
}
