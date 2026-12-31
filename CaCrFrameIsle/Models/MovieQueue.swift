import AVFoundation

/// 队列只索引当前可见结果，不复制媒体，也不延长旧文件夹的授权。
@MainActor @Observable
final class MovieQueue {
    enum Mode: String, CaseIterable {
        case stop = "播完停止"
        case sequential = "顺序播放"
        case shuffle = "随机播放"
        case repeatOne = "单片循环"
        case repeatAll = "列表循环"

        var symbol: String {
            switch self {
            case .stop: "stop.circle"
            case .sequential: "arrow.right.to.line"
            case .shuffle: "shuffle"
            case .repeatOne: "repeat.1"
            case .repeatAll: "repeat"
            }
        }
    }

    let tuning = MovieTuning()
    let durations = MovieDurations()
    private(set) var revision = UUID()
    var mode = Mode.stop {
        didSet { if oldValue != mode { resetShuffle() } }
    }
    var showingList = false
    var activeList: UUID?
    @ObservationIgnored private var locations: [String: Int]?
    @ObservationIgnored private var catalog: MovieCatalog?
    private struct Order {
        let id: UUID
        let revision: UUID
        let rows: [Int]
        let positions: [Int: Int]
    }
    @ObservationIgnored private var order: Order?
    @ObservationIgnored private var shuffle: MovieShuffle?
    weak var active: MoviePlayback?
    @ObservationIgnored private var pending: MediaItem.PreviewID?
    @ObservationIgnored private var cached: [Int]?
    @ObservationIgnored private var volume: Float = 1
    @ObservationIgnored private var muted = false
    @ObservationIgnored private var speed: Float = 1

    func invalidate(from previous: [MediaItem], to current: [MediaItem]) {
        revision = UUID()
        cached = nil
        locations = nil
        catalog = nil
        order = nil
        // 同一目录的无变化刷新仍会重建可见数组，此时保留已播顺序和回退位置。
        guard shuffle != nil else { return }
        let unchanged = previous.elementsEqual(current) { $0.previewID == $1.previewID && $0.kind == $1.kind }
        if !unchanged { resetShuffle() }
    }

    func resetShuffle() { shuffle = nil }

    func shuffledNeighbor(
        of index: Int, in rows: [Int], source: (list: UUID?, revision: UUID?), forward: Bool, moving: Bool
    ) -> Int? {
        let sameOrder = shuffle?.matches(rows: rows, list: source.list, revision: source.revision)
        if shuffle?.current != index || sameOrder != true {
            shuffle = MovieShuffle(rows: rows, startingAt: index, list: source.list, revision: source.revision)
        }
        return shuffle?.neighbor(forward: forward, moving: moving)
    }

    func cancelAutoplay() {
        pending = nil
        activeList = nil
    }

    func catalog(for items: [MediaItem]) async -> MovieCatalog? {
        if let catalog { return catalog }
        guard let result = await MovieCatalog(revision: revision, items: items, indices: indices(in: items)),
            !Task.isCancelled, result.revision == revision
        else { return nil }
        catalog = result
        locations = nil
        return result
    }

    // 仅在选择片单或片单变更时建立逆向索引。按键、菜单和连续播放可直接按位置查询。
    func playlistOrder(
        for list: MoviePlaylists.List, revision: UUID, items: [MediaItem]
    ) -> (rows: [Int], positions: [Int: Int]) {
        if let order, order.id == list.id, order.revision == revision { return (order.rows, order.positions) }
        if locations == nil && catalog == nil {
            let playable = indices(in: items)
            var mapping = [String: Int](minimumCapacity: playable.count)
            for index in playable { mapping[MovieHistory.key(for: items[index].previewID)] = index }
            locations = mapping
        }
        let rows = list.keys.compactMap { catalog?.row(for: $0)?.index ?? locations?[$0] }
        var positions = [Int: Int](minimumCapacity: rows.count)
        for (offset, row) in rows.enumerated() { positions[row] = offset }
        order = Order(id: list.id, revision: revision, rows: rows, positions: positions)
        return (rows, positions)
    }

    func indices(in items: [MediaItem]) -> [Int] {
        if let cached { return cached }
        var result: [Int] = []
        for index in items.indices {
            guard case .movie = items[index].kind, items[index].previewID.cloud.readable else { continue }
            if result.isEmpty { result.reserveCapacity(min(items.count - index, 4096)) }
            result.append(index)
        }
        cached = result
        return result
    }

    func playWhenReady(_ version: MediaItem.PreviewID) { pending = version }

    func attach(_ playback: MoviePlayback, version: MediaItem.PreviewID) -> Bool {
        if let active { remember(active) }
        active = playback
        playback.volume = volume
        playback.muted = muted
        playback.speed = speed
        defer { pending = nil }
        return pending == version
    }

    func detach(_ playback: MoviePlayback) {
        guard active === playback else { return }
        remember(playback)
        active = nil
    }

    private func remember(_ movie: MoviePlayback) {
        volume = movie.player?.volume ?? movie.volume
        muted = movie.player?.isMuted ?? movie.muted
        speed = movie.speed
    }
}

extension BrowserModel {
    var movieIndices: [Int] { movies.indices(in: visible) }

    var currentMovie: MoviePlayback? {
        guard let active = movies.active, active.selectionID == selected?.previewID else { return nil }
        return active
    }

    private struct PlaylistCursor {
        let id: UUID
        let rows: [Int]
        let position: Int
    }

    // 片单可在其他窗口修改。当前视频被移出或片单被删除时，恢复目录顺序。
    private var currentOrder: PlaylistCursor? {
        guard let id = movies.activeList, let index else { return nil }
        let playlists = history.playlists
        guard let list = playlists.list(id) else { return nil }
        let order = movies.playlistOrder(for: list, revision: playlists.revision, items: visible)
        guard let position = order.positions[index] else { return nil }
        return PlaylistCursor(id: list.id, rows: order.rows, position: position)
    }

    // 二分查找当前选中位置，避免播放时在混排的大目录中逐帧扫描。
    func adjacentMovie(forward: Bool, wrap: Bool = false, moving: Bool = false) -> Int? {
        guard filterTask == nil, let index else { return nil }
        if movies.mode == .shuffle {
            let order = currentOrder
            return movies.shuffledNeighbor(
                of: index, in: order?.rows ?? movieIndices,
                source: (order?.id, order == nil ? nil : history.playlists.revision), forward: forward,
                moving: moving)
        }
        if let order = currentOrder {
            let next = order.position + (forward ? 1 : -1)
            if order.rows.indices.contains(next) { return order.rows[next] }
            return wrap ? (forward ? order.rows.first : order.rows.last) : nil
        }
        let list = movieIndices
        var lower = 0
        var upper = list.count
        while lower < upper {
            let middle = (upper + lower) / 2
            if list[middle] < index { lower = middle + 1 } else { upper = middle }
        }
        if forward {
            if lower < list.count && list[lower] == index { lower += 1 }
            return lower < list.count ? list[lower] : (wrap ? list.first : nil)
        }
        return lower > 0 ? list[lower - 1] : (wrap ? list.last : nil)
    }

    // 从访达明确打开视频时直接播放。打开目录或恢复上次会话仍只预览。
    func playExternalMovieIfNeeded(_ request: OpenRequest) {
        guard request.external, let index, let item = selected, item.folderAccess == nil else { return }
        playMovie(at: index, version: item.previewID)
    }

    func playMovie(at position: Int, version: MediaItem.PreviewID, list: UUID? = nil) {
        guard filterTask == nil, visible.indices.contains(position), visible[position].previewID == version,
            visible[position].kind == .movie, visible[position].cloud.readable
        else { return }
        if let list {
            guard history.playlists.list(list)?.keys.contains(MovieHistory.key(for: version)) == true else {
                return
            }
        }
        movies.resetShuffle()
        startMovie(at: position, version: version, list: list)
    }

    private func startMovie(at position: Int, version: MediaItem.PreviewID, list: UUID?) {
        if index == position, let movie = currentMovie {
            movies.activeList = list
            movie.play()
            return
        }
        select(version.url, at: position)
        movies.activeList = list
        movies.playWhenReady(version)
    }

    func skipMovie(forward: Bool) {
        guard let next = adjacentMovie(forward: forward, wrap: movies.mode == .repeatAll, moving: true) else {
            return
        }
        // 同一主执行器上从当前有效索引直接前进，不为每次跳转重新查整份片单。
        startMovie(at: next, version: visible[next].previewID, list: currentOrder?.id)
    }
}
