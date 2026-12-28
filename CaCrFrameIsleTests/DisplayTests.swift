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
