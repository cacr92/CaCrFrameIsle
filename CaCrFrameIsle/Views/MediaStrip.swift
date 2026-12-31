import SwiftUI

/// 文件名筛选和缩略图跟随预览面板。选择只由当前窗口的 BrowserModel 决定。
struct MediaStrip: View {
    @Bindable var browser: BrowserModel
    let thumbnails: ThumbnailCache
    private var videos: ThumbnailQueue { thumbnails.videos }
    @State private var expanded = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !browser.immersive {
            VStack(spacing: 0) {
                filters
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                if expanded && !browser.visible.isEmpty {
                    VStack(spacing: 0) {
                        resizeHandle
                        panel
                    }
                    .frame(height: panelHeight)
                    .background {
                        if browser.stripLayout == .filmstrip {
                            StripWheelMonitor { direction in browser.move(by: direction) }
                        }
                    }
                }
            }
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    private var filters: some View {
        HStack(spacing: 10) {
            if let index = browser.index {
                disclosure(position: "\(index + 1) / \(browser.visible.count)")
            } else {
                Label("0 项", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("position")
            }
            if browser.currentMovie == nil && !browser.movieIndices.isEmpty {
                ViewThatFits(in: .horizontal) {
                    MovieListButton(browser: browser).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            Spacer(minLength: 0)
            layoutMenu
            reviewFilterMenu
            ViewThatFits(in: .horizontal) {
                typeFilter.pickerStyle(.segmented).fixedSize()
                typeFilter.pickerStyle(.menu).fixedSize()
            }
            FilenameSearch(browser: browser)
                .frame(minWidth: 100, idealWidth: 162, maxWidth: 200)
            if browser.index != nil && (browser.hasMarkFilter || (!browser.query.isEmpty && browser.kind != nil)) {
                Button("清除筛选", systemImage: "arrow.counterclockwise") { browser.clearFilters() }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 24, minHeight: 24)
                    .buttonStyle(.borderless)
                    .help("清除文件名、类型和标记筛选")
            }
        }
    }

    private func disclosure(position: String) -> some View {
        let label = expanded ? "收起缩略图" : "展开缩略图"
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { expanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 12)
                ViewThatFits(in: .horizontal) {
                    Text("缩略图").fontWeight(.medium).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                Text(position)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("position")
                    .fixedSize()
            }
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(position)
        .help(label)
    }

    private var reviewFilterMenu: some View {
        Menu {
            Picker("最低评分", selection: Binding(get: { browser.minRating }, set: { browser.minRating = $0 })) {
                Text("不限评分").tag(0)
                ForEach(1...5, id: \.self) { Text("\($0) 星及以上").tag($0) }
            }
            Picker(
                "保留标记",
                selection: Binding(get: { browser.pickFilter }, set: { browser.pickFilter = $0 })
            ) {
                Text("全部").tag(nil as ReviewPick?)
                Text("已保留").tag(Optional(ReviewPick.keep))
                Text("已淘汰").tag(Optional(ReviewPick.reject))
            }
            Picker(
                "色标", selection: Binding(get: { browser.labelFilter }, set: { browser.labelFilter = $0 })
            ) {
                Text("全部").tag(nil as ReviewLabel?)
                ForEach(ReviewLabel.allCases.filter { $0 != .none }, id: \.self) { label in
                    Text(label.title).tag(Optional(label))
                }
            }
        } label: {
            Label(
                "标记筛选",
                systemImage: browser.hasMarkFilter
                    ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityIdentifier("reviewFilter")
    }

    private var typeFilter: some View {
        Picker("类型", selection: $browser.kind) {
            Text("全部").tag(nil as MediaKind?)
            ForEach(MediaKind.allCases, id: \.self) { kind in
                Text(kind.rawValue).tag(Optional(kind))
            }
        }
        .labelsHidden()
    }

    // 筛选后同一 URL 可能已经换了位置，调整窗宽时也要让选中项留在可见区。
    private struct Selection: Equatable {
        let id: URL?
        let index: Int?
        let width: CGFloat
    }

    private struct TilePosition: Identifiable {
        let index: Int
        let item: MediaItem
        var id: URL { item.id }
    }

    var filmstrip: some View {
        GeometryReader { area in
            let selection = Selection(id: browser.selected?.id, index: browser.index, width: area.size.width)
            let items = browser.visible
            let positions = items.indices.lazy.map { TilePosition(index: $0, item: items[$0]) }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(positions) { position in
                            tile(position.item, at: position.index)
                        }
                    }
                    .frame(minWidth: area.size.width)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: selection, initial: true) {
                    if let id = selection.id { proxy.scrollTo(id) }
                }
            }
        }
        .task(id: browser.selected?.previewID) {
            await thumbnails.prefer(browser.selected?.previewID)
        }
        .clipped()
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    func tile(_ item: MediaItem, at index: Int) -> some View {
        let selected = browser.selected?.id == item.id
        let origin = browser.library?.showsOrigins == true ? browser.library?.sourceName(for: item) : nil
        return Button {
            browser.select(item.id, at: index)
        } label: {
            VStack(spacing: 3) {
                Thumbnail(item: item, videos: videos, cache: thumbnails, manualRefreshID: browser.manualRefreshID)
                    .id(item.previewID).id(item.cloudRevision)
                    .overlay(alignment: .bottomTrailing) { badge(for: item) }
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
                            .padding(-2)
                    }
                Text(item.name)
                    .font(.callout)
                    .fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(.primary)
                    .padding(.top, 3)
                    .padding(.horizontal, 5)
                if let origin {
                    Text(origin)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                }
            }
            .frame(width: 108)
            .font(.caption)
            .lineLimit(1)
            .truncationMode(.middle)
            .contentShape(Rectangle())
        }
        .buttonStyle(ThumbnailButtonStyle(selected: selected))
        .help(item.url.path)
        .accessibilityLabel(item.name)
        .accessibilityValue(
            [item.kind.rawValue, cloudStatus(for: item), origin].compactMap { $0 }.joined(separator: " · ")
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if item.kind == .movie && item.cloud.readable {
                let key = MovieHistory.key(for: item.previewID)
                Button("播放视频", systemImage: "play.fill") {
                    browser.playMovie(at: index, version: item.previewID)
                }
                FavoriteMovieButton(history: browser.history, key: key)
                MovieMembership(lists: browser.history.playlists, key: key)
            }
            RevealFileButton(item: item)
        }
    }

    @ViewBuilder
    private func badge(for item: MediaItem) -> some View {
        if let status = cloudStatus(for: item) {
            Text(status)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .minimumScaleFactor(0.9)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .background(.regularMaterial, in: Capsule())
                .frame(maxWidth: .infinity)
                .padding(.bottom, 3)
        } else if item.kind == .movie {
            MovieBadge(item: item, history: browser.history, durations: browser.movies.durations)
                .id(item.previewID)
        }
    }

    private func cloudStatus(for item: MediaItem) -> String? {
        switch item.cloud {
        case .notDownloaded: "iCloud 未下载"
        case .stale: "本地旧版"
        case .unknown: "iCloud 状态未知"
        case .local, .current: nil
        }
    }
}
