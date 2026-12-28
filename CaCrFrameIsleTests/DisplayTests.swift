import AVKit
import SwiftUI
import Testing
@testable import CaCrFrameIsle

extension ViewerTests {
    @Test func matchingFolderNamesHaveDistinctOrigins() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try #require(
            Bundle(for: ViewerFixtures.self).url(
                forResource: "01-photo.png", withExtension: nil, subdirectory: "Fixtures"))
        var items = [MediaItem]()
        for path in ["东/旅行/相册", "西/旅行/相册", "街景"] {
            let folder = root.appending(path: path, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "封面.png")
            try FileManager.default.copyItem(at: source, to: file)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: file.path)
            items += try await MediaLibrary.read([folder]).items
        }
        let browser = BrowserModel()
        browser.display(MediaLibrary(id: UUID(), items: items, folder: nil, combined: true))
        let library = try #require(browser.library)
        let expected = ["东/旅行/相册", "西/旅行/相册", "街景"]
        #expect(browser.visible.compactMap(library.sourceName) == expected)
        let single = MediaLibrary(id: UUID(), items: [items[0]], folder: items[0].folderAccess?.url)
        #expect(single.sourceName(for: items[0]) == "相册")
        let index = MediaLibrary(id: UUID(), items: items.reversed(), folder: nil, combined: true)
        #expect(browser.visible.compactMap(index.sourceName) == expected)
        browser.showInfo = true
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            _ = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            try await Task.sleep(for: .milliseconds(600))
            try recordLayout(host, name: "Origins.png")
            #expect(browser.selected?.url == items.first?.url)
            browser.query = "不匹配"
            #expect(browser.visible.isEmpty)
            browser.clearFilters()
            #expect(browser.visible.compactMap(library.sourceName) == expected)
        }
    }
}

extension ViewerTests {
    @Test func commandWheelKeepsThePointUnderThePointer() async throws {
        let source = try #require(
            Bundle(for: ViewerFixtures.self).url(
                forResource: "01-photo.png", withExtension: nil, subdirectory: "Fixtures"))
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([source]))
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            let photo = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            photo.zoom(by: 9 / photo.magnification)
            try await Task.sleep(for: .milliseconds(350))
            let bounds = photo.contentView.bounds
            let anchor = CGPoint(x: bounds.midX - 16, y: bounds.midY + 10)
            let position = photo.convert(anchor, from: photo.contentView)
            try #require(photo.bounds.contains(position))
            for _ in 0..<3 {
                #expect(
                    photo.zoomWheel(
                        delta: CGPoint(x: 0, y: 1), precise: false, modifiers: .command, momentum: [], at: anchor))
                let current = photo.convert(anchor, from: photo.contentView)
                #expect(abs(position.x - current.x) <= 1 && abs(position.y - current.y) <= 1)
            }
            #expect(abs(photo.magnification - 9 * 1.2 * 1.2 * 1.2) < 0.001)
            try await Task.sleep(for: .milliseconds(350))
            try recordLayout(host, name: "Wheel.png")
        }
    }
}

extension PreviewTests {
    @MainActor @Test func wheelFiltersModifiersAndInertiaAndBoundsTheDelta() async throws {
        let source = try #require(
            Bundle(for: ViewerFixtures.self).url(
                forResource: "01-photo.png", withExtension: nil, subdirectory: "Fixtures"))
        let loaded = try await MediaFile(source).loadPreview()
        guard case .photo(let image) = loaded.preview else {
            Issue.record("缺少滚轮测试图片")
            return
        }
        let view = PhotoScrollView(frame: CGRect(x: 0, y: 0, width: 96, height: 96))
        view.show(image)
        view.layoutSubtreeIfNeeded()
        func scroll(
            _ delta: CGFloat, keys: NSEvent.ModifierFlags = .command,
            phase: NSEvent.Phase = [], horizontal: CGFloat = 0, precise: Bool = false
        ) -> Bool {
            let clip = view.contentView.bounds
            return view.zoomWheel(
                delta: CGPoint(x: horizontal, y: delta), precise: precise, modifiers: keys,
                momentum: phase, at: CGPoint(x: clip.midX, y: clip.midY))
        }
        let scale = view.magnification
        #expect(!scroll(1, keys: []) && !scroll(1, keys: [.option, .command]))
        #expect(!scroll(1, phase: .changed) && !scroll(1, horizontal: 2))
        #expect(!scroll(0) && !scroll(.nan) && !scroll(.infinity))
        #expect(!view.zoomWheel(delta: .zero, precise: false, modifiers: .command, momentum: [], at: .zero))
        #expect(view.magnification == scale)
        #expect(scroll(10, precise: true))
        #expect(view.magnification > scale && view.magnification < scale * 1.2)
        #expect(scroll(-10, precise: true))
        #expect(abs(view.magnification - scale) < 0.0001)
        #expect(scroll(1000) && abs(view.magnification - scale * 1.2) < 0.0001)
        view.rotate()
        #expect(scroll(-1) && view.magnification < scale)
        view.fit()
        #expect(view.magnification == scale)
    }
}
