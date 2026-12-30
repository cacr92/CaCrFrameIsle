import AVKit
import SwiftUI
import Testing
@testable import CaCrFrameIsle

extension BrowserTests {
    @MainActor @Test func viewerNavigationUsesFilteredOrderAndStopsAtEdges() {
        let browser = BrowserModel()
        browser.moveToEdge(last: false)
        browser.moveToEdge(last: true)
        #expect(browser.selected == nil)
        let items = ["A.png", "B1.png", "B2.png", "A3.png", "B4.png", "C.png"].map {
            MediaItem(
                url: FileManager.default.temporaryDirectory.appending(path: $0), kind: .photo, folderAccess: nil)
        }
        browser.display(MediaLibrary(id: UUID(), items: items, folder: nil))
        browser.query = "B"
        browser.moveToEdge(last: true)
        #expect(browser.index == 2 && browser.selected?.id == items[4].id)
        browser.move(by: 1)
        #expect(browser.index == 2)
        browser.moveToEdge(last: false)
        browser.move(by: -1)
        #expect(browser.index == 0 && browser.selected?.id == items[1].id)
        browser.query = "B2"
        browser.moveToEdge(last: true)
        #expect(browser.index == 0 && browser.selected?.id == items[2].id)
        browser.kind = .movie
        browser.moveToEdge(last: true)
        #expect(browser.selected == nil)
    }

    @MainActor @Test(arguments: [true, false])
    func fullScreenRestoresViewingModeAndKeepsSelection(_ immersive: Bool) async throws {
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([ViewerFixtures.directory()]))
        browser.showInfo = true
        browser.immersive = immersive
        browser.setFullScreen(true)
        browser.setFullScreen(true)
        #expect(browser.immersive && browser.isFullScreen && !browser.inspectorVisible)
        browser.inspectorVisible = true
        #expect(browser.inspectorVisible)
        browser.inspectorVisible = false
        browser.move(by: 1)
        browser.setFullScreen(false)
        browser.setFullScreen(false)
        #expect(browser.immersive == immersive && !browser.isFullScreen)
        #expect(browser.selected?.kind == .movie && browser.showInfo)
        browser.immersive = false
        #expect(browser.inspectorVisible)
    }

    @Test func viewerShortcutMappingLeavesUnrelatedKeysAlone() {
        func shortcut(
            _ characters: String, _ flags: NSEvent.ModifierFlags = []
        ) -> ViewerShortcut? {
            ViewerShortcut.match(nil, characters: characters, modifiers: flags)
        }
        #expect(shortcut(" ") == .next && shortcut(" ", .shift) == .previous)
        #expect(shortcut("f") == .fullScreen && shortcut("f", [.control, .command]) == .fullScreen)
        #expect(shortcut("i", .capsLock) == .info && shortcut("\u{1b}") == .exit)
        #expect(shortcut("R", .shift) == .photo(.rotateLeft) && shortcut("r", .command) == .photo(.rotateRight))
        #expect(shortcut("0") == .photo(.fit) && shortcut("1", .command) == .photo(.actualSize))
        #expect(shortcut("-") == .photo(.zoomOut) && shortcut("=", .command) == .photo(.zoomIn))
        #expect(shortcut("+", [.command, .shift]) == .photo(.zoomIn))
        #expect(shortcut("f", [.command, .shift]) == nil && shortcut("f", .command) == nil)
        #expect(shortcut("o", .command) == nil && shortcut("i", .option) == nil)
        #expect(shortcut(" ", .control) == nil && shortcut(" ", .command) == nil)
        #expect(shortcut("x") == nil && shortcut("\t") == nil && shortcut("\r") == nil)
        for modifier: NSEvent.ModifierFlags in [.option, .control, .shift, .command] {
            #expect(ViewerShortcut.match(.downArrow, characters: nil, modifiers: modifier) == nil)
        }
    }
}

/// 只记录原生切换请求，不显示窗口，也不调用系统的全屏动画。
private final class ViewingTestWindow: NSWindow {
    private(set) var requests = 0

    override func toggleFullScreen(_ sender: Any?) { requests += 1 }
}

extension ViewerTests {
    @Test func photoDoubleClickUsesItsOwnWindowAndFullScreenSupportsShortcuts() async throws {
        let browser = BrowserModel()
        browser.open([try ViewerFixtures.directory()])
        let window = ViewingTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: ContentView(browser: browser))
        window.contentView = host
        defer {
            window.contentView = nil
            #expect(host.window == nil && !window.isVisible && !window.isKeyWindow && !window.isMainWindow)
        }
        let photo = try await rendered(PhotoScrollView.self, in: host) {
            $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
        }
        let anchor = try await rendered(ViewingWindow.Anchor.self, in: host)
        try checkDoubleClick(photo)
        let original = photo.magnification
        photo.doubleClick()
        #expect(window.requests == 1 && !browser.isFullScreen && photo.magnification == original)
        let center = NotificationCenter.default
        center.post(name: NSWindow.didEnterFullScreenNotification, object: window)
        let expanded = try await rendered(PhotoScrollView.self, in: host) {
            $0.fullScreen && $0.bounds.width > 960 && $0.magnification > original
        }
        #expect(expanded === photo && browser.immersive && browser.isFullScreen)
        try await Task.sleep(for: .milliseconds(600))
        try recordLayout(host, name: "PhotoDoubleClick.png")
        #expect(descendant(NSSearchField.self, in: host) == nil)
        checkPhotoKeys(anchor, browser: browser, photo: photo, window: window)
        photo.doubleClick()
        #expect(window.requests == 2)
        center.post(name: NSWindow.didExitFullScreenNotification, object: window)
        _ = try await rendered(NSSearchField.self, in: host)
        #expect(!browser.isFullScreen && !browser.immersive && photo.window === window)
        #expect(!anchor.handleShortcut(nil, characters: "\u{1b}"))
        try await checkFullScreenPaging(window, host: host, anchor: anchor, browser: browser, photo: photo)
    }

    private func checkDoubleClick(_ photo: PhotoScrollView) throws {
        #expect(photo.documentView?.acceptsFirstResponder == true)
        let click = try #require(
            photo.documentView?.gestureRecognizers.compactMap { $0 as? NSClickGestureRecognizer }.first)
        #expect(click.numberOfClicksRequired == 2 && click.target === photo)
        #expect(click.action == #selector(PhotoScrollView.doubleClick))
    }

    private func checkFullScreenPaging(
        _ window: ViewingTestWindow, host: NSView, anchor: ViewingWindow.Anchor, browser: BrowserModel,
        photo: PhotoScrollView
    ) async throws {
        let center = NotificationCenter.default
        #expect(anchor.handleShortcut(nil, characters: "f"))
        #expect(anchor.handleShortcut(nil, characters: "f", repeating: true))
        #expect(window.requests == 3)
        center.post(name: NSWindow.didEnterFullScreenNotification, object: window)
        #expect(anchor.handleShortcut(.downArrow))
        #expect(!anchor.handleShortcut(nil, characters: "r"))
        let movie = try await rendered(AVPlayerView.self, in: host) { $0.player != nil }
        let player = try #require(movie.player)
        player.isMuted = true
        #expect(anchor.handleShortcut(nil, characters: " "))
        #expect(player.rate != 0)
        #expect(anchor.handleShortcut(nil, characters: " "))
        #expect(player.rate == 0)
        #expect(anchor.handleShortcut(.upArrow))
        _ = try await rendered(PhotoScrollView.self, in: host) { $0 !== photo && $0.fullScreen }
        #expect(movie.player == nil && browser.index == 0 && browser.isFullScreen)
        #expect(anchor.handleShortcut(nil, characters: "\u{1b}"))
        #expect(window.requests == 4)
        center.post(name: NSWindow.didExitFullScreenNotification, object: window)
        #expect(!browser.isFullScreen && !browser.immersive)
    }

    private func checkPhotoKeys(
        _ anchor: ViewingWindow.Anchor, browser: BrowserModel, photo: PhotoScrollView, window: NSWindow
    ) {
        #expect(anchor.handleShortcut(nil, characters: "i"))
        #expect(browser.inspectorVisible)
        #expect(anchor.handleShortcut(nil, characters: "i", repeating: true))
        #expect(browser.inspectorVisible)
        #expect(anchor.handleShortcut(nil, characters: "i"))
        #expect(!browser.inspectorVisible)
        #expect(anchor.handleShortcut(nil, characters: "1"))
        #expect(abs(photo.magnification - 1 / window.backingScaleFactor) < 0.001)
        let native = photo.magnification
        #expect(anchor.handleShortcut(nil, characters: "+", modifiers: .shift))
        #expect(abs(photo.magnification - native * 1.25) < 0.001)
        #expect(anchor.handleShortcut(nil, characters: "-", modifiers: .command))
        #expect(abs(photo.magnification - native) < 0.001)
        #expect(anchor.handleShortcut(nil, characters: "0"))
        #expect(photo.magnification > native)
        #expect(anchor.handleShortcut(nil, characters: "r"))
        #expect(anchor.handleShortcut(nil, characters: "R", modifiers: .shift))
    }

    @Test func textAndPlaybackControlsKeepTheirKeyboardInput() async throws {
        #expect(!ViewingWindow.Anchor.canBrowse(with: NSSearchField()))
        #expect(!ViewingWindow.Anchor.canBrowse(with: NSTextView()))
        #expect(!ViewingWindow.Anchor.canBrowse(with: NSSlider()))
        #expect(!ViewingWindow.Anchor.canBrowse(with: NSSegmentedControl()))
        #expect(!ViewingWindow.Anchor.canBrowse(with: NSPopUpButton()))
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([ViewerFixtures.directory()]))
        try await withWindow(browser) { window, host in
            let field = try await rendered(NSSearchField.self, in: host) { $0.window === window }
            let delegate = try #require(field.delegate)
            delegate.controlTextDidBeginEditing?(
                Notification(name: NSControl.textDidBeginEditingNotification, object: field))
            #expect(browser.viewing.editingSearch)
            let editor = NSTextView()
            editor.string = "01-"
            let handled = delegate.control?(
                field, textView: editor, doCommandBy: #selector(NSResponder.moveLeft(_:)))
            #expect(handled == false && browser.query.isEmpty)
            let finished = delegate.control?(
                field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
            #expect(finished == true && browser.query == "01-")
            delegate.controlTextDidEndEditing?(
                Notification(name: NSControl.textDidEndEditingNotification, object: field))
            #expect(!browser.viewing.editingSearch)
            NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: window)
            #expect(browser.isFullScreen && browser.immersive)
            _ = try await rendered(ViewingWindow.Anchor.self, in: host) { $0.immersive }
            browser.findFilename()
            _ = try await rendered(NSSearchField.self, in: host) {
                $0.window === window && !browser.viewing.focusSearch
            }
            #expect(!browser.immersive && browser.isFullScreen)
            NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
            #expect(!browser.isFullScreen && !browser.immersive && browser.query == "01-")
        }
    }

    private func checkNavigation(_ anchor: ViewingWindow.Anchor, model: BrowserModel, other: BrowserModel) {
        for active in [false, true] {
            model.setFullScreen(active)
            #expect(anchor.handleShortcut(.home))
            #expect(anchor.handleShortcut(.leftArrow) && model.index == 0)
            #expect(anchor.handleShortcut(.downArrow, modifiers: [.function, .numericPad]) && model.index == 1)
            #expect(anchor.handleShortcut(.rightArrow, repeating: true) && model.index == 2)
            #expect(anchor.handleShortcut(.upArrow) && model.index == 1)
            #expect(anchor.handleShortcut(.pageUp) && model.index == 0)
            #expect(anchor.handleShortcut(.pageDown) && model.index == 1)
            #expect(anchor.handleShortcut(.end) && model.index == 3)
            #expect(anchor.handleShortcut(.rightArrow) && model.index == 3)
            #expect(anchor.handleShortcut(nil, characters: " ", modifiers: .shift) && model.index == 2)
            #expect(anchor.handleShortcut(nil, characters: " ") && model.index == 3)
            #expect(other.index == 0 && !other.isFullScreen)
        }
    }

    @Test func viewerKeysRespectFocusWindowAndSheetState() async {
        let model = BrowserModel()
        let other = BrowserModel()
        let root = FileManager.default.temporaryDirectory
        let items = (1...4).map {
            MediaItem(url: root.appending(path: "\($0).png"), kind: .photo, folderAccess: nil)
        }
        let library = MediaLibrary(id: UUID(), items: items, folder: nil)
        model.display(library)
        other.display(library)
        let controls = ViewingControls()
        let anchor = ViewingWindow.Anchor()
        anchor.browser = model
        anchor.controls = controls
        let window = ViewingTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 520),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = anchor
        defer {
            window.contentView = nil
            #expect(!window.isKeyWindow && !window.isVisible && !window.isMainWindow)
        }
        await Task.yield()
        #expect(controls.window === window)
        checkNavigation(anchor, model: model, other: other)
        model.setFullScreen(false)
        model.immersive = true
        #expect(anchor.handleShortcut(.leftArrow) && model.index == 2)
        #expect(anchor.handleShortcut(nil, characters: "\u{1b}") && !model.immersive)
        #expect(window.requests == 0)
        model.isPicking = true
        #expect(!anchor.handleShortcut(.upArrow))
        model.isPicking = false
        model.openError = "测试"
        #expect(!anchor.handleShortcut(.downArrow))
        model.openError = nil
        #expect(model.index == 2 && !anchor.handleShortcut(.leftArrow, modifiers: .option))
        model.query = "无匹配"
        #expect(!anchor.handleShortcut(.end) && model.index == nil)
        model.clearFilters()
        window.contentView = nil
        #expect(controls.window == nil && !anchor.handleShortcut(.rightArrow))
        NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: window)
        #expect(!model.isFullScreen)
    }
}

extension ViewerTests {
    @Test func keyboardFollowsOnlyTheCurrentPhotoAfterControlsFade() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sample = try ViewerFixtures.file("01-photo.png")
        let urls = ["甲.png", "乙.png", "丙.png"].map { folder.appending(path: $0) }
        for url in urls { try FileManager.default.copyItem(at: sample, to: url) }
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read(urls))
        browser.paging.enabled = true
        try await withWindow(browser) { window, host in
            let first = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            let anchor = try await rendered(ViewingWindow.Anchor.self, in: host)
            let controls = try #require(anchor.controls)
            #expect(anchor.handleShortcut(nil, characters: "+"))
            let zoom = first.magnification
            NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: window)
            _ = try await rendered(PhotoScrollView.self, in: host) { $0 === first && $0.fullScreen }
            await controls.hideWhenIdle()
            #expect(!controls.visible && first.magnification == zoom)
            #expect(anchor.handleShortcut(.rightArrow) && browser.selected?.id == urls[1])
            #expect(!anchor.handleShortcut(nil, characters: "0") && first.magnification == zoom)
            let second = try await rendered(PhotoScrollView.self, in: host) {
                $0 !== first && $0.window === window && $0.fullScreen && $0.magnification == zoom
            }
            #expect(anchor.handleShortcut(nil, characters: "1"))
            #expect(second.magnification == 1 / window.backingScaleFactor && first.magnification == zoom)
            #expect(anchor.handleShortcut(.downArrow, repeating: true) && browser.selected?.id == urls[2])
            #expect(anchor.handleShortcut(.leftArrow) && browser.selected?.id == urls[1])
            #expect(anchor.handleShortcut(.upArrow) && browser.selected?.id == urls[0])
            _ = try await rendered(PhotoScrollView.self, in: host) {
                $0 !== second && $0.window === window && $0.fullScreen
            }
            #expect(browser.isFullScreen && !controls.visible)
            NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
            _ = try await rendered(NSSearchField.self, in: host)
            #expect(!browser.immersive && browser.selected?.id == urls[0])
        }
    }
}
