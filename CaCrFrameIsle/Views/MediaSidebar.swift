import QuickLookThumbnailing
import SwiftUI

struct MediaSidebar: View {
    @Bindable var browser: BrowserModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: browser.library?.folder == nil ? "photo.stack" : "folder")
                Text(browser.library?.folder?.lastPathComponent ?? "所选文件")
                    .font(.headline).lineLimit(1)
                Spacer()
                Text("\(browser.visible.count)").monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            TextField("搜索文件名", text: $browser.query)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("filenameSearch")
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            Picker("类型", selection: $browser.kind) {
                Text("全部").tag(nil as MediaKind?)
                ForEach(MediaKind.allCases, id: \.self) { kind in
                    Text(kind.rawValue).tag(Optional(kind))
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            ScrollViewReader { proxy in
                List(
                    browser.visible,
                    selection: Binding(
                        get: { browser.selected?.id }, set: { browser.select($0) }
                    )
                ) { item in
                    HStack(spacing: 10) {
                        Thumbnail(item: item).id(item.previewID)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Text(subtitle(for: item))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(item.id)
                    .contextMenu {
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                    }
                }
                .listStyle(.sidebar)
                .onChange(of: browser.selected?.id) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            Divider()
            HStack {
                Text("\((browser.index ?? -1) + 1) / \(browser.visible.count)")
                    .monospacedDigit()
                    .accessibilityIdentifier("position")
                Spacer()
                Button("清除筛选") {
                    browser.clearFilters()
                }
                .buttonStyle(.link)
                .disabled(browser.query.isEmpty && browser.kind == nil)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    private func subtitle(for item: MediaItem) -> String {
        switch item.cloud {
        case .notDownloaded: "\(item.kind.rawValue) · iCloud 未下载"
        case .stale: "\(item.kind.rawValue) · 本地旧版"
        case .local, .current, .unknown: item.kind.rawValue
        }
    }
}

struct ThumbnailRequest: Equatable, Sendable {
    let url: URL
    let scale: CGFloat
    var size = CGSize(width: 80, height: 80)

    @MainActor
    func load(
        access: MediaFile,
        cloud: CloudState = .local,
        generate: @MainActor (QLThumbnailGenerator.Request) async -> CGImage? = { request in
            await withCheckedContinuation { continuation in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { result, _ in
                    continuation.resume(returning: result?.cgImage)
                }
            }
        },
        cancel: @escaping @MainActor (QLThumbnailGenerator.Request) -> Void = {
            QLThumbnailGenerator.shared.cancel($0)
        }
    ) async -> CGImage? {
        defer { withExtendedLifetime(access) {} }
        guard await cloud.canRead(url), !Task.isCancelled else { return nil }
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: size, scale: scale, representationTypes: .thumbnail)
        // 生成和取消均在主执行器上提交，Quick Look 异步生成图像。
        let stop: @MainActor @Sendable () -> Void = { cancel(request) }
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return nil }
            let result = await generate(request)
            return Task.isCancelled ? nil : result
        } onCancel: {
            Task { @MainActor in stop() }
        }
    }
}

private struct Thumbnail: View {
    let item: MediaItem
    @Environment(\.displayScale) private var scale
    @State private var preview: CGImage?

    var body: some View {
        let request = ThumbnailRequest(url: item.url, scale: scale)
        ZStack {
            if let preview {
                Image(decorative: preview, scale: scale).resizable().scaledToFill()
            } else if item.cloud == .notDownloaded {
                Image(systemName: "icloud").foregroundStyle(.secondary)
            } else {
                Image(systemName: item.kind == .movie ? "film" : "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 54, height: 42)
        .background(.quaternary.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .accessibilityHidden(true)
        .task(id: request) {
            guard item.cloud != .notDownloaded else { return }
            let result = await request.load(access: item.folderAccess ?? MediaFile(item.url), cloud: item.cloud)
            if !Task.isCancelled { preview = result }
        }
    }
}
