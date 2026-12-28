import Foundation
import Testing
@testable import CaCrFrameIsle

private struct TestFolder {
    let url = FileManager.default.temporaryDirectory.appending(
        path: UUID().uuidString, directoryHint: .isDirectory)

    init(names: [String]) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for name in names { try Data().write(to: url.appending(path: name)) }
    }

    func remove() throws {
        try FileManager.default.removeItem(at: url)
    }
}

struct BrowserTests {
    @Test func folderIsShallowNaturallySortedAndSkipsLinks() async throws {
        let folder = try TestFolder(names: ["item10.MP4", "item2.jpg", ".secret.png", "notes.txt", "item1.PNG"])
        defer { try? folder.remove() }
        try FileManager.default.createDirectory(
            at: folder.url.appending(path: "album.jpg"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(
            at: folder.url.appending(path: "link.jpg"), withDestinationURL: folder.url.appending(path: "item2.jpg")
        )
        let result = try await MediaLibrary.read([folder.url])
        #expect(result.items.map(\.name) == ["item1.PNG", "item2.jpg", "item10.MP4"])
        #expect(result.items.map(\.kind) == [.photo, .photo, .movie])
        #expect(result.items.allSatisfy { $0.folderAccess?.url == folder.url })
    }

    @Test func directoryEnumerationStopsAtCancellationOrError() async throws {
        let folder = try TestFolder(names: ["a.jpg", "b.jpg", "c.mov"])
        defer { try? folder.remove() }
        let scan = Task {
            var visited = 0
            do {
                try MediaLibrary.enumerate(folder.url) { _ in
                    visited += 1
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                Issue.record("取消后仍然完成了目录枚举")
            } catch is CancellationError {
                #expect(visited == 1)
            }
        }
        try await scan.value
        #expect(throws: Error.self) {
            try MediaLibrary.enumerate(folder.url.appending(path: "missing")) { _ in
                Issue.record("不应返回不存在的目录中的项")
            }
        }
    }

    @MainActor @Test func sidebarSelectionHandlesNeighborsAndDistantItemsAfterFiltering() async {
        let directory = FileManager.default.temporaryDirectory
        let items = (0..<10_000).map {
            MediaItem(url: directory.appending(path: "IMG_\($0).jpg"), kind: .photo, folderAccess: nil)
        }
        let browser = BrowserModel()
        browser.display(MediaLibrary(id: UUID(), items: items, folder: directory))
        for target in [0, 1, 0, 9999, 9999, 9998, 9999, 400, 9990] {
            browser.select(items[target].url)
            #expect(browser.index == target && browser.selected?.id == items[target].url)
        }
        for target in [0, 9999, 25, 9990, 9990] {
            browser.select(items[target].url, at: target)
            #expect(browser.index == target)
        }
        browser.query = "IMG_999"
        await browser.filterTask?.value
        #expect(browser.index == 1 && browser.visible.count == 11)
        browser.select(items[9999].url, at: 9999)
        #expect(browser.index == 10)
        browser.select(items[9991].url, at: 0)
        #expect(browser.index == 2)
        browser.select(items[999].url)
        #expect(browser.index == 0)
        browser.select(items[9990].url)
        browser.select(nil)
        browser.select(items[9989].url, at: 0)
        browser.select(directory.appending(path: "other/IMG_999.jpg"), at: -1)
        #expect(browser.index == 1 && browser.selected?.url == items[9990].url)
    }

    @MainActor @Test func largeFiltersDiscardSupersededSnapshots() async throws {
        let folder = FileManager.default.temporaryDirectory
        let items = (1...10_000).map {
            MediaItem(url: folder.appending(path: "旅行照片-IMG_\($0).jpg"), kind: .photo, folderAccess: nil)
        }
        let browser = BrowserModel()
        let library = MediaLibrary(id: UUID(), items: items, folder: folder)
        browser.display(library)
        browser.query = "IMG"
        let first = try #require(browser.filterTask)
        browser.query = " IMG "
        #expect(browser.filterTask == first)
        browser.query = "照片-IMG_9"
        #expect(first.isCancelled)
        browser.select(items[9998].id)
        await browser.filterTask?.value
        #expect(browser.visible.count == 1111)
        #expect(browser.selected?.id == items[9998].id)

        browser.query = "9999"
        let stale = try #require(browser.filterTask)
        browser.display(MediaLibrary(id: library.id, items: Array(items.prefix(9000)), folder: folder))
        await browser.filterTask?.value
        await stale.value
        #expect(stale.isCancelled && browser.visible.isEmpty)
        #expect(browser.selected == nil)
        browser.clearFilters()
        #expect(browser.filterTask == nil && browser.visible.count == 9000)
        browser.query = "9999"
        let abandoned = try #require(browser.filterTask)
        browser.clearFilters()
        await abandoned.value
        #expect(browser.selected?.id == items.first?.id && browser.visible.count == 9000)
        browser.kind = .movie
        let replaced = try #require(browser.filterTask)
        browser.display(MediaLibrary(id: UUID(), items: [items[0]], folder: nil))
        await replaced.value
        #expect(replaced.isCancelled && browser.visible.count == 1)
        #expect(browser.kind == nil && browser.selected?.id == items.first?.id)
    }

    @Test func largeFolderSortCanStopDuringComparison() throws {
        let folder = FileManager.default.temporaryDirectory
        var items = (1...10_000).reversed().map {
            MediaItem(url: folder.appending(path: "图\($0).jpg"), kind: .photo, folderAccess: nil)
        }
        var checks = 0
        #expect(throws: CancellationError.self) {
            try MediaLibrary.sort(&items) {
                checks += 1
                if checks == 20 { throw CancellationError() }
            }
        }
        #expect(checks == 20)
        try MediaLibrary.sort(&items)
        #expect(items.count == 10_000)
        #expect(items.first?.name == "图1.jpg")
        #expect(items.last?.name == "图10000.jpg")
    }

    @Test func fileSelectionPreservesOrderAndRemovesDuplicates() async throws {
        let folder = try TestFolder(names: ["a.jpg", "b.mov", "c.txt"])
        defer { try? folder.remove() }
        let urls = ["b.mov", "c.txt", "b.mov", "a.jpg"].map { folder.url.appending(path: $0) }
        let result = try await MediaLibrary.read(urls)
        #expect(result.items.map(\.name) == ["b.mov", "a.jpg"])
        #expect(result.folder == nil)
    }

    @Test func invalidURLsAreRejected() async throws {
        let remote = try #require(URL(string: "https://example.invalid/example.png"))
        await #expect(throws: CocoaError.self) { _ = try await MediaLibrary.read([remote]) }
        await #expect(throws: CocoaError.self) { _ = try await MediaLibrary.read([]) }
    }

    @MainActor @Test func filtersAndNavigationPreserveSelection() async throws {
        let folder = try TestFolder(names: ["a.png", "b.MOV", "c.JPG"])
        defer { try? folder.remove() }
        let browser = BrowserModel()
        browser.open([folder.url])
        let request = try #require(browser.request)
        await browser.load(request)
        #expect(!browser.canMove(by: -1))
        browser.move(by: -1)
        #expect(browser.selected?.name == "a.png")
        browser.move(by: 1)
        browser.kind = .movie
        #expect(browser.selected?.name == "b.MOV")
        #expect(!browser.canMove(by: 1))
        browser.kind = nil
        #expect(browser.index == 1)
        browser.query = " jpg "
        #expect(browser.selected?.name == "c.JPG")
        browser.move(by: 1)
        #expect(browser.index == 0)
        browser.query = "absent"
        #expect(browser.selected == nil)
        #expect(!browser.canMove(by: -1))
        browser.query = ""
        browser.select(folder.url.appending(path: "b.MOV"))
        #expect(browser.index == 1)
    }

    @MainActor @Test func clearingBothFiltersRestoresSelectionOnlyOnce() async throws {
        let folder = try TestFolder(names: ["a.jpg", "b.mov", "c.jpg"])
        defer { try? folder.remove() }
        let browser = BrowserModel()
        browser.open([folder.url])
        let pending = try #require(browser.request)
        await browser.load(pending)
        browser.kind = .movie
        browser.query = "missing"
        #expect(browser.selected == nil)
        browser.clearFilters()
        #expect(browser.query.isEmpty)
        #expect(browser.kind == nil)
        #expect(browser.selected?.name == "a.jpg")
        browser.query = "c.jpg"
        browser.kind = .photo
        browser.clearFilters()
        #expect(browser.selected?.name == "c.jpg")
        #expect(browser.index == 2)
        browser.clearFilters()
        #expect(browser.visible.count == 3)
        #expect(browser.index == 2)
    }

}

extension BrowserTests {
    @MainActor @Test func refreshPreservesSelectionAndFindsSurvivingNeighbors() async throws {
        let folder = try TestFolder(names: ["p1.jpg", "p2.jpg", "p3.jpg", "p4.mov", "other.heic"])
        defer { try? folder.remove() }
        let browser = BrowserModel()
        func finish() async throws {
            let pending = try #require(browser.request)
            await browser.load(pending)
        }
        browser.open([folder.url])
        try await finish()
        browser.kind = .photo
        browser.query = "p"
        browser.select(folder.url.appending(path: "p2.jpg"))
        let original = try #require(browser.selected)
        let libraryID = browser.library?.id
        try Data().write(to: folder.url.appending(path: "p0.jpg"))
        browser.refresh()
        try await finish()
        #expect(browser.library?.id == libraryID)
        #expect(browser.selected?.folderAccess === original.folderAccess)
        #expect(browser.selected?.previewID == original.previewID)
        #expect(browser.index == 2)
        #expect(browser.visible.count == 4)
        try Data([1, 2]).write(to: original.url, options: .atomic)
        browser.refresh()
        try await finish()
        #expect(browser.selected?.url == original.url)
        #expect(browser.selected?.previewID != original.previewID)
        try FileManager.default.removeItem(at: original.url)
        browser.refresh()
        try await finish()
        #expect(browser.selected?.name == "p3.jpg")
        try FileManager.default.removeItem(at: folder.url.appending(path: "p3.jpg"))
        browser.refresh()
        try await finish()
        #expect(browser.selected?.name == "p1.jpg")
        #expect(browser.kind == .photo)
        #expect(browser.query == "p")
        browser.refresh()
        browser.query = "missing"
        try await finish()
        #expect(browser.visible.isEmpty)
        #expect(browser.selected == nil)
        #expect(browser.openError == nil)
    }

    @MainActor @Test func refreshCannotReplaceANewerOpenOrClearAWorkingList() async throws {
        let folder = try TestFolder(names: ["one.png"])
        defer { try? folder.remove() }
        let file = folder.url.appending(path: "one.png")
        let browser = BrowserModel()
        browser.open([folder.url])
        let initial = try #require(browser.request)
        await browser.load(initial)
        try FileManager.default.removeItem(at: file)
        browser.refresh()
        let empty = try #require(browser.request)
        browser.refresh()
        #expect(browser.request?.id == empty.id)
        await browser.load(empty)
        #expect(browser.openError != nil)
        #expect(browser.selected?.url == file)
        try Data().write(to: file)
        browser.refresh()
        let stale = try #require(browser.request)
        browser.open([file])
        let newest = try #require(browser.request)
        await browser.load(newest)
        await browser.load(stale)
        #expect(browser.library?.folder == nil)
        #expect(browser.openError == nil)
        browser.refresh()
        #expect(browser.request == nil)
    }

    @MainActor @Test func windowsKeepIndependentSelectionsForSameNamedFiles() async throws {
        let first = try TestFolder(names: ["same.png"])
        defer { try? first.remove() }
        let second = try TestFolder(names: ["same.png"])
        defer { try? second.remove() }
        let urls = [first, second].map { $0.url.appending(path: "same.png") }
        let left = BrowserModel()
        let right = BrowserModel()
        for browser in [left, right] {
            browser.open(urls)
            let request = try #require(browser.request)
            await browser.load(request)
        }

        left.select(urls[1])
        left.query = "same"
        right.kind = .movie
        #expect(right.selected == nil)
        #expect(left.selected?.url == urls[1])
        #expect(left.visible.count == 2)
        right.kind = nil
        #expect(right.selected?.url == urls[0])
        #expect(right.query.isEmpty)
        #expect(left.kind == nil)
    }

    @MainActor @Test func folderAccessLivesAsLongAsTheLastItem() async throws {
        let folder = try TestFolder(names: ["one.png", "two.png"])
        defer { try? folder.remove() }
        let browser = BrowserModel()
        browser.open([folder.url])
        let request = try #require(browser.request)
        await browser.load(request)
        var retainedItem = browser.selected
        weak var access: MediaFile?
        access = retainedItem?.folderAccess
        try #require(access != nil)
        #expect(browser.visible.last?.folderAccess === access)

        browser.open([folder.url.appending(path: "two.png")])
        let replacement = try #require(browser.request)
        await browser.load(replacement)
        #expect(browser.selected?.folderAccess == nil)
        #expect(access != nil)
        retainedItem = nil
        #expect(access == nil)
    }

    @MainActor @Test func cancellingBeforeLoadClearsOnlyThePendingRequest() async throws {
        let folder = try TestFolder(names: ["one.png", "two.png"])
        defer { try? folder.remove() }
        let browser = BrowserModel()
        browser.open([folder.url])
        let initial = try #require(browser.request)
        await browser.load(initial)
        browser.query = "two"
        browser.open([folder.url.appending(path: "one.png")])
        let pending = try #require(browser.request)
        let load = Task { @MainActor in await browser.load(pending) }
        load.cancel()
        await load.value
        #expect(browser.request == nil)
        #expect(!browser.isLoading)
        #expect(browser.openError == nil)
        #expect(browser.selected?.name == "two.png")
        #expect(browser.query == "two")
    }

    @MainActor @Test func cancelledTaskCannotClearANewerQueuedRequest() async throws {
        let folder = try TestFolder(names: ["one.png", "two.png"])
        defer { try? folder.remove() }
        let browser = BrowserModel()
        browser.open([folder.url.appending(path: "one.png")])
        let first = try #require(browser.request)
        let load = Task { @MainActor in await browser.load(first) }
        load.cancel()
        browser.open([folder.url.appending(path: "two.png")])
        let second = try #require(browser.request)

        await load.value
        try #require(browser.request?.id == second.id)
        await browser.load(second)
        #expect(browser.selected?.name == "two.png")
        #expect(browser.request == nil)
        #expect(!browser.isLoading)
    }

    @MainActor @Test func oldRequestsAndEmptyFoldersCannotReplaceCurrentFiles() async throws {
        let valid = try TestFolder(names: ["one.png"])
        let empty = try TestFolder(names: [])
        defer { try? valid.remove(); try? empty.remove() }
        let browser = BrowserModel()
        browser.open([empty.url])
        let stale = try #require(browser.request)
        browser.open([valid.url])
        let latest = try #require(browser.request)
        await browser.load(latest)
        await browser.load(stale)
        #expect(browser.selected?.name == "one.png")
        #expect(browser.openError == nil)
        #expect(!browser.isLoading)
        browser.open([empty.url])
        let current = try #require(browser.request)
        await browser.load(current)
        #expect(browser.openError != nil)
        #expect(browser.selected?.name == "one.png")
    }
}
