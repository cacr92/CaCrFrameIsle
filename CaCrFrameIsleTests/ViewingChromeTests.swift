import AVKit
import SwiftUI
import Testing

@testable import CaCrFrameIsle

extension ViewerTests {
    func withWindow(
        _ browser: BrowserModel, run: @MainActor (NSWindow, NSHostingView<ContentView>) async throws -> Void
    ) async throws {
        try await withHostedWindow(
            ContentView(browser: browser), size: NSSize(width: 1060, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], run: run)
    }

    func withHostedWindow<Root: View>(
        _ root: Root, size: NSSize? = nil, styleMask: NSWindow.StyleMask = [.titled],
        appearance: NSAppearance.Name? = nil,
        run: @MainActor (NSWindow, NSHostingView<Root>) async throws -> Void
    ) async throws {
        let host = NSHostingView(rootView: root)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size ?? host.fittingSize),
            styleMask: styleMask, backing: .buffered, defer: false)
        if let appearance { window.appearance = NSAppearance(named: appearance) }
        window.contentView = host
        defer {
            window.contentView = nil
            #expect(host.window == nil)
            #expect(!window.isVisible && !window.isKeyWindow && !window.isMainWindow)
        }
        try #require(host.window === window)
        try await run(window, host)
    }

    func recordLayout(_ host: NSView, name: String) throws {
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        Attachment.record(data, named: name)
    }

    @Test func updateSettingsAndMenuStayOfflineInTestHost() async throws {
        let updates = SoftwareUpdates()
        try #require(!updates.canCheck && updates.startError == nil)
        let view = UpdateSettings(updates: updates).background(Color(nsColor: .windowBackgroundColor))
        try await withHostedWindow(view, styleMask: [.titled, .closable]) { _, host in
            try await Task.sleep(for: .milliseconds(150))
            try recordLayout(host, name: "UpdateSettings.png")
            #expect(host.bounds.width == 448 && host.bounds.height >= 200)
            let menu = try #require(NSApp.mainMenu?.items.first?.submenu)
            let command = try #require(menu.item(withTitle: "检查更新…"))
            #expect(!command.isEnabled)
        }
    }

    @Test(arguments: ["01-photo.png", "02-video.mp4"])
    func manualRefreshRetriesFailedPreviewWithoutVersionChange(_ name: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let source = try #require(
            Bundle(for: ViewerFixtures.self).url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        let data = try Data(contentsOf: source)
        let url = folder.appending(path: name)
        try Data(repeating: 0, count: data.count).write(to: url)
        let stamp: [FileAttributeKey: Any] = [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)]
        try manager.setAttributes(stamp, ofItemAtPath: url.path)
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([folder]))
        let original = try #require(browser.selected)
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            window.setContentSize(CGSize(width: 720, height: 440))
            let retry = try await rendered(PreviewRetryMarker.Anchor.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty
            }
            #expect(host.bounds.contains(retry.convert(retry.bounds, to: host)))
            #expect(browser.manualRefreshID == nil)
            try recordLayout(host, name: original.kind == .photo ? "PhotoError.png" : "VideoError.png")
            try data.write(to: url)
            try manager.setAttributes(stamp, ofItemAtPath: url.path)
            browser.refresh()
            let refresh = try #require(browser.request)
            if original.kind == .movie {
                _ = try await rendered(AVPlayerView.self, in: host) { $0.player?.currentItem != nil }
            } else {
                _ = try await rendered(PhotoScrollView.self, in: host) { $0.source != nil }
            }
            #expect(browser.manualRefreshID == refresh.id)
            #expect(browser.selected?.previewID == original.previewID)
        }
    }

    @Test func primaryDragPansOnlyOverflowAndResetsWithCanvas() async throws {
        let url = try #require(
            Bundle(for: ViewerFixtures.self).url(
                forResource: "01-photo.png", withExtension: nil, subdirectory: "Fixtures"))
        let result = try await MediaFile(url).loadPreview()
        guard case .photo(let image) = result.preview else {
            Issue.record("缺少测试图片")
            return
        }
        let view = PhotoScrollView(frame: CGRect(x: 0, y: 0, width: 128, height: 128))
        let size = CGSize(width: 512, height: 256)
        view.show(image, originalSize: size)
        view.show(image, originalSize: size)
        view.layoutSubtreeIfNeeded()
        let pans = try #require(view.documentView?.gestureRecognizers.compactMap { $0 as? NSPanGestureRecognizer })
        let pan = try #require(pans.first)
        #expect(pans.count == 1 && pan.buttonMask == 1 && pan.delegate === view)
        #expect(!view.gestureRecognizerShouldBegin(pan))
        view.zoom(by: 1.5)
        let clip = view.contentView
        let narrow = clip.bounds
        #expect(view.gestureRecognizerShouldBegin(pan))
        view.pan(.began, translation: .zero)
        view.pan(.ended, translation: CGPoint(x: 1000, y: 1000))
        #expect(abs(clip.bounds.minX) < 1 && abs(clip.bounds.minY - narrow.minY) < 1)
        view.zoom(by: 4)
        let start = clip.bounds.origin
        view.pan(.began, translation: CGPoint(x: -2, y: -2))
        view.pan(.changed, translation: CGPoint(x: -16, y: -10))
        #expect(abs(clip.bounds.minX - start.x - 16) < 1)
        #expect(abs(clip.bounds.minY - start.y - 10) < 1)
        view.pan(.cancelled, translation: .zero)
        let stopped = clip.bounds
        view.pan(.changed, translation: .zero)
        #expect(clip.bounds == stopped)
        view.pan(.began, translation: .zero)
        view.pan(.ended, translation: CGPoint(x: -1000, y: -1000))
        #expect(abs(clip.bounds.maxX - size.width) < 1 && abs(clip.bounds.maxY - size.height) < 1)
        view.pan(.began, translation: .zero)
        view.rotate()
        view.zoom(by: 4)
        let rotated = clip.bounds
        view.pan(.ended, translation: .zero)
        #expect(clip.bounds == rotated)
    }

    @Test func inspectorUsesExistingMovieAndDropsCancelledOrReplacedResults() async throws {
        let folder = try #require(
            Bundle(for: ViewerFixtures.self).url(forResource: "Fixtures", withExtension: nil))
        let url = folder.appending(path: "02-video.mp4")
        let movie = MoviePlayback()
        defer { movie.stop() }
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        let player = try #require(movie.player)
        let item = try #require(player.currentItem)
        #expect(movie.trackInfo == nil)
        let cancelled = Task { await movie.loadTrackInfo() }
        cancelled.cancel()
        await cancelled.value
        #expect(movie.trackInfo == nil)
        await movie.loadTrackInfo()
        #expect(movie.trackInfo?.codecs == ["H.264"])
        #expect(movie.trackInfo?.nominalRate == 12)
        #expect(movie.trackInfo?.audio == nil)
        #expect((movie.trackInfo?.estimatedDataRate ?? 0) > 0)
        #expect(player === movie.player && item === player.currentItem)
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        #expect(movie.trackInfo == nil && player.currentItem == nil)
        let reading = Task { await movie.loadTrackInfo() }
        await Task.yield()
        movie.stop()
        await reading.value
        #expect(movie.player == nil && movie.trackInfo == nil)
    }

    @Test func codecNamesAndFrameRatesAreValidatedIndependently() {
        let info = VideoTrackInfo(subtypes: [0, 0x2020_2020, 0x6876_6331, 0x6865_7631, 0x6176_3031], rate: .nan)
        #expect(info.codecs == ["HEVC", "av01"] && info.nominalRate == nil)
        for invalid: Float in [-1, 0, .infinity] {
            #expect(VideoTrackInfo(subtypes: [], rate: invalid).nominalRate == nil)
        }
        let rate = VideoTrackInfo(subtypes: [], rate: 29.97)
        #expect(rate.codecs.isEmpty && rate.nominalRate == 29.97)
    }

    @Test func welcomeAndSavedFolderLayout() async throws {
        let browser = BrowserModel()
        try await withWindow(browser) { _, host in
            try await Task.sleep(for: .milliseconds(150))
            try recordLayout(host, name: "Welcome.png")
            let folder = try #require(
                Bundle(for: ViewerFixtures.self).url(forResource: "Fixtures", withExtension: nil))
            browser.open([folder])
            _ = try await rendered(PhotoScrollView.self, in: host) { $0.controls?.pixelLimit != 0 }
            try await Task.sleep(for: .milliseconds(300))
            #expect(browser.folders.entries.count == 1)
            try recordLayout(host, name: "Library.png")
            browser.forget(try #require(browser.folders.entries.first))
            host.layoutSubtreeIfNeeded()
            #expect(browser.library == nil && browser.folders.entries.isEmpty)
        }
    }

    @Test func immersiveKeepsPhotoAndPlayerAndRestoresWindow() async throws {
        let folder = try #require(
            Bundle(for: ViewerFixtures.self).url(forResource: "Fixtures", withExtension: nil))
        let browser = BrowserModel()
        browser.open([folder])
        try await withWindow(browser) { window, host in
            let photo = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            let original = window.standardWindowButton(.closeButton)?.isHidden
            let title = window.titleVisibility
            let transparency = window.titlebarAppearsTransparent
            photo.rotate()
            photo.zoom(by: 1.5)
            let zoom = photo.magnification
            let size = photo.documentView?.frame.size
            browser.showInfo = true
            host.layoutSubtreeIfNeeded()
            browser.immersive = true
            _ = try await rendered(ViewingWindow.Anchor.self, in: host) { $0.immersive && $0.window === window }
            let expanded = try await rendered(PhotoScrollView.self, in: host) { $0.bounds.width > 960 }
            #expect(expanded === photo)
            #expect(expanded.magnification == zoom && expanded.documentView?.frame.size == size)
            #expect(window.titlebarAppearsTransparent && window.titleVisibility == .hidden)
            #expect(window.standardWindowButton(.closeButton)?.isHidden == true)
            #expect(window.styleMask.contains([.resizable, .fullSizeContentView]))
            // 视口会先于侧栏动画到达最终尺寸，等侧栏收起后再记录无边框状态。
            try await Task.sleep(for: .milliseconds(500))
            try recordLayout(host, name: "Immersive.png")
            browser.move(by: 1)
            let movie = try await rendered(AVPlayerView.self, in: host) { $0.player?.currentItem != nil }
            let player = try #require(movie.player)
            browser.immersive = false
            _ = try await rendered(ViewingWindow.Anchor.self, in: host) { !$0.immersive }
            #expect(browser.showInfo)
            #expect(movie.player === player && player.currentItem != nil)
            #expect(window.standardWindowButton(.closeButton)?.isHidden == original)
            #expect(window.titlebarAppearsTransparent == transparency && window.titleVisibility == title)
            browser.move(by: -1)
            _ = try await rendered(PhotoScrollView.self, in: host)
            #expect(movie.player == nil)
        }
    }

    @Test func detachedChromeRestoresOnlyItsOwnWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let style = window.styleMask
        let anchor = ViewingWindow.Anchor()
        anchor.immersive = true
        window.contentView = anchor
        #expect(window.standardWindowButton(.closeButton)?.isHidden == true)
        #expect(window.titlebarAppearsTransparent)
        window.contentView = nil
        #expect(window.styleMask == style)
        #expect(window.standardWindowButton(.closeButton)?.isHidden == false)
        #expect(anchor.window == nil)
        #expect(!window.isVisible && !window.isKeyWindow && !window.isMainWindow)
    }

    @Test func viewingControlsCanHideWakeAndCancel() async {
        let controls = ViewingControls()
        await controls.hideWhenIdle()
        #expect(!controls.visible)
        controls.reveal()
        #expect(controls.visible)
        let timer = Task { await controls.hideWhenIdle() }
        timer.cancel()
        await timer.value
        #expect(controls.visible)
    }
}

extension ViewerTests {
    @Test func filmstripSearchAndTypeFilterCanBeClearedIndependently() async throws {
        let folder = try #require(
            Bundle(for: ViewerFixtures.self).url(forResource: "Fixtures", withExtension: nil))
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([folder]))
        try await withWindow(browser) { window, host in
            let field = try await rendered(NSSearchField.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty
            }
            #expect(field.recentsAutosaveName == nil)
            browser.kind = .photo
            field.stringValue = "video"
            try #require(field.sendAction(field.action, to: field.target))
            #expect(browser.query == "video" && browser.visible.isEmpty)
            field.stringValue = ""
            try #require(field.sendAction(field.action, to: field.target))
            #expect(browser.kind == .photo && browser.visible.count == 1)
            browser.query = "01-"
            _ = try await rendered(NSSearchField.self, in: host) { $0 === field && $0.stringValue == "01-" }
            browser.clearFilters()
            _ = try await rendered(NSSearchField.self, in: host) { $0 === field && $0.stringValue.isEmpty }
            #expect(browser.kind == nil && browser.visible.count == 2)
        }
    }

    @Test func combinedLibraryAndFiltersAtDifferentWidths() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folders = try photoFolders(in: root, count: 6)
        let browser = BrowserModel()
        browser.open(folders, directories: true)
        await browser.load(try #require(browser.request))
        try #require(browser.visible.count == folders.count)
        let selected = browser.visible[2]
        browser.select(selected.id)
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .darkAqua)
            _ = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            try await Task.sleep(for: .milliseconds(400))
            try recordLayout(host, name: "Albums.png")
            #expect(browser.selected?.id == selected.id)
            window.setContentSize(CGSize(width: 720, height: 440))
            browser.kind = .photo
            browser.query = "海岸"
            let field = try await rendered(NSSearchField.self, in: host) { $0.stringValue == "海岸" }
            try await Task.sleep(for: .milliseconds(400))
            let search = field.convert(field.bounds, to: host)
            #expect(search.width >= 90 && host.bounds.contains(search))
            #expect(browser.visible.isEmpty)
            try recordLayout(host, name: "Empty.png")
            browser.clearFilters()
            _ = try await rendered(PhotoScrollView.self, in: host) { !$0.bounds.isEmpty }
            #expect(browser.visible.count == folders.count)
            #expect(browser.selected?.id == browser.visible.first?.id)
        }
    }

    @Test func foldersAndThumbnailsScrollIndependently() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folders = try photoFolders(in: root)
        let browser = BrowserModel()
        browser.open(folders, directories: true)
        await browser.load(try #require(browser.request))
        try #require(browser.library?.combined == true && browser.visible.count == folders.count)
        let last = try #require(browser.visible.last)
        try await withWindow(browser) { window, host in
            let photo = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            let sidebar = try await rendered(NSScrollView.self, in: host) {
                !($0 is PhotoScrollView) && $0.documentVisibleRect.height > host.bounds.height / 2
            }
            let strip = try await rendered(NSScrollView.self, in: host) {
                !($0 is PhotoScrollView) && $0.documentVisibleRect.width > host.bounds.width / 2
            }
            let preview = photo.convert(photo.bounds, to: host)
            let foldersFrame = sidebar.convert(sidebar.bounds, to: host)
            // 系统可将滚动容器延伸到透明侧栏下方，用首屏实际显示的文档区域核对边界。
            let document = try #require(strip.documentView)
            let thumbnails = document.convert(document.visibleRect, to: host)
            #expect(foldersFrame.maxX <= thumbnails.minX)
            #expect(foldersFrame.height > host.bounds.height * 0.75)
            #expect(thumbnails.minY >= preview.maxY)
            #expect(thumbnails.maxX <= preview.maxX)
            #expect(thumbnails.width >= preview.width * 0.9)
            let original = sidebar.documentVisibleRect
            browser.select(last.id)
            _ = try await rendered(NSScrollView.self, in: host) {
                $0 === strip && $0.documentVisibleRect.minX > 0
            }
            #expect(browser.selected?.id == last.id)
            #expect(sidebar.documentVisibleRect == original)
            window.setContentSize(CGSize(width: 720, height: 440))
            browser.query = "没有匹配项"
            host.layoutSubtreeIfNeeded()
            #expect(browser.selected == nil)
            browser.clearFilters()
            _ = try await rendered(PhotoScrollView.self, in: host) { !$0.bounds.isEmpty }
            #expect(browser.selected?.id == browser.visible.first?.id)
            let entry = try #require(browser.folders.entries.last)
            browser.browse(entry)
            _ = try await rendered(NSScrollView.self, in: host) {
                browser.request == nil && $0 === sidebar && $0.documentVisibleRect.minY > 0
            }
            #expect(browser.visible.count == 1 && browser.selected?.id == last.id)
        }
    }

    private func photoFolders(in root: URL, count: Int = 30) throws -> [URL] {
        let source = try #require(
            Bundle(for: ViewerFixtures.self).url(
                forResource: "01-photo.png", withExtension: nil, subdirectory: "Fixtures"))
        let folders = (1...count).map { root.appending(path: "相册\($0)", directoryHint: .isDirectory) }
        for folder in folders {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: folder.appending(path: "封面.png"))
        }
        return folders
    }
}
