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

struct VideoTrackInfo: Sendable {
    let codecs: [String]
    let nominalRate: Float?

    let estimatedDataRate: Float?
    let audio: Audio?

    struct Audio: Sendable {
        let count: Int
        let codec: String?
        let channels: UInt32?
        let sampleRate: Double?

        init?(count: Int, format: AudioStreamBasicDescription?) {
            guard count > 0 else { return nil }
            self.count = count
            codec = format.flatMap { VideoTrackInfo.codecName($0.mFormatID) }
            channels = format.flatMap { $0.mChannelsPerFrame > 0 ? $0.mChannelsPerFrame : nil }
            sampleRate = format.flatMap { $0.mSampleRate.isFinite && $0.mSampleRate > 0 ? $0.mSampleRate : nil }
        }
    }

    init(subtypes: [FourCharCode], rate: Float?, estimatedDataRate: Float? = nil, audio: Audio? = nil) {
        var names: [String] = []
        for name in subtypes.compactMap(Self.codecName) where !names.contains(name) { names.append(name) }
        codecs = names
        nominalRate = rate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.estimatedDataRate = estimatedDataRate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.audio = audio
    }

    private static func codecName(_ code: FourCharCode) -> String? {
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
        guard bytes.allSatisfy({ (32...126).contains($0) }),
            let tag = String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces), !tag.isEmpty
        else { return nil }
        switch tag {
        case "avc1", "avc3": return "H.264"
        case "hvc1", "hev1": return "HEVC"
        case "aac": return "AAC"
        case "lpcm": return "PCM"
        case "alac": return "ALAC"
        case ".mp3": return "MP3"
        default: return tag
        }
    }

    static func read(from asset: AVAsset) async -> Self? {
        guard !Task.isCancelled, let track = try? await asset.loadTracks(withMediaType: .video).first,
            !Task.isCancelled
        else { return nil }
        let formats = try? await track.load(.formatDescriptions)
        guard !Task.isCancelled else { return nil }
        let rate = try? await track.load(.nominalFrameRate)
        guard !Task.isCancelled else { return nil }
        let estimate = try? await track.load(.estimatedDataRate)
        let audio = await readAudio(from: asset)
        guard !Task.isCancelled else { return nil }
        return Self(
            subtypes: formats?.map { CMFormatDescriptionGetMediaSubType($0) } ?? [],
            rate: rate, estimatedDataRate: estimate, audio: audio)
    }

    static func readAudio(from asset: AVAsset) async -> Audio? {
        guard !Task.isCancelled, let tracks = try? await asset.loadTracks(withMediaType: .audio),
            let first = tracks.first, !Task.isCancelled
        else { return nil }
        let formats = try? await first.load(.formatDescriptions)
        guard !Task.isCancelled else { return nil }
        let format = formats?.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        return Audio(count: tracks.count, format: format)
    }
}

@MainActor @Observable
final class MoviePlayback: NSObject {
    private(set) var player: AVPlayer?
    private(set) var failed = false
    private(set) var trackInfo: VideoTrackInfo?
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

    func loadTrackInfo() async {
        guard trackInfo == nil, let player, let item = player.currentItem else { return }
        // 请求结束前持有原播放器及其访问对象，切换项目后丢弃迟到的结果。
        let info = await VideoTrackInfo.read(from: item.asset)
        guard !Task.isCancelled, self.player === player, player.currentItem === item else { return }
        trackInfo = info
    }

    func stop() {
        trackInfo = nil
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
