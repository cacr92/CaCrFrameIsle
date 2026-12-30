import AVKit
import SwiftUI

/// 使用系统画中画服务。原生视频从同一 AVPlayer 取画面，兼容内核直接复用渲染层。
@MainActor @Observable
final class MoviePiP: NSObject {
    private(set) var active = false
    @ObservationIgnored weak var movie: MoviePlayback?
    @ObservationIgnored weak var native: AVPlayerLayer?
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var starting: Task<Void, Never>?

    var supported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func toggle(_ movie: MoviePlayback) {
        if controller != nil { return stop() }
        guard supported else { return }
        self.movie = movie
        if let mpv = movie.mpv {
            let content = AVPictureInPictureController.ContentSource(
                sampleBufferDisplayLayer: mpv.client.surface, playbackDelegate: self)
            controller = AVPictureInPictureController(contentSource: content)
        } else if let native, let player = movie.player {
            if !movie.usesChapterLayer { native.player = player }
            controller = AVPictureInPictureController(playerLayer: native)
        }
        guard let controller else { fail(); return }
        controller.delegate = self
        starting = Task { [weak self, weak controller] in
            for _ in 0..<40 {
                guard let controller, !Task.isCancelled, self?.controller === controller else { return }
                if controller.isPictureInPicturePossible {
                    controller.startPictureInPicture()
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            if !Task.isCancelled { self?.fail() }
        }
    }

    private func stop() {
        if active { controller?.stopPictureInPicture() } else { disconnect() }
    }

    func disconnect(detaching: Bool = false) {
        starting?.cancel()
        starting = nil
        controller?.delegate = nil
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
        controller = nil
        // 章节视频的画中画和窗口共享图层，退出画中画后仍需显示。
        if detaching || movie?.usesChapterLayer == false { native?.player = nil }
        if detaching { native = nil }
        movie = nil
        active = false
    }

    func update() {
        if movie?.mpv != nil { controller?.invalidatePlaybackState() }
    }

    private func fail() {
        movie?.tuning.message = "当前画面无法启动系统画中画。"
        disconnect()
    }

}

extension MoviePiP: @preconcurrency AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        if self.controller === controller { active = true }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        if self.controller === controller { disconnect() }
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error
    ) {
        if self.controller === controller { fail() }
    }

}

extension MoviePiP: @preconcurrency AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        if playing { movie?.play() } else { movie?.pause() }
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ pip: AVPictureInPictureController) -> CMTimeRange {
        guard let movie else { return .invalid }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        let start = CMTimeSubtract(now, CMTime(seconds: movie.position, preferredTimescale: 600))
        return CMTimeRange(start: start, duration: CMTime(seconds: movie.duration, preferredTimescale: 600))
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        movie?.playing != true
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        if active {
            movie?.mpv?.client.resize(CGSize(width: Int(newRenderSize.width), height: Int(newRenderSize.height)))
        }
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, skipByInterval interval: CMTime,
        completion: @escaping () -> Void
    ) {
        movie?.skip(interval.seconds)
        completion()
    }
}

struct MovieSurface: NSViewRepresentable {
    let movie: MoviePlayback

    func makeNSView(context: Context) -> CanvasView {
        let view = CanvasView()
        if let mpv = movie.mpv {
            view.client = mpv.client
            view.layer = mpv.client.surface
        } else {
            let native = AVPlayerLayer(player: movie.usesChapterLayer ? movie.player : nil)
            native.videoGravity = .resizeAspect
            movie.pip.native = native
            view.layer = native
        }
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: CanvasView, context: Context) {
        if !movie.pip.active { view.updateSize() }
    }

    static func dismantleNSView(_ view: CanvasView, coordinator: ()) {
        (view.layer as? AVPlayerLayer)?.player = nil
        view.client = nil
        view.layer = nil
    }

    final class CanvasView: NSView {
        weak var client: FIPlayer?

        override func layout() {
            super.layout()
            updateSize()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            updateSize()
        }

        func updateSize() { client?.resize(convertToBacking(bounds).size) }
    }
}
