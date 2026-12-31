import Foundation

/// 路径只用于标识和展示。重新访问目录必须通过系统书签。
struct SavedFolder: Identifiable, Equatable, Sendable {
    let id: UUID
    var path: String
    var bookmark: Data?
    var status: Issue?
    var issue: String? { status?.rawValue }
    var directoryID: String?

    static func identity(of url: URL) -> String? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        guard let values = try? fresh.resourceValues(forKeys: [.volumeUUIDStringKey, .fileIdentifierKey]),
            let volume = values.volumeUUIDString, let number = values.fileIdentifier, number != 0
        else { return nil }
        return "\(volume)/\(number)"
    }

    enum Issue: String, Sendable {
        case empty = "没有找到图片或视频"
        case incomplete = "部分子文件夹无法访问"
        case unavailable = "无法访问文件夹"
        case notSaved = "未保存访问权限"

        var label: String {
            switch self {
            case .empty: "没有图片或视频"
            case .unavailable: "无法访问"
            case .notSaved, .incomplete: rawValue
            }
        }

        var guidance: String {
            switch self {
            case .empty: "已检查所选文件夹及其子文件夹。请选择包含图片或视频的文件夹。"
            case .incomplete: "请检查子文件夹的读取权限，或重新连接磁盘后刷新。"
            case .unavailable: "请确认磁盘已连接，或重新添加这个文件夹。"
            case .notSaved: "下次打开应用时可能需要重新添加这个文件夹。"
            }
        }
    }

    var name: String { (path as NSString).lastPathComponent }
    var parent: String { (path as NSString).deletingLastPathComponent }
    fileprivate var directory: URL { URL(filePath: path, directoryHint: .isDirectory) }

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
        directoryID = record["directoryID"] as? String
    }

    var record: [String: Any]? {
        guard let bookmark else { return nil }
        var value: [String: Any] = ["id": id.uuidString, "path": path, "bookmark": bookmark]
        value["directoryID"] = directoryID
        return value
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
    let dragScope = UUID()
    private(set) var entries: [SavedFolder] = [] {
        didSet { updateNames() }
    }
    private var names: [URL: String] = [:]
    // 仅缓存已扫描的目录结构，切换根目录后仍能导航。不写入书签，也不持有媒体或访问对象。
    private(set) var trees: [String: FolderTree] = [:]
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
        updateNames()
        if let key = value["active"] as? String {
            lastFolder = entries.first { $0.id.uuidString == key }?.id
        }
    }

    // 侧栏与打开菜单包含离线目录，仅在列表变化时按路径计算，不访问磁盘。
    private func updateNames() {
        names = MediaLibrary.sourceNames(for: Set(entries.map(\.directory)))
    }

    func displayName(for entry: SavedFolder) -> String {
        names[entry.directory] ?? entry.name
    }

    // 单目录刷新沿用窗口的访问权限，只更新仍匹配的临时状态，不重写授权或启动位置。
    private func refreshStatus(_ library: MediaLibrary, basedOn known: [SavedFolder]) {
        guard let url = library.folder, let source = library.sources.first,
            let prior = known.first(where: { $0.id == source.entry.id }),
            prior.path == url.standardizedFileURL.path, prior.directoryID == source.entry.directoryID,
            let index = entries.firstIndex(of: prior)
        else { return }
        // 没有可读媒体时窗口仍在使用旧快照，仅更新访问状态。
        if !library.items.isEmpty { trees[prior.path] = source.contents.tree }
        let status = source.contents.issue
        if prior.status != .notSaved && prior.status != status { entries[index].status = status }
    }

    func containsAll(_ saved: [SavedFolder]) -> Bool {
        if saved.count == 1, let entry = saved.first { return entries.contains(entry) }
        let current = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        return saved.allSatisfy { current[$0.id] == $0 }
    }

    func apply(_ scan: FolderScan, basedOn known: [SavedFolder], rememberSelection: Bool) -> MediaLibrary? {
        guard !scan.updates.isEmpty else {
            refreshStatus(scan.library, basedOn: known)
            return scan.library
        }
        // 完整刷新且其他窗口没有动过快照时，顺序与路径已唯一，无需重建冲突索引。
        func sameLocation(_ left: SavedFolder, _ right: SavedFolder) -> Bool {
            left.id == right.id && left.path == right.path
        }
        if scan.aliases.isEmpty, known == entries, scan.updates.elementsEqual(known, by: sameLocation) {
            commit(scan.updates, aliases: [:], scan: scan, rememberSelection: rememberSelection)
            return scan.library
        }
        // 另一窗口可能已移除或重新授权了正在解析的目录。
        let changed = Set(scan.updates.map(\.id)).union(scan.aliases.keys)
        guard containsAll(known.filter { changed.contains($0.id) }) else { return nil }
        var next = entries.filter { scan.aliases[$0.id] == nil }
        var positions = Dictionary(uniqueKeysWithValues: next.indices.map { (next[$0].id, $0) })
        let originalIDs = Set(known.map(\.id))
        // 同一新路径可由两个窗口同时首次打开。沿用先登记的授权，不覆盖已移除或重新授权的旧记录。
        let knownPaths = Set(known.map(\.path))
        let added = Dictionary(
            uniqueKeysWithValues: next.filter { !knownPaths.contains($0.path) }.map { ($0.path, $0) })
        var aliases = scan.aliases
        var adopted = [UUID: SavedFolder]()
        for entry in scan.updates {
            if let current = added[entry.path], current.id != entry.id {
                guard !originalIDs.contains(entry.id), current.directoryID == entry.directoryID
                else { return nil }
                adopted[entry.id] = current
                aliases[entry.id] = current.id
                continue
            }
            if let index = positions[entry.id] {
                next[index] = entry
            } else {
                positions[entry.id] = next.count
                next.append(entry)
            }
        }
        guard Set(next.map(\.path)).count == next.count else { return nil }
        commit(next, aliases: aliases, scan: scan, rememberSelection: rememberSelection)
        var library = scan.library
        if !adopted.isEmpty { library.adoptEntries(adopted) }
        return library
    }

    private func commit(_ next: [SavedFolder], aliases: [UUID: UUID], scan: FolderScan, rememberSelection: Bool) {
        let changedEntries = next != entries
        let previousFolder = lastFolder
        if changedEntries {
            entries = next
            let paths = Set(next.map(\.path))
            trees = trees.filter { paths.contains($0.key) }
        }
        // 一次提交整组目录树。窗口仍持有但已从目录列表移除的来源不能重新登记。
        let sources = scan.library.sources
        if sources.elementsEqual(scan.updates, by: { $0.entry.path == $1.path }) {
            trees.merge(sources.lazy.map { ($0.entry.path, $0.contents.tree) }) { _, tree in tree }
        } else {
            let updated = Set(scan.updates.map(\.path))
            for source in sources where updated.contains(source.entry.path) {
                trees[source.entry.path] = source.contents.tree
            }
        }
        if let previous = lastFolder, let replacement = aliases[previous] { lastFolder = replacement }
        if rememberSelection && !scan.library.items.isEmpty {
            lastFolder = scan.library.folder == nil ? nil : scan.updates.first.map { aliases[$0.id] ?? $0.id }
        }
        if changedEntries || previousFolder != lastFolder { save() }
    }

    // 使用放下时的标识重新查位置，避免其他窗口的添加、移除或排序使旧下标失效。
    @discardableResult
    func move(_ id: UUID, to target: UUID) -> Bool {
        guard id != target, let from = entries.firstIndex(where: { $0.id == id }),
            let destination = entries.firstIndex(where: { $0.id == target })
        else { return false }
        var next = entries
        let moved = next.remove(at: from)
        next.insert(moved, at: destination)
        entries = next
        save()
        return true
    }

    @discardableResult
    func move(_ id: UUID, by step: Int) -> Bool {
        guard step == -1 || step == 1, let index = entries.firstIndex(where: { $0.id == id }),
            entries.indices.contains(index + step)
        else { return false }
        return move(id, to: entries[index + step].id)
    }

    func remove(_ entry: SavedFolder) {
        trees[entry.path] = nil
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
