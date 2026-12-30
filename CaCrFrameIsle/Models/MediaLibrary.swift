import Foundation
import UniformTypeIdentifiers

enum MediaKind: String, CaseIterable, Sendable {
    case photo = "图片"
    case movie = "视频"

    init?(_ type: UTType) {
        if type.conforms(to: .image) {
            self = .photo
        } else if type.conforms(to: .movie) {
            self = .movie
        } else {
            return nil
        }
    }
}

enum CloudState: Hashable, Sendable {
    case local, current, stale, notDownloaded, unknown

    init(ubiquitous: Bool?, status: URLUbiquitousItemDownloadingStatus?) {
        guard ubiquitous == true else {
            self = .local
            return
        }
        switch status {
        case .notDownloaded: self = .notDownloaded
        case .downloaded: self = .stale
        case .current: self = .current
        default: self = .unknown
        }
    }

    static let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]

    var readable: Bool { self != .notDownloaded && self != .unknown }

    // 已知是云端项目时，缺失标记不能作为已转为本地文件的证据。
    static func rechecked(ubiquitous: Bool?, status: URLUbiquitousItemDownloadingStatus?) -> Self {
        if ubiquitous == false { return .local }
        return Self(ubiquitous: true, status: status)
    }

    func availability(
        _ url: URL, recheck: @Sendable (URL) -> Self = CloudState.readStatus
    ) async -> Self {
        guard self == .current || self == .stale else { return self }
        return Task.isCancelled ? .unknown : recheck(url)
    }

    static func readStatus(_ url: URL) -> Self {
        var fresh = url
        for key in Self.keys { fresh.removeCachedResourceValue(forKey: key) }
        let values = try? fresh.resourceValues(forKeys: Self.keys)
        return Self.rechecked(
            ubiquitous: values?.isUbiquitousItem, status: values?.ubiquitousItemDownloadingStatus)
    }

    func canRead(_ url: URL, probe: MediaFile.Probe = MediaFile.localSize) async -> Bool {
        guard !Task.isCancelled, await availability(url).readable else { return false }
        return (try? probe(url)) != nil && !Task.isCancelled
    }
}

struct MediaItem: Identifiable, Sendable {
    let url: URL
    let kind: MediaKind
    // A folder grant must outlive scanning, including thumbnail requests still in flight.
    let folderAccess: MediaFile?

    var id: URL { url }
    var directory: URL? { folderAccess == nil ? nil : url.deletingLastPathComponent() }
    let name: String

    enum PhotoFormat: String, Sendable {
        case raw = "RAW"
        case jpeg = "JPEG"
        case heic = "HEIC"
        case heif = "HEIF"

        init?(_ type: UTType) {
            switch type {
            case .jpeg: self = .jpeg
            case .heic: self = .heic
            case .heif: self = .heif
            default:
                guard type.conforms(to: .rawImage) else { return nil }
                self = .raw
            }
        }
    }

    struct Companion: Equatable, Sendable {
        let url: URL
        let format: PhotoFormat
    }

    fileprivate let format: PhotoFormat?
    fileprivate let readableForPairing: Bool
    fileprivate(set) var companion: Companion?

    // 仅供本次目录快照比较。资源标识的具体对象类型由文件系统决定。
    enum FileIdentity: Hashable, Sendable {
        case resource(Data)
        case inode(volume: UInt64, number: UInt64)

        init?(_ values: URLResourceValues) {
            if let data = values.fileResourceIdentifier as? Data, !data.isEmpty {
                self = .resource(data)
                return
            }
            guard let volume = values.volumeIdentifier as? NSNumber,
                let number = values.fileIdentifier, number != 0
            else { return nil }
            self = .inode(volume: volume.uint64Value, number: number)
        }
    }

    struct PreviewID: Hashable, Sendable {
        let url: URL
        let modified: Date?
        let created: Date?
        let size: Int?
        let cloud: CloudState
        let identifier: FileIdentity?
        let unknown: UUID?

        static let keys: Set<URLResourceKey> = [
            .fileIdentifierKey, .volumeIdentifierKey, .fileResourceIdentifierKey,
            .creationDateKey, .contentModificationDateKey, .fileSizeKey,
        ]

        init(url: URL, values: URLResourceValues?, cloud: CloudState) {
            self.url = url
            modified = values?.contentModificationDate
            created = values?.creationDate
            size = values?.fileSize
            self.cloud = cloud
            identifier = values.flatMap(FileIdentity.init)
            unknown = modified == nil || size == nil ? UUID() : nil
        }

        // 只在实际读图时复核目录快照中已知的字段，未知版本的随机标识不能用于文件比较。
        func checking(_ probe: @escaping MediaFile.Probe) -> MediaFile.Probe {
            { path in
                try Task.checkCancellation()
                let bytes = try probe(path)
                guard path == url, size == nil || size == Int(exactly: bytes) else {
                    throw MediaFile.PreviewFailure.unreadable
                }
                guard modified != nil || created != nil || identifier != nil else { return bytes }
                var fresh = path
                fresh.removeAllCachedResourceValues()
                let values = try fresh.resourceValues(forKeys: Self.keys)
                guard size == nil || values.fileSize == size,
                    modified == nil || values.contentModificationDate == modified,
                    created == nil || values.creationDate == created,
                    identifier == nil || FileIdentity(values) == identifier
                else { throw MediaFile.PreviewFailure.unreadable }
                return bytes
            }
        }
    }

    // 即使文件标识未变，刷新也允许重试上一次未确认的云端请求。
    let cloudRevision: UUID?
    let previewID: PreviewID
    var cloud: CloudState { previewID.cloud }

    init(
        url: URL, kind: MediaKind, folderAccess: MediaFile?, values: URLResourceValues? = nil,
        cloud: CloudState = .local
    ) {
        self.url = url
        self.kind = kind
        self.folderAccess = folderAccess
        cloudRevision = cloud == .current || cloud == .stale ? UUID() : nil
        name = url.lastPathComponent
        readableForPairing = cloud.readable && values?.isReadable == true
        format = folderAccess != nil && kind == .photo ? values?.contentType.flatMap(PhotoFormat.init) : nil
        previewID = PreviewID(url: url, values: values, cloud: cloud)
    }
}

struct MediaLibrary: Sendable, Identifiable {
    let id: UUID
    let items: [MediaItem]
    let folder: URL?
    let combined: Bool
    // 目录来源随窗口快照保存，空目录也保留已取得的访问权限。
    struct Source: Sendable {
        var entry: SavedFolder
        let access: MediaFile?
        let contents: FolderTree.Contents
    }
    private(set) var sources: [Source]
    private let origins: [URL: String]
    let showsOrigins: Bool

    mutating func adoptEntries(_ entries: [UUID: SavedFolder]) {
        for index in sources.indices {
            if let entry = entries[sources[index].entry.id] { sources[index].entry = entry }
        }
    }

    init(id: UUID, sources: [Source]) {
        if sources.count == 1, let source = sources.first {
            self.init(id: id, items: source.contents.items, folder: source.access?.url, sources: sources)
            return
        }
        // 父目录和子目录可能同时被明确添加。每个授权独立保留，合并时同一路径只显示一次。
        var seen = Set<URL>()
        var items = [MediaItem]()
        for source in sources {
            for item in source.contents.items where seen.insert(item.url).inserted { items.append(item) }
        }
        self.init(id: id, items: items, folder: nil, combined: sources.count > 1, sources: sources)
    }

    init(id: UUID, items: [MediaItem], folder: URL?, combined: Bool = false, sources: [Source] = []) {
        self.id = id
        self.items = items
        self.folder = folder
        self.combined = combined
        self.sources = sources
        showsOrigins = combined || (sources.first?.contents.tree.nodes.count ?? 0) > 1
        origins = showsOrigins ? Self.sourceNames(for: Set(items.lazy.compactMap(\.directory))) : [:]
    }

    func sourceName(for item: MediaItem) -> String? {
        guard let url = item.directory else { return nil }
        return origins[url] ?? url.lastPathComponent
    }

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

    // 只对完整的新旧列表判定唯一性，筛选隐藏的硬链接也会造成歧义。
    func renamedURL(for item: MediaItem, from previous: Self) -> URL? {
        guard id == previous.id, let directory = item.directory,
            let identifier = item.previewID.identifier, item.cloud == .local
        else { return nil }
        func unique(_ snapshot: Self) -> MediaItem? {
            var found: MediaItem?
            for candidate in snapshot.items where candidate.previewID.identifier == identifier {
                guard found == nil else { return nil }
                found = candidate
            }
            return found
        }
        guard unique(previous)?.previewID == item.previewID,
            !items.contains(where: { $0.url == item.url }),
            let renamed = unique(self), renamed.directory == directory,
            renamed.previewID.created == item.previewID.created, renamed.cloud == .local
        else { return nil }
        return renamed.url
    }

    static func contents(
        of folder: MediaFile,
        caseSensitive: (URL) -> Bool? = {
            try? $0.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames
        }
    ) throws -> FolderTree.Contents {
        try FolderTree.scan(folder, caseSensitive: caseSensitive)
    }

    static func prepare(_ files: inout [MediaItem], in directory: URL, caseSensitive: (URL) -> Bool?) throws {
        try sort(&files)
        if files.contains(where: { $0.format == .raw }) {
            try pairPhotos(in: &files, foldASCII: caseSensitive(directory) == false)
        }
    }

    // 每个目录独立处理，只为 RAW 文件名分配临时索引。以完整目录判定歧义，筛选不能制造新配对。
    private static func pairPhotos(in items: inout [MediaItem], foldASCII: Bool) throws {
        func key(_ name: String) -> String {
            let stem = (name as NSString).deletingPathExtension
            guard foldASCII else { return stem }
            // 避免按当前语言环境折叠重音、全角字符或其他文字，原始名称保持不变。
            let uppercase = UInt8(ascii: "A")...UInt8(ascii: "Z")
            let offset = UInt8(ascii: "a") - uppercase.lowerBound
            // 文件系统可能把带重音字母拆成拉丁字母与组合符号，按完整字符判断。
            return String(
                stem.map { letter in
                    guard let code = letter.asciiValue, uppercase.contains(code) else { return letter }
                    return Character(UnicodeScalar(code + offset))
                })
        }
        var groups: [String: [Int]] = [:]
        for index in items.indices {
            try Task.checkCancellation()
            guard items[index].format == .raw else { continue }
            let stem = key(items[index].name)
            groups[stem, default: []].append(index)
        }
        for index in items.indices {
            try Task.checkCancellation()
            guard let format = items[index].format, format != .raw else { continue }
            let stem = key(items[index].name)
            groups[stem]?.append(index)
        }
        for indices in groups.values {
            try Task.checkCancellation()
            guard indices.count == 2 else { continue }
            let raw = indices[0]
            let rendered = indices[1]
            guard let format = items[rendered].format, format != .raw,
                items[raw].readableForPairing, items[rendered].readableForPairing
            else { continue }
            items[raw].companion = .init(url: items[rendered].url, format: format)
            items[rendered].companion = .init(url: items[raw].url, format: .raw)
        }
    }

    private static let keys = MediaItem.PreviewID.keys.union([
        .isDirectoryKey, .isPackageKey, .isRegularFileKey, .isSymbolicLinkKey, .isReadableKey, .contentTypeKey,
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
    ])

    static func inspect(_ url: URL, folder: MediaFile?, subfolder: (URL) -> Void = { _ in }) -> MediaItem? {
        let access = folder ?? MediaFile(url)
        let values = try? withExtendedLifetime(access) { try url.resourceValues(forKeys: keys) }
        guard let values, values.isSymbolicLink == false else { return nil }
        if values.isDirectory == true {
            if values.isPackage != true { subfolder(url) }
            return nil
        }
        guard values.isRegularFile == true,
            let type = values.contentType ?? UTType(filenameExtension: url.pathExtension),
            let kind = MediaKind(type)
        else { return nil }
        let cloud = CloudState(
            ubiquitous: values.isUbiquitousItem, status: values.ubiquitousItemDownloadingStatus)
        return MediaItem(url: url, kind: kind, folderAccess: folder, values: values, cloud: cloud)
    }

    static func enumerate(_ folder: URL, visit: (URL) -> Void) throws {
        try Task.checkCancellation()
        var fresh = folder
        fresh.removeAllCachedResourceValues()
        let values = try fresh.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isReadableKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        guard values.isReadable != false else { throw CocoaError(.fileReadNoPermission) }
        var failure: Error?
        guard
            let iterator = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants],
                errorHandler: { _, error in
                    failure = error
                    return false
                })
        else { throw CocoaError(.fileReadUnknown) }
        while true {
            try Task.checkCancellation()
            guard let url = iterator.nextObject() as? URL else { break }
            autoreleasepool { visit(url) }
        }
        if let failure { throw failure }
    }

    static func sort(_ items: inout [MediaItem], check: () throws -> Void = Task.checkCancellation) throws {
        try check()
        try items.sort { left, right in
            try check()
            let order = left.name.localizedStandardCompare(right.name)
            if order == .orderedSame { return left.url.absoluteString < right.url.absoluteString }
            return order == .orderedAscending
        }
    }
}
