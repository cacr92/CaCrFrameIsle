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

    func canRead(_ url: URL) async -> Bool {
        await availability(url).readable
    }
}

struct MediaItem: Identifiable, Sendable {
    let url: URL
    let kind: MediaKind
    // A folder grant must outlive scanning, including thumbnail requests still in flight.
    let folderAccess: MediaFile?

    var id: URL { url }
    let name: String

    struct PreviewID: Hashable, Sendable {
        let url: URL
        let modified: Date?
        let created: Date?
        let size: Int?
        let cloud: CloudState
        let identifier: Data?
        let unknown: UUID?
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
        previewID = PreviewID(
            url: url, modified: values?.contentModificationDate, created: values?.creationDate,
            size: values?.fileSize, cloud: cloud, identifier: values?.fileResourceIdentifier as? Data,
            unknown: values?.contentModificationDate == nil || values?.fileSize == nil ? UUID() : nil)
    }
}

struct MediaLibrary: Sendable, Identifiable {
    let id: UUID
    let items: [MediaItem]
    let folder: URL?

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
        var items: [MediaItem] = []
        if directory {
            try enumerate(first.url) { url in
                if let item = inspect(url, folder: first) { items.append(item) }
            }
            try sort(&items)
        } else {
            var seen = Set<URL>()
            for url in urls {
                try Task.checkCancellation()
                if seen.insert(url).inserted, let item = inspect(url, folder: nil) { items.append(item) }
            }
        }
        try Task.checkCancellation()
        return Self(id: previous?.id ?? UUID(), items: items, folder: directory ? first.url : nil)
    }

    private static let keys: Set<URLResourceKey> = [
        .isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey,
        .fileResourceIdentifierKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey,
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
    ]

    private static func inspect(_ url: URL, folder: MediaFile?) -> MediaItem? {
        let access = folder ?? MediaFile(url)
        let values = try? withExtendedLifetime(access) { try url.resourceValues(forKeys: keys) }
        guard values?.isRegularFile == true, values?.isSymbolicLink != true,
            let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension),
            let kind = MediaKind(type)
        else { return nil }
        let cloud = CloudState(
            ubiquitous: values?.isUbiquitousItem, status: values?.ubiquitousItemDownloadingStatus)
        return MediaItem(url: url, kind: kind, folderAccess: folder, values: values, cloud: cloud)
    }

    static func enumerate(_ folder: URL, visit: (URL) -> Void) throws {
        try Task.checkCancellation()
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

/// A window owns its own selection. Filtering retains the selected URL when possible.
@MainActor @Observable
final class BrowserModel {
    private(set) var library: MediaLibrary?
    private(set) var visible: [MediaItem] = []
    private(set) var index: Int?
    private struct Filter: Equatable, Sendable {
        var query = ""
        var kind: MediaKind?

        var normalized: Self {
            Self(query: query.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind)
        }

        func matches(_ item: MediaItem) -> Bool {
            (kind == nil || kind == item.kind) && (query.isEmpty || item.name.localizedStandardContains(query))
        }

        // 在非主执行器上处理大列表，连续输入时及时放弃旧结果。
        func matching(_ items: [MediaItem]) async -> [MediaItem] {
            var result: [MediaItem] = []
            for item in items {
                if Task.isCancelled { break }
                if matches(item) { result.append(item) }
            }
            return result
        }
    }

    @ObservationIgnored private(set) var filterTask: Task<Void, Never>?

    deinit { filterTask?.cancel() }

    private var filter = Filter() {
        didSet {
            if filter.normalized != oldValue.normalized { refilter() }
        }
    }

    var query: String {
        get { filter.query }
        set { filter.query = newValue }
    }

    var kind: MediaKind? {
        get { filter.kind }
        set { filter.kind = newValue }
    }

    func clearFilters() {
        filter = Filter()
    }

    var showInfo = false
    var openError: String?
    var isLoading = false
    var picker: Picker = .files
    var isPicking = false
    var request: OpenRequest?
    @ObservationIgnored private var refreshQueued = false
    var automaticRefresh = false {
        didSet {
            if !automaticRefresh {
                refreshQueued = false
                if request?.automatic == true { request = nil }
            }
        }
    }

    enum Picker {
        case files, folder
    }

    struct OpenRequest: Identifiable {
        let id = UUID()
        let urls: [URL]
        var refreshing: MediaLibrary?
        var automatic = false
    }

    var selected: MediaItem? {
        guard let index, visible.indices.contains(index) else { return nil }
        return visible[index]
    }

    func choose(_ picker: Picker) {
        self.picker = picker
        isPicking = true
    }

    func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        refreshQueued = false
        request = OpenRequest(urls: urls)
    }

    func refresh(automatic: Bool = false) {
        guard let library, let folder = library.folder, !automatic || automaticRefresh else { return }
        if let request {
            if automatic && request.refreshing?.id == library.id { refreshQueued = true }
            return
        }
        request = OpenRequest(urls: [folder], refreshing: library, automatic: automatic)
    }

    private func finish(_ pending: OpenRequest) {
        guard request?.id == pending.id else { return }
        isLoading = false
        request = nil
        if refreshQueued {
            refreshQueued = false
            if !Task.isCancelled { refresh(automatic: true) }
        }
    }

    func load(_ pending: OpenRequest) async {
        guard request?.id == pending.id else { return }
        defer { finish(pending) }
        guard !Task.isCancelled else { return }
        isLoading = !pending.automatic
        do {
            let result = try await MediaLibrary.read(pending.urls, refreshing: pending.refreshing)
            guard request?.id == pending.id, !Task.isCancelled else { return }
            guard !result.items.isEmpty else {
                if pending.automatic { return }
                openError = result.folder == nil ? "请选择可读取的图片或视频。" : "这个文件夹的当前层级没有可浏览的图片或视频。"
                return
            }
            display(result)
            if !pending.automatic { openError = nil }
        } catch {
            if !Task.isCancelled && request?.id == pending.id && !pending.automatic {
                openError = error.localizedDescription
            }
        }
    }

    func display(_ result: MediaLibrary) {
        if library?.id == result.id {
            library = result
            refilter(keepNeighbors: true)
        } else {
            automaticRefresh = false
            filterTask?.cancel()
            filterTask = nil
            library = nil
            clearFilters()
            library = result
            visible = result.items
            index = visible.indices.first
        }
    }

    func select(_ url: URL?) {
        if let url, let match = visible.firstIndex(where: { $0.id == url }) { index = match }
    }

    func canMove(by offset: Int) -> Bool {
        guard let index else { return false }
        return visible.indices.contains(index + offset)
    }

    func move(by offset: Int) {
        if canMove(by: offset) { index = index.map { $0 + offset } }
    }

    private func refilter(keepNeighbors: Bool = false) {
        // 刷新沿用目录 ID，每次重筛仍须取消旧任务，不能只按目录与搜索词判断。
        filterTask?.cancel()
        filterTask = nil
        guard let library else { return }
        let criteria = filter.normalized
        if criteria == Filter() {
            apply(library.items, keepNeighbors: keepNeighbors)
        } else if library.items.count < 1024 {
            apply(library.items.filter(criteria.matches), keepNeighbors: keepNeighbors)
        } else {
            filterTask = Task { [weak self] in
                let matches = await criteria.matching(library.items)
                guard !Task.isCancelled, let self, self.library?.id == library.id,
                    filter.normalized == criteria
                else { return }
                filterTask = nil
                apply(matches, keepNeighbors: keepNeighbors)
            }
        }
    }

    private func apply(_ matches: [MediaItem], keepNeighbors: Bool) {
        let old = visible
        let previous = selected?.id
        visible = matches
        if let match = visible.firstIndex(where: { $0.id == previous }) {
            index = match
        } else if keepNeighbors, let current = index, !visible.isEmpty {
            let positions = Dictionary(
                uniqueKeysWithValues: visible.enumerated().map { ($0.element.id, $0.offset) })
            let next = old.dropFirst(current + 1).lazy.compactMap { positions[$0.id] }.first
            let prior = old.prefix(current).reversed().lazy.compactMap { positions[$0.id] }.first
            index = next ?? prior ?? visible.indices.first
        } else {
            index = visible.indices.first
        }
    }
}
