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
