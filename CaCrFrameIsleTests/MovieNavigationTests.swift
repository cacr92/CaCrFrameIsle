import AVKit
import SwiftUI
import Testing
import os

@testable import CaCrFrameIsle

extension MovieQueueTests {
    @Test func shufflePeeksPreserveHistoryAndPlayTheActiveRangeOnce() throws {
        let browser = BrowserModel()
        let items = (0..<18).map { index in
            MediaItem(
                url: FileManager.default.temporaryDirectory.appending(path: "\(index).mp4"),
                kind: index.isMultiple(of: 3) ? .photo : .movie, folderAccess: nil)
        }
        let library = MediaLibrary(id: UUID(), items: items, folder: nil)
        browser.display(library)
        browser.movies.mode = .shuffle
        #expect(browser.adjacentMovie(forward: false) == nil)
        let expected = Set(browser.movieIndices)
        var seen = Set<Int>()
        for _ in expected {
            let next = try #require(browser.adjacentMovie(forward: true))
            #expect(browser.adjacentMovie(forward: true) == next)
            browser.skipMovie(forward: true)
            #expect(browser.index == next)
            #expect(seen.insert(next).inserted)
        }
        #expect(expected == seen && browser.adjacentMovie(forward: true) == nil)
        let last = browser.index
        browser.display(library)
        #expect(browser.adjacentMovie(forward: true) == nil)
        browser.skipMovie(forward: false)
        #expect(browser.index != last)
        browser.skipMovie(forward: true)
        #expect(browser.index == last)
        let playlists = browser.history.playlists
        let keys = [1, 5, 8].map { MovieHistory.key(for: items[$0].previewID) }
        let list = try #require(playlists.create("片单", keys: keys))
        browser.playMovie(at: 5, version: items[5].previewID, list: list)
        #expect(browser.adjacentMovie(forward: false) == nil)
        let peek = try #require(browser.adjacentMovie(forward: true))
        #expect(peek == 1 || peek == 8)
        playlists.set(list, key: MovieHistory.key(for: items[peek].previewID), included: false)
        browser.skipMovie(forward: true)
        #expect(browser.index == (peek == 1 ? 8 : 1))
        #expect(browser.movies.activeList == list && browser.adjacentMovie(forward: true) == nil)
        try #require(playlists.create("另一个片单", keys: keys) != nil)
        #expect(browser.adjacentMovie(forward: true) == nil)
        #expect(browser.adjacentMovie(forward: false) == 5)
        browser.query = "17"
        #expect(browser.movies.activeList == nil && browser.adjacentMovie(forward: true) == nil)
        browser.movies.mode = .repeatAll
        #expect(browser.adjacentMovie(forward: true, wrap: true) == 0)
    }

    @Test func timecodesAndChapterEdges() {
        func target(_ text: String) -> Double? { MovieTimecode.target(text, from: 12, duration: 9000) }
        #expect(target(" 01:02:03.125 ") == 3723.125)
        #expect(target("64:05") == 3845)
        #expect(target("+0:30") == 42 && target("-2.5") == 9.5)
        #expect(target("9000") == 9000 && target("0") == 0)
        for invalid in [
            "", "-", "+.5", "12.", ".5", "1:60", "1:61:02", "1::2", "1e3", "nan",
            "2.0001", "-13", "9001", "+1:-1", "1:2:3:4", "9999999999999999999999999",
        ] {
            #expect(target(invalid) == nil)
        }
        #expect(MovieTimecode.target("3", from: 0, duration: .nan) == nil)
        #expect(MovieTimecode.precise(.infinity) == "–:––")
        #expect(MovieTimecode.precise(59.9998) == "1:00.000")
        let chapters = [MovieTracks.Chapter(time: 1, title: "甲"), .init(time: 6, title: "乙")]
        #expect(chapters.chapterIndex(at: 0) == nil && chapters.chapterIndex(at: .nan) == nil)
        #expect(chapters.chapterIndex(at: 5.99) == 0 && chapters.chapterIndex(at: 6) == 1)
        #expect(chapters.adjacentChapter(at: 0, forward: false) == nil)
        #expect(chapters.adjacentChapter(at: 0, forward: true)?.time == 1)
        #expect(chapters.adjacentChapter(at: 6, forward: false)?.time == 1)
        #expect(chapters.adjacentChapter(at: 6, forward: true) == nil)
    }

    @Test func namedBookmarksPersistSeparatelyFromHistory() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = MovieHistory(defaults: defaults)
        let store = history.bookmarks
        let url = try ViewerFixtures.file("02-video.mp4")
        let key = MovieHistory.key(for: .init(url: url, values: nil, cloud: .local))
        history.record(key, seconds: 4, duration: 30)
        history.record("other", seconds: 8, duration: 30)
        #expect(history.recentKeys(finished: false) == ["other", key])
        history.forget(key)
        #expect(history.position(for: key) == nil)
        let remember = MovieHistoryOptions(history: history).rememberPosition
        #expect(remember.wrappedValue)
        remember.wrappedValue = false
        #expect(!remember.wrappedValue && history.position(for: "other") == nil)
        #expect(store.add(key, seconds: 3, duration: 12) == .added)
        #expect(store.add(key, seconds: 1, duration: 12) == .added)
        #expect(store.add(key, seconds: 1.001, duration: 12) == .existing)
        for value in [Double.nan, -1, .infinity, 12] {
            #expect(store.add(key, seconds: value, duration: 12) == .invalid)
        }
        let first = try #require(store.points(for: key).first)
        store.rename(first.id, for: key, to: "  开场  ")
        store.rename(first.id, for: key, to: String(repeating: "名", count: 65))
        let restored = MovieHistory(defaults: defaults).bookmarks
        #expect(restored.points(for: key).map(\.seconds) == [1, 3])
        #expect(restored.points(for: key).first?.name == "开场")
        #expect(!defaults.persistentDomain(forName: suite).debugDescription.contains(url.lastPathComponent))
        restored.remove(first.id, for: "other")
        restored.remove(first.id, for: key)
        #expect(restored.count == 1 && restored.points(for: key).first?.seconds == 3)
        for index in 4...102 { restored.add(key, seconds: Double(index), duration: 120) }
        #expect(restored.add(key, seconds: 103, duration: 120) == .full)
        restored.clear()
        #expect(MovieHistory(defaults: defaults).bookmarks.entries.isEmpty)
    }

    @Test func catalogRechecksFoldersWhenPlaylistOrderChanges() async throws {
        let directory = FileManager.default.temporaryDirectory
        let items = ["Café/A.mov", "Café/B.mov", "海边/Cafe.mp4", "海边/D.mov", "海边/E.mov"].map {
            MediaItem(url: directory.appending(path: $0), kind: .movie, folderAccess: nil)
        }
        let catalog = try #require(await MovieQueue().catalog(for: items))
        let order = [1, 3, 2, 0, 4]
        let keys = order.map { catalog.rows[$0].key }
        let filter = MovieCatalog.Filter(selection: .ordered(keys), query: " cafe ")
        let matches = await catalog.matching(filter)
        #expect(matches.map(\.index) == [1, 2, 0])
        let marked = await catalog.matching(.init(selection: .ordered(keys), query: "海边", bookmarked: [keys[4]]))
        #expect(marked.map(\.index) == [4])
        let unfiltered = await catalog.matching(.init(selection: .ordered(keys), query: "  "))
        #expect(unfiltered.map(\.index) == order)
    }

    @Test func shuffleHandlesEmptyAndLastChoicesWithoutChangingHistory() {
        let empty = MovieShuffle(rows: [], startingAt: 0, list: nil, revision: nil)
        #expect(empty.neighbor(forward: true, moving: true) == nil)
        let pair = MovieShuffle(rows: [2, 4], startingAt: 4, list: nil, revision: nil)
        #expect(pair.neighbor(forward: true, moving: false) == 2 && pair.current == 4)
        #expect(pair.neighbor(forward: true, moving: true) == 2)
        #expect(pair.neighbor(forward: true, moving: true) == nil)
        #expect(pair.neighbor(forward: false, moving: true) == 4)
    }

    @Test func catalogMatchesTheSnapshotAndReusesTheIndex() async throws {
        let browser = BrowserModel()
        let urls = ["一部/test10.mov", "二部/Test2.mov", "二部/other.mp4", "photo.png"]
        let items = urls.map {
            MediaItem(
                url: FileManager.default.temporaryDirectory.appending(path: $0),
                kind: $0 == "photo.png" ? .photo : .movie, folderAccess: nil)
        }
        browser.display(MediaLibrary(id: UUID(), items: items, folder: nil))
        let catalog = try #require(await browser.movies.catalog(for: browser.visible))
        let keys = catalog.rows.map(\.key)
        #expect(keys.count == 3)
        let found = await catalog.matching(.init(query: " test ", order: .name))
        #expect(found.map(\.index) == [1, 0])
        let custom = await catalog.matching(.init(selection: .ordered([keys[2], "missing", keys[0]])))
        #expect(custom.map(\.index) == [2, 0])
        let stars = await catalog.matching(
            .init(
                selection: .favorites(Set(keys)), query: "二部",
                order: .largest, bookmarked: [keys[1]]))
        #expect(stars.map(\.index) == [1])
        let list = try #require(browser.history.playlists.create("收藏", keys: keys))
        browser.playMovie(at: 1, version: items[1].previewID, list: list)
        #expect(browser.adjacentMovie(forward: true) == 2)
        let cached = await browser.movies.catalog(for: browser.visible)
        #expect(cached?.revision == catalog.revision)
        browser.query = "Other"
        let changed = try #require(await browser.movies.catalog(for: browser.visible))
        #expect(changed.revision != catalog.revision && changed.rows.count == 1)
        let latest = await changed.matching(.init(order: .newest))
        #expect(latest.first?.key == keys[2])
    }

    @Test func durationGuardsAllowDownloadedCloudItems() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let durations = MovieDurations { _ in
            calls.withLock { $0 += 1 }
            return 12
        }
        let url = try ViewerFixtures.file("02-video.mp4")
        let current = MediaItem(url: url, kind: .movie, folderAccess: nil, cloud: .current)
        let stale = MediaItem(url: url, kind: .movie, folderAccess: nil, cloud: .stale)
        let missing = MediaItem(url: url, kind: .movie, folderAccess: nil, cloud: .notDownloaded)
        #expect(await durations.duration(of: current) == 12)
        #expect(await durations.duration(of: stale) == 12)
        #expect(await durations.duration(of: missing) == nil)
        #expect(calls.withLock { $0 } == 2)
        durations.store(33, for: stale.previewID)
        #expect(await durations.duration(of: stale) == 33)
        #expect(calls.withLock { $0 } == 2)
    }

    @Test func durationProbesAreSharedAndVersioned() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let durations = MovieDurations { _ in
            calls.withLock { $0 += 1 }
            try? await Task.sleep(for: .milliseconds(50))
            return 12
        }
        let item = MediaItem(url: try ViewerFixtures.file("02-video.mp4"), kind: .movie, folderAccess: nil)
        let abandoned = Task { await durations.duration(of: item) }
        let first = Task { await durations.duration(of: item) }
        let second = Task { await durations.duration(of: item) }
        try await Task.sleep(for: .milliseconds(40))
        abandoned.cancel()
        #expect(await abandoned.value == nil)
        #expect(await first.value == 12)
        #expect(await second.value == 12)
        #expect(await durations.duration(of: item) == 12)
        #expect(calls.withLock { $0 } == 1)
        for index in 1...1023 {
            let version = MediaItem.PreviewID(
                url: item.url.appending(path: "\(index)"), values: nil, cloud: .local)
            durations.store(20, for: version)
        }
        let recent = MediaItem(url: item.url.appending(path: "new"), kind: .movie, folderAccess: nil)
        durations.store(31, for: recent.previewID)
        #expect(await durations.duration(of: recent) == 31)
        #expect(await durations.duration(of: item) == 12)
        #expect(calls.withLock { $0 } == 2)
    }
}

extension ViewerTests {
    @Test func navigationUsesRealChaptersAndKeepsBookmarksAcrossEngines() async throws {
        let browser = BrowserModel()
        let url = try filmURL("Tracks", "mp4")
        let photo = try ViewerFixtures.file("01-photo.png")
        browser.display(try await MediaLibrary.read([url, photo]))
        let version = try #require(browser.selected?.previewID)
        let key = MovieHistory.key(for: version)
        browser.history.record(key, seconds: 5, duration: 12)
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            let anchor = try await rendered(ViewingWindow.Anchor.self, in: host)
            let slider = try await rendered(PlaybackSlider.Control.self, in: host) {
                $0.accessibilityLabel() == "播放进度" && browser.currentMovie?.chapters.count == 2
            }
            let movie = try #require(browser.currentMovie)
            let player = try #require(movie.player)
            try await waitForMovie { abs(player.currentTime().seconds - 5) < 0.02 }
            let store = browser.history.bookmarks
            store.add(key, seconds: 1.25, duration: 12)
            let first = try #require(store.points(for: key).first)
            store.rename(first.id, for: key, to: "开场细节")
            #expect(anchor.handleShortcut(nil, characters: "s"))
            #expect(anchor.handleShortcut(nil, characters: "s", repeating: true))
            #expect(!anchor.handleShortcut(nil, characters: "s", modifiers: .command))
            #expect(movie.bookmarks.count == 2 && movie.addBookmark() == .existing)
            movie.notice = nil
            try await Task.sleep(for: .milliseconds(450))
            #expect(slider.window === window)
            try recordLayout(host, name: "VideoChapterStage.png")
            try await checkNavigationPanel(movie)
            #expect(anchor.handleShortcut(nil, characters: "u"))
            try await waitForMovie { abs(player.currentTime().seconds - 6) < 0.02 }
            #expect(anchor.handleShortcut(nil, characters: "y"))
            try await waitForMovie { abs(player.currentTime().seconds) < 0.02 }
            #expect(movie.jump(to: "0:02.50"))
            try await waitForMovie { abs(player.currentTime().seconds - 2.5) < 0.02 }
            #expect(!movie.jump(to: "+15") && player.rate == 0)
            let old = movie.previews
            movie.selectEngine(.mpv)
            try await waitForMovie { movie.mpv?.loaded == true && !movie.seeking }
            #expect(movie.previews !== old && movie.bookmarks.count == 2)
            #expect(movie.jump(to: "5"))
            try await waitForMovie { !movie.seeking && abs(movie.position - 5) < 0.2 }
            #expect(!movie.playing && movie.changed && browser.history.position(for: key) != nil)
            browser.history.forget(key)
            browser.move(by: 1)
            try await waitForMovie { movie.mpv == nil }
            #expect(browser.history.position(for: key) == nil)
            #expect(movie.addBookmark() == .invalid && movie.bookmarks.isEmpty)
            #expect(store.points(for: key).count == 2)
        }
    }

    private func checkNavigationPanel(_ movie: MoviePlayback) async throws {
        try await withHostedWindow(
            MovieNavigator(movie: movie), size: CGSize(width: 344, height: 376), appearance: .aqua
        ) { panel, content in
            let field = try await rendered(NSTextField.self, in: content) { $0.isEditable }
            #expect(field.window === panel && !field.bounds.isEmpty)
            try recordLayout(content, name: "VideoNavigation.png")
        }
    }

    @Test func previewCacheReusesFramesAndEvictsOldest() async throws {
        let source = try filmURL("Tracks", "mp4")
        let size = CGSize(width: 160, height: 90)
        let image = try #require(await VideoThumbnails.frame(url: source, size: size, scale: 1))
        let cache = MoviePreviewCache()
        for index in 0..<24 { cache.insert(image, at: Double(index)) }
        #expect(cache.frame(at: 0) === image)
        cache.insert(image, at: 24)
        #expect(cache.frame(at: 1) == nil)
        #expect(cache.frame(at: 0) === image && cache.frame(at: 24) === image)
    }
}

extension MovieQueueTests {
    @Test func measureCatalogAndShuffleAcrossTenThousandMovies() async throws {
        let directory = FileManager.default.temporaryDirectory
        let items = (0..<10_000).map { index in
            MediaItem(url: directory.appending(path: "片段-\(index).mp4"), kind: .movie, folderAccess: nil)
        }
        let browser = BrowserModel()
        browser.display(MediaLibrary(id: UUID(), items: items, folder: nil))
        let start = ContinuousClock.now
        let index = try #require(await browser.movies.catalog(for: browser.visible))
        let indexed = ContinuousClock.now
        let cached = try #require(await browser.movies.catalog(for: browser.visible))
        let reused = ContinuousClock.now
        let matches = await cached.matching(.init(query: "片段-98"))
        let filtered = ContinuousClock.now
        #expect(matches.count == 111 && index.rows.count == 10_000)
        let shuffle = MovieShuffle(rows: browser.movieIndices, startingAt: 0, list: nil, revision: nil)
        let began = ContinuousClock.now
        var seen: Set<Int> = [0]
        for _ in 1..<10_000 {
            guard let next = shuffle.neighbor(forward: true, moving: true) else { break }
            seen.insert(next)
        }
        let finished = ContinuousClock.now
        #expect(seen.count == 10_000 && shuffle.neighbor(forward: true, moving: true) == nil)
        try recordMetrics(
            "catalog",
            [
                "index": start.duration(to: indexed) / .seconds(1),
                "reuse": indexed.duration(to: reused) / .seconds(1),
                "filter": reused.duration(to: filtered) / .seconds(1),
                "shuffle": began.duration(to: finished) / .seconds(1),
            ])
        let report = """
            一万部合成视频，首次索引 \(start.duration(to: indexed))，复用 \(indexed.duration(to: reused))
            文件名及目录筛选 \(reused.duration(to: filtered))，命中 \(matches.count) 部
            不重复抽取并核对一轮 \(began.duration(to: finished))
            """
        Attachment.record(Data(report.utf8), named: "CatalogTiming.txt")
    }
}
