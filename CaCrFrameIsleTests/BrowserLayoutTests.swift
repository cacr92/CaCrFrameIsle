import AVKit
import os
import SwiftUI
import Testing
import UniformTypeIdentifiers

@testable import CaCrFrameIsle

extension ViewerTests {
    @Test func manualRefreshReplacesPendingLoadBeforeFailure() async throws {
        let url = try ViewerFixtures.file("01-photo.png")
        let decoder = PhotoDecoder()
        // 暂时占用解码器，确保刷新发生在原请求通过首次文件检查、尚未进入解码的区间。
        let started = AsyncStream<Void>.makeStream()
        let gate = AsyncStream<Void>.makeStream()
        let blocker = Task {
            try await decoder.run { _ in
                started.continuation.yield()
                for await _ in gate.stream { break }
            }
        }
        defer { gate.continuation.finish() }
        var events = started.stream.makeAsyncIterator()
        _ = await events.next()
        let probes = OSAllocatedUnfairLock(initialState: 0)
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        var preview = MediaPreview(
            item: item, decoder: decoder, showInfo: .constant(false),
            probe: { url in
                probes.withLock { $0 += 1 }
                return try MediaFile.localSize(url)
            })
        try await withHostedWindow(preview, size: NSSize(width: 660, height: 410)) { window, host in
            host.layoutSubtreeIfNeeded()
            let deadline = ContinuousClock.now + .seconds(5)
            while await !decoder.hasWaiter && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(await decoder.hasWaiter)
            try #require(probes.withLock { $0 } == 1)
            preview.manualRefreshID = UUID()
            host.rootView = preview
            let refreshed = ContinuousClock.now + .seconds(5)
            while probes.withLock({ $0 }) < 2 && ContinuousClock.now < refreshed {
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(probes.withLock { $0 } == 2)
            gate.continuation.finish()
            try await blocker.value
            let photo = try await rendered(PhotoScrollView.self, in: host) { $0.source != nil }
            #expect(photo.window === window && photo.source?.width == 128)
        }
    }

    @Test func compactLibraryWithInspectorAndLongNames() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try ViewerFixtures.file("01-photo.png")
        let folders = ["东岸", "西岸"].map { root.appending(path: "\($0)/旅行/精选", directoryHint: .isDirectory) }
        for folder in folders {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "海岸日落与远处的灯塔_长文件名_2025_冬季精选_001.png")
            try FileManager.default.copyItem(at: source, to: file)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: file.path)
        }
        let browser = BrowserModel()
        browser.open(folders, directories: true)
        await browser.load(try #require(browser.request))
        let selected = try #require(browser.visible.last)
        browser.select(selected.id)
        browser.query = "海岸"
        browser.kind = .photo
        browser.showInfo = true
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            let photo = try await renderedPhoto(in: host, window: window)
            try await Task.sleep(for: .milliseconds(500))
            try recordLayout(host, name: "FoldersInfo.png")
            window.setContentSize(CGSize(width: 720, height: 440))
            try await Task.sleep(for: .milliseconds(500))
            let field = try await rendered(NSSearchField.self, in: host) { $0.stringValue == "海岸" }
            try recordLayout(host, name: "CompactInfo.png")
            #expect(photo.window === window)
            #expect(browser.selected?.id == selected.id && browser.showInfo)
            let search = field.convert(field.bounds, to: host)
            let preview = photo.convert(photo.bounds, to: host)
            #expect(search.width >= 100 && host.bounds.contains(search))
            #expect(!preview.isEmpty && host.bounds.contains(preview) && !preview.intersects(search))
            #expect(host.bounds.width == 720)
            browser.immersive = true
            _ = try await rendered(ViewingWindow.Anchor.self, in: host) { $0.immersive }
            try await Task.sleep(for: .milliseconds(500))
            try recordLayout(host, name: "ImmersiveOrigin.png")
            #expect(photo.window === window && browser.selected?.id == selected.id)
        }
    }

    @Test func compactWelcomeAndUnavailableFolders() async throws {
        let browser = BrowserModel()
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .darkAqua)
            window.setContentSize(CGSize(width: 720, height: 440))
            try await Task.sleep(for: .milliseconds(300))
            try recordLayout(host, name: "CompactWelcome.png")
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            let folder = root.appending(path: "冬季旅行", directoryHint: .isDirectory)
            let scan = try await FolderScan.read(
                .init(urls: [folder], directories: true), known: [], bookmarks: browser.folders.bookmarks)
            try #require(browser.folders.apply(scan, basedOn: [], rememberSelection: false) != nil)
            try await Task.sleep(for: .milliseconds(500))
            #expect(browser.folders.entries.first?.issue != nil && browser.library == nil)
            #expect(browser.openError == nil)
            try recordLayout(host, name: "UnavailableFolder.png")
        }
    }

    @Test func cloudPreviewAndMovieAtSmallestSize() async throws {
        let fixtures = try ViewerFixtures.directory()
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let folder = root.appending(path: "海岸", directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["01-photo.png", "02-video.mp4"] {
            let url = folder.appending(path: name)
            try manager.copyItem(at: fixtures.appending(path: name), to: url)
            try manager.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: url.path)
        }
        let browser = BrowserModel()
        let access = MediaFile(folder)
        let items = [
            MediaItem(
                url: folder.appending(path: "01-photo.png"), kind: .photo,
                folderAccess: access, cloud: .notDownloaded),
            MediaItem(
                url: folder.appending(path: "云端照片.jpg"), kind: .photo,
                folderAccess: access, cloud: .unknown),
            MediaItem(url: folder.appending(path: "02-video.mp4"), kind: .movie, folderAccess: access),
        ]
        browser.display(MediaLibrary(id: UUID(), items: items, folder: folder))
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            window.setContentSize(CGSize(width: 720, height: 440))
            let field = try await rendered(NSSearchField.self, in: host)
            @MainActor func checkStrip() {
                let search = field.convert(field.bounds, to: host)
                #expect(field.window === window && host.bounds.contains(search))
                #expect(host.bounds.maxY - search.maxY >= 96)
            }
            try await Task.sleep(for: .milliseconds(400))
            #expect(descendant(PhotoScrollView.self, in: host) == nil)
            try recordLayout(host, name: "Cloud.png")
            checkStrip()
            browser.move(by: 2)
            browser.showInfo = true
            let movie = try await rendered(AVPlayerView.self, in: host) { $0.player?.currentItem != nil }
            try await Task.sleep(for: .milliseconds(500))
            try recordLayout(host, name: "Movie.png")
            checkStrip()
            browser.move(by: -1)
            try await Task.sleep(for: .milliseconds(350))
            #expect(movie.player == nil && descendant(PhotoScrollView.self, in: host) == nil)
            try recordLayout(host, name: "CloudUnknown.png")
            checkStrip()
        }
    }
}

extension BrowserTests {
    @MainActor @Test func folderLabelsUseOnlyTheNecessaryParents() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = ["东岸/旅行/精选", "西岸/旅行/精选", "街景"]
        let folders = paths.map { root.appending(path: $0, directoryHint: .isDirectory) }
        for folder in folders {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appending(path: "封面.jpg"))
        }
        let browser = BrowserModel()
        browser.open(folders, directories: true)
        await browser.load(try #require(browser.request))
        let catalog = browser.folders
        #expect(catalog.entries.map { catalog.displayName(for: $0) } == paths)
        browser.forget(try #require(catalog.entries.first))
        #expect(catalog.entries.map { catalog.displayName(for: $0) } == ["精选", "街景"])
    }

    @MainActor @Test func alertsExplainEmptyAndInaccessibleFoldersAndIgnoreCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let browser = BrowserModel()
        browser.open([root], directories: true)
        await browser.load(try #require(browser.request))
        #expect(browser.openError == "没有找到图片或视频")
        #expect(browser.openErrorMessage?.contains("子文件夹") == true)
        browser.open([root.appending(path: "离线")], directories: true)
        await browser.load(try #require(browser.request))
        #expect(browser.openError == "无法访问文件夹")
        #expect(browser.openErrorMessage?.contains("重新添加") == true)
        let selection = [root.appending(path: "相册甲"), root.appending(path: "相册乙")]
        for url in selection {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        browser.open(selection, directories: true)
        await browser.load(try #require(browser.request))
        #expect(browser.openError == "没有找到图片或视频")
        #expect(browser.openErrorMessage?.contains("子文件夹") == true)
        browser.openError = nil
        #expect(browser.openErrorMessage == nil)
        browser.pickerFailed(CocoaError(.userCancelled))
        browser.pickerFailed(CancellationError())
        #expect(browser.openError == nil)
        browser.pickerFailed(CocoaError(.fileReadNoPermission))
        #expect(browser.openError == "无法打开文件")
        browser.choose(.folder)
        browser.pickerFailed(CocoaError(.fileReadNoPermission))
        #expect(browser.openError == "无法添加文件夹")
    }
}

extension ViewerTests {
    @Test func narrowInspectorWithLongCaptureFields() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "海岸")
        let item = MediaItem(url: folder.appending(path: "清晨的灯塔与归港的渔船.jpg"), kind: .photo, folderAccess: nil)
        let details = MediaFile.Details(
            bytes: 6_300_000, width: 6000, height: 4000, imageType: .jpeg, camera: "测试相机 X-100",
            lens: "24–70 mm F2.8 DG DN | Art", captured: "2025:01:02 03:04:05",
            iso: 200, aperture: 2.8, exposure: 1.0 / 500, focalLength: 35, equivalentFocalLength: 35,
            exposureBias: 0)
        #expect(details.captureTimeText == "2025-01-02 03:04:05")
        #expect(details.captured == "2025:01:02 03:04:05")
        let info = MediaInfoView(item: item, details: details)
        try await withHostedWindow(
            info.background(Color(nsColor: .windowBackgroundColor)),
            size: NSSize(width: 215, height: 720), appearance: .darkAqua
        ) { _, host in
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(350))
            try recordLayout(host, name: "CaptureInfo.png")
            #expect(host.bounds.width == 215)
        }
    }
}

extension ViewerTests {
    @Test func folderTreeAndMediaStrip() async throws {
        let files = FileManager.default
        let temp = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: temp) }
        let root = temp.appending(path: "海岸旅行", directoryHint: .isDirectory)
        let paths = ["封面.png", "第一天/灯塔.png", "第一天/日落/海边.mp4", "第二天/灯塔.png", "第二天/归航.mp4"]
        for path in paths {
            let url = root.appending(path: path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let source = try ViewerFixtures.file(path.hasSuffix(".png") ? "01-photo.png" : "02-video.mp4")
            try files.copyItem(at: source, to: url)
        }
        let browser = BrowserModel()
        browser.open([root], directories: true)
        await browser.load(try #require(browser.request))
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            _ = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && $0.source != nil
            }
            try await Task.sleep(for: .milliseconds(550))
            try recordLayout(host, name: "FolderTree.png")
            #expect(browser.visible.count == paths.count)
            let entry = try #require(browser.folders.entries.first)
            let path = root.appending(path: "第一天", directoryHint: .isDirectory).path
            browser.browse(entry, branchPath: path)
            try await Task.sleep(for: .milliseconds(350))
            #expect(browser.visible.map(\.name) == ["灯塔.png", "海边.mp4"])
            try recordLayout(host, name: "SelectedFolder.png")
            browser.kind = .movie
            _ = try await rendered(AVPlayerView.self, in: host) { $0.player?.currentItem != nil }
            #expect(browser.visible.count == 1 && browser.selected?.name == "海边.mp4")
        }
    }
}

extension ViewerTests {
    func withFolderSidebar(
        _ run: @MainActor (BrowserModel, NSView) async throws -> Void
    ) async throws {
        let files = FileManager.default
        let temp = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: temp) }
        let roots = ["海岸旅行", "城市漫步", "周末随拍"].map { temp.appending(path: $0, directoryHint: .isDirectory) }
        let paths = [
            ["封面.jpg", "第一天/灯塔.jpg", "第一天/日落/海边.jpg", "第二天/归航.jpg"], ["街景.jpg", "公园/树.jpg"], ["小路.jpg"],
        ]
        for (root, names) in zip(roots, paths) {
            for name in names {
                let url = root.appending(path: name)
                try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: url)
            }
        }
        let browser = BrowserModel()
        browser.open(roots, directories: true)
        await browser.load(try #require(browser.request))
        let entry = try #require(browser.folders.entries.first)
        browser.browse(entry, branchPath: roots[0].appending(path: "第一天/日落").path)
        await browser.load(try #require(browser.request))
        try #require(browser.selected?.name == "海边.jpg" && browser.folders.entries.count == 3)
        let sidebar = FolderSidebar(browser: browser).background(Color(nsColor: .windowBackgroundColor))
        try await withHostedWindow(sidebar, size: NSSize(width: 252, height: 390), appearance: .aqua) { _, host in
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(350))
            try await run(browser, host)
        }
    }

    @Test func folderDisclosurePreservesSelectedBranch() async throws {
        try await withFolderSidebar { browser, host in
            let entry = try #require(browser.folders.entries.first)
            let tree = browser.sidebarTree(for: entry)
            let root = try #require(tree.nodes.first)
            let child = try #require(tree.nodes.first { $0.name == "第一天" })
            let selected = try #require(browser.selected?.url)
            let branch = try #require(browser.branch?.path)
            let other = BrowserModel(folders: browser.folders)
            @MainActor func visible() -> [String] {
                tree.visibleNodes(collapsed: browser.folderExpansion.hiddenBranches(in: entry)).map(\.name)
            }
            try #require(visible() == ["海岸旅行", "第一天", "日落", "第二天"])
            try recordLayout(host, name: "SidebarExpanded.png")
            browser.folderExpansion.toggle(child, in: entry)
            try await Task.sleep(for: .milliseconds(200))
            #expect(visible() == ["海岸旅行", "第一天", "第二天"])
            #expect(browser.folderExpansion.visibleSelection(branch, in: entry) == child.path)
            try recordLayout(host, name: "SidebarBranch.png")
            browser.folderExpansion.toggle(root, in: entry)
            #expect(visible() == ["海岸旅行"])
            #expect(browser.folderExpansion.visibleSelection(branch, in: entry) == nil)
            browser.folderExpansion.toggle(root, in: entry)
            #expect(visible() == ["海岸旅行", "第一天", "第二天"])
            browser.folderExpansion.collapseAll(browser.folders.entries, tree: browser.sidebarTree)
            try await Task.sleep(for: .milliseconds(200))
            try recordLayout(host, name: "SidebarCollapsed.png")
            #expect(visible() == ["海岸旅行"] && other.folderExpansion.hiddenBranches(in: entry).isEmpty)
            #expect(browser.branch?.path == branch && browser.selected?.url == selected && browser.request == nil)
            browser.folderExpansion.expandAll()
            try await Task.sleep(for: .milliseconds(200))
            #expect(visible() == ["海岸旅行", "第一天", "日落", "第二天"])
            #expect(browser.folderExpansion.visibleSelection(branch, in: entry) == branch)
            #expect(browser.selected?.url == selected && browser.visible.count == 1)
            try recordLayout(host, name: "SidebarReopened.png")
        }
    }
}

extension ViewerTests {
    @Test func folderDragMovesTheRootAndKeepsItsSubtree() async throws {
        try await withFolderSidebar { browser, host in
            let catalog = browser.folders
            let entries = catalog.entries
            try #require(entries.count == 3)
            let source = FolderDrag(scope: catalog.dragScope, id: entries[0].id)
            let target = entries[2].id
            let provider = NSItemProvider()
            provider.register(source)
            let token: FolderDrag = try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadTransferable(type: FolderDrag.self) { continuation.resume(with: $0) }
            }
            let foreign = FolderDrag(scope: UUID(), id: source.id)
            #expect(!FolderDrag.drop([foreign], on: target, in: catalog))
            #expect(!FolderDrag.drop([token, token], on: target, in: catalog))
            #expect(!FolderDrag.drop([token], on: source.id, in: catalog))
            #expect(!FolderDrag.drop([token], on: UUID(), in: catalog))
            #expect(catalog.entries == entries)
            try recordLayout(host, name: "SidebarSortable.png")
            let selected = browser.selected?.url
            try #require(FolderDrag.drop([token], on: target, in: catalog))
            try await Task.sleep(for: .milliseconds(300))
            #expect(catalog.entries == [entries[1], entries[2], entries[0]])
            #expect(browser.selected?.url == selected && browser.branch?.name == "日落")
            try recordLayout(host, name: "SidebarOrdered.png")
            let root = try #require(browser.sidebarTree(for: entries[0]).nodes.first)
            browser.folderExpansion.toggle(root, in: entries[0])
            try #require(FolderDrag.drop([token], on: entries[1].id, in: catalog))
            #expect(catalog.entries == entries && browser.request == nil)
            #expect(browser.folderExpansion.hiddenBranches(in: entries[0]).contains(root.path))
            catalog.remove(entries[0])
            #expect(!FolderDrag.drop([token], on: target, in: catalog))
        }
    }
}
