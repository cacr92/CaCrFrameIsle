import Foundation

/// 各窗口独立选择和筛选。筛选时尽量保留原先选中的 URL。
@MainActor @Observable
final class BrowserModel {
    let folders: FolderCatalog
    var folderExpansion = FolderExpansion()
    let paging = PhotoPaging()
    let slideshow = PhotoSlideshow()
    let thumbnails = ThumbnailCache()
    let movies = MovieQueue()
    let history: MovieHistory

    init(folders: FolderCatalog = FolderCatalog(), history: MovieHistory = MovieHistory()) {
        self.history = history
        self.folders = folders
    }

    private(set) var library: MediaLibrary?
    private(set) var branch: FolderTree.Node?
    @ObservationIgnored private var branchMemory = BranchMemory()
    var scopeCount: Int { branch?.range.count ?? library?.items.count ?? 0 }
    private(set) var visible: [MediaItem] = [] {
        didSet {
            movies.invalidate(from: oldValue, to: visible)
            thumbnails.prefetch.reset()
            comparison.validate(visible)
            slideshow.stop()
        }
    }
    private(set) var index: Int? {
        didSet {
            if selected?.kind != .photo { comparison.close() }
            if slideshow.page != selected?.previewID { slideshow.stop() }
        }
    }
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
        func matching(_ items: ArraySlice<MediaItem>) async -> [MediaItem] {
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
    var viewing = ViewingMode()
    var openError: String? {
        didSet { openErrorMessage = nil }
    }
    private(set) var openErrorMessage: String?
    var isLoading = false
    var picker: Picker = .files
    var isPicking = false
    var request: OpenRequest? {
        didSet { if request != nil { slideshow.stop() } }
    }
    @ObservationIgnored private var queuedLibrary: UUID?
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
                queuedLibrary = nil
                if request?.automatic == true { request = nil }
            }
        }
    }

    var selected: MediaItem? {
        guard let index, visible.indices.contains(index) else { return nil }
        return visible[index]
    }

    func open(_ urls: [URL], directories: Bool = false) {
        guard !urls.isEmpty else { return }
        request = OpenRequest(urls: urls, directories: directories)
    }

    func browse(_ entry: SavedFolder? = nil, restoring: Bool = false, branchPath: String? = nil) {
        guard !folders.entries.isEmpty else { return }
        // 有异常的根目录需要重新解析书签并扫描，不能只从子目录退回缓存快照。
        if let entry, branchPath != nil || entry.status == nil, selectBranch(branchPath, in: entry) { return }
        request = OpenRequest(
            urls: [], saved: entry.map { [$0] } ?? folders.entries,
            restoring: restoring, branchPath: branchPath)
    }

    func forget(_ entry: SavedFolder) {
        folders.remove(entry)
        if request?.saved != nil || request?.refreshing != nil {
            request = nil
            isLoading = false
            queuedLibrary = nil
        }
        guard let library, library.combined || library.folder?.standardizedFileURL.path == entry.path else {
            return
        }
        let source = library.sources.first { $0.entry.id == entry.id || $0.entry.path == entry.path }
        if library.combined && source == nil { return }
        let sources = library.sources.filter { $0.entry.id != source?.entry.id }
        let remaining = MediaLibrary(id: library.id, sources: sources)
        branchMemory = BranchMemory()
        paging.reset()
        if remaining.items.isEmpty {
            automaticRefresh = false
            filterTask?.cancel()
            filterTask = nil
            branch = nil
            self.library = nil
            movies.cancelAutoplay()
            visible = []
            index = nil
            clearFilters()
            immersive = false
            showInfo = false
            if request == nil { restoreFolders() }
        } else {
            display(remaining)
        }
    }

    func refresh(automatic: Bool = false) {
        guard let library, !automatic || automaticRefresh else { return }
        if library.combined, !automatic, request == nil {
            request = OpenRequest(urls: [], refreshing: library)
            return
        }
        guard let folder = library.folder else { return }
        if request != nil {
            // 打开其他目录时旧目录仍在监听。若打开失败，合并补读一次原目录。
            if automatic { queuedLibrary = library.id }
            return
        }
        request = OpenRequest(urls: [folder], refreshing: library, automatic: automatic)
    }

    private func finish(_ pending: OpenRequest) {
        guard request?.id == pending.id else { return }
        isLoading = false
        request = nil
        let queued = queuedLibrary
        queuedLibrary = nil
        if let queued, queued == library?.id, !Task.isCancelled { refresh(automatic: true) }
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
        if let photo = pending.photo {
            await reloadPhoto(photo, request: pending)
        } else {
            await loadSelection(pending)
        }
    }

    private func loadSelection(_ pending: OpenRequest) async {
        do {
            let known = folders.entries
            if let saved = pending.saved, !folders.containsAll(saved) { return }
            let scan = try await FolderScan.read(pending, known: known, bookmarks: folders.bookmarks)
            guard request?.id == pending.id, !Task.isCancelled else { return }
            let remember = !pending.restoring && pending.refreshing == nil
            guard let result = folders.apply(scan, basedOn: known, rememberSelection: remember) else { return }
            guard !result.items.isEmpty else {
                if pending.automatic || pending.restoring { return }
                reportNoResults(scan)
                return
            }
            trackArrivals(pending.automatic ? scan : nil)
            let selection = pending.saved != nil && !pending.restoring ? selected?.url : nil
            display(result, branchPath: pending.branchPath, selecting: selection)
            playExternalMovieIfNeeded(pending)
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

    func display(_ result: MediaLibrary, branchPath: String? = nil, selecting url: URL? = nil) {
        if library?.id != result.id {
            branchMemory = BranchMemory()
            comparison.close()
            paging.reset()
        }
        if let previous = library, previous.id == result.id {
            branch = result.combined ? nil : result.sources.first?.contents.tree.branch(at: branch?.path)
            library = result
            refilter(refreshing: previous)
        } else {
            automaticRefresh = false
            filterTask?.cancel()
            filterTask = nil
            library = nil
            clearFilters()
            branch = result.combined ? nil : result.sources.first?.contents.tree.branch(at: branchPath)
            library = result
            movies.cancelAutoplay()
            visible = branch.map { Array(result.items[$0.range]) } ?? result.items
            index = url.flatMap { url in visible.firstIndex { $0.url == url } } ?? visible.indices.first
        }
    }
}

extension BrowserModel {
    // 只使用当前窗口的快照。切换根目录时按书签重新读取，不能用另一窗口缓存的区间访问文件。
    private func selectBranch(_ path: String?, in entry: SavedFolder) -> Bool {
        guard let library, library.folder?.standardizedFileURL.path == entry.path,
            let source = library.sources.first, source.entry.id == entry.id
        else { return false }
        let node = source.contents.tree.branch(at: path)
        guard path == nil || node != nil else { return false }
        if let request, request.refreshing == nil { finish(request) }
        if path == nil && branch == nil {
            guard source.entry.bookmark == entry.bookmark, source.entry.directoryID == entry.directoryID
            else { return false }
            refresh()
            return true
        }
        let remembered = branchMemory.switching(
            from: branch?.path, selection: filterTask == nil ? selected?.url : nil, to: node?.path)
        branch = node
        refilter(remembered: remembered)
        return true
    }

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
        thumbnails.prefetch.turn(from: index, to: next, in: visible)
        if let index, let selected, abs(index - next) == 1 {
            paging.prepare(from: selected, to: visible[next])
        } else {
            paging.reset()
        }
        if index != next { movies.cancelAutoplay() }
        index = next
    }

    func canOpenCompanion(of item: MediaItem) -> Bool {
        guard let companion = item.companion, let current = selected, filterTask == nil,
            current.previewID == item.previewID, current.companion == companion
        else { return false }
        return filter.normalized == Filter() || visible.contains { $0.id == companion.url }
    }

    func move(by offset: Int) {
        if let index, canMove(by: offset) { select(at: index + offset) }
    }

    private func refilter(refreshing previous: MediaLibrary? = nil, remembered: URL? = nil) {
        slideshow.stop()
        // 刷新沿用目录 ID，每次重筛仍须取消旧任务，不能只按目录与搜索词判断。
        filterTask?.cancel()
        filterTask = nil
        guard let library else { return }
        let criteria = filter.normalized
        let items = library.items[branch?.range ?? library.items.indices]
        if criteria == Filter() {
            apply(branch == nil ? library.items : Array(items), refreshing: previous, remembered: remembered)
        } else if items.count < 1024 {
            apply(items.filter(criteria.matches), refreshing: previous, remembered: remembered)
        } else {
            filterTask = Task { [weak self] in
                let matches = await criteria.matching(items)
                guard !Task.isCancelled, let self, self.library?.id == library.id,
                    filter.normalized == criteria
                else { return }
                filterTask = nil
                apply(matches, refreshing: previous, remembered: remembered)
            }
        }
    }

    private func apply(_ matches: [MediaItem], refreshing previous: MediaLibrary?, remembered: URL?) {
        let old = visible
        let selection = selected
        // 同一目录插入文件可以改变下标，只有切换范围或实际选中版本才取消片单、点播。
        defer {
            let changed = selection?.previewID != selected?.previewID
            if changed { paging.reset() }
            if previous == nil || changed { movies.cancelAutoplay() }
        }
        visible = matches
        if let match = visible.firstIndex(where: { $0.id == selection?.id }) {
            index = match
        } else if let remembered, let position = visible.firstIndex(where: { $0.url == remembered }) {
            index = position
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
}
