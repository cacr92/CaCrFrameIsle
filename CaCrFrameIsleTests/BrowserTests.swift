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
