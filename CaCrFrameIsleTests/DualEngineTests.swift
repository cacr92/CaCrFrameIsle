import AVKit
import SwiftUI
import Testing

@testable import CaCrFrameIsle

extension ViewerTests {
    @Test func containerRoutingDecodesVideoAndSurroundAudio() async throws {
        for (name, ext) in [("Cinema", "mkv"), ("Motion", "avi"), ("Clay", "webm"), ("Surround", "mkv")] {
            let url = try filmURL(name, ext)
            let browser = BrowserModel()
            browser.display(try await MediaLibrary.read([url]))
            let item = try #require(browser.selected)
            #expect(item.kind == .movie)
            let (input, _) = try await MovieSource.probe(
                item, source: MediaFile(url), checking: MediaFile.localSize)
            #expect(!input.native)
            let stills = MovieStills.shared
            await stills.store(.init(image: nil, duration: 1), for: item.previewID)
            let probe = try #require(await stills.sample(url, version: item.previewID))
            let cover = try #require(probe.image)
            #expect(cover.width <= 256 && cover.height <= 256 && cover.width > cover.height)
            #expect(await browser.movies.durations.duration(of: item) == probe.duration)
            let movie = MoviePlayback()
            movie.prepare(input, version: item.previewID, browser: browser)
            defer { movie.stop() }
            try await waitForMovie { movie.ready || movie.failed }
            try #require(movie.ready, "未能解码 \(name)")
            let mpv = try #require(movie.mpv)
            let selection = MovieEngineMenu(movie: movie).$movie.enginePreference
            selection.wrappedValue = .native
            #expect(selection.wrappedValue == .automatic && movie.mpv === mpv)
            try await waitForMovie { mpv.size.width > 0 }
            #expect(movie.player == nil && movie.engine == .mpv && movie.duration > 1)
            #expect(movie.trackInfo?.codecs.isEmpty == false)
            if name == "Surround" { #expect(movie.trackInfo?.audio?.codec == "DTS") }
            if name == "Cinema" {
                #expect(mpv.audio.first?.codec == "ac3")
                #expect(mpv.subtitles.first?.codec == "ass")
            }
            movie.play()
            try await waitForMovie { movie.position > 0.15 }
            if name == "Cinema" || name == "Surround" {
                try await waitForMovie { mpv.audioSampleRate == 48_000 }
            }
            movie.pause()
            #expect(!movie.playing)
            movie.seek(to: 0)
            try await waitForMovie { !movie.seeking && movie.position < 0.1 }
            #expect(movie.tuning.message == nil)
        }
    }

    @Test func sampleBufferShowsStyledSubtitlesAndDetachesWhenChangingMovie() async throws {
        let url = try filmURL("Cinema", "mkv")
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([url, filmURL("Tracks", "mp4")]))
        try await withWindow(browser) { _, host in
            let canvas = try await rendered(MovieSurface.CanvasView.self, in: host) {
                $0.client != nil && browser.currentMovie?.ready == true
            }
            let movie = try #require(browser.currentMovie)
            let mpv = try #require(movie.mpv)
            #expect(canvas.layer === mpv.client.surface)
            mpv.set("sid", "1")
            movie.seek(to: 1)
            movie.play()
            try await waitForMovie { movie.position > 1.25 }
            movie.pause()
            let renderer = mpv.client.surface.sampleBufferRenderer
            #expect(renderer.status != .failed)
            // 不可见窗口不一定有 WindowServer 合成结果，直接验证显示层接收的 BGRA 帧。
            try await waitForMovie { mpv.client.framesRendered > 1 }
            let image = try #require(mpv.client.renderedFrame())
            try recordFrame(image, name: "ASS-on.png")
            #expect(Self.hasYellowText(image))
            if #available(macOS 14.4, *), let displayed = renderer.displayedPixelBuffer() {
                #expect(Self.hasYellowText(displayed))
            }
            movie.chooseSubtitle(nil)
            movie.seek(to: 2)
            try await waitForMovie {
                guard !movie.seeking, let plain = mpv.client.renderedFrame() else { return false }
                return !Self.hasYellowText(plain)
            }
            try recordFrame(try #require(mpv.client.renderedFrame()), name: "ASS-off.png")
            browser.skipMovie(forward: true)
            let surface = try await rendered(MovieSurface.CanvasView.self, in: host) {
                ($0.layer as? AVPlayerLayer)?.player != nil
            }
            let native = try #require(surface.layer as? AVPlayerLayer)
            #expect(native.player != nil && native.player === browser.currentMovie?.player)
            #expect(canvas.client == nil && mpv.client.receive == nil && canvas.layer == nil)
        }
    }

    private func recordFrame(_ buffer: CVPixelBuffer, name: String) throws {
        let source = CIImage(cvPixelBuffer: buffer)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let frame = try #require(context.createCGImage(source, from: source.extent))
        let bitmap = NSBitmapImageRep(cgImage: frame)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        Attachment.record(data, named: name)
    }

    private static func hasYellowText(_ image: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA,
            CVPixelBufferLockBaseAddress(image, .readOnly) == 0
        else { return false }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else {
            return false
        }
        let height = CVPixelBufferGetHeight(image)
        for row in (height * 2 / 5)..<(height * 3 / 5) {
            let line = bytes.advanced(by: row * CVPixelBufferGetBytesPerRow(image))
            for offset in stride(from: 0, to: CVPixelBufferGetWidth(image) * 4, by: 8) {
                guard line[offset + 3] == 255 && line[offset] < 100 else { continue }
                if line[offset + 1] > 160 && line[offset + 2] > 160 { return true }
            }
        }
        return false
    }
}

extension ViewerTests {
    @Test func preservePositionWhenImportingASSAndReturningToNative() async throws {
        let url = try filmURL("Tracks", "mp4")
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([url]))
        let item = try #require(browser.selected)
        let (input, _) = try await MovieSource.probe(item, source: MediaFile(url), checking: MediaFile.localSize)
        let movie = MoviePlayback()
        movie.prepare(input, version: item.previewID, browser: browser)
        defer { movie.stop() }
        try await waitForMovie { movie.ready }
        let original = try #require(movie.player)
        movie.setVolume(0.33)
        movie.setSpeed(1.5)
        movie.toggleSound()
        movie.seek(to: 3)
        try await movie.importSubtitle(filmURL("Effects", "ass"))
        try await waitForMovie { movie.ready && movie.mpv?.subtitles.contains(where: \.isExternal) == true }
        try #require(movie.engine == .mpv && original.currentItem == nil)
        try await checkRapidSubtitleReplacement(movie)
        weak var access: MediaFile?
        access = movie.mpv?.external
        #expect(access != nil)
        movie.delaySubtitle(0.4)
        #expect(movie.tracks.subtitleDelay == 0.4)
        movie.chooseSubtitle(nil)
        #expect(movie.tracks.subtitleDelay == 0)
        let audio = try #require(movie.mpv?.audio.last)
        movie.mpv?.set("aid", String(audio.id))
        try await waitForMovie { movie.mpv?.audio.last?.selected == true }
        try await waitForMovie { !movie.seeking }
        #expect(abs(movie.position - 3) < 0.3, "兼容内核完成定位后的时间 \(movie.position)")
        #expect(!movie.playing)
        let selection = MovieEngineMenu(movie: movie).$movie.enginePreference
        #expect(selection.wrappedValue == .automatic && movie.engine == .mpv)
        selection.wrappedValue = .native
        #expect(selection.wrappedValue == .native)
        try await waitForMovie { movie.ready && !movie.seeking && access == nil }
        let current = try #require(movie.player)
        #expect(current.volume == 0.33 && current.defaultRate == 1.5 && current.isMuted)
        #expect(current !== original && abs(current.currentTime().seconds - 3) < 0.3)
        #expect(movie.tuning.message == nil)
    }

    @Test func effectsAndSystemPictureInPictureCallbacks() async throws {
        let url = try filmURL("Tracks", "mp4")
        let movie = MoviePlayback()
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        defer { movie.stop() }
        try await waitForMovie { movie.ready }
        var effects = MovieEffects()
        effects.gains = MovieEffects.Preset.dialogue.gains
        effects.color[.brightness] = 20
        movie.adjust(effects)
        try await waitForMovie { movie.mpv?.loaded == true }
        let client = try #require(movie.mpv?.client)
        let pip = movie.pip
        pip.movie = movie
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: client.surface,
            playbackDelegate: pip)
        let controller = AVPictureInPictureController(contentSource: source)
        #expect(pip.pictureInPictureControllerIsPlaybackPaused(controller))
        let range = pip.pictureInPictureControllerTimeRangeForPlayback(controller)
        #expect(abs(range.duration.seconds - 12) < 0.2)
        var completed = false
        pip.pictureInPictureController(controller, skipByInterval: CMTime(seconds: 1, preferredTimescale: 600)) {
            completed = true
        }
        #expect(completed && movie.position == 1)
        pip.pictureInPictureController(controller, setPlaying: true)
        try await waitForMovie { movie.position > 1.3 }
        pip.pictureInPictureController(controller, setPlaying: false)
        #expect(!movie.playing && movie.tuning.message == nil)
        movie.adjust(MovieEffects())
        try await Task.sleep(for: .milliseconds(220))
        #expect(movie.tuning.message == nil && !movie.tuning.settings.active)
        movie.stop()
        #expect(pip.movie == nil && client.receive == nil)
    }
}

extension ViewerTests {
    @Test func movieStudioAndCustomPlaylistLayouts() async throws {
        let browser = BrowserModel()
        let video = try ViewerFixtures.file("02-video.mp4")
        let other = try filmURL("Tracks", "mp4")
        let photo = try ViewerFixtures.file("01-photo.png")
        browser.display(try await MediaLibrary.read([video, photo, other]))
        let keys = browser.movieIndices.map { MovieHistory.key(for: browser.visible[$0].previewID) }
        try #require(keys.count == 2)
        browser.history.toggleFavorite(keys[0])
        browser.history.record(keys[1], seconds: 5, duration: 12)
        browser.movies.mode = .sequential
        let size = CGSize(width: 344, height: 376)
        _ = browser.history.playlists.create("周末放映", keys: keys)
        try await withHostedWindow(
            MovieList(browser: browser, scope: .custom, close: {}), size: size, appearance: .aqua
        ) { window, host in
            try await Task.sleep(for: .milliseconds(420))
            try recordLayout(host, name: "VideoPlaylist.png")
            #expect(!window.isVisible && !window.isKeyWindow && host.bounds.size == size)
        }
        let movie = MoviePlayback()
        movie.prepare(AVURLAsset(url: video), source: MediaFile(video), folder: nil)
        defer { movie.stop() }
        try await waitForMovie { movie.ready }
        for audio in [false, true] {
            if audio {
                var effects = MovieEffects()
                effects.gains = MovieEffects.Preset.theater.gains
                movie.adjust(effects)
                try await waitForMovie { movie.mpv?.loaded == true }
            }
            let studio = MovieStudio(movie: movie, audio: audio)
            try await withHostedWindow(studio, size: size, appearance: .aqua) { window, host in
                try await Task.sleep(for: .milliseconds(200))
                try recordLayout(host, name: audio ? "VideoAudio.png" : "VideoEffects.png")
                #expect(!window.isVisible && !window.isKeyWindow && host.bounds.size == size)
            }
        }
    }

    @Test func cancelledLoadsAndBrokenMediaReleaseAllGrants() async throws {
        let movie = MoviePlayback()
        weak var lastAccess: MediaFile?
        weak var directory: MediaFile?
        for _ in 0..<8 {
            let url = try filmURL("Cinema", "mkv")
            let access = MediaFile(url)
            let folder = MediaFile(url.deletingLastPathComponent())
            lastAccess = access
            directory = folder
            movie.prepare(
                MovieSource(asset: AVURLAsset(url: url), file: access, folder: folder, native: false, length: 0),
                version: nil, browser: nil)
            #expect(movie.input?.folder === directory && movie.input?.file === lastAccess)
            movie.stop()
        }
        try await waitForMovie { lastAccess == nil && directory == nil }
        let broken = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mkv")
        try Data("bad video".utf8).write(to: broken)
        defer { try? FileManager.default.removeItem(at: broken) }
        movie.prepare(
            MovieSource(
                asset: AVURLAsset(url: broken), file: MediaFile(broken), folder: nil,
                native: false, length: 0), version: nil, browser: nil)
        try await waitForMovie { movie.failed }
        #expect(movie.mpv == nil && movie.input == nil)
        let valid = try filmURL("Tracks", "mp4")
        movie.prepare(AVURLAsset(url: valid), source: MediaFile(valid), folder: nil)
        defer { movie.stop() }
        try await waitForMovie { movie.ready }
        movie.selectEngine(.mpv)
        movie.incompatible()
        try await waitForMovie { movie.ready }
        #expect(movie.engine == .native && movie.recovered && !movie.failed)
    }
}

extension ViewerTests {
    @Test func colorAdjustmentAndExplicitSSAOnLocalFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let video = root.appending(path: "旅行 #1 '绿幕'.avi")
        let subtitle = video.deletingPathExtension().appendingPathExtension("ssa")
        try FileManager.default.copyItem(at: filmURL("Motion", "avi"), to: video)
        let source = Self.legacyCaption
        try source.write(to: subtitle, atomically: true, encoding: .utf8)
        let movie = MoviePlayback()
        movie.tuning.preference = .mpv
        movie.prepare(AVURLAsset(url: video), source: MediaFile(video), folder: MediaFile(root))
        defer { movie.stop() }
        let mpv = try #require(movie.mpv)
        let client = mpv.client
        try await waitForMovie { movie.ready && Self.redChannel(client) != nil }
        let red = try #require(Self.redChannel(client))
        #expect(mpv.subtitles.isEmpty)
        var effects = MovieEffects()
        effects.color[.brightness] = 40
        movie.adjust(effects)
        try await Task.sleep(for: .milliseconds(160))
        movie.seek(to: 0.5)
        try await waitForMovie { !movie.seeking && (Self.redChannel(client) ?? 0) > red + 20 }
        movie.adjust(MovieEffects())
        try await Task.sleep(for: .milliseconds(160))
        movie.seek(to: 1.0)
        try await waitForMovie { !movie.seeking && abs((Self.redChannel(client) ?? 300) - red) < 5 }
        try await movie.importSubtitle(subtitle)
        try await waitForMovie { mpv.subtitles.contains { $0.isExternal && $0.selected } }
        for time in [1.75, 0.5, 2.0] { movie.seek(to: time) }
        try await waitForMovie {
            guard !movie.seeking, let frame = client.renderedFrame() else { return false }
            return Self.hasYellowText(frame) && abs(movie.position - 2) < 0.1
        }
        #expect(movie.tuning.message == nil)
        let original = try Data(contentsOf: filmURL("Motion", "avi"))
        let after = try Data(contentsOf: video)
        #expect(after == original)
    }

    private static let legacyCaption = """
        [Script Info]
        ScriptType: v4.00
        PlayResX: 320
        PlayResY: 180
        [V4 Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, \
        TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, Shadow, \
        Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding
        Style: Default,Helvetica,30,65535,65535,0,0,-1,0,1,2,1,6,5,5,5,0,1
        [Events]
        Format: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: Marked=0,0:00:00.00,0:00:02.90,Default,,0,0,0,,{\\an5\\pos(160,90)}FrameIsle SSA
        """

    private static func redChannel(_ client: FIPlayer) -> Int? {
        guard let frame = client.renderedFrame(), CVPixelBufferLockBaseAddress(frame, .readOnly) == 0 else {
            return nil
        }
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(frame)?.assumingMemoryBound(to: UInt8.self) else {
            return nil
        }
        let row = CVPixelBufferGetHeight(frame) / 3
        let offset = row * CVPixelBufferGetBytesPerRow(frame) + CVPixelBufferGetWidth(frame) / 2 * 4
        return bytes[offset + 3] == 255 && bytes[offset + 1] > 80 ? Int(bytes[offset + 2]) : nil
    }

    @Test func localPlaybackIgnoresDisguisedPlaylists() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mkv")
        let sample = try filmURL("Cinema", "mkv")
        try "#EXTM3U\n\(sample.path)\n".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await MovieStills.shared.sample(file, version: nil) == nil)
        let movie = MoviePlayback()
        movie.prepare(
            MovieSource(
                asset: AVURLAsset(url: file), file: MediaFile(file), folder: nil, native: false, length: 0),
            version: nil, browser: nil)
        defer { movie.stop() }
        try await waitForMovie { movie.ready || movie.failed }
        #expect(movie.failed && movie.mpv == nil)
    }
}

extension ViewerTests {
    @Test func systemPlaybackErrorRetriesOnlyOnceAndIgnoresStaleCallbacks() async throws {
        let url = try filmURL("Tracks", "mp4")
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([url]))
        let item = try #require(browser.selected)
        let (input, _) = try await MovieSource.probe(item, source: MediaFile(url), checking: MediaFile.localSize)
        try #require(input.native)
        let movie = MoviePlayback()
        movie.prepare(input, version: item.previewID, browser: browser)
        defer { movie.stop() }
        try await waitForMovie { movie.ready }
        let native = try #require(movie.player?.currentItem)
        movie.seek(to: 4)
        movie.play()
        try await waitForMovie { !movie.seeking && movie.mediaTime > 4.05 }
        let failed = AVPlayerItem.failedToPlayToEndTimeNotification
        NotificationCenter.default.post(name: failed, object: native)
        try await waitForMovie { movie.mpv?.loaded == true && !movie.seeking && movie.position > 4.1 }
        let backend = try #require(movie.mpv)
        NotificationCenter.default.post(name: failed, object: native)
        try await Task.sleep(for: .milliseconds(120))
        #expect(movie.recovered && movie.playing && movie.mpv === backend)
        movie.incompatible()
        #expect(movie.failed && movie.player == nil && movie.mpv == nil)
    }
}
