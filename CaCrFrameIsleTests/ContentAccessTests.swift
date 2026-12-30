import Darwin
import os
import SwiftUI
import Testing
@testable import CaCrFrameIsle

extension MediaFileTests {
    @Test func bundledMediaMatchesTheFixturesDirectory() throws {
        let directory = try ViewerFixtures.directory()
        for name in ["01-photo.png", "02-video.mp4"] {
            let file = try ViewerFixtures.file(name)
            #expect(file.standardizedFileURL == directory.appending(path: name).standardizedFileURL)
            let data = try Data(contentsOf: file)
            #expect(!data.isEmpty)
        }
    }

    @Test func fileProbeRejectsDatalessFilesAndLinksBeforeContentAccess() async throws {
        var info = stat()
        info.st_mode = S_IFREG
        info.st_size = 456
        info.st_flags = UInt32(SF_DATALESS)
        #expect(throws: MediaFile.PreviewFailure.dataless) { try MediaFile.checkedSize(info) }
        info.st_flags = 0
        #expect(try MediaFile.checkedSize(info) == 456)
        info.st_mode = S_IFLNK
        #expect(throws: MediaFile.PreviewFailure.unreadable) { try MediaFile.checkedSize(info) }

        for name in ["01-photo.png", "02-video.mp4"] {
            let url = try ViewerFixtures.file(name)
            let source = MediaFile(url)
            let offline: MediaFile.Probe = { _ in throw MediaFile.PreviewFailure.dataless }
            await #expect(throws: MediaFile.PreviewFailure.dataless) {
                _ = try await source.loadPreview(probe: offline)
            }
            #expect(await !CloudState.local.canRead(url, probe: offline))
            #expect(try await source.loadPreview().details.bytes > 0)
        }
    }
}
extension ViewerTests {

    @Test func placeholderPreviewLayout() async throws {
        let url = try ViewerFixtures.file("01-photo.png")
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let preview = MediaPreview(
            item: item, decoder: PhotoDecoder(), showInfo: .constant(false),
            probe: { _ in
                throw MediaFile.PreviewFailure.dataless
            })
        try await withHostedWindow(
            preview.background(Color(nsColor: .windowBackgroundColor)), size: NSSize(width: 660, height: 410)
        ) { _, host in
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(600))
            #expect(descendant(PhotoScrollView.self, in: host) == nil)
            try recordLayout(host, name: "Placeholder.png")
        }
    }

}

extension ViewerTests {
    @Test func replacementDuringGenerationCannotPopulateOldCacheOrUpgrade() async throws {
        let original = try ViewerFixtures.file("01-photo.png")
        let data = try Data(contentsOf: original)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        func replace() throws {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: url.path)
        }
        try replace()
        let library = try await MediaLibrary.read([url])
        let old = try #require(library.items.first)
        let cache = ThumbnailCache()
        let request = ThumbnailRequest(url: url, scale: 1, version: old.previewID)
        let sample = await request.localPhotoThumbnail()
        let image = try #require(sample)
        let stale = await cache.image(for: old, request: request) {
            await request.load(access: nil) { _ in
                try replace()
                return image
            }
        }
        #expect(stale == nil && cache.cachedPhoto(for: old, scale: 1) == nil)
        let fresh = try await MediaLibrary.read([url])
        let current = try #require(fresh.items.first)
        #expect(current.previewID.size == old.previewID.size)
        #expect(current.previewID.modified == old.previewID.modified)
        #expect(current.previewID.identifier != old.previewID.identifier)
        await #expect(throws: MediaFile.PreviewFailure.unreadable) {
            _ = try await MediaFile(url).loadPreview(expected: old.previewID)
        }
        let recovered = try await MediaFile(url).loadPreview(expected: current.previewID)
        #expect(recovered.details.bytes == data.count)
        let result = await request.load(access: nil) { _ in
            Issue.record("旧版本不应启动 Quick Look")
            return image
        }
        #expect(result == nil)
    }

    @Test func fileRevisionRejectsModifiedBytesAndLinks() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([1, 2]).write(to: url)
        let library = try await MediaLibrary.read([url])
        let old = try #require(library.items.first)
        let verify = old.previewID.checking(MediaFile.localSize)
        #expect(try verify(url) == 2)
        try Data([1, 2, 3]).write(to: url)
        #expect(throws: MediaFile.PreviewFailure.unreadable) { try verify(url) }
        try FileManager.default.removeItem(at: url)
        let target = try ViewerFixtures.file("01-photo.png")
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        #expect(throws: MediaFile.PreviewFailure.unreadable) { try verify(url) }
    }
}

extension ViewerTests {
    @Test func emptyArrivalWaitsForTheCompletedPictureInProcess() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try ViewerFixtures.file("01-photo.png")
        let url = root.appending(path: "2.png")
        try Data().write(to: root.appending(path: "1.jpg"))
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([root]))
        browser.automaticRefresh = true
        try Data().write(to: url)
        browser.refresh(automatic: true)
        let first = try #require(browser.request)
        await browser.load(first)
        browser.select(url)
        let item = try #require(browser.selected)
        try #require(browser.isArrival(item))
        let preview = MediaPreview(
            item: item, decoder: PhotoDecoder(), showInfo: .constant(false),
            onSettled: { browser.finishArrival(item, stamp: $0) })
        try await withHostedWindow(preview, size: NSSize(width: 660, height: 410)) { _, host in
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(480))
            try Data(contentsOf: source).write(to: url)
            let deadline = ContinuousClock.now + .seconds(5)
            while browser.request == nil && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            let refresh = try #require(browser.request)
            await browser.load(refresh)
            let fresh = try #require(browser.selected)
            #expect(fresh.previewID != item.previewID && !browser.isArrival(fresh))
            #expect(try await MediaFile(fresh.url).loadPreview().details.bytes > 0)
        }
    }
}

extension PreviewTests {
    @Test(arguments: [1, 2])
    func movieRejectsReplacementDuringMetadataRead(probeNumber: Int) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = try Data(contentsOf: ViewerFixtures.file("02-video.mp4"))
        // 首次探测后换成不同长度的视频，轨道加载后则以相同长度原子替换。
        let original = probeNumber == 1 ? bytes + Data([0, 0, 0, 8, 102, 114, 101, 101]) : bytes
        try original.write(to: url)
        let file = MediaFile(url)
        try #require(try await file.loadPreview().details.bytes == Int64(original.count))
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let probe: MediaFile.Probe = { path in
            let size = try MediaFile.localSize(path)
            let count = calls.withLock {
                $0 += 1
                return $0
            }
            if count == probeNumber { try bytes.write(to: path, options: .atomic) }
            return size
        }
        await #expect(throws: MediaFile.PreviewFailure.unreadable) {
            _ = try await file.loadPreview(probe: probe)
        }
        #expect(calls.withLock { $0 } == probeNumber)
        let current = try await file.loadPreview()
        #expect(current.details.bytes == Int64(bytes.count) && current.details.width == 160)
    }

    @Test func previewMetadataFollowsCompletedAndReplacedFilesWithoutRescanning() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        for name in ["01-photo.png", "02-video.mp4"] {
            let url = root.appending(path: name)
            let bytes = try Data(contentsOf: ViewerFixtures.file(name))
            var original = Data()
            if url.pathExtension == "mp4" {
                original = bytes
                original.append(contentsOf: [0, 0, 0, 8, 102, 114, 101, 101])  // 空 free box
            }
            try original.write(to: url)
            let oldDate = Date(timeIntervalSince1970: 1_700_000_000)
            try manager.setAttributes([.modificationDate: oldDate], ofItemAtPath: url.path)
            let library = try await MediaLibrary.read([root])
            let item = try #require(library.items.first)
            try #require(item.previewID.size == original.count && item.previewID.modified == oldDate)
            if !original.isEmpty {
                let initial = try await MediaFile(item.url).loadPreview()
                #expect(initial.details.bytes == Int64(original.count))
            }
            for atomic in (original.isEmpty ? [false, true] : [true, false]) {
                let date = oldDate.addingTimeInterval(atomic ? 120 : 60)
                try bytes.write(to: url, options: atomic ? .atomic : [])
                try manager.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
                let current = try await MediaFile(item.url).loadPreview()
                #expect(current.details.bytes == Int64(bytes.count))
                #expect(current.details.modified == date)
                #expect(current.details.width == (item.kind == .photo ? 128 : 160))
            }
            try manager.removeItem(at: url)
        }
    }
}

extension ViewerTests {
    func writeJPEG(to url: URL, width: Int = 4096) throws {
        let bitmap = try #require(
            CGContext(
                data: nil, width: width, height: width / 2, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let input = try #require(bitmap.makeImage())
        let output = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(output, input, nil)
        try #require(CGImageDestinationFinalize(output))
    }

    @Test func firstDisplayOfAReplacedPhotoCanUpgradeWithoutRefreshing() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let url = root.appending(path: "2.jpg")
        try writeJPEG(to: root.appending(path: "1.jpg"), width: 128)
        try writeJPEG(to: url, width: 128)
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([root]))
        let old = try #require(browser.visible.last)
        let replacement = root.appending(path: ".large.jpg")
        try writeJPEG(to: replacement)
        try Data(contentsOf: replacement).write(to: url, options: .atomic)
        try await withWindow(browser) { window, host in
            @MainActor func ready(_ view: PhotoScrollView) -> Bool {
                view.window === window && view.controls?.scroll === view && !view.bounds.isEmpty
                    && !view.contentView.bounds.isEmpty && (view.controls?.pixelLimit ?? 0) > 0
            }
            let first = try await rendered(PhotoScrollView.self, in: host, ready: ready)
            browser.select(url)
            let second = try await rendered(PhotoScrollView.self, in: host) { $0 !== first && ready($0) }
            let initial = try #require(second.source)
            try #require(initial.width < 4096)
            second.zoom(toPixelScale: 1)
            let upgraded = try await rendered(PhotoScrollView.self, in: host) {
                $0 === second && $0.source?.width == 4096
            }
            #expect(upgraded.controls?.pixelLimit == 4096 && upgraded.source?.height == 2048)
            #expect(upgraded.documentView?.frame.size == CGSize(width: 4096, height: 2048))
            #expect(browser.selected?.previewID == old.previewID && browser.request == nil)
        }
    }
}

extension ViewerTests {
    @Test func manualRefreshOnlyResubscribesFailedThumbnail() async throws {
        let url = try ViewerFixtures.file("01-photo.png")
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let request = ThumbnailRequest(url: url, scale: 1, version: item.previewID)
        let image = try #require(await request.localPhotoThumbnail())
        let cache = ThumbnailCache()
        let videos = ThumbnailQueue(limit: 1)
        func tile(_ refresh: UUID?) -> some View {
            Thumbnail(item: item, videos: videos, cache: cache, manualRefreshID: refresh)
                .environment(\.displayScale, 1)
        }
        func subscribe(_ gate: ThumbnailGate) -> Task<CGImage?, Never> {
            Task { await cache.image(for: item, request: request) { await gate.generate(url) } }
        }
        let first = ThumbnailGate()
        let second = ThumbnailGate()
        defer {
            first.release(nil)
            second.release(nil)
        }
        let initial = subscribe(first)
        try await first.wait(ready: true)
        try await withHostedWindow(tile(nil)) { _, host in
            _ = try await rendered(NSView.self, in: host) { _ in cache.subscriberCount == 2 }
            first.release(nil)
            #expect(await initial.value == nil)
            let next = subscribe(second)
            try await second.wait(ready: true)
            host.rootView = tile(UUID())
            _ = try await rendered(NSView.self, in: host) { _ in cache.subscriberCount == 2 }
            second.release(image)
            #expect(await next.value === image)
            #expect(cache.cachedPhoto(for: item, scale: 1) === image)
            cache.handlePressure(.critical)
            cache.handlePressure(.normal)
            host.rootView = tile(UUID())
            try await Task.sleep(for: .milliseconds(120))
            #expect(cache.subscriberCount == 0 && cache.cachedPhoto(for: item, scale: 1) == nil)
        }
    }
}

extension ViewerTests {
    @Test func directPhotoReloadOnlyChangesTheSelectedPreview() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let urls = ["画面1.png", "画面2.png", "画面3.png"].map { root.appending(path: $0) }
        let original = try ViewerFixtures.file("01-photo.png")
        for url in urls { try files.copyItem(at: original, to: url) }
        let browser = BrowserModel()
        let library = try await MediaLibrary.read(urls)
        browser.display(library)
        browser.query = "画面"
        browser.kind = .photo
        browser.select(urls[1])
        try await withWindow(browser) { window, host in
            let old = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && $0.source != nil
            }
            browser.reloadPhoto()
            let pending = try #require(browser.request)
            _ = try await rendered(PhotoScrollView.self, in: host) { $0 !== old && $0.source != nil }
            #expect(browser.selected?.previewID.revision == pending.id && browser.index == 1)
            #expect(browser.visible.map(\.url) == urls && browser.library?.id == library.id)
            #expect(browser.query == "画面" && browser.kind == .photo)
            #expect(browser.visible[0].previewID == library.items[0].previewID)
            #expect(browser.visible[2].previewID == library.items[2].previewID)
            #expect(browser.selected?.previewID.modified == library.items[1].previewID.modified)
            try writeJPEG(to: urls[1], width: 640)
            browser.reloadPhoto()
            _ = try await rendered(PhotoScrollView.self, in: host) { $0.source?.width == 640 }
            #expect(browser.selected?.url == urls[1])
        }
    }

    @Test func directReloadRejectsChangedTargetsAndStaleSelection() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let original = try ViewerFixtures.file("01-photo.png")
        let target = root.appending(path: "复核.png")
        try files.copyItem(at: original, to: target)
        let browser = BrowserModel()
        let library = try await MediaLibrary.read([target, original])
        browser.display(library)
        browser.reloadPhoto()
        let stale = try #require(browser.request)
        browser.move(by: 1)
        await browser.load(stale)
        #expect(browser.index == 1 && browser.selected?.previewID == library.items[1].previewID)
        browser.move(by: -1)
        try files.removeItem(at: target)
        for scenario in 0...2 {
            if scenario == 1 {
                try files.createSymbolicLink(at: target, withDestinationURL: original)
            } else if scenario == 2 {
                try files.removeItem(at: target)
                try files.createDirectory(at: target, withIntermediateDirectories: true)
                try files.copyItem(at: original, to: target.appending(path: "忽略.png"))
            }
            browser.openError = nil
            browser.reloadPhoto()
            let pending = try #require(browser.request)
            await browser.load(pending)
            #expect(browser.openError == "无法重新读取图片")
            #expect(browser.selected?.previewID == library.items[0].previewID)
            #expect(browser.visible.count == 2 && browser.folders.entries.isEmpty)
        }
    }
}
