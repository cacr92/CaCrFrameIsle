import AVKit
import SwiftUI
import Testing

@testable import CaCrFrameIsle

extension ViewerTests {
    @Test func inspectorAndControlsShowTheSameWholeSeconds() {
        for (seconds, expected) in [
            (0.8, "0:00"), (59.9, "0:59"), (60.6, "1:00"), (3599.9, "59:59"), (3600.9, "1:00:00"),
        ] {
            let details = MediaFile.Details(bytes: 1, duration: seconds)
            #expect(details.time == expected)
            #expect(MovieControls.timestamp(seconds) == expected)
        }
        for invalid in [-1, .nan, .infinity, .greatestFiniteMagnitude] as [Double] {
            #expect(MediaFile.Details(bytes: 1, duration: invalid).time == nil)
            #expect(MovieControls.timestamp(invalid) == "–:––")
        }
    }

    @Test func posterOnlyDecodesWhenThePlayerHasNoDisplayFrame() async throws {
        let player = AVPlayer(url: try ViewerFixtures.file("02-video.mp4"))
        defer { player.replaceCurrentItem(with: nil) }
        let cache = MoviePreviewCache()
        for ready in [true, false] {
            var checked = false
            let poster = MovieFrame(player: player, time: 0, cache: cache) {
                checked = true
                return ready
            }
            try await withHostedWindow(poster, size: CGSize(width: 320, height: 180)) { _, _ in
                try await waitForMovie { checked && (ready || cache.frame(at: 0) != nil) }
                #expect((cache.frame(at: 0) == nil) == ready)
            }
        }
    }

    @Test func movieControlsBelowPreview() async throws {
        let browser = BrowserModel()
        browser.open([try ViewerFixtures.directory()], directories: true)
        await browser.load(try #require(browser.request))
        browser.move(by: 1)
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            let movie = try await rendered(AVPlayerView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && $0.player?.currentItem?.status == .readyToPlay
            }
            try await Task.sleep(for: .milliseconds(450))
            let button = try await rendered(MovieFullScreenButton.Button.self, in: host) { $0.window === window }
            _ = try checkBar(movie, button, in: host)
            try recordLayout(host, name: "VideoControls.png") { bitmap in
                // 样本在窗口中心是亮色条。只检查播放器状态会漏掉离屏合成时的黑画面。
                let pixel = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)
                let color = try #require(pixel?.usingColorSpace(.deviceRGB))
                #expect(color.brightnessComponent > 0.5 && color.saturationComponent > 0.5)
            }
            let player = try #require(movie.player)
            let volume = try #require(descendant(NSSlider.self, in: host) { $0.accessibilityLabel() == "音量" })
            volume.doubleValue = 0.25
            let sent = volume.sendAction(volume.action, to: volume.target)
            #expect(sent && player.volume == 0.25)
            window.setContentSize(CGSize(width: 720, height: 440))
            // 先核对收窄后的单侧栏布局，再展开检查器核对最窄布局。
            _ = try await rendered(AVPlayerView.self, in: host) {
                $0 === movie && (460..<580).contains($0.bounds.width)
            }
            _ = try checkBar(movie, button, in: host)
            browser.showInfo = true
            // 隐藏窗口可能在下一次布局时才应用检查器宽度，等待真实的双侧栏尺寸。
            _ = try await rendered(AVPlayerView.self, in: host) {
                $0 === movie && $0.bounds.width > 0 && $0.bounds.width < 370
            }
            #expect(movie.bounds.width > 0 && movie.bounds.width < 370)
            let progress = try checkBar(movie, button, in: host)
            try recordLayout(host, name: "VideoCompact.png")
            #expect(movie.player === player && volume.window == nil)
            progress.doubleValue = progress.maxValue / 2
            let sought = progress.sendAction(progress.action, to: progress.target)
            #expect(sought)
            _ = try await rendered(AVPlayerView.self, in: host) {
                $0 === movie && abs(player.currentTime().seconds - progress.maxValue / 2) < 0.01
            }
            browser.move(by: -1)
            _ = try await rendered(PhotoScrollView.self, in: host)
            #expect(button.window == nil && progress.window == nil && movie.player == nil)
        }
    }

    private func checkBar(_ movie: AVPlayerView, _ button: NSButton, in host: NSView) throws -> NSSlider {
        let frame = movie.convert(movie.bounds, to: host)
        let controls = button.convert(button.bounds, to: host)
        #expect(movie.controlsStyle == .none)
        #expect(frame.height > 0 && host.bounds.contains(frame))
        #expect(!controls.isEmpty && host.bounds.contains(controls))
        #expect(controls.minY >= frame.maxY && controls.maxY <= frame.maxY + MovieControls.height)
        #expect(controls.midY >= frame.maxY + 36)
        let progress = try #require(
            descendant(NSSlider.self, in: host) {
                $0.accessibilityLabel() == "播放进度"
            })
        let track = progress.convert(progress.bounds, to: host)
        #expect(progress.isEnabled && progress.maxValue > 0)
        #expect(track.minY >= frame.maxY && track.maxY <= frame.maxY + MovieControls.height)
        #expect(
            track.width > 60 && track.minX >= frame.minX && track.maxX <= frame.maxX && track.maxY <= controls.minY
        )
        return progress
    }

    @Test func videoBarControlsCurrentPlayer() async throws {
        let source = try ViewerFixtures.file("02-video.mp4")
        let movie = MoviePlayback()
        movie.prepare(AVURLAsset(url: source), source: MediaFile(source), folder: nil)
        defer { movie.stop() }
        let player = try #require(movie.player)
        let end = ContinuousClock.now + .seconds(5)
        while !movie.ready && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(20))
        }
        let item = try #require(player.currentItem)
        let length = item.duration.seconds
        try #require(length.isFinite && length > 0)
        let controls = movie
        try #require(movie.ready && item.status == .readyToPlay)
        controls.setVolume(0.4)
        #expect(player.volume == 0.4 && !player.isMuted)
        controls.toggleSound()
        #expect(player.isMuted)
        controls.setVolume(0)
        controls.toggleSound()
        #expect(!player.isMuted && player.volume == 1)
        player.isMuted = true
        let speed = MovieSpeeds(movie: controls, speed: controls.speed).selection
        #expect(speed.wrappedValue == controls.speed)
        speed.wrappedValue = 1.5
        #expect(player.defaultRate == 1.5 && player.rate == 0)
        speed.wrappedValue = .nan
        #expect(controls.speed == 1.5 && player.defaultRate == 1.5)
        controls.togglePlayback()
        #expect(player.rate == 1.5)
        speed.wrappedValue = 0.75
        #expect(player.rate == 0.75)
        controls.togglePlayback()
        #expect(player.rate == 0)
        for target in [length / 2, -10, length + 10] {
            let desired = min(length, max(target, 0))
            controls.seek(to: target)
            let limit = ContinuousClock.now + .seconds(3)
            while abs(player.currentTime().seconds - desired) > 0.01 && ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(abs(player.currentTime().seconds - desired) <= 0.01)
        }
        #expect(MovieControls.timestamp(65) == "1:05")
        #expect(MovieControls.timestamp(3723) == "1:02:03")
        #expect(MovieControls.timestamp(.nan) == "–:––")
    }
}
