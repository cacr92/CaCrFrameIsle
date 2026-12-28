import Foundation
import Testing

@testable import CaCrFrameIsle

extension FolderCatalogTests {
    @Test func simultaneousFirstOpensKeepBothWindowsAndOneBookmark() async throws {
        try await withFolders { left, _, defaults in
            let catalog = FolderCatalog(defaults: defaults)
            for _ in 0..<12 {
                let first = BrowserModel(folders: catalog)
                let second = BrowserModel(folders: catalog)
                first.open([left], directories: true)
                second.open([left], directories: true)
                let one = try #require(first.request)
                let two = try #require(second.request)
                let loading = Task { await first.load(one) }
                await second.load(two)
                await loading.value
                let entry = try #require(catalog.entries.first)
                #expect(catalog.entries.count == 1 && catalog.lastFolder == entry.id)
                #expect(first.visible.count == 1 && second.visible.count == 1)
                #expect(first.selected?.url == second.selected?.url)
                #expect(first.selected?.folderAccess !== second.selected?.folderAccess)
                #expect(first.openError == nil && second.openError == nil)
                #expect(FolderCatalog(defaults: defaults).lastFolder == entry.id)
                catalog.remove(entry)
            }
        }
    }

    @Test func overlappingNewFoldersPreserveTheOtherRegistrations() async throws {
        try await withFolders { left, right, defaults in
            let third = left.deletingLastPathComponent().appending(path: "第三", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: third, withIntermediateDirectories: true)
            try Data().write(to: third.appending(path: "第三.jpg"))
            let catalog = FolderCatalog(defaults: defaults)
            let first = BrowserModel(folders: catalog)
            let second = BrowserModel(folders: catalog)
            first.open([left, right], directories: true)
            second.open([right, third], directories: true)
            let earlier = try await FolderScan.read(
                try #require(first.request), known: [], bookmarks: catalog.bookmarks)
            let later = try await FolderScan.read(
                try #require(second.request), known: [], bookmarks: catalog.bookmarks)
            try #require(catalog.apply(earlier, basedOn: [], restoring: false))
            let shared = try #require(catalog.entries.last)
            try #require(catalog.apply(later, basedOn: [], restoring: false))
            try #require(catalog.entries.map(\.path) == [left.path, right.path, third.path])
            #expect(catalog.entries[1] == shared)
            #expect(catalog.lastFolder == nil)
            #expect(FolderCatalog(defaults: defaults).entries == catalog.entries)
        }
    }
}

extension FolderCatalogTests {
    @Test func alternatingRemovalsKeepTheActualSourcesAndSelection() async throws {
        try await withFolders { left, right, defaults in
            let third = left.deletingLastPathComponent().appending(path: "第三", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: third, withIntermediateDirectories: true)
            let selected = third.appending(path: "保留.jpg")
            try Data().write(to: selected)
            let catalog = FolderCatalog(defaults: defaults)
            let first = BrowserModel(folders: catalog)
            let other = BrowserModel(folders: catalog)
            first.open([left, right, third], directories: true)
            try await finish(first)
            other.browse()
            try await finish(other)
            let entries = catalog.entries
            try #require(entries.count == 3)
            first.select(selected)
            other.forget(entries[1])
            first.forget(entries[0])
            #expect(first.library?.combined == true && first.library?.folder == nil)
            #expect(first.selected?.url == selected && first.visible.count == 2)
            weak var held: MediaFile?
            held = first.visible.first?.folderAccess
            try Data().write(to: right.appending(path: "新增.jpg"))
            first.refresh()
            try await finish(first)
            #expect(first.library?.combined == true && first.visible.count == 3)
            #expect(first.selected?.url == selected && held != nil)
            #expect(FolderCatalog(defaults: defaults).entries.map(\.path) == [third.path])
            first.browse()
            try await finish(first)
            #expect(first.library?.folder == third && held == nil)
        }
    }

    @Test func mergedRefreshWorksAfterAnotherWindowClearsTheCatalog() async throws {
        try await withFolders { left, right, defaults in
            try FileManager.default.removeItem(at: right.appending(path: "同名.jpg"))
            let catalog = FolderCatalog(defaults: defaults)
            let first = BrowserModel(folders: catalog)
            let other = BrowserModel(folders: catalog)
            first.open([left, right], directories: true)
            try await finish(first)
            other.browse()
            try await finish(other)
            for entry in catalog.entries { other.forget(entry) }
            try #require(catalog.entries.isEmpty && first.library?.combined == true)
            let selected = first.selected?.url
            let newFile = right.appending(path: "新到.jpg")
            try Data().write(to: newFile)
            for _ in 0..<3 {
                first.refresh()
                try await finish(first)
                #expect(first.visible.last?.url == newFile && first.visible.count == 2)
                #expect(first.selected?.url == selected && first.openError == nil)
                #expect(catalog.entries.isEmpty && FolderCatalog(defaults: defaults).entries.isEmpty)
            }
        }
    }
}

extension FolderCatalogTests {
    @Test func emptySelectionKeepsFiltersWatcherAndRestoredFolder() async throws {
        try await withFolders { left, right, defaults in
            let browser = BrowserModel(folders: FolderCatalog(defaults: defaults))
            for folder in [left, right] {
                browser.open([folder], directories: true)
                try await finish(browser)
            }
            browser.kind = .photo
            browser.query = "同名"
            browser.automaticRefresh = true
            let selected = try #require(browser.selected?.url)
            let original = try #require(browser.library?.id)
            let active = try #require(browser.folders.lastFolder)
            let empty = try ["空一", "空二"].map { name in
                let url = left.appending(path: name, directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                return url
            }
            for urls in [[empty[0]], empty] {
                browser.open(urls, directories: true)
                try await finish(browser)
                #expect(browser.openError == "当前层级没有图片或视频")
                #expect(browser.library?.id == original && browser.selected?.url == selected)
                #expect(browser.kind == .photo && browser.query == "同名" && browser.automaticRefresh)
                #expect(browser.folders.lastFolder == active)
                browser.openError = nil
            }
            #expect(browser.folders.entries.compactMap(\.issue).count == 2)
            let restored = BrowserModel(folders: FolderCatalog(defaults: defaults))
            restored.restoreFolders()
            try await finish(restored)
            #expect(restored.library?.folder == right && restored.visible.count == 1)
            try Data().write(to: empty[1].appending(path: "新片.png"))
            browser.open(empty, directories: true)
            try await finish(browser)
            #expect(browser.library?.combined == true && browser.visible.count == 3)
            #expect(browser.openError == nil && browser.folders.lastFolder == nil)
        }
    }

    @Test func externalEmptyFoldersKeepTheIndividuallyOpenedFile() async throws {
        try await withFolders { left, right, defaults in
            let browser = BrowserModel(folders: FolderCatalog(defaults: defaults))
            browser.open([left], directories: true)
            try await finish(browser)
            let selected = right.appending(path: "同名.jpg")
            browser.open([selected])
            try await finish(browser)
            let original = try #require(browser.library?.id)
            for name in ["新空一", "新空二"] {
                let folder = right.appending(path: name, directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                browser.openExternal(folder)
            }
            try await finish(browser)
            #expect(browser.library?.id == original && browser.selected?.url == selected)
            #expect(browser.openError == "当前层级没有图片或视频")
            #expect(browser.folders.entries.count == 3)
            #expect(FolderCatalog(defaults: defaults).lastFolder == browser.folders.entries.first?.id)
        }
    }
}
