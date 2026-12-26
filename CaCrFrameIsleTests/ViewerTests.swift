import AVKit
import SwiftUI
import Testing

@testable import CaCrFrameIsle

/// 只在进程内检查应用委托和视图，不显示窗口、不模拟输入、不切换输入法。
@MainActor
@Suite(.serialized)
struct ViewerTests {
    @Test func appDelegateRequestsTerminationAfterLastWindowCloses() throws {
        let app = NSApplication.shared
        let delegate = try #require(app.delegate)
        let shouldQuit = delegate.applicationShouldTerminateAfterLastWindowClosed?(app)
        #expect(shouldQuit == true)
    }

    @Test func welcomeLayout() {
        let browser = BrowserModel()
        let host = NSHostingView(rootView: ContentView(browser: browser))
        host.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width >= 720)
        #expect(!browser.isPicking)
        #expect(browser.selected == nil)
    }

    @Test func videoViewAttachesAndDetachesPlayer() throws {
        let player = AVPlayer()
        let host = NSHostingView(rootView: MoviePlayerView(player: player))
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 360)
        host.layoutSubtreeIfNeeded()
        let view = try #require(descendant(AVPlayerView.self, in: host))
        #expect(view.player === player)
        MoviePlayerView.dismantleNSView(view, coordinator: ())
        #expect(view.player == nil)
    }

    @Test func folderPhotoVideoAndInspector() async throws {
        let folder = try #require(
            Bundle(for: ViewerFixtures.self).url(forResource: "Fixtures", withExtension: nil))
        let browser = BrowserModel()
        browser.open([folder])
        let request = try #require(browser.request)
        await browser.load(request)
        try #require(browser.visible.count == 2)

        let host = NSHostingView(rootView: ContentView(browser: browser))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 700),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        window.contentView = host
        defer {
            window.contentView = nil
            #expect(host.window == nil)
            #expect(!window.isVisible)
            #expect(!window.isKeyWindow)
            #expect(!window.isMainWindow)
        }
        let photo = try await rendered(PhotoScrollView.self, in: host)
        #expect(!browser.canMove(by: -1))
        let original = photo.magnification
        photo.zoom(by: 1.25)
        #expect(photo.magnification > original)
        photo.rotate()
        photo.fit()
        browser.showInfo = true
        host.layoutSubtreeIfNeeded()
        #expect(browser.selected?.kind == .photo)
        browser.move(by: 1)
        let movie = try await rendered(AVPlayerView.self, in: host)
        #expect(movie.player?.currentItem != nil)
        #expect(browser.selected?.name == "02-video.mp4")
        #expect(!browser.canMove(by: 1))
        browser.showInfo = false
        browser.move(by: -1)
        _ = try await rendered(PhotoScrollView.self, in: host)
        #expect(movie.player == nil)
        browser.query = "video"
        #expect(browser.visible.count == 1)
        #expect(browser.selected?.kind == .movie)
        #expect(!browser.canMove(by: -1))
    }

    private func rendered<T: NSView>(_ type: T.Type, in host: NSView) async throws -> T {
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            host.layoutSubtreeIfNeeded()
            if let view = descendant(type, in: host) { return view }
            try await Task.sleep(for: .milliseconds(25))
        } while ContinuousClock.now < deadline
        return try #require(descendant(type, in: host), "Missing \(type) in the hosted view")
    }

    private func descendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let match = descendant(type, in: child) { return match }
        }
        return nil
    }
}

private final class ViewerFixtures {}
