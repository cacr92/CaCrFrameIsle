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
        case all = "当前列表"
        case unfinished = "继续观看"
        case favorites = "收藏"
        case custom = "片单"
    }

    struct Row: Identifiable, Sendable {
        let index: Int
        let id: MediaItem.PreviewID
        let key: String
    }

    let browser: BrowserModel
    @State var scope = Scope.all
    var showsCloseButton = false
    var close: () -> Void
    @State private var rows: [Row] = []
    @State private var loaded = false

    @State private var selectedList: UUID?
    @State private var byKey: [String: Row] = [:]
    private var playlists: MoviePlaylists { browser.history.playlists }
    private var playlist: MoviePlaylists.List? {
        guard scope == .custom else { return nil }
        return playlists.list(selectedList ?? browser.movies.activeList) ?? playlists.lists.first
    }
    private func footer(count: Int) -> String {
        if let playlist {
            return "拖动左侧手柄排序 · 当前范围可播放 \(count)/\(playlist.keys.count) 部"
        }
        return scope == .custom ? "新建片单时会加入当前视频。" : "连播按当前目录和搜索结果排序，自动跳过图片。"
    }

    private var filteredRows: [Row] {
        switch scope {
        case .custom: playlist?.keys.compactMap { byKey[$0] } ?? []
        case .all: rows
        case .unfinished: rows.filter { browser.history.position(for: $0.key)?.finished == false }
        case .favorites: rows.filter { browser.history.isFavorite($0.key) }
        }
    }

    private var emptyMessage: String {
        switch scope {
        case .custom: playlist == nil ? "点击右上角的加号创建片单" : "请添加视频，或重新打开片单中的文件夹"
        case .all: "当前范围没有可播放的本地视频"
        case .unfinished: "当前范围没有可继续观看的视频"
        case .favorites: "当前范围没有收藏的视频"
        }
    }

    var body: some View {
        let filtered = filteredRows
        VStack(spacing: 0) {
            HStack {
                Label("视频播放列表", systemImage: "play.rectangle.on.rectangle")
                    .font(.headline)
                Text("\(filtered.count)").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Menu {
                    MovieModes(queue: browser.movies)
                } label: {
                    Text(browser.movies.mode.rawValue)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("按当前浏览结果的顺序播放视频")
            }
            .padding([.horizontal, .top], 14)
            Picker("浏览视频", selection: $scope) {
                ForEach(Scope.allCases, id: \.self) { scope in Text(scope.rawValue).tag(scope) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)
            if scope == .custom {
                MoviePlaylistEditor(browser: browser, list: playlist, entries: rows, selection: $selectedList)
            }
            Divider()
            if !loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                Text(emptyMessage)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list(filtered)
            }
            Divider()
            HStack {
                Text(footer(count: filtered.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if showsCloseButton {
                    Spacer()
                    Button("关闭", action: close).keyboardShortcut(.cancelAction)
                }
            }
            .padding(10)
        }
        .frame(width: 344, height: 376)
        .background(.regularMaterial)
        .onAppear {
            if playlists.list(browser.movies.activeList) != nil { scope = .custom }
        }
        .task(id: browser.movies.revision) {
            loaded = false
            let result = await Self.buildRows(browser.visible, indices: browser.movieIndices)
            guard !Task.isCancelled else { return }
            rows = result
            byKey = Dictionary(result.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
            browser.movies.register(byKey.mapValues(\.index))
            loaded = true
        }
    }

    private nonisolated static func buildRows(_ items: [MediaItem], indices: [Int]) async -> [Row] {
        var result: [Row] = []
        for index in indices {
            guard !Task.isCancelled else { return [] }
            let id = items[index].previewID
            result.append(Row(index: index, id: id, key: MovieHistory.key(for: id)))
        }
        return result
    }

    private func currentItem(for row: Row) -> MediaItem? {
        guard browser.visible.indices.contains(row.index) else { return nil }
        let item = browser.visible[row.index]
        return item.previewID == row.id ? item : nil
    }

    private func list(_ entries: [Row]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { offset, row in
                        if let item = currentItem(for: row) {
                            MovieListRow(browser: browser, row: row, item: item, list: playlist?.id, close: close)
                                .modifier(
                                    PlaylistOrdering(
                                        lists: playlists, id: playlist?.id, key: row.key,
                                        before: offset > 0 ? entries[offset - 1].key : nil,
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
        HStack(spacing: 4) {
            Button {
                browser.playMovie(at: row.index, version: row.id, list: list)
                close()
            } label: {
                HStack(spacing: 10) {
                    Image(
                        systemName: selected ? "waveform" : history?.finished == true ? "checkmark" : "play.fill"
                    )
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 28, height: 28)
                    .background(.quaternary, in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).fontWeight(selected ? .semibold : .regular)
                        Text(item.url.deletingLastPathComponent().lastPathComponent)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 1)
                    if let history, !history.finished {
                        Text("续播 \(MovieControls.timestamp(history.seconds))")
                            .foregroundStyle(.tint)
                    } else if let seconds = seconds ?? history?.duration {
                        Text(MovieControls.timestamp(seconds)).foregroundStyle(.secondary)
                    }
                }
                .font(.callout.monospacedDigit())
                .contentShape(Rectangle())
            }
            .help(item.url.path)
            FavoriteMovieButton(history: browser.history, version: row.id)
                .labelStyle(.iconOnly)
                .frame(width: 24, height: 28)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 8)
        .padding(.horizontal, 8)
        .background(selected ? Color.accentColor.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .task(id: row.id) {
            let value = await browser.movies.durations.duration(of: item)
            if !Task.isCancelled { seconds = value }
        }
    }
}
