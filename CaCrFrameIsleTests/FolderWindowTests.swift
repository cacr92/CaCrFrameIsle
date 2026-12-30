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
                for browser in [first, second] {
                    #expect(browser.library?.sources.first?.entry.id == entry.id)
                    let child = left.appending(path: "新子目录", directoryHint: .isDirectory)
                    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
                    try Data().write(to: child.appending(path: "新增.jpg"))
                    browser.refresh()
                    try await finish(browser)
                    #expect(catalog.trees[left.path]?.nodes.count == 2)
                    try FileManager.default.removeItem(at: child)
                    browser.refresh()
                    try await finish(browser)
                    #expect(catalog.trees[left.path]?.nodes.count == 1)
                }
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
            try #require(catalog.apply(earlier, basedOn: [], rememberSelection: true) != nil)
            let shared = try #require(catalog.entries.last)
            let merged = try #require(catalog.apply(later, basedOn: [], rememberSelection: true))
            #expect(merged.sources.first?.entry.id == shared.id)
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
                #expect(browser.openError == "没有找到图片或视频")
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
            #expect(browser.openError == "没有找到图片或视频")
            #expect(browser.folders.entries.count == 3)
            #expect(FolderCatalog(defaults: defaults).lastFolder == browser.folders.entries.first?.id)
        }
    }
}

extension FolderCatalogTests {
    @Test func repickingARenamedFolderPreservesItsBookmarkIdentity() async throws {
        for scenario in ["单选", "合并", "旧版记录"] {
            try await withFolders { left, right, defaults in
                let initial = BrowserModel(folders: FolderCatalog(defaults: defaults))
                initial.open([left], directories: true)
                try await finish(initial)
                var original = try #require(initial.folders.entries.first)
                if scenario == "旧版记录" {
                    original.directoryID = nil
                    let value = try #require(original.record)
                    defaults.set(
                        ["folders": [value], "active": original.id.uuidString], forKey: "savedFolders.v1")
                }
                let renamed = left.deletingLastPathComponent().appending(path: "新名称", directoryHint: .isDirectory)
                try FileManager.default.moveItem(at: left, to: renamed)
                let catalog = FolderCatalog(defaults: defaults)
                let browser = BrowserModel(folders: catalog)
                let resolved = try catalog.bookmarks.resolve(try #require(original.bookmark))
                try #require(resolved.url.standardizedFileURL.path == renamed.path)
                browser.open(scenario == "合并" ? [right, renamed] : [renamed], directories: true)
                try await finish(browser)
                let expected = scenario == "合并" ? [renamed.path, right.path] : [renamed.path]
                #expect(catalog.entries.map(\.path) == expected && catalog.entries.first?.id == original.id)
                #expect(browser.visible.count == expected.count && browser.openError == nil)
                let reload = FolderCatalog(defaults: defaults)
                #expect(reload.entries == catalog.entries)
                #expect(reload.lastFolder == (scenario == "合并" ? nil : original.id))
                let restored = BrowserModel(folders: reload)
                restored.restoreFolders()
                try await finish(restored)
                #expect(restored.visible.count == expected.count && reload.entries.map(\.path) == expected)
            }
        }
    }

    @Test func matchingIdentityAloneCannotReplaceAnUnresolvableBookmark() async throws {
        try await withFolders { left, _, defaults in
            let initial = BrowserModel(folders: FolderCatalog(defaults: defaults))
            initial.open([left], directories: true)
            try await finish(initial)
            let original = try #require(initial.folders.entries.first)
            let renamed = left.deletingLastPathComponent().appending(path: "新名称", directoryHint: .isDirectory)
            try FileManager.default.moveItem(at: left, to: renamed)
            var bookmarks = FolderBookmarks()
            bookmarks.resolve = { _ in throw CocoaError(.fileReadNoPermission) }
            let catalog = FolderCatalog(defaults: defaults, bookmarks: bookmarks)
            let browser = BrowserModel(folders: catalog)
            browser.open([renamed], directories: true)
            try await finish(browser)
            #expect(catalog.entries.count == 2 && catalog.entries.first == original)
            #expect(browser.library?.folder == renamed && catalog.lastFolder != original.id)
            #expect(FolderCatalog(defaults: defaults).entries == catalog.entries)
        }
    }
}

extension FolderCatalogTests {
    @Test func refreshingCombinedWindowKeepsOtherWindowsLastSelection() async throws {
        try await withFolders { left, right, defaults in
            let catalog = FolderCatalog(defaults: defaults)
            let all = BrowserModel(folders: catalog)
            let single = BrowserModel(folders: catalog)
            all.open([left, right], directories: true)
            try await finish(all)
            let entry = try #require(catalog.entries.last)
            single.browse(entry)
            try await finish(single)
            try #require(single.library?.folder == right && catalog.lastFolder == entry.id)
            try Data().write(to: left.appending(path: "新增.jpg"))
            all.refresh()
            try await finish(all)
            #expect(all.visible.count == 3 && catalog.lastFolder == entry.id)
            let restored = BrowserModel(folders: FolderCatalog(defaults: defaults))
            restored.restoreFolders()
            try await finish(restored)
            #expect(restored.library?.folder == right && restored.visible.count == 1)
            single.browse()
            try await finish(single)
            #expect(single.library?.combined == true && FolderCatalog(defaults: defaults).lastFolder == nil)
        }
    }

    @Test func refreshClearsRecoveredFolderStatusWithoutChangingTheActiveBookmark() async throws {
        for automatic in [false, true] {
            try await withFolders { left, right, defaults in
                let catalog = FolderCatalog(defaults: defaults)
                let browser = BrowserModel(folders: catalog)
                browser.open([left], directories: true)
                try await finish(browser)
                browser.automaticRefresh = automatic
                try FileManager.default.removeItem(at: left.appending(path: "同名.jpg"))
                browser.browse()
                try await finish(browser)
                let empty = try #require(catalog.entries.first)
                try #require(empty.status == .empty && browser.library?.folder == left)
                browser.openError = nil
                let other = BrowserModel(folders: catalog)
                other.open([right], directories: true)
                try await finish(other)
                let active = try #require(catalog.lastFolder)
                let newFile = left.appending(path: "恢复.jpg")
                try Data().write(to: newFile)
                browser.refresh(automatic: automatic)
                try await finish(browser)
                #expect(browser.selected?.url == newFile && browser.openError == nil)
                #expect(catalog.entries.first?.status == nil && catalog.entries.first?.bookmark == empty.bookmark)
                #expect(catalog.lastFolder == active && FolderCatalog(defaults: defaults).lastFolder == active)
                other.forget(empty)
                browser.refresh(automatic: automatic)
                try await finish(browser)
                #expect(catalog.entries.map(\.path) == [right.path] && browser.selected?.url == newFile)
            }
        }
    }

    @Test func refreshDistinguishesReadFailureFromAnUnsavedGrant() async throws {
        try await withFolders { left, _, defaults in
            var bookmarks = FolderBookmarks()
            bookmarks.resolve = { _ in throw CocoaError(.fileReadNoPermission) }
            let catalog = FolderCatalog(defaults: defaults, bookmarks: bookmarks)
            let browser = BrowserModel(folders: catalog)
            browser.open([left], directories: true)
            try await finish(browser)
            browser.browse()
            try await finish(browser)
            try #require(catalog.entries.first?.status == .unavailable)
            browser.refresh()
            try await finish(browser)
            #expect(catalog.entries.first?.status == nil && browser.openError == nil)
            bookmarks.create = { _ in throw CocoaError(.fileWriteUnknown) }
            let unsaved = BrowserModel(folders: FolderCatalog(bookmarks: bookmarks))
            unsaved.open([left], directories: true)
            try await finish(unsaved)
            try #require(unsaved.folders.entries.first?.status == .notSaved)
            unsaved.refresh()
            try await finish(unsaved)
            #expect(unsaved.folders.entries.first?.status == .notSaved && unsaved.visible.count == 1)
        }
    }
}

extension FolderCatalogTests {
    @Test func largeCatalogPreservesOrderAndRejectsStaleUpdates() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let urls = try (0..<1024).map { number in
            let folder = root.appending(path: "\(number)", directoryHint: .isDirectory)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }
        try Data().write(to: urls[0].appending(path: "照片.jpg"))
        for count in [128, 256, 512, 1024] {
            let catalog = FolderCatalog()
            let request = BrowserModel.OpenRequest(urls: Array(urls.prefix(count)), directories: true)
            let scan = try await FolderScan.read(request, known: [], bookmarks: catalog.bookmarks)
            try #require(scan.library.items.count == 1 && scan.updates.count == count)
            try #require(catalog.apply(scan, basedOn: [], rememberSelection: true) != nil)
            let known = catalog.entries
            try #require(known.map(\.path) == request.urls.map(\.path))
            // 只测主执行器提交，不含目录 I/O。不同机器、消毒器之间不设固定耗时门槛。
            var samples = [Duration]()
            for _ in 0..<5 {
                let start = ContinuousClock.now
                let applied = catalog.apply(scan, basedOn: known, rememberSelection: true)
                samples.append(start.duration(to: .now))
                #expect(applied != nil && catalog.entries == known)
            }
            print("FolderCatalog.apply count=\(count) median=\(samples.sorted()[2])")
            try recordMetrics("folders\(count)", ["median": samples.sorted()[2] / .seconds(1)])
            catalog.remove(known[count / 2])
            #expect(catalog.apply(scan, basedOn: known, rememberSelection: true) == nil)
            #expect(catalog.entries.count == count - 1)
        }
    }

    @Test func folderOrderPersistsWithoutReplacingBookmarksOrWindowSelection() async throws {
        try await withFolders { left, right, defaults in
            let catalog = FolderCatalog(defaults: defaults)
            let browser = BrowserModel(folders: catalog)
            let other = BrowserModel(folders: catalog)
            other.open([left], directories: true)
            try await finish(other)
            browser.open([right], directories: true)
            try await finish(browser)
            let first = try #require(catalog.entries.first)
            let last = try #require(catalog.entries.last)
            #expect(!catalog.move(first.id, by: -1) && !catalog.move(last.id, by: 1))
            try #require(catalog.move(last.id, by: -1))
            #expect(other.folders.entries == [last, first] && browser.library?.folder == right)
            #expect(other.selected?.url == left.appending(path: "同名.jpg"))
            #expect(browser.selected?.url == right.appending(path: "同名.jpg"))
            let restored = FolderCatalog(defaults: defaults)
            #expect(restored.entries == [last, first] && restored.lastFolder == last.id)
            let reopened = BrowserModel(folders: restored)
            reopened.restoreFolders()
            try await finish(reopened)
            #expect(reopened.library?.folder == right)
            try #require(catalog.move(last.id, by: 1))
            #expect(FolderCatalog(defaults: defaults).entries == [first, last])
        }
    }
}
