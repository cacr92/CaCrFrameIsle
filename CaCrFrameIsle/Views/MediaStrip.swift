import SwiftUI

/// 文件名筛选和缩略图跟随预览面板。选择只由当前窗口的 BrowserModel 决定。
struct MediaStrip: View {
    @Bindable var browser: BrowserModel
    let thumbnails: ThumbnailCache
    @State private var videos = ThumbnailQueue(limit: 2)
    @State private var expanded = true

    var body: some View {
        if !browser.immersive {
            VStack(spacing: 0) {
                Divider()
                filters
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                if expanded && !browser.visible.isEmpty {
                    filmstrip
                }
            }
        }
    }

    private var filters: some View {
        let position = "\((browser.index ?? -1) + 1) / \(browser.visible.count)"
        let label = expanded ? "收起缩略图" : "展开缩略图"
        return HStack(spacing: 10) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.bold())
                        .frame(width: 12)
                    Text(position)
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                        .accessibilityIdentifier("position")
                }
                .contentShape(Rectangle())
            }
            .fixedSize()
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(position)
            .disabled(browser.visible.isEmpty)
            .help(label)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                typeFilter.pickerStyle(.segmented).fixedSize()
                typeFilter.pickerStyle(.menu).fixedSize()
            }
            search
                .frame(minWidth: 84, idealWidth: 144, maxWidth: 200)
            if !browser.query.isEmpty || browser.kind != nil {
                Button("清除筛选", systemImage: "xmark.circle.fill") { browser.clearFilters() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("清除筛选")
            }
        }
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

    private var search: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("搜索文件名", text: $browser.query)
                .textFieldStyle(.plain)
                .accessibilityIdentifier("filenameSearch")
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(.quaternary.opacity(0.6), in: Capsule())
    }

    // 筛选后同一 URL 可能已经换了位置，调整窗宽时也要让选中项留在可见区。
    private struct Selection: Equatable {
        let id: URL?
        let index: Int?
        let width: CGFloat
    }

    private var filmstrip: some View {
        GeometryReader { area in
            let selection = Selection(id: browser.selected?.id, index: browser.index, width: area.size.width)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(browser.visible) { item in
                            tile(item)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: selection, initial: true) {
                    if let id = selection.id { proxy.scrollTo(id) }
                }
                .onMoveCommand { direction in
                    switch direction {
                    case .left: browser.move(by: -1)
                    case .right: browser.move(by: 1)
                    default: break
                    }
                }
            }
        }
        .clipped()
        .padding(.horizontal, 14)
        .frame(height: browser.library?.combined == true ? 106 : 90)
    }

    private func tile(_ item: MediaItem) -> some View {
        let selected = browser.selected?.id == item.id
        let origin = browser.library?.combined == true ? item.folderAccess?.url.lastPathComponent : nil
        return Button {
            browser.select(item.id)
        } label: {
            VStack(spacing: 4) {
                Thumbnail(item: item, videos: videos, cache: thumbnails)
                    .id(item.previewID).id(item.cloudRevision)
                    .overlay(alignment: .bottomTrailing) { badge(for: item) }
                    .overlay {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
                            .padding(-2)
                    }
                Text(item.name)
                    .fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(selected ? Color.accentColor : .primary)
                if let origin {
                    Text(origin).foregroundStyle(.secondary)
                }
            }
            .frame(width: 90)
            .font(.caption)
            .lineLimit(1)
            .truncationMode(.middle)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.url.path)
        .accessibilityLabel(item.name)
        .accessibilityValue(
            [item.kind.rawValue, cloudStatus(for: item), origin].compactMap { $0 }.joined(separator: " · ")
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
    }

    @ViewBuilder
    private func badge(for item: MediaItem) -> some View {
        if let status = cloudStatus(for: item) {
            Text(status)
                .font(.caption2)
                .padding(.horizontal, 4)
                .background(.regularMaterial, in: Capsule())
                .frame(maxWidth: .infinity)
                .padding(.bottom, 3)
        } else if item.kind == .movie {
            Image(systemName: "play.fill")
                .font(.system(size: 8))
                .foregroundStyle(.white)
                .frame(width: 15, height: 15)
                .background(.black.opacity(0.65), in: Circle())
                .padding(3)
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
