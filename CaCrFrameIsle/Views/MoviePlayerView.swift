import AVKit
import SwiftUI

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

        init(streams: [MovieMPV.Stream]) {
            count = streams.count
            codec = streams.first?.codec.uppercased()
            channels = streams.first?.channels
            sampleRate = streams.first?.sampleRate
        }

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

    init(format: String, rate: Double?, audioTracks: [MovieMPV.Stream]) {
        codecs = format.isEmpty ? [] : [format.uppercased()]
        nominalRate = rate.map { Float($0) }
        estimatedDataRate = nil
        audio = audioTracks.isEmpty ? nil : Audio(streams: audioTracks)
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

/// Use the native player directly so that AVKit is linked even when the SwiftUI
/// video overlay cannot resolve its player superclass at runtime.
struct MoviePlayerView: NSViewRepresentable {
    // 只在暂停封面真正需要取帧时读取视图状态，不延长视图和播放器的生命周期。
    @MainActor
    final class Display {
        weak var view: AVPlayerView?
    }

    let player: AVPlayer
    var display: Display?

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
        display?.view = view
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player = nil
    }
}

struct MovieStage: View {
    let movie: MoviePlayback
    let controls: ViewingControls?
    let immersive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var nativePlaying = false
    @State private var display = MoviePlayerView.Display()

    private var playing: Bool { movie.mpv == nil ? nativePlaying : movie.playing }
    private var showControls: Bool { !immersive || controls?.visible != false || !playing || movie.tuning.showing }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                MovieSurface(movie: movie)
                if let player = movie.player {
                    native(player)
                    if let time = movie.posterTime {
                        MovieFrame(player: player, time: time) {
                            // 首帧就绪不保证隐藏窗口能合成视频层。离屏和续播时保留准确的暂停画面。
                            guard time == 0, !movie.seeking, let window = controls?.window, window.isVisible,
                                window.occlusionState.contains(.visible)
                            else { return false }
                            if movie.usesChapterLayer, let layer = movie.pip.native {
                                return layer.player === player && layer.isReadyForDisplay
                            }
                            guard let view = display.view else { return false }
                            return view.player === player && view.isReadyForDisplay
                        }
                        .accessibilityHidden(true)
                    }
                } else if !movie.ready {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { MovieCaptionLayer(movie: movie, tracks: movie.tracks) }
            .overlay(alignment: .top) { MovieNotice(movie: movie) }
            .clipped()
            .overlay {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { controls?.window?.toggleFullScreen(nil) }
                    .onTapGesture { movie.togglePlayback() }
                    .accessibilityHidden(true)
            }
            MovieControls(movie: movie, playing: playing)
                .onHover { inside in
                    if immersive { controls?.hovering = inside }
                }
                .frame(height: showControls ? MovieControls.height : 0, alignment: .top)
                .opacity(showControls ? 1 : 0)
                .accessibilityHidden(!showControls)
                .allowsHitTesting(showControls)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: showControls)
        }
        .background(.black)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            movie.savePosition()
        }
    }

    private func native(_ player: AVPlayer) -> some View {
        Group {
            if movie.usesChapterLayer {
                Color.clear
            } else {
                MoviePlayerView(player: player, display: display)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(player.publisher(for: \.rate).receive(on: DispatchQueue.main)) { nativePlaying = $0 != 0 }
        .task(id: movie.tracks.external != nil) { await movie.followTime(of: player) }
        .task { await movie.tracks.load(from: player, chapterLocales: movie.input?.chapterLocales) }
        .onReceive(
            NotificationCenter.default.publisher(
                for: AVPlayerItem.mediaSelectionDidChangeNotification, object: player.currentItem
            ).receive(on: DispatchQueue.main)
        ) { _ in
            if movie.player === player { movie.tracks.refresh() }
        }
    }
}

/// 初次暂停及时间轴悬停共用有尺寸上限的异步取帧。拖动时只给停留的目标解码。
struct MovieFrame: View {
    let player: AVPlayer
    let time: Double
    var cache: MoviePreviewCache?
    var posterReady: (() -> Bool)?
    @State private var reader: VideoThumbnails.FrameReader?
    @State private var frame: (time: Double, image: CGImage)?

    var body: some View {
        Color.clear
            .overlay {
                if let frame, frame.time == time {
                    Image(decorative: frame.image, scale: 1).resizable().scaledToFit()
                }
            }
            .task(id: time) {
                guard !Task.isCancelled else { return }
                if let image = cache?.frame(at: time) {
                    frame = (time, image)
                    return
                }
                guard time.isFinite, time >= 0, let item = player.currentItem,
                    let asset = item.asset as? AVURLAsset
                else { return }
                let poster = posterReady != nil
                try? await Task.sleep(for: .milliseconds(poster ? 60 : 80))
                guard !Task.isCancelled, player.currentItem === item, posterReady?() != true else { return }
                let limit: CGFloat = poster ? 1600 : 320
                let source =
                    reader
                    ?? VideoThumbnails.FrameReader(
                        asset: AVURLAsset(url: asset.url), limit: CGSize(width: limit, height: limit))
                // 暂停封面只读一次。悬停预览才需要在多个时间点之间复用生成器。
                if !poster { reader = source }
                let result = await withTaskCancellationHandler {
                    await source.image(
                        at: CMTime(seconds: time, preferredTimescale: 600),
                        tolerance: poster ? .zero : CMTime(value: 1, timescale: 4))
                } onCancel: {
                    Task { await source.cancel() }
                }
                guard !Task.isCancelled, player.currentItem === item else { return }
                if let result { cache?.insert(result.image, at: time) }
                frame = result.map { (time, $0.image) }
            }
    }
}
