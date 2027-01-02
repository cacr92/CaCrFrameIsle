import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers

@testable import CaCrFrameIsle

extension ViewerTests {
    // 三张相同尺寸、不同色温和日轮位置的合成样本，用来识别固定侧是否跟随翻页。
    private func landscape(_ index: Int, to url: URL) throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = try #require(
            CGContext(
                data: nil, width: 1600, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let sky = [
            CGColor(red: 0.17, green: 0.33, blue: 0.55, alpha: 1),
            CGColor(red: 0.32, green: 0.64, blue: 0.8, alpha: 1),
            CGColor(red: 0.48, green: 0.33, blue: 0.58, alpha: 1),
        ]
        let colors = [CGColor(red: 1, green: 0.63, blue: 0.38, alpha: 1), sky[index]]
        let gradient = try #require(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil))
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: 295), end: CGPoint(x: 0, y: 1000),
            options: .drawsBeforeStartLocation)
        context.setFillColor(red: 1, green: 0.92, blue: 0.69, alpha: 1)
        context.fillEllipse(in: CGRect(x: 360 + index * 335, y: 440 + index * 70, width: 182, height: 182))
        for layer in 0..<4 {
            let step = CGFloat(layer)
            context.setFillColor(
                red: 0.45 - step * 0.13, green: 0.46 - step * 0.1, blue: 0.58 - step * 0.1, alpha: 1)
            context.beginPath()
            context.move(to: .zero)
            for column in stride(from: 0, through: 1600, by: 4) {
                let phase = CGFloat(column) / 180 + step * 1.9
                let height = 465 - step * 104 + sin(phase) * 68 + cos(phase * 2.3) * 27
                context.addLine(to: CGPoint(x: CGFloat(column), y: height))
            }
            context.addLine(to: CGPoint(x: 1600, y: 0))
            context.fillPath()
        }
        let photo = try #require(context.makeImage())
        let output = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, photo, nil)
        try #require(CGImageDestinationFinalize(output))
    }

    func withPhotoSeries(_ run: @MainActor (BrowserModel) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = ["晨光.jpg", "晴岚.jpg", "暮色.jpg"].map { root.appending(path: $0) }
        for (index, url) in urls.enumerated() { try landscape(index, to: url) }
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read(urls))
        browser.kind = .photo
        try #require(browser.visible.count == 3)
        try await run(browser)
    }

    @Test func photoSeriesUsesTheSelectedPage() async throws {
        try await withPhotoSeries { browser in
            browser.move(by: 1)
            try await withWindow(browser) { window, host in
                window.appearance = NSAppearance(named: .aqua)
                let photo = try await renderedPhoto(in: host, window: window)
                try await Task.sleep(for: .milliseconds(500))
                #expect(browser.selected?.name == "晴岚.jpg" && (photo.source?.width ?? 0) >= 1024)
                try recordLayout(host, name: "PhotoSeries.png")
            }
        }
    }
}

extension ViewerTests {
    @Test(arguments: [2, 4])
    func comparisonKeepsItsOwnViewportAcrossPageChanges(_ slots: Int) async throws {
        try await withPhotoSeries { browser in
            browser.comparison.slotCount = try #require(PhotoComparison.SlotCount(rawValue: slots))
            try await withWindow(browser) { window, host in
                window.appearance = NSAppearance(named: .aqua)
                let initial = try await renderedPhoto(in: host, window: window)
                #expect(initial.sync == nil)
                let item = try #require(browser.selected)
                let pixels = try #require(initial.source)
                await browser.comparison.pin(item, image: pixels, turns: initial.turns, in: browser)
                let reference = try #require(browser.comparison.reference)
                try #require(reference.version == item.previewID && browser.index == 1)
                let left = try await rendered(PhotoScrollView.self, in: host) {
                    $0 !== initial && $0.window === window && $0.source === reference.image
                        && $0.controls?.scroll === $0 && ($0.controls?.pixelLimit ?? 0) > 0
                        && !$0.bounds.isEmpty && !$0.contentView.bounds.isEmpty
                }
                let right = try await currentPage(browser, host: host, window: window)
                try #require(left !== right && left.controls !== right.controls)
                try await Task.sleep(for: .milliseconds(500))
                if slots == 2 {
                    let fixed = left.convert(left.bounds, to: host)
                    let current = right.convert(right.bounds, to: host)
                    #expect(abs(fixed.midY - current.midY) <= 1 && abs(fixed.height - current.height) <= 1)
                    #expect(abs(fixed.width - current.width) <= 1 && fixed.maxX < current.minX)
                    try recordLayout(host, name: "Comparison.png")
                }
                #expect(left.sync === browser.comparison.sync && right.sync === left.sync)
                try checkComparisonViewport(left, right)
                left.rotate()
                try await Task.sleep(for: .milliseconds(300))
                try recordLayout(host, name: "LinkedRotation\(slots).png")
                #expect(left.turns == 1 && right.turns == 1)
                browser.move(by: 1)
                let next = try await currentPage(browser, host: host, window: window)
                #expect(next !== right && browser.index == 2 && next.turns == 1)
                #expect(left.window === window && left.source === reference.image && left.turns == 1)
                #expect(next.sync === left.sync && right.sync == nil)
                browser.comparison.close()
                let single = try await rendered(PhotoScrollView.self, in: host) {
                    $0.window === window && $0.bounds.width > 800 && left.window == nil
                        && ($0.controls?.pixelLimit ?? 0) > 0
                }
                if slots == 2 { #expect(single === next) }
                #expect(single.sync == nil && left.sync == nil)
                let turns = single.turns
                left.rotate()
                #expect(single.turns == turns)
                #expect(browser.comparison.reference == nil && browser.index == 2)
            }
        }
    }

    private func checkComparisonViewport(_ fixed: PhotoScrollView, _ current: PhotoScrollView) throws {
        fixed.zoom(toPixelScale: 2)
        #expect(abs(fixed.magnification / fixed.nativeScale - 2) < 0.001)
        #expect(abs(current.magnification / current.nativeScale - 2) < 0.001)
        current.zoom(toPixelScale: 3)
        #expect(abs(fixed.magnification / fixed.nativeScale - 3) < 0.001)
        let center = try #require(current.viewportState).center
        current.pan(.began, translation: .zero)
        current.pan(.ended, translation: CGPoint(x: -40, y: -25))
        let moved = try #require(current.viewportState).center
        let linked = try #require(fixed.viewportState).center
        #expect(moved != center)
        #expect(abs(linked.x - moved.x) < 0.002 && abs(linked.y - moved.y) < 0.002)
    }

    private func currentPage(
        _ browser: BrowserModel, host: NSView, window: NSWindow
    ) async throws -> PhotoScrollView {
        let selected = try #require(browser.selected)
        return try await rendered(PhotoScrollView.self, in: host) { view in
            view.window === window && browser.paging.scroll(for: selected.previewID) === view
                && view.controls?.scroll === view && !view.contentView.bounds.isEmpty
                && (view.controls?.pixelLimit ?? 0) > 0
        }
    }

    @Test(arguments: [2, 4])
    func comparisonDisplaysCurrentDeviation(_ slots: Int) async throws {
        try await withPhotoSeries { browser in
            let comparison = browser.comparison
            comparison.slotCount = try #require(PhotoComparison.SlotCount(rawValue: slots))
            try await withWindow(browser) { window, host in
                window.appearance = NSAppearance(named: .aqua)
                let first = try #require(browser.selected)
                let initial = try await renderedPhoto(in: host, window: window)
                let image = try #require(initial.source)
                await comparison.pin(first, image: image, turns: 0, in: browser)
                let reference = try #require(comparison.reference)
                for expected in [9, 0] {
                    if expected == 0 { browser.select(first.id) }
                    let page = try await currentPage(browser, host: host, window: window)
                    let current = try #require(page.source)
                    #expect(PhotoComparison.deviation(current, from: reference.image) == expected)
                    try await Task.sleep(for: .milliseconds(500))
                    try recordLayout(host, name: "Deviation\(slots)-\(expected).png") { bitmap in
                        try checkDeviationHeader(bitmap, width: host.bounds.width, slots: slots)
                    }
                }
            }
        }
    }

    // 取当前格标题右端，避开左侧短文件名、上方分段控件和下方图像。
    private func checkDeviationHeader(_ bitmap: NSBitmapImageRep, width: CGFloat, slots: Int) throws {
        let scale = CGFloat(bitmap.pixelsWide) / width
        let region = CGRect(x: width - 84, y: slots == 2 ? 11 : 46, width: 78, height: 22)
        let crop = try #require(bitmap.cgImage?.cropping(to: region.applying(.init(scaleX: scale, y: scale))))
        let title = NSBitmapImageRep(cgImage: crop)
        var ink = 0
        for row in 0..<title.pixelsHigh {
            for column in 0..<title.pixelsWide {
                let color = title.colorAt(x: column, y: row)?.usingColorSpace(.sRGB)
                if let color, color.brightnessComponent < 0.85 { ink += 1 }
            }
        }
        #expect(ink > 20, "当前格标题缺少可见的偏差百分比")
    }

    @Test func comparisonRespectsWindowScopeMemoryAndFilters() async throws {
        try await withPhotoSeries { browser in
            let first = try #require(browser.selected)
            let loaded = try await MediaFile(first.url).loadPreview()
            guard case .photo(let image) = loaded.preview else { throw MediaFile.PreviewFailure.undecodable }
            await browser.comparison.pin(first, image: image, turns: 1, in: browser)
            #expect(browser.comparison.reference?.turns == 1 && BrowserModel().comparison.reference == nil)
            browser.thumbnails.handlePressure(.warning)
            #expect(browser.comparison.reference == nil)
            browser.select(first.id)
            await browser.comparison.pin(first, image: image, turns: 0, in: browser)
            try #require(browser.comparison.reference != nil)
            browser.query = "晴岚"
            #expect(browser.comparison.reference == nil && browser.index == 0)
            await browser.comparison.pin(first, image: image, turns: 0, in: browser)
            #expect(browser.comparison.reference == nil)
        }
    }

    @Test func comparisonSnapshotHasABoundedPixelCost() async throws {
        let context = try #require(
            CGContext(
                data: nil, width: 4096, height: 2048, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let original = try #require(context.makeImage())
        let snapshot = try #require(await PhotoComparison.snapshot(original))
        #expect(snapshot.width == 2048 && snapshot.height == 1024)
        #expect(snapshot.bytesPerRow * snapshot.height <= 16 * 1024 * 1024)
        #expect(original.width == 4096)
    }
}
