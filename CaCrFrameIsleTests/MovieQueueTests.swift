import AVKit
import Testing
import os

@testable import CaCrFrameIsle

@MainActor
struct MovieQueueTests {
    @Test(arguments: ["mp4", "mkv"])
    func routingRejectsSameSizeReplacementBeforeOpening(ext: String) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).\(ext)")
        defer { try? FileManager.default.removeItem(at: url) }
        let sample = ext == "mp4" ? "Tracks" : "Cinema"
        let source = try #require(Bundle(for: ViewerFixtures.self).url(forResource: sample, withExtension: ext))
        let data = try Data(contentsOf: source)
        try data.write(to: url)
        let library = try await MediaLibrary.read([url])
        let item = try #require(library.items.first)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let probe: MediaFile.Probe = { path in
            let size = try MediaFile.localSize(path)
            let count = calls.withLock {
                $0 += 1
                return $0
            }
            if count == 2 { try data.write(to: path, options: .atomic) }
            return size
        }
        await #expect(throws: MediaFile.PreviewFailure.unreadable) {
            _ = try await MovieSource.probe(item, source: MediaFile(url), checking: probe)
        }
        #expect(calls.withLock { $0 } == 2)
        let fresh = try await MediaLibrary.read([url])
        let updated = try #require(fresh.items.first)
        // 未重新扫描的窗口仍可打开已写完的视频，播放历史应归属于新版本。
        let (input, _) = try await MovieSource.probe(
            item, source: MediaFile(url), checking: MediaFile.localSize)
        #expect(item.previewID != updated.previewID && input.fileVersion == updated.previewID)
        #expect(input.native == (ext == "mp4"))
        let browser = BrowserModel()
        browser.display(library)
        let movie = MoviePlayback()
        movie.prepare(input, version: item.previewID, browser: browser)
        defer { movie.stop() }
        #expect(browser.currentMovie === movie && movie.version == updated.previewID)
        try data.write(to: url, options: .atomic)
        if input.native { movie.selectEngine(.mpv) } else { movie.begin(duration: 8) }
        #expect(movie.failed && movie.instance == nil && browser.currentMovie == nil)
    }

    @Test func mixedQueueUsesOnlyCurrentReadableMovies() {
        let browser = BrowserModel()
        let names = ["first.mp4", "still.jpg", "cloud.mp4", "two.mp4", "last.mp4"]
        let items = names.map { name in
            MediaItem(
                url: FileManager.default.temporaryDirectory.appending(path: name),
                kind: name.hasSuffix(".jpg") ? .photo : .movie, folderAccess: nil,
                cloud: name == "cloud.mp4" ? .notDownloaded : .local)
        }
        browser.display(MediaLibrary(id: UUID(), items: items, folder: nil))
        #expect(browser.movieIndices == [0, 3, 4])
        #expect(browser.adjacentMovie(forward: false) == nil)
        #expect(browser.adjacentMovie(forward: true) == 3)
        browser.move(by: 1)
        #expect(browser.adjacentMovie(forward: false) == 0)
        browser.skipMovie(forward: true)
        #expect(browser.index == 3)
        browser.skipMovie(forward: true)
        browser.skipMovie(forward: true)
        #expect(browser.index == 4)
        browser.movies.mode = .repeatAll
        browser.skipMovie(forward: true)
        #expect(browser.index == 0)
        browser.skipMovie(forward: false)
        #expect(browser.index == 4)
        browser.query = "t"
        #expect(browser.movieIndices == [0, 2, 3])
        browser.playMovie(at: 3, version: items[3].previewID)
        #expect(browser.selected?.id == items[4].id)
        browser.kind = .photo
        #expect(browser.movieIndices.isEmpty)
        #expect(browser.adjacentMovie(forward: true, wrap: true) == nil)
        browser.clearFilters()
        browser.playMovie(at: 2, version: items[2].previewID)
        #expect(browser.selected?.kind == .photo)
    }

    @Test func replayedShortMoviesMoveToTheTopOfWatchedHistory() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let sample = try ViewerFixtures.file("02-video.mp4")
        let urls = ["A.mp4", "B.mp4"].map { root.appending(path: $0) }
        for url in urls { try files.copyItem(at: sample, to: url) }
        let suite = "movie-tests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = MovieHistory(defaults: defaults)
        let browser = BrowserModel(history: history)
        browser.display(try await MediaLibrary.read(urls))
        browser.movies.mode = .stop
        let keys = browser.visible.map { MovieHistory.key(for: $0.previewID) }
        try #require(keys.count == 2 && keys[0] != keys[1])
        for (step, index) in [0, 1, 0, 1].enumerated() {
            browser.select(urls[index])
            let item = try #require(browser.selected)
            let (input, _) = try await MovieSource.probe(
                item, source: MediaFile(item.url), checking: MediaFile.localSize)
            let movie = MoviePlayback()
            movie.prepare(input, version: item.previewID, browser: browser)
            defer { movie.stop() }
            try await ViewerTests().waitForMovie { movie.ready }
            try #require(movie.historyKey == keys[index] && movie.duration < 15)
            movie.setVolume(0)
            movie.setSpeed(2)
            movie.play()
            try await ViewerTests().waitForMovie { movie.ended }
            let expected = step == 0 ? [keys[0]] : [keys[index], keys[1 - index]]
            #expect(history.recentKeys(finished: true) == expected)
            #expect(MovieHistory(defaults: defaults).recentKeys(finished: true) == expected)
        }
        let completed = try #require(history.position(for: keys[0]))
        history.record(keys[0], seconds: completed.seconds, duration: completed.duration)
        #expect(history.recentKeys(finished: true) == [keys[1], keys[0]])
    }

    @Test func historyChecksFileVersionAndLimitsStoredData() throws {
        let suite = "movie-tests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = MovieHistory(defaults: defaults)
        let url = try ViewerFixtures.file("02-video.mp4")
        let values = try url.resourceValues(forKeys: MediaItem.PreviewID.keys)
        func key(_ file: URL, _ values: URLResourceValues?) -> String {
            MovieHistory.key(for: MediaItem.PreviewID(url: file, values: values, cloud: .local))
        }
        let original = key(url, values)
        let other = key(url.appendingPathComponent(url.lastPathComponent), values)
        #expect(original != other && original != key(url, nil))
        history.record(original, seconds: 3, duration: 200)
        #expect(history.position(for: original) == nil)
        history.record(original, seconds: 80, duration: 200)
        history.record(original, seconds: .nan, duration: 200)
        history.toggleFavorite(original)
        let restored = MovieHistory(defaults: defaults)
        #expect(restored.isFavorite(original) && !restored.isFavorite(other))
        #expect(restored.resume(for: original, duration: 200) == 80)
        #expect(restored.resume(for: original, duration: 220) == nil)
        #expect(restored.position(for: original)?.fraction == 0.4)
        #expect(!defaults.persistentDomain(forName: suite).debugDescription.contains(url.lastPathComponent))
        restored.record(original, seconds: 199, duration: 200)
        #expect(restored.resume(for: original, duration: 200) == nil)
        #expect(restored.position(for: original)?.finished == true)
        restored.setEnabled(false)
        restored.record(original, seconds: 40, duration: 200)
        let disabled = MovieHistory(defaults: defaults)
        #expect(disabled.isFavorite(original) && !disabled.enabled && disabled.position(for: original) == nil)
        disabled.toggleFavorite(original)
        #expect(!disabled.isFavorite(original))
        let bounded = MovieHistory()
        for index in 0...200 { bounded.record("\(index)", seconds: 20, duration: 40) }
        #expect(bounded.position(for: "0") == nil && bounded.position(for: "1") != nil)
    }

    @Test func queueSupportsLargeListsAndKeepsWindowsIndependent() throws {
        let browser = BrowserModel()
        let items = (0..<10_000).map { index in
            MediaItem(
                url: FileManager.default.temporaryDirectory.appending(path: "\(index).mov"),
                kind: index.isMultiple(of: 2) ? .movie : .photo, folderAccess: nil)
        }
        let library = MediaLibrary(id: UUID(), items: items, folder: nil)
        browser.display(library)
        let second = BrowserModel()
        second.display(library)
        browser.movies.mode = .sequential
        let start = ContinuousClock.now
        #expect(browser.movieIndices.count == 5000)
        let indexed = ContinuousClock.now
        var sum = 0
        for _ in 0..<10_000 {
            sum += browser.adjacentMovie(forward: true) ?? 0
            sum += browser.adjacentMovie(forward: false, wrap: true) ?? 0
        }
        let finished = ContinuousClock.now
        #expect(sum == 100_000_000)
        try recordMetrics(
            "queue",
            [
                "index": start.duration(to: indexed) / .seconds(1),
                "lookups": indexed.duration(to: finished) / .seconds(1),
            ])
        let timing = "index \(start.duration(to: indexed)), 20000 lookups \(indexed.duration(to: finished))"
        Attachment.record(Data(timing.utf8), named: "MovieQueueTiming.txt")
        browser.moveToEdge(last: true)
        browser.skipMovie(forward: false)
        #expect(browser.index == 9998 && second.index == 0 && second.movies.mode == .stop)
        #expect(browser.adjacentMovie(forward: true, wrap: true) == 0)
    }
}

extension MovieQueueTests {
    @Test func externalSubtitlesParseTimestampsAndSeekBackwards() async throws {
        let text = """
            1
            00:00:01,250 --> 00:00:03,750
            第一行
            <i>第二行</i>

            2
            00:00:05,000 --> 00:00:06,500
            第三行
            """
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).srt")
        defer { try? FileManager.default.removeItem(at: url) }
        try text.replacingOccurrences(of: "\n", with: "\r\n").write(to: url, atomically: true, encoding: .utf8)
        let file = try await MovieCaptions.read(url)
        #expect(file.text(at: 6.49) == "第三行" && file.text(at: 6.5) == nil)
        #expect(file.text(at: 3.75) == nil && file.text(at: 1.25) == "第一行\n第二行")
        #expect(file.text(at: 0) == nil && file.text(at: .infinity) == nil)
        let web = try MovieCaptions(name: "测试.vtt", text: "WEBVTT\n\n02:03.000 --> 02:05.000 line:80%\n示例")
        #expect(web.text(at: 123.75) == "示例")
        let overlap = try MovieCaptions(
            name: "重叠.srt", text: "\u{feff}00:01.000 --> 00:10.000\n长句\n\n00:02.000 --> 00:03.000\n短句")
        #expect(overlap.text(at: 2) == "短句" && overlap.text(at: 3) == "长句")
        #expect(throws: CocoaError.self) {
            try MovieCaptions(name: "无效.vtt", text: "00:70.100 --> 01:00.200\n无效")
        }
        try Data(repeating: 0, count: 4 * 1024 * 1024 + 1).write(to: url)
        await #expect(throws: CocoaError.self) { try await MovieCaptions.read(url) }
    }
}

extension MovieQueueTests {
    @Test func customPlaylistsArePrivatePersistentAndRespectTheVisibleRange() throws {
        try checkPlaylistRefresh()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MovieHistory(defaults: defaults)
        let lists = store.playlists
        let items = ["first.mp4", "second.avi", "third.webm", "fourth.mkv"].map {
            MediaItem(
                url: FileManager.default.temporaryDirectory.appending(path: $0), kind: .movie, folderAccess: nil)
        }
        let keys = items.map { MovieHistory.key(for: $0.previewID) }
        let browser = BrowserModel(history: store)
        let second = BrowserModel(history: store)
        let library = MediaLibrary(id: UUID(), items: Array(items.prefix(3)), folder: nil)
        browser.display(library)
        second.display(library)
        #expect(lists.create("  ") == nil)
        let id = try #require(lists.create("  选集  ", keys: [keys[1], keys[1], keys[3]]))
        #expect(lists.create("选集") == nil)
        lists.append([keys[2], keys[3]], to: id)
        lists.set(id, key: keys[0], included: true)
        lists.set(id, key: keys[0], included: true)
        lists.rename(id, to: "周末")
        #expect(lists.list(id)?.keys == [keys[1], keys[3], keys[2], keys[0]])
        #expect(!lists.move(id, key: keys[2], to: "无效"))
        #expect(lists.move(id, key: keys[0], to: keys[1]))
        browser.playMovie(at: 0, version: items[0].previewID, list: id)
        #expect(browser.adjacentMovie(forward: false) == nil)
        #expect(browser.adjacentMovie(forward: false, wrap: true) == 2)
        #expect(browser.adjacentMovie(forward: true) == 1)
        lists.set(id, key: keys[1], included: false)
        #expect(browser.adjacentMovie(forward: true) == 2)
        browser.skipMovie(forward: true)
        #expect(browser.index == 2 && browser.movies.activeList == id)
        #expect(second.movies.activeList == nil && second.index == 0)
        #expect(browser.adjacentMovie(forward: true) == nil)
        #expect(browser.adjacentMovie(forward: true, wrap: true) == 0)
        browser.move(by: -1)
        #expect(browser.movies.activeList == nil)
        let restored = MovieHistory(defaults: defaults).playlists
        #expect(restored.list(id)?.keys == [keys[0], keys[3], keys[2]])
        #expect(restored.list(id)?.name == "周末")
        let saved = try #require(defaults.data(forKey: "moviePlaylists.v1"))
        let json = try #require(String(data: saved, encoding: .utf8))
        #expect(!json.contains("first.mp4"))
        restored.delete(id)
        #expect(MovieHistory(defaults: defaults).playlists.lists.isEmpty)
    }

    private func checkPlaylistRefresh() throws {
        let browser = BrowserModel()
        let items = ["a.mp4", "b.avi", "c.mkv"].map {
            MediaItem(
                url: FileManager.default.temporaryDirectory.appending(path: $0), kind: .movie, folderAccess: nil)
        }
        let library = MediaLibrary(id: UUID(), items: items, folder: nil)
        browser.display(library)
        let lists = browser.history.playlists
        let keys = items.map { MovieHistory.key(for: $0.previewID) }
        let id = try #require(lists.create("顺序", keys: [keys[0], keys[2]]))
        browser.playMovie(at: 0, version: items[0].previewID, list: id)
        #expect(browser.adjacentMovie(forward: true) == 2)
        let added = MediaItem(
            url: FileManager.default.temporaryDirectory.appending(path: "0.png"), kind: .photo, folderAccess: nil)
        browser.display(MediaLibrary(id: library.id, items: [added] + items, folder: nil))
        #expect(browser.index == 1 && browser.adjacentMovie(forward: true) == 3)
        let player = MoviePlayback()
        #expect(browser.movies.attach(player, version: items[0].previewID))
        browser.movies.detach(player)
        lists.set(id, key: keys[0], included: false)
        browser.skipMovie(forward: true)
        #expect(browser.index == 2 && browser.movies.activeList == nil)
        browser.playMovie(at: 3, version: items[2].previewID, list: id)
        lists.delete(id)
        browser.skipMovie(forward: false)
        #expect(browser.index == 2 && browser.movies.activeList == nil)
    }

    @Test func transportStreamClassificationRejectsSourceText() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("export const value: number = 1\n".utf8).write(
            to: folder.appending(path: "code.ts"))
        var packets = Data()
        for _ in 0..<3 {
            packets.append(0x47)
            packets.append(contentsOf: [UInt8](repeating: 0, count: 187))
        }
        try packets.write(to: folder.appending(path: "clip.ts"))
        let result = try await MediaLibrary.read([folder])
        #expect(result.items.map(\.name) == ["clip.ts"])
        #expect(result.items.first?.kind == .movie)
    }

    @Test func transportStreamProbeChecksOnlyAvailableSyncBytes() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var packets = Data(count: 564)
        for offset in [0, 188, 376] { packets[offset] = 0x47 }
        for length in [0, 187, 188, 189, 375, 376, 377, 564] {
            let url = folder.appending(path: "\(length).ts")
            try packets.prefix(length).write(to: url)
            let expected: MediaKind? = length > 188 ? .movie : nil
            #expect(MediaLibrary.inspect(url, folder: nil)?.kind == expected, "读取 \(length) 字节")
        }
        for offset in [0, 188, 376] {
            var invalid = packets
            invalid[offset] = 0
            try invalid.write(to: folder.appending(path: "bad-\(offset).ts"))
        }
        let library = try await MediaLibrary.read([folder])
        #expect(library.items.map(\.name) == ["189.ts", "375.ts", "376.ts", "377.ts", "564.ts"])
    }

    @Test func automaticRoutingEffectsAndSubtitleInputValidation() async throws {
        let root = FileManager.default.temporaryDirectory
        for ext in MovieEngine.extraTypes {
            #expect(MovieEngine.prefersMPV(root.appending(path: "A.\(ext.uppercased())")))
        }
        #expect(!MovieEngine.prefersMPV(root.appending(path: "B.mp4")))
        #expect(!MovieEngine.fileTypes.isEmpty)
        var settings = MovieEffects()
        #expect(!settings.active && settings.audioFilter.isEmpty && settings.softwareFilter.isEmpty)
        for preset in MovieEffects.Preset.allCases {
            settings.gains = preset.gains
            #expect(settings.gains.count == 10)
            #expect(settings.audioFilter.isEmpty == (preset == .flat))
        }
        #expect(
            settings.audioFilter.contains("equalizer=f=32") && settings.audioFilter.contains("equalizer=f=16000"))
        for control in MovieEffects.ColorControl.allCases {
            settings.color[control] = 30
            #expect(!control.option.isEmpty)
        }
        #expect(settings.active && settings.softwareFilter.contains("hue=h=54"))
        let url = root.appending(path: "\(UUID()).ssa")
        defer { try? FileManager.default.removeItem(at: url) }
        try "broken".write(to: url, atomically: true, encoding: .utf8)
        await #expect(throws: CocoaError.self) { try await MovieCaptions.styled(url) }
        try "[Events]\nDialogue: test".write(to: url, atomically: true, encoding: .utf8)
        let access = try await MovieCaptions.styled(url)
        #expect(access.url == url)
        try Data(repeating: 0, count: 4 * 1024 * 1024 + 1).write(to: url)
        await #expect(throws: CocoaError.self) { try await MovieCaptions.styled(url) }
    }
}
