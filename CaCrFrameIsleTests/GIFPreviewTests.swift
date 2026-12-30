import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import CaCrFrameIsle

private func writeGIF(_ url: URL, count: Int = 3, delay: Double = 0.06) throws {
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil))
    let colors: [CGColor] = [
        CGColor(red: 0.09, green: 0.28, blue: 0.54, alpha: 1),
        CGColor(red: 0.04, green: 0.45, blue: 0.48, alpha: 1),
        CGColor(red: 0.45, green: 0.22, blue: 0.59, alpha: 1),
    ]
    for index in 0..<count {
        let context = try #require(
            CGContext(
                data: nil, width: 256, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(colors[index % colors.count])
        context.fill(CGRect(x: 0, y: 0, width: 256, height: 160))
        context.setFillColor(red: 1, green: 0.84, blue: 0.36, alpha: 1)
        context.fillEllipse(in: CGRect(x: 32 + (index % 3) * 72, y: 56, width: 48, height: 48))
        let image = try #require(context.makeImage())
        let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    }
    try #require(CGImageDestinationFinalize(destination))
}

extension ViewerTests {
    @Test func localGIFPreservesCanvasAndStopsOnDemand() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "移动的圆点.gif")
        try writeGIF(url, count: 1)
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([root]))
        // 枚举后、首帧显示前由外部程序换成了动画。
        let replacement = root.appending(path: ".replacement.gif")
        try writeGIF(replacement, delay: 0.9)
        let original = try Data(contentsOf: replacement)
        try original.write(to: url, options: .atomic)
        try #require(browser.selected?.previewID.size != original.count)
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            let photo = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            photo.zoom(by: 3 / photo.magnification)
            try await Task.sleep(for: .milliseconds(350))
            let controls = try #require(photo.controls)
            let poster = try #require(photo.source)
            let start = photo.contentView.bounds
            try #require(controls.playbackID == nil && poster.width == 256)
            controls.toggleGIF()
            _ = try await rendered(PhotoScrollView.self, in: host) {
                $0 === photo && $0.source !== poster && $0.controls?.playbackID != nil
            }
            try recordLayout(host, name: "GIF.png")
            #expect(photo.contentView.bounds == start && photo.magnification == 3)
            controls.toggleGIF()
            _ = try await rendered(PhotoScrollView.self, in: host) {
                $0 === photo && $0.source === poster && $0.controls?.playbackID == nil
            }
            #expect(photo.contentView.bounds == start && photo.magnification == 3)
            #expect(try Data(contentsOf: url) == original)
        }
    }
}

extension PreviewTests {
    @Test func gifBudgetsAndTimingAreBounded() {
        for value in [0, -1, .nan, .infinity, 0.001, 0.010, 0.0109] as [Double] {
            #expect(GIFPreview.delay(value) == .milliseconds(100))
        }
        #expect(GIFPreview.delay(nil) == .milliseconds(100))
        #expect(GIFPreview.delay(0.011) == .milliseconds(20))
        #expect(GIFPreview.delay(0.020) == .milliseconds(20))
        #expect(GIFPreview.delay(0.060) == .milliseconds(60))
        #expect(GIFPreview.delay(0.250) == .milliseconds(250))
        #expect(GIFPreview.delay(60) == .seconds(10))
        #expect(GIFPreview(width: 1024, height: 512, count: 120, bytes: 16 * 1024 * 1024) != nil)
        #expect(GIFPreview(width: 1024, height: 1024, count: 120, bytes: 10) == nil)
        #expect(GIFPreview(width: 1, height: 1, count: 121, bytes: 10) == nil)
        #expect(GIFPreview(width: .max, height: .max, count: 2, bytes: 10) == nil)
        #expect(GIFPreview(width: 128, height: 64, count: 2, bytes: 16 * 1024 * 1024 + 1) == nil)
    }

    @Test func gifUsesFrameTimingBeforeImageIOClamping() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeGIF(url, delay: 0.01)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        try #require(CGImageSourceGetCount(source) == 3)
        for index in 0..<3 {
            let info = try #require(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
            #expect(GIFPreview.frameDelay(info) == .milliseconds(100))
        }
        var timing = [kCGImagePropertyGIFDelayTime: 0.25]
        #expect(GIFPreview.frameDelay([kCGImagePropertyGIFDictionary: timing]) == .milliseconds(250))
        timing[kCGImagePropertyGIFUnclampedDelayTime] = 0.01
        #expect(GIFPreview.frameDelay([kCGImagePropertyGIFDictionary: timing]) == .milliseconds(100))
        timing[kCGImagePropertyGIFUnclampedDelayTime] = 0.02
        #expect(GIFPreview.frameDelay([kCGImagePropertyGIFDictionary: timing]) == .milliseconds(20))
        #expect(GIFPreview.frameDelay([:]) == .milliseconds(100))
    }

    @MainActor @Test func gifReadsOnceAndRejectsStaticOrChangedSources() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeGIF(url)
        let asset = MediaFile(url)
        let library = try await MediaLibrary.read([url])
        let item = try #require(library.items.first)
        let loaded = try await asset.loadPreview()
        let gif = try #require(loaded.details.gif)
        let version = try #require(loaded.details.photoVersion)
        #expect(gif.count == 3 && gif.width == 256 && gif.height == 160)
        var frames: [Int] = []
        try await gif.play(item, file: asset, expected: version) { image in
            frames.append(image.width)
            return true
        }
        #expect(frames == [256, 256])
        let offline = MediaItem(url: url, kind: .photo, folderAccess: nil, cloud: .notDownloaded)
        await #expect(throws: MediaFile.PreviewFailure.unreadable) {
            try await gif.play(offline, file: asset, expected: version) { _ in false }
        }
        // 首帧显示后即使以相同字节数原子替换，也不能拼接不同版本的帧。
        try Data(contentsOf: url).write(to: url, options: .atomic)
        await #expect(throws: MediaFile.PreviewFailure.unreadable) {
            try await gif.play(item, file: asset, expected: version) { _ in false }
        }
        try writeGIF(url, count: 1)
        await #expect(throws: MediaFile.PreviewFailure.unreadable) {
            try await gif.play(item, file: asset, expected: version) { _ in false }
        }
        let single = try await MediaFile(url).loadPreview()
        #expect(single.details.imageType == .gif && single.details.gif == nil)
    }

    @MainActor @Test func stoppingGIFReleasesFolderAndFile() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "cancel.gif")
        try writeGIF(url, delay: 0.2)
        weak var grant: MediaFile?
        weak var directory: MediaFile?
        var count = 0
        do {
            let library = try await MediaLibrary.read([root])
            let item = try #require(library.items.first)
            let source = MediaFile(url)
            grant = source
            directory = item.folderAccess
            let details = try await source.loadPreview().details
            let gif = try #require(details.gif)
            let version = try #require(details.photoVersion)
            let task = Task {
                try await gif.play(item, file: source, expected: version) { _ in
                    count += 1
                    return true
                }
            }
            let end = ContinuousClock.now + .seconds(5)
            while count == 0 && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(5)) }
            #expect(grant != nil && directory != nil)
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
        #expect(count == 1)
        let end = ContinuousClock.now + .seconds(3)
        while (grant != nil || directory != nil) && ContinuousClock.now < end { await Task.yield() }
        #expect(grant == nil && directory == nil)
    }
}
