import AVKit
import SwiftUI

struct MediaPreview: View {
    let item: MediaItem
    let decoder: PhotoDecoder
    @Binding var showInfo: Bool
    @State private var file: MediaFile?
    @State private var image: CGImage?
    @State private var movie = MoviePlayback()
    @State private var details: MediaFile.Details?
    @State private var failed = false
    @State private var controls = PhotoControls()

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let image {
                    PhotoView(image: image, controls: controls)
                        .accessibilityLabel(item.name)
                } else if let player = movie.player {
                    MoviePlayerView(player: player)
                } else if failed || movie.failed {
                    ContentUnavailableView(
                        "无法预览", systemImage: "exclamationmark.triangle",
                        description: Text("请确认文件可读，且格式受系统支持。"))
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("previewName")
                Spacer()
                if let details {
                    Text(
                        [details.dimensions, details.time, details.size].compactMap { $0 }.joined(
                            separator: "  ·  ")
                    )
                    .monospacedDigit()
                    .lineLimit(1)
                    .accessibilityIdentifier("mediaSummary")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .toolbar {
            if image != nil {
                ToolbarItemGroup {
                    Button("缩小", systemImage: "minus.magnifyingglass") { controls.scroll?.zoom(by: 0.8) }
                        .keyboardShortcut("-")
                        .accessibilityIdentifier("zoomOut")
                    Button("放大", systemImage: "plus.magnifyingglass") { controls.scroll?.zoom(by: 1.25) }
                        .keyboardShortcut("=")
                        .accessibilityIdentifier("zoomIn")
                    Button("适应窗口", systemImage: "arrow.down.right.and.arrow.up.left") { controls.scroll?.fit() }
                        .keyboardShortcut("0")
                        .accessibilityIdentifier("fit")
                    Button("向右旋转", systemImage: "rotate.right") { controls.scroll?.rotate() }
                        .keyboardShortcut("r")
                        .accessibilityIdentifier("rotate")
                }
            }
        }
        .inspector(isPresented: $showInfo) {
            MediaInfoView(item: item, details: details)
                .inspectorColumnWidth(min: 215, ideal: 250, max: 340)
        }
        .task { await load() }
        .onDisappear {
            movie.stop()
            file = nil
        }
    }

    private func load() async {
        let source = MediaFile(item.url)
        do {
            let result = try await source.loadPreview(decoder: decoder)
            try Task.checkCancellation()
            details = result.details
            switch result.preview {
            case .photo(let photo):
                file = source
                image = photo
            case .movie(let asset): movie.prepare(asset, source: source, folder: item.folderAccess)
            }
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
