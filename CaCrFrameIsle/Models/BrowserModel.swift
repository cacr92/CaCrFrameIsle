import Foundation

/// 各窗口独立选择和筛选。筛选时尽量保留原先选中的 URL。
@MainActor @Observable
final class BrowserModel {
    let folders: FolderCatalog
    let paging = PhotoPaging()

    init(folders: FolderCatalog = FolderCatalog()) {
        self.folders = folders
    }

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

    private(set) var manualRefreshID: UUID?
    var showInfo = false
    var immersive = false
    var openError: String? {
        didSet { openErrorMessage = nil }
    }
    private(set) var openErrorMessage: String?
    var isLoading = false
    var picker: Picker = .files
    var isPicking = false
    var request: OpenRequest?
    @ObservationIgnored private var refreshQueued = false
    private var arrivals = Set<URL>()

    func isArrival(_ item: MediaItem) -> Bool {
        automaticRefresh && library?.folder != nil && item.folderAccess != nil && item.kind == .photo
            && item.cloud == .local && arrivals.contains(item.url)
    }

    func finishArrival(_ item: MediaItem, stamp: FolderWatch.Stamp?) -> Bool {
        guard !Task.isCancelled, selected?.previewID == item.previewID, isArrival(item) else { return false }
        arrivals.remove(item.url)
        guard let stamp else { return false }
        guard stamp.matches(item.previewID) else {
            refresh(automatic: true)
            return false
        }
        return true
    }

    var automaticRefresh = false {
        didSet {
            if !automaticRefresh {
                arrivals.removeAll()
                refreshQueued = false
                if request?.automatic == true { request = nil }
            }
        }
    }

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
    }

    var selected: MediaItem? {
        guard let index, visible.indices.contains(index) else { return nil }
        return visible[index]
    }

    func choose(_ picker: Picker) {
        self.picker = picker
        isPicking = true
    }

    func open(_ urls: [URL], directories: Bool = false) {
        guard !urls.isEmpty else { return }
        refreshQueued = false
        request = OpenRequest(urls: urls, directories: directories)
    }

    // 访达可能把一批同类项目逐个交给 onOpenURL。合并尚未完成的同类打开请求。
    func openExternal(_ url: URL) {
        var urls = [url]
        if let request, request.external, request.urls.first?.hasDirectoryPath == url.hasDirectoryPath {
            urls = request.urls + urls
        }
        refreshQueued = false
        request = OpenRequest(urls: urls, external: true)
    }

    func restoreFolders() {
        guard library == nil, request == nil, !folders.entries.isEmpty else { return }
        let last = folders.entries.first { $0.id == folders.lastFolder }
        browse(last, restoring: true)
    }

    func browse(_ entry: SavedFolder? = nil, restoring: Bool = false) {
        guard !folders.entries.isEmpty else { return }
        refreshQueued = false
        request = OpenRequest(urls: [], saved: entry.map { [$0] } ?? folders.entries, restoring: restoring)
    }

    func forget(_ entry: SavedFolder) {
        folders.remove(entry)
        if request?.saved != nil || request?.refreshing != nil {
            request = nil
            isLoading = false
            refreshQueued = false
        }
        guard let library, library.combined || library.folder?.standardizedFileURL.path == entry.path else {
            return
        }
        let source = library.sources.first { $0.entry.id == entry.id || $0.entry.path == entry.path }
        if library.combined && source == nil { return }
        let sources = library.sources.filter { $0.entry.id != source?.entry.id }
        let remaining = library.combined ? library.items.filter { $0.folderAccess !== source?.access } : []
        paging.reset()
        if remaining.isEmpty {
            automaticRefresh = false
            filterTask?.cancel()
            filterTask = nil
            self.library = nil
            visible = []
            index = nil
            clearFilters()
            immersive = false
            showInfo = false
            if request == nil { restoreFolders() }
        } else {
            let single = sources.count == 1
            display(
                MediaLibrary(
                    id: library.id, items: remaining,
                    folder: single ? remaining.first?.folderAccess?.url : nil, combined: !single, sources: sources)
            )
        }
    }

    func refresh(automatic: Bool = false) {
        guard let library, !automatic || automaticRefresh else { return }
        if library.combined, !automatic, request == nil {
            request = OpenRequest(urls: [], refreshing: library)
            return
        }
        guard let folder = library.folder else { return }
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

    private func trackArrivals(_ scan: FolderScan?) {
        guard let scan else {
            arrivals.removeAll()
            return
        }
        arrivals.subtract(scan.departures)
        arrivals.formUnion(scan.arrivals)
    }

    func load(_ pending: OpenRequest) async {
        guard request?.id == pending.id else { return }
        defer { finish(pending) }
        guard !Task.isCancelled else { return }
        isLoading = !pending.automatic
        do {
            let known = folders.entries
            if let saved = pending.saved, !saved.allSatisfy(known.contains) { return }
            let scan = try await FolderScan.read(pending, known: known, bookmarks: folders.bookmarks)
            guard request?.id == pending.id, !Task.isCancelled else { return }
            let result = scan.library
            guard folders.apply(scan, basedOn: known, restoring: pending.restoring) else { return }
            guard !result.items.isEmpty else {
                if pending.automatic || pending.restoring { return }
                reportNoResults(scan)
                return
            }
            trackArrivals(pending.automatic ? scan : nil)
            display(result)
            if !pending.automatic {
                manualRefreshID = pending.refreshing.map { _ in pending.id }
                openError = nil
            }
        } catch {
            if !Task.isCancelled && request?.id == pending.id && !pending.automatic {
                reportError(
                    pending.refreshing != nil ? "无法刷新文件夹" : "无法读取所选项目", message: error.localizedDescription)
            }
        }
    }

    func display(_ result: MediaLibrary) {
        if library?.id != result.id { paging.reset() }
        if let previous = library, previous.id == result.id {
            library = result
            refilter(refreshing: previous)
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
}

extension BrowserModel {
    func select(_ url: URL?, at position: Int? = nil) {
        guard let url else { return }
        let items = visible
        // 点击来自旧的筛选或目录快照时，位置只作提示，始终以完整地址为准。
        if let position, items.indices.contains(position), items[position].id == url {
            if index != position { select(at: position) }
            return
        }
        if let current = index, items.indices.contains(current) {
            if items[current].id == url { return }
            for candidate in [current + 1, current - 1]
            where items.indices.contains(candidate) && items[candidate].id == url {
                select(at: candidate)
                return
            }
        }
        if let match = items.firstIndex(where: { $0.id == url }) { select(at: match) }
    }

    private func select(at next: Int) {
        if let index, let selected, abs(index - next) == 1 {
            paging.prepare(from: selected, to: visible[next])
        } else {
            paging.reset()
        }
        index = next
    }

    func canOpenCompanion(of item: MediaItem) -> Bool {
        guard let companion = item.companion, let current = selected, filterTask == nil,
            current.previewID == item.previewID, current.companion == companion
        else { return false }
        return filter.normalized == Filter() || visible.contains { $0.id == companion.url }
    }

    func selectCompanion(of item: MediaItem) {
        guard canOpenCompanion(of: item) else { return }
        select(item.companion?.url)
    }

    func canMove(by offset: Int) -> Bool {
        guard let index else { return false }
        return visible.indices.contains(index + offset)
    }

    func move(by offset: Int) {
        if let index, canMove(by: offset) { select(at: index + offset) }
    }

    private func refilter(refreshing previous: MediaLibrary? = nil) {
        // 刷新沿用目录 ID，每次重筛仍须取消旧任务，不能只按目录与搜索词判断。
        filterTask?.cancel()
        filterTask = nil
        guard let library else { return }
        let criteria = filter.normalized
        if criteria == Filter() {
            apply(library.items, refreshing: previous)
        } else if library.items.count < 1024 {
            apply(library.items.filter(criteria.matches), refreshing: previous)
        } else {
            filterTask = Task { [weak self] in
                let matches = await criteria.matching(library.items)
                guard !Task.isCancelled, let self, self.library?.id == library.id,
                    filter.normalized == criteria
                else { return }
                filterTask = nil
                apply(matches, refreshing: previous)
            }
        }
    }

    private func apply(_ matches: [MediaItem], refreshing previous: MediaLibrary?) {
        let old = visible
        let selection = selected
        defer { if selection?.previewID != selected?.previewID { paging.reset() } }
        visible = matches
        if let match = visible.firstIndex(where: { $0.id == selection?.id }) {
            index = match
        } else if let previous, let current = index, let selection, !visible.isEmpty {
            let positions = Dictionary(
                uniqueKeysWithValues: visible.enumerated().map { ($0.element.id, $0.offset) })
            if let url = library?.renamedURL(for: selection, from: previous), let match = positions[url] {
                index = match
                return
            }
            let next = old.dropFirst(current + 1).lazy.compactMap { positions[$0.id] }.first
            let prior = old.prefix(current).reversed().lazy.compactMap { positions[$0.id] }.first
            index = next ?? prior ?? visible.indices.first
        } else {
            index = visible.indices.first
        }
    }
}

extension BrowserModel {
    func reportError(_ title: String, message: String) {
        openError = title
        openErrorMessage = message
    }

    private func reportNoResults(_ scan: FolderScan) {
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

    func pickerFailed(_ error: Error) {
        guard !(error is CancellationError), (error as? CocoaError)?.code != .userCancelled else { return }
        reportError(picker == .folder ? "无法添加文件夹" : "无法打开文件", message: error.localizedDescription)
    }
}
