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
                        Thumbnail(item: item)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Text(item.kind.rawValue)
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
                    browser.query = ""
                    browser.kind = nil
                }
                .buttonStyle(.link)
                .disabled(browser.query.isEmpty && browser.kind == nil)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }
}

private struct Thumbnail: View {
    let item: MediaItem
    @Environment(\.displayScale) private var scale
    @State private var preview: NSImage?

    var body: some View {
        ZStack {
            if let preview {
                Image(nsImage: preview).resizable().scaledToFill()
            } else {
                Image(systemName: item.kind == .movie ? "film" : "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 54, height: 42)
        .background(.quaternary.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .accessibilityHidden(true)
        .task(id: item.id) {
            preview = nil
            let access = item.folderAccess ?? MediaFile(item.url)
            defer { withExtendedLifetime(access) {} }
            let request = QLThumbnailGenerator.Request(
                fileAt: item.url, size: CGSize(width: 80, height: 80), scale: scale,
                representationTypes: .thumbnail
            )
            let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            if !Task.isCancelled { preview = result?.nsImage }
        }
    }
}
