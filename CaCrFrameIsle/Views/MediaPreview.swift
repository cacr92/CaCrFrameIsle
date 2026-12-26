import AVKit
import SwiftUI

struct MediaPreview: View {
    let url: URL
    @State private var file: MediaFile?
    @State private var image: CGImage?
    @State private var player: AVPlayer?
    @State private var details = ""
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .accessibilityLabel(url.lastPathComponent)
                } else if let player {
                    MoviePlayerView(player: player)
                } else if failed {
                    ContentUnavailableView("无法预览", systemImage: "exclamationmark.triangle",
                        description: Text("请确认文件可读，且格式受系统支持。"))
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text(url.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(details)
                    .fixedSize()
                    .monospacedDigit()
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .task { await load() }
        .onDisappear {
            player?.pause()
            player = nil
            file = nil
        }
    }

    private func load() async {
        let source = MediaFile(url)
        do {
            let (preview, bytes) = try await source.loadPreview()
            try Task.checkCancellation()
            file = source
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            switch preview {
            case let .photo(photo, width, height):
                image = photo
                details = "\(width) × \(height) px  ·  \(size)"
            case let .movie(asset, duration):
                player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                let time = duration.isFinite ? Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)) : nil
                details = [time, size].compactMap { $0 }.joined(separator: "  ·  ")
            }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
