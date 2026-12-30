import SwiftUI
import Testing
@testable import CaCrFrameIsle

extension ViewerTests {
    @Test func slideshowWaitsForDisplayedPagesAndEndsWithoutWrapping() async throws {
        try await withPhotoSeries { browser in
            try await withWindow(browser) { window, host in
                window.appearance = NSAppearance(named: .aqua)
                let first = try await renderedPhoto(in: host, window: window)
                let slides = browser.slideshow
                #expect(slides.page == nil && slides.interval == .three)
                slides.interval = .two
                slides.start(in: browser)
                let second = try await renderedPhoto(in: host, window: window, excluding: first)
                try #require(browser.index == 1 && slides.page == browser.selected?.previewID)
                slides.interval = .three
                try await Task.sleep(for: .milliseconds(500))
                try recordLayout(host, name: "Slideshow.png")
                slides.pauseOrResume()
                #expect(slides.tick == nil && slides.page != nil)
                slides.interval = .two
                #expect(slides.tick == nil && browser.index == 1)
                slides.pauseOrResume()
                _ = try await renderedPhoto(in: host, window: window, excluding: second)
                #expect(browser.index == 2 && slides.page == nil && slides.tick == nil)
            }
        }
    }

    @Test func failedSlideshowPageStopsTheTimer() async throws {
        try await withPhotoSeries { browser in
            try Data("invalid".utf8).write(to: browser.visible[1].url)
            try await withWindow(browser) { window, host in
                _ = try await renderedPhoto(in: host, window: window)
                let slides = browser.slideshow
                slides.start(in: browser)
                let item = try #require(browser.selected)
                let token = try #require(slides.tick)
                await slides.display(item, token: token, in: browser) { _ in }
                _ = try await rendered(PreviewRetryMarker.Anchor.self, in: host) {
                    $0.window === window && slides.page == nil
                }
                #expect(slides.tick == nil && slides.page == nil && browser.index == 1)
            }
        }
    }
}

extension PreviewTests {
    @MainActor @Test func slideshowRejectsLateTimersAndManualNavigation() async throws {
        let browser = BrowserModel()
        let root = FileManager.default.temporaryDirectory
        let items = ["a.jpg", "b.jpg", "c.jpg"].map {
            MediaItem(url: root.appending(path: $0), kind: .photo, folderAccess: nil)
        }
        browser.display(MediaLibrary(id: UUID(), items: items, folder: nil))
        let slides = browser.slideshow
        #expect(!slides.canStart(in: browser))
        browser.kind = .photo
        slides.start(in: browser)
        let initial = try #require(slides.tick)
        await slides.display(items[0], token: initial, in: browser) { duration in
            #expect(duration == .seconds(3))
            slides.pauseOrResume()
            slides.pauseOrResume()
        }
        #expect(browser.index == 0 && slides.tick != initial)
        let resumed = try #require(slides.tick)
        await slides.display(items[0], token: resumed, in: browser) { _ in slides.interval = .five }
        #expect(browser.index == 0 && slides.tick != resumed)
        let updated = try #require(slides.tick)
        await slides.display(items[0], token: updated, in: browser) { duration in
            #expect(duration == .seconds(5))
            browser.move(by: 1)
        }
        #expect(browser.index == 1 && slides.page == nil)
        slides.start(in: browser)
        browser.query = "a"
        #expect(slides.page == nil && slides.tick == nil)
        #expect(!slides.canStart(in: browser))
    }

    @MainActor @Test func slideshowSkipsCloudAndKeepsEachWindowIndependent() async throws {
        let root = FileManager.default.temporaryDirectory
        let first = MediaItem(url: root.appending(path: "a.png"), kind: .photo, folderAccess: nil)
        let last = MediaItem(url: root.appending(path: "z.png"), kind: .photo, folderAccess: nil)
        let remote = MediaItem(
            url: root.appending(path: "b.png"), kind: .photo, folderAccess: nil, cloud: .notDownloaded)
        let movie = MediaItem(url: root.appending(path: "m.mp4"), kind: .movie, folderAccess: nil)
        let library = MediaLibrary(id: UUID(), items: [first, remote, movie, last], folder: nil)
        let browser = BrowserModel()
        let other = BrowserModel()
        for window in [browser, other] {
            window.display(library)
            window.kind = .photo
        }
        let slides = browser.slideshow
        slides.start(in: browser)
        let token = try #require(slides.tick)
        await slides.display(first, token: token, in: browser) { _ in }
        #expect(browser.selected?.previewID == last.previewID && slides.page == nil)
        #expect(other.selected?.previewID == first.previewID && other.slideshow.page == nil)
        slides.start(in: browser)
        #expect(slides.page == first.previewID && browser.index == 0)
        slides.stop(ifShowing: last)
        #expect(slides.page == first.previewID)
        browser.open([first.url])
        #expect(slides.page == nil && slides.tick == nil)
    }
}
