import Foundation
import SwiftUI
import Testing

@testable import CaCrFrameIsle

struct BrowserSortTests {
    @MainActor @Test func firstNameSortCombinesFoldersAndSurvivesRefresh() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try ViewerFixtures.file("01-photo.png")
        let paths = ["景10.png", "A/景2.png", "B/景2.png"]
        let files = paths.map { root.appending(path: $0) }
        for url in files {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: url)
        }
        let snapshot = try await MediaLibrary.read([root])
        let browser = BrowserModel()
        let other = BrowserModel()
        browser.display(snapshot, selecting: files[2])
        other.display(snapshot)
        try #require(browser.visible.map(\.url) == files && browser.selected?.url == files[2])
        #expect(browser.sortOrder == nil)
        browser.sortOrder = .name
        #expect(browser.visible.map(\.url) == [files[1], files[2], files[0]])
        #expect(browser.selected?.url == files[2] && browser.index == 1)
        #expect(other.visible.map(\.url) == files)
        browser.query = "景2"
        #expect(browser.visible.map(\.url) == [files[1], files[2]])
        browser.clearFilters()
        #expect(browser.visible.map(\.url) == [files[1], files[2], files[0]])
        let first = root.appending(path: "B/景1.png")
        try FileManager.default.copyItem(at: source, to: first)
        browser.display(try await MediaLibrary.read([root], refreshing: snapshot))
        #expect(browser.visible.map(\.url) == [first, files[1], files[2], files[0]])
        #expect(browser.selected?.url == files[2])
        browser.sortOrder = nil
        #expect(browser.visible.map(\.url) == [files[0], files[1], first, files[2]])
        #expect(browser.selected?.url == files[2] && browser.index == 3)
    }

    @MainActor @Test func choosingNameBeforeOpeningAndClearingWithNoMatches() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let urls = ["10.png", "1.png"].map { root.appending(path: $0) }
        let items = urls.map { MediaItem(url: $0, kind: .photo, folderAccess: nil) }
        let browser = BrowserModel()
        browser.sortOrder = .name
        browser.display(MediaLibrary(id: UUID(), items: items, folder: nil))
        #expect(browser.visible.map(\.url) == Array(urls.reversed()))
        browser.query = "没有匹配"
        browser.sortOrder = nil
        #expect(browser.visible.isEmpty && browser.selected == nil)
        browser.clearFilters()
        #expect(browser.visible.map(\.url) == urls && browser.selected?.url == urls[0])
    }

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

extension ViewerTests {
    @Test func firstNameSortUpdatesFilmstripWithoutChangingSelection() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sample = try ViewerFixtures.file("01-photo.png")
        let files = ["海岸10.png", "海岸2.png", "海岸1.png"].map { root.appending(path: $0) }
        for url in files { try FileManager.default.copyItem(at: sample, to: url) }
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read(files))
        try #require(browser.visible.map(\.url) == files)
        let strip = MediaStrip(browser: browser, thumbnails: browser.thumbnails)
        try await withHostedWindow(
            strip, size: NSSize(width: 700, height: 160), appearance: .aqua
        ) { _, host in
            _ = try await rendered(NSSearchField.self, in: host)
            browser.sortOrder = .name
            try await Task.sleep(for: .milliseconds(450))
            try recordLayout(host, name: "FirstNameSort.png")
            #expect(browser.visible.map(\.url) == Array(files.reversed()))
            #expect(browser.index == 2 && browser.selected?.url == files[0])
        }
    }
}
