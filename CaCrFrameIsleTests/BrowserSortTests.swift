import Foundation
import Testing

@testable import CaCrFrameIsle

struct BrowserSortTests {
    @MainActor @Test func sortOrdersReorderVisibleAndPreserveSelection() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        struct Spec {
            let name: String
            let size: Int
            let offset: TimeInterval
        }
        let spec = [
            Spec(name: "b.png", size: 300, offset: 0),
            Spec(name: "a.png", size: 100, offset: 10),
            Spec(name: "c.png", size: 200, offset: -10),
        ]
        for item in spec {
            let url = root.appending(path: item.name)
            try Data(repeating: 0x41, count: item.size).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: base.addingTimeInterval(item.offset)], ofItemAtPath: url.path)
        }
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([root]))
        try #require(browser.visible.count == 3)
        #expect(browser.visible.map(\.name) == ["a.png", "b.png", "c.png"])
        browser.select(browser.visible[1].url)
        #expect(browser.selected?.name == "b.png")

        browser.sortOrder = .modifiedNewest
        #expect(browser.visible.map(\.name) == ["a.png", "b.png", "c.png"])
        #expect(browser.selected?.name == "b.png")
        browser.sortOrder = .modifiedOldest
        #expect(browser.visible.map(\.name) == ["c.png", "b.png", "a.png"])
        #expect(browser.selected?.name == "b.png")
        browser.sortOrder = .sizeLargest
        #expect(browser.visible.map(\.name) == ["b.png", "c.png", "a.png"])
        #expect(browser.selected?.name == "b.png")
        browser.sortOrder = .sizeSmallest
        #expect(browser.visible.map(\.name) == ["a.png", "c.png", "b.png"])
        #expect(browser.selected?.name == "b.png")
        browser.sortOrder = .name
        #expect(browser.visible.map(\.name) == ["a.png", "b.png", "c.png"])
        #expect(browser.selected?.name == "b.png")
    }

    @Test func sortOrderValuesAreStable() {
        #expect(
            MediaSortOrder.allCases.map(\.rawValue) == ["名称", "最近修改", "最早修改", "最大文件", "最小文件"])
    }
}
