import SwiftUI

struct MovieBadge: View {
    let item: MediaItem
    let history: MovieHistory
    let durations: MovieDurations
    @State private var seconds: Double?

    var body: some View {
        let key = MovieHistory.key(for: item.previewID)
        let position = history.position(for: key)
        ZStack(alignment: .bottomTrailing) {
            if let position, !position.finished {
                GeometryReader { proxy in
                    Capsule()
                        .fill(.mint)
                        .frame(width: proxy.size.width * position.fraction, height: 3)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .padding(.horizontal, 4)
            }
            HStack(spacing: 3) {
                if history.isFavorite(key) { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                Image(systemName: position?.finished == true ? "checkmark" : "play.fill")
                    .font(.system(size: 8, weight: .bold))
                if let value = seconds ?? position?.duration {
                    Text(MovieControls.timestamp(value)).monospacedDigit()
                }
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(.black.opacity(0.76), in: Capsule())
            .padding(4)
        }
        .task(id: item.previewID) {
            let value = await durations.duration(of: item)
            if !Task.isCancelled { seconds = value }
        }
    }
}

struct MovieListButton: View {
    let browser: BrowserModel
    @State private var showing = false

    var body: some View {
        Button("视频播放列表", systemImage: "list.bullet.rectangle") { showing.toggle() }
            .labelStyle(.iconOnly)
            .buttonStyle(ViewingButtonStyle())
            .frame(width: 28)
            .help("视频播放列表、继续观看和收藏")
            .accessibilityIdentifier("movieList")
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                MovieList(browser: browser) { showing = false }
            }
    }
}

struct MovieList: View {
    enum Scope: String, CaseIterable {
        case all = "全部"
        case unfinished = "续播"
        case favorites = "收藏"
        case watched = "看完"
        case custom = "片单"
    }

    typealias Row = MovieCatalog.Row

    private struct Request: Equatable {
        let revision: UUID
        let filter: MovieCatalog.Filter
        let scope: Scope
        let list: UUID?
    }

    let browser: BrowserModel
    @State var scope = Scope.all
    var showsCloseButton = false
    var close: () -> Void
    @State private var query = ""
    @State private var order = MovieCatalog.Order.original
    @State private var markedOnly = false
    @State private var catalog: MovieCatalog?
    @State private var entries: [Row] = []
    @State private var loaded: Request?
    @State private var selectedList: UUID?

    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filtering: Bool { markedOnly || !searchText.isEmpty }

    private var playlists: MoviePlaylists { browser.history.playlists }
    private var playlist: MoviePlaylists.List? {
        guard scope == .custom else { return nil }
        return playlists.list(selectedList ?? browser.movies.activeList) ?? playlists.lists.first
    }

    private var request: Request {
        let history = browser.history
        let selection: MovieCatalog.Selection
        switch scope {
        case .custom: selection = .ordered(playlist?.keys ?? [])
        case .all: selection = .all
        case .unfinished, .watched: selection = .ordered(history.recentKeys(finished: scope == .watched))
        case .favorites: selection = .favorites(history.favoriteKeys)
        }
        let filter = MovieCatalog.Filter(
            selection: selection, query: searchText,
            order: scope == .custom ? .original : order,
            bookmarked: markedOnly ? Set(history.bookmarks.entries.keys) : nil)
        return Request(revision: browser.movies.revision, filter: filter, scope: scope, list: playlist?.id)
    }

    private var footer: String {
        if let playlist {
            if filtering { return "清除列表筛选后可拖动排序" }
            return "可播放 \(entries.count)/\(playlist.keys.count) 部 · 拖动左侧手柄排序"
        }
        if scope == .custom { return "新建片单时会加入当前视频" }
        if browser.movies.mode == .shuffle { return "在当前播放范围内随机播放一轮" }
        if scope == .unfinished || scope == .watched { return "右键可清除单条观看记录" }
        return "列表内查找和排序不改变连播顺序"
    }

    private var emptyMessage: String {
        if filtering { return "没有符合条件的视频" }
        switch scope {
        case .custom: return playlist == nil ? "点加号创建片单" : "添加视频，或重新打开片单中的文件夹"
        case .all: return "当前范围没有可播放的本地视频"
        case .unfinished: return "当前范围没有可以续播的视频"
        case .favorites: return "当前范围没有收藏的视频"
        case .watched: return "当前范围没有看完的视频"
        }
    }

    var body: some View {
        let target = request
        VStack(spacing: 0) {
            header(ready: loaded == target)
            if scope == .custom {
                MoviePlaylistEditor(
                    browser: browser, list: playlist, entries: catalog?.rows ?? [],
                    selection: $selectedList
                )
                .disabled(catalog?.revision != target.revision)
            }
            Divider()
            if loaded != target {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "film").font(.title)
                    Text(emptyMessage).font(.callout)
                    if filtering {
                        Button("清除列表筛选") {
                            query = ""
                            markedOnly = false
                        }
                    }
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list(entries)
            }
            Divider()
            HStack {
                Text(footer).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 2)
                if showsCloseButton {
                    Button("关闭", action: close).controlSize(.small).keyboardShortcut(.cancelAction)
                }
            }
            .padding(.horizontal, 14).frame(height: 34)
        }
        .frame(width: 344, height: 376)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            if playlists.list(browser.movies.activeList) != nil { scope = .custom }
        }
        .task(id: browser.selected?.previewID) {
            // 收起缩略图栏时，列表封面仍按当前窗口的选中项调度。
            await browser.thumbnails.prefer(browser.selected?.previewID)
        }
        .task(id: target) {
            if !target.filter.query.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            guard !Task.isCancelled, let source = await browser.movies.catalog(for: browser.visible),
                source.revision == target.revision
            else { return }
            let matches = await source.matching(target.filter)
            guard !Task.isCancelled, browser.movies.revision == target.revision else { return }
            catalog = source
            entries = matches
            loaded = target
        }
    }

    private func header(ready: Bool) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "rectangle.stack.fill").foregroundStyle(.tint)
                Text("播放列表").font(.headline)
                Text(ready ? "\(entries.count)" : "…")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2).background(.quaternary, in: Capsule())
                Spacer()
                Menu {
                    MovieModes(queue: browser.movies)
                } label: {
                    Label(browser.movies.mode.rawValue, systemImage: browser.movies.mode.symbol)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("更改播放模式")
            }
            Picker("浏览视频", selection: $scope) {
                ForEach(Scope.allCases, id: \.self) { scope in Text(scope.rawValue).tag(scope) }
            }
            .pickerStyle(.segmented).labelsHidden()
            search
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
    }

    private var search: some View {
        HStack(spacing: 9) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("查找文件名或文件夹", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button("清除查找", systemImage: "xmark.circle.fill") { query = "" }
                        .buttonStyle(.plain).labelStyle(.iconOnly)
                }
            }
            .font(.callout)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(.background, in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: .separatorColor).opacity(0.5))
            }
            Menu {
                Toggle("仅显示有书签的视频", isOn: $markedOnly)
                if scope != .custom {
                    Divider()
                    Picker("显示顺序", selection: $order) {
                        ForEach(MovieCatalog.Order.allCases, id: \.self) { value in
                            Text(value.rawValue).tag(value)
                        }
                    }.pickerStyle(.inline)
                }
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(
                        markedOnly || (scope != .custom && order != .original)
                            ? Color.accentColor : Color.secondary)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("列表筛选与排序").help("列表筛选与排序")
        }
    }

    private func currentItem(for row: Row) -> MediaItem? {
        guard browser.visible.indices.contains(row.index) else { return nil }
        let item = browser.visible[row.index]
        return item.previewID == row.id ? item : nil
    }

    private func list(_ entries: [Row]) -> some View {
        let positions = entries.indices.lazy.map { (offset: $0, row: entries[$0]) }
        let list = playlist?.id
        let canMove = !filtering
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(positions, id: \.row.id) { offset, row in
                        if let item = currentItem(for: row) {
                            MovieListRow(browser: browser, row: row, item: item, list: list, close: close)
                                .modifier(
                                    PlaylistOrdering(
                                        lists: playlists, id: list, key: row.key, history: browser.history,
                                        canMove: canMove, before: offset > 0 ? entries[offset - 1].key : nil,
                                        after: offset + 1 < entries.count ? entries[offset + 1].key : nil))
                        }
                    }
                }
                .padding(6)
            }
            .onAppear {
                if let id = browser.selected?.previewID { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}

private struct MovieListRow: View {
    let browser: BrowserModel
    let row: MovieList.Row
    let item: MediaItem
    let list: UUID?
    let close: () -> Void
    @State private var seconds: Double?

    var body: some View {
        let selected = browser.selected?.previewID == row.id
        let history = browser.history.position(for: row.key)
        let favorite = browser.history.isFavorite(row.key)
        HStack(spacing: 6) {
            Button {
                browser.playMovie(at: row.index, version: row.id, list: list)
                close()
            } label: {
                HStack(spacing: 9) {
                    cover(selected: selected, history: history)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.name).fontWeight(selected ? .semibold : .medium)
                        HStack(spacing: 5) {
                            Text(row.folder).truncationMode(.middle)
                            if !browser.history.bookmarks.points(for: row.key).isEmpty {
                                Image(systemName: "bookmark.fill").accessibilityLabel("有书签")
                            }
                            Spacer(minLength: 0)
                            if let history, !history.finished {
                                Text("续播 \(MovieControls.timestamp(history.seconds))")
                                    .foregroundStyle(.tint).fixedSize()
                            } else if let value = seconds ?? history?.duration {
                                Text(MovieControls.timestamp(value)).fixedSize()
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .lineLimit(1).truncationMode(.middle)
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .help(item.url.path)
            .accessibilityAddTraits(selected ? .isSelected : [])
            FavoriteMovieButton(history: browser.history, key: row.key)
                .labelStyle(.iconOnly)
                .foregroundStyle(favorite ? Color.orange : Color.secondary)
                .frame(width: 23, height: 28)
                .help(favorite ? "取消收藏" : "收藏视频")
        }
        .buttonStyle(.plain)
        .padding(7)
        .background(selected ? Color.accentColor.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 9))
        .task(id: row.id) {
            let value = await browser.movies.durations.duration(of: item)
            if !Task.isCancelled { seconds = value }
        }
    }

    private func cover(selected: Bool, history: MovieHistory.Position?) -> some View {
        Thumbnail(
            item: item, videos: browser.thumbnails.videos, cache: browser.thumbnails,
            manualRefreshID: browser.manualRefreshID
        )
        .id(item.cloudRevision)
        .scaleEffect(0.76)
        .frame(width: 64, height: 41)
        .overlay {
            if selected || history?.finished == true {
                Image(systemName: selected ? "waveform" : "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 23, height: 23)
                    .foregroundStyle(.white)
                    .background(.black.opacity(0.64), in: Circle())
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let history, !history.finished {
                Capsule().fill(.mint).frame(width: 64 * history.fraction, height: 3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }
}
