import Foundation
import Testing

@testable import CaCrFrameIsle

@MainActor
struct FolderCatalogTests {
    private func withFolders(_ run: @MainActor (URL, URL, UserDefaults) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let left = root.appending(path: "左/相册", directoryHint: .isDirectory)
        let right = root.appending(path: "右/相册", directoryHint: .isDirectory)
        for folder in [left, right] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appending(path: "同名.jpg"))
        }
        let suite = "com.cacr.frameisle.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try await run(left, right, defaults)
    }

    private func finish(_ browser: BrowserModel) async throws {
        let request = try #require(browser.request)
        await browser.load(request)
        #expect(browser.request == nil && !browser.isLoading)
    }

    @Test(arguments: ["单目录", "合并", "原有硬链接", "新硬链接", "跨目录", "筛选隐藏", "原路径替换"])
    func refreshFollowsOnlyUniqueRenamesWithinSelectedDirectory(_ mode: String) async throws {
        try await withFolders { left, right, _ in
            let files = FileManager.default
            let original = left.appending(path: "pic1.jpg")
            let sibling = left.appending(path: "pic2.jpg")
            let alias = left.appending(path: "隐藏的别名.jpg")
            let target = (mode == "跨目录" ? right : left)
                .appending(path: mode == "筛选隐藏" ? "另一张.jpg" : "pic9.jpg")
            try Data([1]).write(to: original)
            try Data([2]).write(to: sibling)
            if mode == "原有硬链接" { try files.linkItem(at: original, to: alias) }
            let browser = BrowserModel()
            browser.open(mode == "单目录" ? [left] : [left, right], directories: true)
            try await finish(browser)
            browser.query = "pic"
            browser.select(original)
            let item = try #require(browser.selected)
            try #require(item.previewID.identifier != nil)
            try files.moveItem(at: original, to: target)
            if mode == "原有硬链接" { try files.removeItem(at: alias) }
            if mode == "新硬链接" { try files.linkItem(at: target, to: alias) }
            if mode == "原路径替换" { try Data([3]).write(to: original) }
            browser.refresh()
            try await finish(browser)
            switch mode {
            case "单目录", "合并":
                #expect(browser.selected?.url == target)
                #expect(browser.selected?.previewID.identifier == item.previewID.identifier)
            case "原路径替换":
                #expect(browser.selected?.url == original)
            default:
                #expect(browser.selected?.url == sibling)
            }
            #expect(browser.selected?.previewID != item.previewID)
            #expect(browser.query == "pic")
        }
    }

    @Test func realReadOnlyBookmarksReopenSelectedDirectories() async throws {
        try await withFolders { left, right, defaults in
            let browser = BrowserModel(folders: FolderCatalog(defaults: defaults))
            browser.open([left, right, left], directories: true)
            try await finish(browser)
            #expect(browser.library?.combined == true)
            #expect(browser.visible.map(\.name) == ["同名.jpg", "同名.jpg"])
            #expect(browser.visible.first?.id != browser.visible.last?.id)
            try #require(browser.folders.entries.count == 2)
            #expect(browser.folders.entries.allSatisfy { $0.bookmark != nil && $0.issue == nil })
            let restored = BrowserModel(folders: FolderCatalog(defaults: defaults))
            restored.restoreFolders()
            try await finish(restored)
            #expect(restored.visible.count == 2)
            #expect(restored.visible.first?.folderAccess !== restored.visible.last?.folderAccess)
            restored.move(by: 1)
            let selected = restored.selected?.id
            restored.refresh()
            try await finish(restored)
            #expect(restored.selected?.id == selected)
            let entry = try #require(restored.folders.entries.last)
            restored.browse(entry)
            try await finish(restored)
            #expect(restored.selected?.id == selected)
            #expect(restored.folders.lastFolder == entry.id)
            let reopened = BrowserModel(folders: FolderCatalog(defaults: defaults))
            reopened.restoreFolders()
            try await finish(reopened)
            #expect(reopened.selected?.id == selected)
            #expect(reopened.visible.count == 1)
            #expect(reopened.folders.entries.count == 2)
            reopened.restoreFolders()
            #expect(reopened.request == nil)
        }
    }

    // 用受控书签覆盖系统难以稳定复现的失效、续期和离线分支。
    private var bookmarks: FolderBookmarks {
        FolderBookmarks(
            create: { Data($0.absoluteString.utf8) },
            resolve: { data in
                guard let value = String(data: data, encoding: .utf8), let url = URL(string: value) else {
                    throw CocoaError(.fileReadUnknown)
                }
                return (url, false)
            })
    }

    @Test func explicitOpenWinsAndOnlyFoldersAreRemembered() async throws {
        try await withFolders { left, right, defaults in
            let catalog = FolderCatalog(defaults: defaults, bookmarks: bookmarks)
            let browser = BrowserModel(folders: catalog)
            browser.open([left])
            try await finish(browser)
            browser.open([left])
            try await finish(browser)
            #expect(catalog.entries.count == 1)
            let next = BrowserModel(folders: catalog)
            next.restoreFolders()
            let stale = try #require(next.request)
            next.open([right.appending(path: "同名.jpg")])
            next.restoreFolders()
            await next.load(stale)
            try await finish(next)
            #expect(next.library?.folder == nil)
            #expect(catalog.entries.count == 1)
            #expect(browser.library?.folder == left)
            next.open([right])
            try await finish(next)
            #expect(catalog.entries.count == 2)
            #expect(next.library?.folder == right && browser.library?.folder == left)
            let saved = try #require(catalog.entries.first)
            next.browse(saved)
            browser.forget(saved)
            try await finish(next)
            #expect(next.library?.folder == right)
            #expect(catalog.entries.count == 1)
        }
    }

    @Test func incomingFoldersCoalesceAndExplicitRequestsStayIndependent() async throws {
        try await withFolders { left, right, defaults in
            let browser = BrowserModel(folders: FolderCatalog(defaults: defaults, bookmarks: bookmarks))
            browser.openExternal(left)
            let early = try #require(browser.request)
            browser.openExternal(right)
            await browser.load(early)
            try await finish(browser)
            #expect(browser.visible.count == 2 && browser.folders.entries.count == 2)
            let selected = try #require(browser.folders.entries.first)
            browser.browse(selected)
            try await finish(browser)
            browser.forget(selected)
            try await finish(browser)
            #expect(browser.library?.folder == right)
            browser.openExternal(left)
            browser.openExternal(right.appending(path: "同名.jpg", directoryHint: .notDirectory))
            try await finish(browser)
            #expect(browser.library?.folder == nil && browser.visible.count == 1)
            #expect(browser.folders.entries.count == 1)
        }
    }

    @Test func missingDirectoryFallsBackAndCanReturn() async throws {
        try await withFolders { left, right, defaults in
            let browser = BrowserModel(folders: FolderCatalog(defaults: defaults, bookmarks: bookmarks))
            for url in [left, right] {
                browser.open([url])
                try await finish(browser)
            }
            try FileManager.default.removeItem(at: right)
            let restored = BrowserModel(folders: FolderCatalog(defaults: defaults, bookmarks: bookmarks))
            restored.restoreFolders()
            try await finish(restored)
            #expect(restored.library?.folder == left)
            #expect(restored.folders.entries.last?.issue != nil)
            #expect(restored.folders.lastFolder == restored.folders.entries.last?.id)
            #expect(restored.openError == nil)
            restored.browse()
            try await finish(restored)
            #expect(restored.visible.count == 1 && restored.folders.entries.count == 2)
            try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)
            restored.open([right])
            try await finish(restored)
            #expect(restored.openError != nil && restored.visible.count == 1)
            try Data().write(to: right.appending(path: "new.mp4"))
            restored.browse()
            try await finish(restored)
            #expect(restored.openError == nil && restored.visible.count == 2)
            #expect(restored.folders.entries.last?.issue == nil)
        }
    }

    @Test func removalReleasesGrantsAndDoesNotDeleteFiles() async throws {
        try await withFolders { left, right, defaults in
            let catalog = FolderCatalog(defaults: defaults, bookmarks: bookmarks)
            let browser = BrowserModel(folders: catalog)
            browser.open([left, right])
            try await finish(browser)
            weak var access: MediaFile?
            access = browser.selected?.folderAccess
            try #require(access != nil)
            let first = try #require(catalog.entries.first)
            let second = try #require(catalog.entries.last)
            #expect(first.name == second.name && first.parent != second.parent)
            browser.refresh()
            browser.forget(first)
            #expect(browser.request == nil && access == nil)
            #expect(browser.library?.folder == right)
            #expect(browser.visible.count == 1)
            browser.forget(second)
            #expect(browser.library == nil && browser.visible.isEmpty)
            #expect(FolderCatalog(defaults: defaults).entries.isEmpty)
            #expect(try FileManager.default.contentsOfDirectory(atPath: left.path) == ["同名.jpg"])
            #expect(try FileManager.default.contentsOfDirectory(atPath: right.path) == ["同名.jpg"])
        }
    }

    @Test func staleBookmarkIsRenewedAfterMoveAndFailureDoesNotEraseIt() async throws {
        try await withFolders { left, right, defaults in
            let first = BrowserModel(folders: FolderCatalog(defaults: defaults, bookmarks: bookmarks))
            first.open([left])
            try await finish(first)
            let original = try #require(first.folders.entries.first)
            var moved = bookmarks
            moved.resolve = { _ in (right, true) }
            let restored = BrowserModel(folders: FolderCatalog(defaults: defaults, bookmarks: moved))
            restored.restoreFolders()
            try await finish(restored)
            let entry = try #require(restored.folders.entries.first)
            #expect(entry.path == right.path && entry.id == original.id)
            #expect(entry.bookmark != original.bookmark)
            moved.resolve = { _ in throw CocoaError(.fileReadNoPermission) }
            let offline = BrowserModel(folders: FolderCatalog(defaults: defaults, bookmarks: moved))
            offline.restoreFolders()
            try await finish(offline)
            #expect(offline.library == nil && offline.openError == nil)
            #expect(offline.folders.entries.first?.issue != nil)
            #expect(FolderCatalog(defaults: defaults).entries.first?.bookmark == entry.bookmark)
            moved.create = { _ in throw CocoaError(.fileWriteUnknown) }
            let failed = BrowserModel(folders: FolderCatalog(defaults: defaults, bookmarks: moved))
            failed.open([right])
            try await finish(failed)
            #expect(failed.library?.folder == right)
            #expect(failed.folders.entries.first?.issue != nil)
            #expect(failed.folders.entries.first?.bookmark == entry.bookmark)
        }
    }
}
