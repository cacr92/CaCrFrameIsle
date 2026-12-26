import AVKit
import SwiftUI

// AVPlayerView 解绑可能晚于视图消失，最后一个播放器引用释放前保留文件和目录授权。
private final class ScopedPlayer: AVPlayer {
    private let source: MediaFile
    private let folder: MediaFile?

    init(item: AVPlayerItem, source: MediaFile, folder: MediaFile?) {
        self.source = source
        self.folder = folder
        super.init()
        replaceCurrentItem(with: item)
    }
}

@MainActor @Observable
final class MoviePlayback: NSObject {
    private(set) var player: AVPlayer?
    private(set) var failed = false
    @ObservationIgnored private var observation: NSKeyValueObservation?

    func prepare(_ asset: AVURLAsset, source: MediaFile, folder: MediaFile?) {
        stop()
        failed = false
        let item = AVPlayerItem(asset: asset)
        player = ScopedPlayer(item: item, source: source, folder: folder)
        NotificationCenter.default.addObserver(
            self, selector: #selector(playbackFailed), name: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: item)
        observation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor [weak item] in
                guard item?.status == .failed else { return }
                self?.failIfCurrent(item)
            }
        }
    }

    @objc nonisolated private func playbackFailed(_ note: Notification) {
        guard let item = note.object as? AVPlayerItem else { return }
        Task { @MainActor [weak self, weak item] in self?.failIfCurrent(item) }
    }

    private func failIfCurrent(_ item: AVPlayerItem?) {
        guard let item, player?.currentItem === item else { return }
        stop()
        failed = true
    }

    func stop() {
        NotificationCenter.default.removeObserver(
            self, name: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil)
        observation?.invalidate()
        observation = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}

/// Use the native player directly so that AVKit is linked even when the SwiftUI
/// video overlay cannot resolve its player superclass at runtime.
struct MoviePlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player = nil
    }
}
