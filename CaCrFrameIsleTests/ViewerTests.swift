import AVKit
import QuickLookThumbnailing
import SwiftUI
import Testing

@testable import CaCrFrameIsle

/// 只在进程内检查应用委托和视图，不显示窗口、不模拟输入、不切换输入法。
@MainActor
@Suite(.serialized)
struct ViewerTests {
    @Test func appDelegateRequestsTerminationAfterLastWindowCloses() throws {
        let app = NSApplication.shared
        #expect(app is FrameIsleTestApplication)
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

    @Test func movieFailureBelongsOnlyToCurrentItem() async throws {
        let folder = try #require(
            Bundle(for: ViewerFixtures.self).url(forResource: "Fixtures", withExtension: nil))
        let url = folder.appending(path: "02-video.mp4")
        let movie = MoviePlayback()
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        let first = try #require(movie.player?.currentItem)
        let center = NotificationCenter.default
        center.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: first)
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        let second = try #require(movie.player?.currentItem)
        movie.player?.pause()
        center.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: second)
        await Task.yield()
        #expect(!movie.failed)
        #expect(movie.player?.currentItem === second)
        center.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: second)
        center.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: second)
        let deadline = ContinuousClock.now + .seconds(3)
        while !movie.failed && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(movie.failed)
        #expect(movie.player == nil)
        movie.stop()
        movie.stop()
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        #expect(!movie.failed)
        movie.stop()
    }

    @Test func corruptMovieFailsDuringPlayerPreparation() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("broken".utf8).write(to: url)
        let movie = MoviePlayback()
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        let deadline = ContinuousClock.now + .seconds(5)
        while !movie.failed && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(movie.failed)
        #expect(movie.player == nil)
    }

    @Test func detachedPlayerRetainsAccessUntilReleased() async throws {
        let folder = try #require(
            Bundle(for: ViewerFixtures.self).url(forResource: "Fixtures", withExtension: nil))
        let url = folder.appending(path: "02-video.mp4")
        weak var grant: MediaFile?
        weak var file: MediaFile?
        weak var oldPlayer: AVPlayer?
        let movie = MoviePlayback()
        do {
            let access = MediaFile(folder)
            let source = MediaFile(url)
            grant = access
            file = source
            movie.prepare(AVURLAsset(url: url), source: source, folder: access)
            let original = try #require(movie.player)
            oldPlayer = original
            movie.stop()
            #expect(original.currentItem == nil)
            #expect(grant != nil && file != nil)
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while oldPlayer != nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(oldPlayer == nil)
        #expect(grant == nil)
        #expect(file == nil)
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
        let photo = try await rendered(PhotoScrollView.self, in: host) {
            $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
        }
        #expect(!browser.canMove(by: -1))
        let original = photo.magnification
        photo.zoom(by: 1.25)
        #expect(photo.magnification > original)
        photo.rotate()
        for factor: CGFloat in [0.25, 0.5, 1, 2, 4] {
            photo.zoom(toPixelScale: factor)
            #expect(abs(photo.magnification * window.backingScaleFactor - factor) < 0.000001)
        }
        photo.fit()
        browser.showInfo = true
        host.layoutSubtreeIfNeeded()
        #expect(browser.selected?.kind == .photo)
        browser.move(by: 1)
        let movie = try await rendered(AVPlayerView.self, in: host)
        try await verifyRefresh(browser, in: host, movie: movie)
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

    private func verifyRefresh(_ browser: BrowserModel, in host: NSView, movie: AVPlayerView) async throws {
        let player = try #require(movie.player)
        #expect(player.currentItem != nil)
        browser.refresh()
        let deadline = ContinuousClock.now + .seconds(5)
        while browser.request != nil && ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        host.layoutSubtreeIfNeeded()
        #expect(browser.request == nil)
        #expect(browser.openError == nil)
        #expect(movie.player === player)
    }

    @Test func previewUpgradeKeepsRotationScaleAndScrollPosition() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let bitmap = try #require(
            CGContext(
                data: nil, width: 4096, height: 2048, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let input = try #require(bitmap.makeImage())
        let output = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(output, input, nil)
        try #require(CGImageDestinationFinalize(output))
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let host = NSHostingView(
            rootView: MediaPreview(item: item, decoder: PhotoDecoder(), showInfo: .constant(false)))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 380),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        defer {
            window.contentView = nil
            #expect(host.window == nil)
            #expect(!window.isVisible && !window.isKeyWindow && !window.isMainWindow)
        }
        // SwiftUI may insert the scroll view before AppKit has published its first viewport.
        let view = try await rendered(PhotoScrollView.self, in: host) { scroll in
            scroll.window === window && scroll.controls?.scroll === scroll
                && !scroll.bounds.isEmpty && !scroll.contentView.bounds.isEmpty
                && (scroll.controls?.pixelLimit ?? 0) > 0
        }
        let controls = try #require(view.controls)
        let initial = try #require(view.source)
        #expect(initial.width < 4096)
        view.rotate()
        // Target an absolute scale so the requested pixels do not depend on the initial fit or display.
        view.zoom(by: 1 / view.magnification)
        let scale = view.magnification
        try #require(abs(scale - 1) < 0.000001)
        let offset = view.contentView.bounds.origin
        let deadline = ContinuousClock.now + .seconds(6)
        while view.source?.width != 4096 && ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(controls.scroll === view)
        #expect(controls.pixelLimit == 4096)
        #expect(view.source?.width == 4096)
        #expect(view.documentView?.frame.size == CGSize(width: 2048, height: 4096))
        #expect(view.magnification == scale)
        // AppKit 重排后可能只有浮点末位差异，两个轴都必须保持在百万分之一点内。
        #expect(abs(view.contentView.bounds.minX - offset.x) < 0.000001)
        #expect(abs(view.contentView.bounds.minY - offset.y) < 0.000001)
        view.upgrade(initial)
        #expect(view.source?.width == 4096)
    }

    func rendered<T: NSView>(
        _ type: T.Type, in host: NSView, ready: (T) -> Bool = { _ in true }
    ) async throws -> T {
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            host.layoutSubtreeIfNeeded()
            if let view = descendant(type, in: host, matching: ready) { return view }
            try await Task.sleep(for: .milliseconds(25))
        } while ContinuousClock.now < deadline
        let view = try #require(descendant(type, in: host), "Missing \(type) in the hosted view")
        try #require(ready(view), "The hosted view did not finish its initial layout")
        return view
    }

    private func descendant<T: NSView>(
        _ type: T.Type, in view: NSView, matching ready: (T) -> Bool = { _ in true }
    ) -> T? {
        if let match = view as? T, ready(match) { return match }
        for child in view.subviews {
            if let match = descendant(type, in: child, matching: ready) { return match }
        }
        return nil
    }
}

extension ViewerTests {
    @Test func quickLookFailureFallsBackOnlyForLocalMovies() async throws {
        let url = try #require(
            Bundle(for: ViewerFixtures.self).url(
                forResource: "02-video.mp4", withExtension: nil, subdirectory: "Fixtures"))
        let source = MediaFile(url)
        let videos = ThumbnailQueue(limit: 2)
        let movie = ThumbnailRequest(url: url, scale: 1, kind: .movie)
        let fallback = await movie.load(access: source, videos: videos) { _ in
            throw QLThumbnailError(.generationFailed)
        }
        let frame = try #require(fallback)
        #expect(frame.width <= 80 && frame.height <= 80)
        #expect(frame.width > frame.height)
        let existing = await movie.load(access: source, videos: videos) { _ in frame }
        #expect(existing === frame)
        let denied = await movie.load(access: source, videos: videos) { _ in
            throw CocoaError(.fileReadNoPermission)
        }
        #expect(denied == nil)
        let cancelled = await movie.load(access: source, videos: videos) { _ in
            throw QLThumbnailError(.requestCancelled)
        }
        #expect(cancelled == nil)
        let cloud = await movie.load(access: source, cloud: .notDownloaded, videos: videos) { _ in
            Issue.record("云端占位文件不应发起请求")
            return nil
        }
        #expect(cloud == nil)
        let photo = ThumbnailRequest(url: url, scale: 1)
        let skipped = await photo.load(access: source, videos: videos) { _ in nil }
        #expect(skipped == nil)
        let noImage = await movie.load(access: source, videos: videos) { _ in nil }
        #expect(noImage != nil)
    }

    @Test func unavailableCloudFilesSkipContentRequests() async throws {
        let folder = try #require(
            Bundle(for: ViewerFixtures.self).url(forResource: "Fixtures", withExtension: nil))
        for name in ["01-photo.png", "02-video.mp4"] {
            let url = folder.appending(path: name)
            let source = MediaFile(url)
            let request = ThumbnailRequest(url: url, scale: 2)
            let image = await request.load(access: source, cloud: .notDownloaded) { _ in
                Issue.record("不应请求未下载文件的缩略图")
                return nil
            }
            #expect(image == nil)
            await #expect(throws: MediaFile.CloudError.notDownloaded) {
                _ = try await source.loadPreview(cloud: .notDownloaded)
            }
            let item = MediaItem(
                url: url, kind: name.hasSuffix(".mp4") ? .movie : .photo,
                folderAccess: nil, cloud: .notDownloaded)
            let preview = MediaPreview(item: item, decoder: PhotoDecoder(), showInfo: .constant(false))
            let host = NSHostingView(rootView: preview)
            host.frame = CGRect(x: 0, y: 0, width: 720, height: 480)
            host.layoutSubtreeIfNeeded()
            #expect(descendant(PhotoScrollView.self, in: host) == nil)
            #expect(descendant(AVPlayerView.self, in: host) == nil)
            #expect(host.window == nil)
            let unknown = await request.load(access: source, cloud: .unknown) { _ in
                Issue.record("未确认本机副本时不应读取文件")
                return nil
            }
            #expect(unknown == nil)
            await #expect(throws: MediaFile.CloudError.unknown) {
                _ = try await source.loadPreview(cloud: .unknown)
            }
            let local = try await source.loadPreview(cloud: .stale, recheck: { _ in .stale })
            #expect(local.details.bytes > 0)
        }
    }
}

extension ViewerTests {
    @Test(arguments: [true, false])
    func thumbnailPreservesBothEnds(_ portrait: Bool) throws {
        let width = portrait ? 20 : 100
        let height = portrait ? 100 : 20
        let bitmap = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(bounds)
        bitmap.setFillColor(gray: 0, alpha: 1)
        bitmap.fill(bounds.insetBy(dx: portrait ? 0 : 20, dy: portrait ? 20 : 0))
        let source = try #require(bitmap.makeImage())
        let content = ThumbnailImage(image: source, scale: 2).frame(width: 54, height: 42)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        let result = try #require(renderer.cgImage)
        #expect(result.width == 54 && result.height == 42)
        let pixels = NSBitmapImageRep(cgImage: result)
        for offset in [5, portrait ? 36 : 48] {
            let edge = try #require(pixels.colorAt(x: portrait ? 27 : offset, y: portrait ? offset : 21))
            #expect(edge.alphaComponent > 0.9 && edge.redComponent > 0.9)
        }
        let center = try #require(pixels.colorAt(x: 27, y: 21))
        #expect(center.redComponent < 0.1)
        let corner = try #require(pixels.colorAt(x: 6, y: 6))
        #expect(corner.alphaComponent < 0.1)
    }

    @Test func thumbnailCancellationUsesOriginalRequest() async throws {
        let url = try #require(
            Bundle(for: ViewerFixtures.self).url(
                forResource: "01-photo.png", withExtension: nil, subdirectory: "Fixtures"))
        let key = ThumbnailRequest(url: url, scale: 2)
        #expect(key != ThumbnailRequest(url: url, scale: 1))
        #expect(key != ThumbnailRequest(url: url, scale: 2, size: CGSize(width: 40, height: 40)))
        var started: QLThumbnailGenerator.Request?
        var cancelled: QLThumbnailGenerator.Request?
        weak var access: MediaFile?
        let task = Task {
            let source = MediaFile(url)
            access = source
            return await key.load(access: source) { request in
                started = request
                try? await Task.sleep(for: .seconds(5))
                return nil
            } cancel: { request in
                cancelled = request
            }
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while started == nil && ContinuousClock.now < deadline { await Task.yield() }
        #expect(started?.scale == 2)
        #expect(started?.size == key.size)
        #expect(access != nil)
        task.cancel()
        let image = await task.value
        while cancelled == nil && ContinuousClock.now < deadline { await Task.yield() }
        #expect(started === cancelled)
        #expect(image == nil)
        #expect(access == nil)
    }
}

final class ViewerFixtures {}
