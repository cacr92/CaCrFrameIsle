import Foundation
import Testing

@testable import CaCrFrameIsle

extension FolderCatalogTests {
    @Test func fullRefreshCommitsNewTreesAndRejectsAnOlderSnapshot() async throws {
        try await withFolders { left, right, _ in
            let catalog = FolderCatalog()
            let request = BrowserModel.OpenRequest(urls: [left, right], directories: true)
            let scan = try await FolderScan.read(request, known: [], bookmarks: catalog.bookmarks)
            try #require(catalog.apply(scan, basedOn: [], rememberSelection: false) != nil)
            let known = catalog.entries
            let child = left.appending(path: "新增", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
            try Data().write(to: child.appending(path: "新片.mp4"))
            let saved = BrowserModel.OpenRequest(urls: [], saved: known)
            var fresh = try await FolderScan.read(saved, known: known, bookmarks: catalog.bookmarks)
            try #require(fresh.updates.count == 2)
            fresh.updates[1].status = .incomplete
            try #require(catalog.apply(fresh, basedOn: known, rememberSelection: true) != nil)
            #expect(catalog.trees[left.path]?.nodes.count == 2)
            #expect(catalog.entries[1].status == .incomplete)
            #expect(catalog.apply(scan, basedOn: known, rememberSelection: true) == nil)
            #expect(catalog.entries[1].status == .incomplete && catalog.trees[left.path]?.nodes.count == 2)
        }
    }

    @Test func nestedMediaUsesOneGrantAndPrunesEmptyAndUnsafeBranches() async throws {
        try await withFolders { root, other, defaults in
            let files = FileManager.default
            try files.removeItem(at: root.appending(path: "同名.jpg"))
            for name in ["组10", "组2/相册", "组2/空目录", ".隐藏/内部", "程序.app/Contents"] {
                try files.createDirectory(at: root.appending(path: name), withIntermediateDirectories: true)
            }
            for file in [
                "组10/图1.jpg", "组2/相册/图10.jpg", "组2/相册/图2.mp4", "组2/空目录/说明.txt",
                ".隐藏/内部/私有.jpg", "组2/.隐藏.png", "程序.app/Contents/图标.png",
            ] {
                try Data([1]).write(to: root.appending(path: file))
            }
            try files.createSymbolicLink(at: root.appending(path: "外部"), withDestinationURL: other)
            try files.createSymbolicLink(at: root.appending(path: "组2/循环"), withDestinationURL: root)
            let browser = BrowserModel(folders: FolderCatalog(defaults: defaults))
            browser.open([root], directories: true)
            try await finish(browser)
            #expect(browser.openError == nil && browser.folders.entries.count == 1)
            let tree = try #require(browser.folders.trees[root.path])
            #expect(tree.nodes.map(\.name) == [root.lastPathComponent, "组2", "相册", "组10"])
            #expect(tree.nodes.map(\.depth) == [0, 1, 2, 1])
            #expect(tree.nodes.map(\.range) == [0..<3, 0..<2, 0..<2, 2..<3])
            #expect(tree.nodes.map(\.hasChildren) == [true, true, false, false])
            #expect(tree.visibleNodes(collapsed: [root.path]).count == 1)
            #expect(tree.visibleNodes(collapsed: [tree.nodes[1].path]).map(\.depth) == [0, 1, 1])
            #expect(browser.visible.map(\.name) == ["图2.mp4", "图10.jpg", "图1.jpg"])
            let access = try #require(browser.selected?.folderAccess)
            #expect(access.url == root && browser.visible.allSatisfy { $0.folderAccess === access })
            let restored = BrowserModel(folders: FolderCatalog(defaults: defaults))
            restored.restoreFolders()
            try await finish(restored)
            #expect(restored.visible.map(\.id) == browser.visible.map(\.id))
            #expect(restored.folders.entries.count == 1 && restored.selected?.folderAccess !== access)
        }
    }

    @Test func subfolderSelectionAndRefreshStayWithinEachWindow() async throws {
        try await withFolders { root, right, _ in
            let files = FileManager.default
            let sub = root.appending(path: "组1", directoryHint: .isDirectory)
            let deep = sub.appending(path: "深层", directoryHint: .isDirectory)
            let sibling = root.appending(path: "组10", directoryHint: .isDirectory)
            for folder in [deep, sibling] {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data([1]).write(to: folder.appending(path: "同名.mp4"))
            }
            let catalog = FolderCatalog()
            let browser = BrowserModel(folders: catalog)
            let other = BrowserModel(folders: catalog)
            browser.open([root, right], directories: true)
            try await finish(browser)
            let entry = try #require(catalog.entries.first)
            other.browse(entry)
            try await finish(other)
            browser.browse(entry, branchPath: sub.path)
            try await finish(browser)
            #expect(browser.scopeCount == 1 && browser.selected?.url == deep.appending(path: "同名.mp4"))
            #expect(other.branch == nil && other.visible.count == 3)
            browser.query = "同名"
            browser.kind = .movie
            let selected = try #require(browser.selected)
            try Data([1]).write(to: sub.appending(path: "新图.jpg"))
            browser.refresh()
            try await finish(browser)
            #expect(browser.scopeCount == 2 && browser.visible.count == 1)
            #expect(
                browser.selected?.id == selected.id
                    && browser.selected?.folderAccess === selected.folderAccess)
            browser.clearFilters()
            #expect(browser.visible.count == 2)
            browser.browse(entry, branchPath: deep.path)
            #expect(browser.request == nil && browser.visible.map(\.id) == [selected.id])
            browser.browse(entry)
            #expect(
                browser.branch == nil && browser.visible.count == 4 && browser.selected?.id == selected.id)
            browser.browse(entry, branchPath: deep.path)
            try files.removeItem(at: deep)
            browser.refresh()
            try await finish(browser)
            #expect(browser.branch == nil && browser.visible.count == 3)
            #expect(other.visible.count == 3 && other.branch == nil)
        }
    }

    @Test(arguments: [true, false])
    func overlappingRootsKeepOnlyOneCopyAndRemoveIndependently(_ removeParent: Bool) async throws {
        try await withFolders { root, _, _ in
            let child = root.appending(path: "子目录", directoryHint: .isDirectory)
            let photo = child.appending(path: "同名.jpg")
            try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
            try Data().write(to: photo)
            let browser = BrowserModel()
            let roots = removeParent ? [root, child] : [child, root]
            browser.open(roots, directories: true)
            try await finish(browser)
            #expect(browser.visible.count == 2 && Set(browser.visible.map(\.id)).count == 2)
            browser.select(photo)
            browser.refresh()
            try await finish(browser)
            try #require(browser.selected?.id == photo)
            weak var original: MediaFile?
            original = browser.selected?.folderAccess
            browser.forget(try #require(browser.folders.entries.first))
            #expect(browser.selected?.url == photo && original == nil)
            #expect(browser.selected?.folderAccess?.url == roots[1])
            #expect(browser.visible.count == (removeParent ? 1 : 2))
            #expect(browser.folders.entries.count == 1 && browser.folders.trees[roots[0].path] == nil)
        }
    }

    @Test func sameNamedSubfoldersKeepOriginsAndPhotoPairingSeparate() async throws {
        try await withFolders { root, _, _ in
            for name in ["东", "西"] {
                let folder = root.appending(path: name + "/原片", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let path = name == "东" ? "风景.dng" : "风景.jpg"
                try Data([1]).write(to: folder.appending(path: path))
            }
            let browser = BrowserModel()
            browser.openExternal(root)
            try await finish(browser)
            let library = try #require(browser.library)
            #expect(library.showsOrigins && !library.combined)
            #expect(Set(browser.visible.compactMap(library.sourceName)) == ["相册", "东/原片", "西/原片"])
            #expect(browser.visible.allSatisfy { $0.companion == nil })
            let rendered = root.appending(path: "东/原片/风景.jpg")
            try Data([1]).write(to: rendered)
            browser.refresh()
            try await finish(browser)
            browser.select(rendered)
            let pair = try #require(browser.selected?.companion)
            #expect(pair.url == root.appending(path: "东/原片/风景.dng"))
            #expect(browser.visible.filter { $0.companion != nil }.count == 2)
        }
    }
}

extension FolderCatalogTests {
    @Test(arguments: [false, true])
    func refreshDistinguishesInaccessibleBranchesFromEmptyFolders(automatic: Bool) async throws {
        try await withFolders { root, _, _ in
            let files = FileManager.default
            let child = root.appending(path: "子目录", directoryHint: .isDirectory)
            try files.createDirectory(at: child, withIntermediateDirectories: true)
            let url = child.appending(path: "照片.jpg")
            try files.moveItem(at: root.appending(path: "同名.jpg"), to: url)
            let browser = BrowserModel()
            browser.open([root], directories: true)
            try await finish(browser)
            browser.automaticRefresh = automatic
            try files.setAttributes([.posixPermissions: 0], ofItemAtPath: child.path)
            defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: child.path) }
            browser.refresh(automatic: automatic)
            try await finish(browser)
            #expect(browser.selected?.url == url && browser.folders.trees[root.path]?.nodes.count == 2)
            #expect(browser.folders.entries.first?.status == .incomplete)
            #expect(browser.openError == (automatic ? nil : SavedFolder.Issue.incomplete.rawValue))
            #expect(browser.openErrorMessage == (automatic ? nil : SavedFolder.Issue.incomplete.guidance))
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: child.path)
            browser.refresh()
            try await finish(browser)
            #expect(browser.folders.entries.first?.status == nil && browser.openError == nil)
        }
    }

    @Test func pickingEmptyRootsClearsTheirStaleTreesButKeepsTheOpenFile() async throws {
        try await withFolders { left, right, _ in
            let files = FileManager.default
            let roots = [left, right]
            let browser = BrowserModel()
            for root in roots {
                let child = root.appending(path: "旧分支", directoryHint: .isDirectory)
                try files.createDirectory(at: child, withIntermediateDirectories: true)
                try files.moveItem(at: root.appending(path: "同名.jpg"), to: child.appending(path: "照片.jpg"))
            }
            browser.open(roots, directories: true)
            try await finish(browser)
            let photo = try ViewerFixtures.file("01-photo.png")
            browser.open([photo])
            try await finish(browser)
            for root in roots {
                try #require(browser.folders.trees[root.path]?.nodes.count == 2)
                try files.removeItem(at: root.appending(path: "旧分支"))
            }
            browser.open(roots, directories: true)
            try await finish(browser)
            #expect(browser.selected?.url == photo && browser.visible.count == 1)
            #expect(browser.folders.entries.map(\.status) == [.empty, .empty])
            for root in roots { #expect(browser.folders.trees[root.path]?.nodes.isEmpty == true) }
        }
    }

    @Test func sidebarPreservesTheSelectedURLAcrossScopesAndRefreshesTheCurrentRoot() async throws {
        try await withFolders { left, right, _ in
            let browser = BrowserModel()
            let target = left.appending(path: "pic2.png")
            try Data().write(to: left.appending(path: "pic1.png"))
            try Data().write(to: target)
            browser.open([left, right], directories: true)
            try await finish(browser)
            let entry = try #require(browser.folders.entries.first)
            browser.select(target)
            browser.browse(entry)
            try await finish(browser)
            #expect(browser.selected?.url == target)
            browser.query = "pic"
            browser.kind = .photo
            browser.automaticRefresh = true
            let previous = browser.library?.id
            try Data().write(to: left.appending(path: "pic3.png"))
            browser.browse(entry)
            try await finish(browser)
            #expect(browser.library?.id == previous && browser.automaticRefresh)
            #expect(browser.query == "pic" && browser.kind == .photo)
            #expect(browser.selected?.url == target && browser.visible.count == 3)
            browser.browse()
            try await finish(browser)
            #expect(browser.selected?.url == target && browser.library?.combined == true)
            browser.browse(browser.folders.entries.last)
            try await finish(browser)
            #expect(browser.selected?.url == right.appending(path: "同名.jpg"))
        }
    }

    @Test func retryFromChildReadsTheRecoveredRootAgain() async throws {
        try await withFolders { root, _, _ in
            let files = FileManager.default
            let readable = root.appending(path: "可读", directoryHint: .isDirectory)
            let denied = root.appending(path: "受限", directoryHint: .isDirectory)
            for child in [readable, denied] {
                try files.createDirectory(at: child, withIntermediateDirectories: true)
                try Data().write(to: child.appending(path: "照片.jpg"))
            }
            try files.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
            defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }
            let browser = BrowserModel()
            browser.open([root], directories: true)
            try await finish(browser)
            let entry = try #require(browser.folders.entries.first)
            try #require(entry.status == .incomplete)
            browser.browse(entry, branchPath: readable.standardizedFileURL.path)
            try #require(browser.branch != nil && browser.request == nil && browser.visible.count == 1)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path)
            browser.browse(entry)
            try await finish(browser)
            #expect(browser.branch == nil && browser.visible.count == 3)
            #expect(browser.folders.entries.first?.status == nil)
            #expect(browser.folders.trees[entry.path]?.nodes.count == 3)
        }
    }

    @Test func unreadableBranchDoesNotHideReadableSiblings() async throws {
        try await withFolders { root, _, _ in
            let files = FileManager.default
            let denied = root.appending(path: "不可读", directoryHint: .isDirectory)
            try files.createDirectory(at: denied, withIntermediateDirectories: true)
            try Data().write(to: denied.appending(path: "隐藏.mp4"))
            try files.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
            defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }
            let browser = BrowserModel()
            browser.open([root], directories: true)
            try await finish(browser)
            #expect(browser.visible.map(\.name) == ["同名.jpg"])
            #expect(browser.folders.entries.first?.status == .incomplete)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path)
            browser.refresh()
            try await finish(browser)
            #expect(browser.folders.entries.first?.status == nil)
            #expect(browser.visible.map(\.name) == ["同名.jpg", "隐藏.mp4"])
        }
    }

    @Test func watcherDiscoversFilesInPreviouslyEmptySubfolders() async throws {
        try await withFolders { root, _, _ in
            let folder = root.appending(path: "旅行/第一天", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let browser = BrowserModel()
            browser.open([root], directories: true)
            try await finish(browser)
            #expect(browser.folders.trees[root.path]?.nodes.count == 1)
            browser.automaticRefresh = true
            let watcher = Task { await browser.watchFolder() }
            defer { watcher.cancel() }
            @MainActor func refresh() async throws {
                let end = ContinuousClock.now + .seconds(8)
                while browser.request == nil && ContinuousClock.now < end {
                    try await Task.sleep(for: .milliseconds(20))
                }
                try #require(browser.request?.automatic == true)
                try await finish(browser)
            }
            try await refresh()
            let newFile = folder.appending(path: "短片.mp4")
            try Data([1]).write(to: newFile)
            try await refresh()
            #expect(browser.visible.map(\.name) == ["同名.jpg", "短片.mp4"])
            #expect(browser.folders.trees[root.path]?.nodes.count == 3)
            browser.automaticRefresh = false
            watcher.cancel()
            await watcher.value
            #expect(browser.request == nil && browser.openError == nil)
        }
    }
}

extension FolderCatalogTests {
    @Test func branchVisitsKeepOnlyVisibleURLsInTheSameWindow() async throws {
        try await withFolders { root, _, _ in
            let left = root.appending(path: "甲", directoryHint: .isDirectory)
            let right = root.appending(path: "乙", directoryHint: .isDirectory)
            for folder in [left, right] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for name in ["1.jpg", "2.jpg", "3.jpg"] { try Data().write(to: folder.appending(path: name)) }
            }
            let browser = BrowserModel()
            browser.open([root], directories: true)
            try await finish(browser)
            let entry = try #require(browser.folders.entries.first)
            let second = left.appending(path: "2.jpg")
            let third = right.appending(path: "3.jpg")
            browser.browse(entry, branchPath: left.path)
            browser.select(second)
            browser.browse(entry, branchPath: right.path)
            browser.select(third)
            browser.browse(entry, branchPath: left.path)
            #expect(browser.selected?.id == second)
            browser.browse(entry, branchPath: right.path)
            #expect(browser.selected?.id == third)
            browser.browse(entry)
            #expect(browser.selected?.id == third)
            let other = BrowserModel(folders: browser.folders)
            other.browse(entry, branchPath: left.path)
            try await finish(other)
            #expect(other.selected?.url == left.appending(path: "1.jpg"))
            browser.query = "1.jpg"
            browser.browse(entry, branchPath: left.path)
            #expect(browser.selected?.url == left.appending(path: "1.jpg"))
            browser.clearFilters()
            browser.select(second)
            browser.browse(entry, branchPath: right.path)
            try FileManager.default.removeItem(at: second)
            browser.refresh()
            try await finish(browser)
            browser.browse(entry, branchPath: left.path)
            #expect(browser.selected?.url == left.appending(path: "1.jpg"))
        }
    }

    @Test func branchMemoryEvictsOldestAndIgnoresUnfinishedSelections() {
        var memory = BrowserModel.BranchMemory()
        let base = FileManager.default.temporaryDirectory
        for index in 0..<33 {
            _ = memory.switching(from: String(index), selection: base.appending(path: String(index)), to: nil)
        }
        #expect(memory.switching(from: nil, selection: nil, to: "0") == nil)
        #expect(memory.switching(from: "1", selection: nil, to: "32") == base.appending(path: "32"))
        #expect(memory.switching(from: nil, selection: nil, to: "1") == base.appending(path: "1"))
    }
}
