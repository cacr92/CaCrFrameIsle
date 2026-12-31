import AVKit
import SwiftUI
import Testing

@testable import CaCrFrameIsle

extension ViewerTests {
    func filmURL(_ name: String, _ ext: String) throws -> URL {
        try #require(Bundle(for: ViewerFixtures.self).url(forResource: name, withExtension: ext))
    }

    func checkRapidSubtitleReplacement(_ movie: MoviePlayback) async throws {
        let backend = try #require(movie.mpv)
        let sample = try filmURL("Effects", "ass")
        let temporary = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).ass")
        try FileManager.default.copyItem(at: sample, to: temporary)
        defer { try? FileManager.default.removeItem(at: temporary) }
        weak var original: MediaFile?
        original = backend.external
        backend.load(MediaFile(temporary))
        weak var replaced: MediaFile?
        replaced = backend.external
        backend.load(MediaFile(sample))
        try await waitForMovie {
            let external = backend.subtitles.filter(\.isExternal)
            return original == nil && replaced == nil && external.count == 1
                && external.first?.title.contains(sample.lastPathComponent) == true
        }
        #expect(movie.tuning.message == nil)
    }

    private func trackSample() throws -> URL {
        try filmURL("Tracks", "mp4")
    }

    func waitForMovie(
        sourceLocation: SourceLocation = #_sourceLocation, _ predicate: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        // AVPlayerItemVideoOutput 取走最新帧后，同一时间戳不能重复消费。
        var satisfied = predicate()
        while !satisfied && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
            satisfied = predicate()
        }
        try #require(satisfied, sourceLocation: sourceLocation)
    }

    @Test func alternateAudioCaptionsChaptersAndCachedDuration() async throws {
        let url = try trackSample()
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([url]))
        let selection = try #require(browser.selected)
        let durations = browser.movies.durations
        let duration = await durations.duration(of: selection)
        #expect(duration == 12)
        #expect(await durations.duration(of: selection) == duration)
        let cloud = MediaItem(url: url, kind: .movie, folderAccess: nil, cloud: .notDownloaded)
        #expect(await durations.duration(of: cloud) == nil)
        let movie = MoviePlayback()
        let tracks = movie.tracks
        let previews = movie.previews
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        defer { movie.stop() }
        try await waitForMovie { movie.ready }
        let player = try #require(movie.player)
        #expect(movie.tracks === tracks && movie.previews === previews)
        await tracks.load(from: player)
        let audio = try #require(tracks.audio)
        try #require(audio.options.count == 2)
        let second = audio.options[1]
        tracks.choose(second, in: audio)
        #expect(player.currentItem?.currentMediaSelection.selectedMediaOption(in: audio) == second)
        tracks.automatic(audio)
        let captions = try #require(tracks.subtitles)
        let caption = try #require(captions.options.first)
        tracks.choose(caption, in: captions)
        #expect(tracks.selectedSubtitle == caption)
        let file = try MovieCaptions(name: "测试.srt", text: "00:00:00,000 --> 00:00:03,000\n外挂字幕")
        tracks.openExternal(file)
        #expect(tracks.external != nil && tracks.selectedSubtitle == nil)
        tracks.choose(caption, in: captions)
        #expect(tracks.external == nil && tracks.selectedSubtitle == caption)
        tracks.choose(nil, in: captions)
        #expect(tracks.selectedSubtitle == nil)
        #expect(tracks.chapters.map(\.time) == [0, 6])
        #expect(tracks.chapters.map(\.title) == ["开场", "后半段"])
        movie.stop()
        #expect(movie.tracks !== tracks && !movie.tracks.hasChoices && movie.previews !== previews)
    }

    @Test func movieSeeksAndFrameStepsPreservePauseAndRejectOldShortcuts() async throws {
        let url = try trackSample()
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([url]))
        try await withWindow(browser) { _, host in
            let anchor = try await rendered(ViewingWindow.Anchor.self, in: host)
            let surface = try await rendered(MovieSurface.CanvasView.self, in: host) {
                ($0.layer as? AVPlayerLayer)?.player != nil && browser.currentMovie?.ready == true
            }
            let movie = try #require(browser.currentMovie)
            let video = try #require(surface.layer as? AVPlayerLayer)
            let player = try #require(video.player)
            #expect(descendant(AVPlayerView.self, in: host) == nil)
            #expect(movie.usesChapterLayer && movie.pip.native === video && movie.player === player)
            movie.pip.movie = movie
            movie.pip.disconnect()
            #expect(video.player === player && movie.pip.movie == nil)
            #expect(player.rate == 0 && movie.posterTime == 0)
            #expect(anchor.handleShortcut(nil, characters: "m") && player.isMuted)
            #expect(anchor.handleShortcut(nil, characters: "m", repeating: true) && player.isMuted)
            #expect(!anchor.handleShortcut(nil, characters: "m", modifiers: .command))
            #expect(anchor.handleShortcut(nil, characters: "]") && player.defaultRate == 1.25)
            #expect(anchor.handleShortcut(nil, characters: "[") && player.defaultRate == 1)
            browser.viewing.editingSearch = true
            #expect(!anchor.handleShortcut(nil, characters: "k"))
            browser.viewing.editingSearch = false
            #expect(anchor.handleShortcut(nil, characters: "l"))
            #expect(anchor.handleShortcut(nil, characters: "j"))
            for digit in 1...9 { _ = anchor.handleShortcut(nil, characters: "\(digit)") }
            #expect(anchor.handleShortcut(nil, characters: "5"))
            try await waitForMovie { abs(player.currentTime().seconds - 6) < 0.02 }
            #expect(movie.posterTime == nil)
            try await Task.sleep(for: .milliseconds(120))
            #expect(anchor.handleShortcut(nil, characters: "."))
            try await waitForMovie { player.currentTime().seconds > 6.05 }
            #expect(player.rate == 0)
            #expect(anchor.handleShortcut(nil, characters: ","))
            try await waitForMovie { abs(player.currentTime().seconds - 6) < 0.02 }
            browser.kind = .photo
            #expect(browser.currentMovie == nil && !anchor.handleShortcut(nil, characters: "k"))
            try await waitForMovie { video.player == nil && player.currentItem == nil }
        }
    }

    @Test func playbackActuallyAdvancesAndRepeatsMarkedRange() async throws {
        let url = try trackSample()
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([url]))
        let movie = MoviePlayback()
        movie.prepare(
            AVURLAsset(url: url), source: MediaFile(url), folder: nil, version: browser.selected?.previewID,
            browser: browser)
        defer { movie.stop() }
        try await waitForMovie { movie.ready }
        let player = try #require(movie.player)
        let item = try #require(player.currentItem)
        player.isMuted = true
        movie.seek(to: 2)
        movie.markLoop()
        movie.seek(to: 2.8)
        movie.markLoop()
        try await waitForMovie { abs(player.currentTime().seconds - 2) < 0.02 }
        #expect(movie.loopStart == 2 && movie.loopEnd == 2.8 && item.forwardPlaybackEndTime.seconds == 2.8)
        movie.play()
        try await waitForMovie { player.currentTime().seconds > 2.45 }
        try await waitForMovie { player.currentTime().seconds < 2.4 && player.rate != 0 }
        movie.togglePlayback()
        movie.markLoop()
        #expect(movie.loopStart == nil && movie.loopEnd == nil && !item.forwardPlaybackEndTime.isValid)
        movie.seek(to: 4)
        movie.markLoop()
        movie.seek(to: 5)
        movie.markLoop()
        movie.seek(to: 9)
        #expect(movie.loopStart == nil && !item.forwardPlaybackEndTime.isValid)
        try await waitForMovie { abs(player.currentTime().seconds - 9) < 0.02 }
        #expect(player.rate == 0)
    }

    @Test func continuousPlaybackSkipsPhotosAndRejectsStaleCompletion() async throws {
        let video = try ViewerFixtures.file("02-video.mp4")
        let second = try trackSample()
        let photo = try ViewerFixtures.file("01-photo.png")
        // 与实际打开文件相同，使用文件大小和时间戳齐全的版本来核对续播记录。
        let library = try await MediaLibrary.read([video, photo, second])
        let items = library.items
        try #require(items.map(\.url) == [video, photo, second])
        let browser = BrowserModel()
        browser.display(library)
        browser.movies.mode = .sequential
        try await withWindow(browser) { _, host in
            let view = try await rendered(AVPlayerView.self, in: host) { _ in browser.currentMovie?.ready == true }
            let first = try #require(browser.currentMovie)
            #expect(first.version == items[0].previewID)
            let player = try #require(first.player)
            let old = try #require(player.currentItem)
            first.setVolume(0.3)
            first.toggleSound()
            first.setSpeed(1.5)
            first.play()
            try await waitForMovie { browser.index == 2 && browser.currentMovie?.ready == true }
            let next = try #require(browser.currentMovie)
            #expect(next.version == items[2].previewID)
            let newPlayer = try #require(next.player)
            try await waitForMovie { newPlayer.currentTime().seconds > 0.05 }
            #expect(view.player == nil && player.currentItem == nil)
            #expect(newPlayer.rate == 1.5 && newPlayer.isMuted && newPlayer.volume == 0.3)
            next.togglePlayback()
            next.seek(to: 5)
            try await waitForMovie { abs(newPlayer.currentTime().seconds - 5) < 0.02 }
            NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: old)
            await Task.yield()
            #expect(browser.selected?.id == second && browser.currentMovie === next)
            browser.move(by: -1)
            _ = try await rendered(PhotoScrollView.self, in: host)
            let key = MovieHistory.key(for: items[2].previewID)
            #expect(browser.history.resume(for: key, duration: 12) == 5)
            browser.move(by: 1)
            try await waitForMovie {
                guard let current = browser.currentMovie, current.ready, let player = current.player else {
                    return false
                }
                return player.rate == 0 && abs(player.currentTime().seconds - 5) < 0.02
            }
            let firstKey = MovieHistory.key(for: items[0].previewID)
            #expect(browser.history.position(for: firstKey)?.finished == true)
        }
    }
}

extension ViewerTests {
    @Test func playerDeliversDistinctDecodedFrameTimes() async throws {
        let url = try trackSample()
        let movie = MoviePlayback()
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        defer { movie.stop() }
        let player = try #require(movie.player)
        let item = try #require(player.currentItem)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        defer { item.remove(output) }
        try await waitForMovie { movie.ready }
        player.isMuted = true
        var frames = Set<Double>()
        movie.play()
        let deadline = ContinuousClock.now + .seconds(5)
        while frames.count < 4 && ContinuousClock.now < deadline {
            let time = player.currentTime()
            if output.hasNewPixelBuffer(forItemTime: time) {
                if #available(macOS 26.0, *) {
                    let frame = output.pixelBufferAndDisplayTime(forItemTime: time)
                    if frame.pixelBuffer != nil { frames.insert(frame.itemTimeForDisplay.seconds) }
                } else {
                    var stamp = CMTime.invalid
                    if output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: &stamp) != nil {
                        frames.insert(stamp.seconds)
                    }
                }
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        movie.pause()
        #expect(frames.count == 4 && frames.allSatisfy(\.isFinite))
        let reader = VideoThumbnails.FrameReader(
            asset: AVURLAsset(url: url), limit: CGSize(width: 80, height: 80))
        let time = CMTime(seconds: 0.5, preferredTimescale: 600)
        let preview = try #require(await reader.image(at: time, tolerance: .zero))
        #expect(preview.image.width == 80 && preview.image.height == 45)
        #expect(preview.actual.isNumeric)
    }

    @Test func scrubberCommitsOnlyLastPositionAndRestoresPlayback() async throws {
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([trackSample()]))
        try await withWindow(browser) { _, host in
            let slider = try await rendered(PlaybackSlider.Control.self, in: host) {
                $0.accessibilityLabel() == "播放进度" && browser.currentMovie?.ready == true
            }
            let movie = try #require(browser.currentMovie)
            let player = try #require(movie.player)
            player.isMuted = true
            movie.play()
            try await waitForMovie { player.currentTime().seconds > 0.05 }
            slider.editing?(true)
            let old = player.currentTime().seconds
            #expect(player.rate == 0)
            for target in 1...8 { slider.changed?(Double(target)) }
            try await Task.sleep(for: .milliseconds(150))
            #expect(abs(player.currentTime().seconds - old) < 0.1)
            slider.editing?(false)
            try await waitForMovie { player.currentTime().seconds >= 8 && player.rate > 0 }
            movie.pause()
            slider.editing?(true)
            slider.changed?(3)
            slider.editing?(false)
            try await waitForMovie { abs(player.currentTime().seconds - 3) < 0.01 }
            #expect(player.rate == 0)
        }
    }

    @Test func singleMovieRepeatsAndCanStopAtTheEnd() async throws {
        let url = try ViewerFixtures.file("02-video.mp4")
        let browser = BrowserModel()
        browser.openExternal(url)
        await browser.load(try #require(browser.request))
        browser.movies.mode = .repeatOne
        let movie = MoviePlayback()
        movie.prepare(
            AVURLAsset(url: url), source: MediaFile(url), folder: nil, version: browser.selected?.previewID,
            browser: browser)
        defer { movie.stop() }
        try await waitForMovie { movie.ready }
        let player = try #require(movie.player)
        player.isMuted = true
        #expect(player.rate != 0)
        try await waitForMovie { player.currentTime().seconds > 0.6 }
        try await waitForMovie { player.currentTime().seconds < 0.55 && player.rate != 0 }
        browser.movies.mode = .stop
        try await waitForMovie { player.rate == 0 && player.currentTime().seconds >= 0.99 }
        movie.togglePlayback()
        try await waitForMovie { player.currentTime().seconds < 0.55 && player.rate != 0 }
        #expect(browser.index == 0)
    }

    @Test func playlistDisplaysProgressAndFavoritesInAnInactiveWindow() async throws {
        let video = try ViewerFixtures.file("02-video.mp4")
        let second = try trackSample()
        let photo = try ViewerFixtures.file("01-photo.png")
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([video, photo, second]))
        let firstKey = MovieHistory.key(for: try #require(browser.visible.first { $0.url == video }).previewID)
        let otherKey = MovieHistory.key(for: try #require(browser.visible.first { $0.url == second }).previewID)
        browser.history.toggleFavorite(firstKey)
        browser.history.record(otherKey, seconds: 5, duration: 12)
        browser.movies.mode = .sequential
        try await withHostedWindow(
            MovieList(browser: browser, close: {}), size: CGSize(width: 344, height: 376), appearance: .aqua
        ) { window, host in
            try await Task.sleep(for: .milliseconds(420))
            try recordLayout(host, name: "VideoList.png")
            #expect(browser.movieIndices.count == 2 && browser.currentMovie == nil)
            #expect(!window.isVisible && !window.isKeyWindow)
        }
    }
}
