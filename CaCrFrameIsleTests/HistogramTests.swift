import SwiftUI
import Testing
@testable import CaCrFrameIsle

extension ViewerTests {
    @Test func photoInspectorShowsPreviewDistributionOnlyOnDemand() async throws {
        let url = try ViewerFixtures.file("01-photo.png")
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let result = try await MediaFile(url).loadPreview()
        var details = result.details
        details.modified = Date(timeIntervalSince1970: 1_700_000_000)
        guard case .photo(let image) = result.preview else {
            Issue.record("缺少照片预览")
            return
        }
        let model = PreviewHistogram()
        let inspector = MediaInfoView(item: item, details: details, preview: image, histogram: model)
        try await withHostedWindow(
            inspector.background(Color(nsColor: .windowBackgroundColor)),
            size: NSSize(width: 320, height: 740), appearance: .aqua
        ) { _, host in
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(400))
            try #require(!model.expanded && model.bins == nil)
            model.expanded = true
            let deadline = ContinuousClock.now + .seconds(5)
            while model.bins == nil && ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(25))
            }
            try #require(model.sampled == ObjectIdentifier(image))
            try await Task.sleep(for: .milliseconds(350))
            try recordLayout(host, name: "Brightness.png")
            model.expanded = false
            #expect(model.bins == nil && model.sampled == nil)
        }
    }
}

extension PreviewTests {
    private func sampleImage(_ colors: [CGColor], width: Int = 1, height: Int = 1) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: width * colors.count, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setBlendMode(.copy)
        for (index, color) in colors.enumerated() {
            context.setFillColor(color)
            context.fill(CGRect(x: index * width, y: 0, width: width, height: height))
        }
        return try #require(context.makeImage())
    }

    @MainActor @Test func lateHistogramCannotReplaceClearedOrNewerResults() async throws {
        enum Change: CaseIterable { case disappear, reopen, supersede, cancel }
        let dark = try sampleImage([CGColor(gray: 0, alpha: 1)])
        let light = try sampleImage([CGColor(gray: 1, alpha: 1)])
        for change in Change.allCases {
            let model = PreviewHistogram()
            model.expanded = true
            let started = AsyncStream<Void>.makeStream()
            let resume = AsyncStream<Void>.makeStream()
            defer { resume.continuation.finish() }
            let previous = Task {
                defer { started.continuation.finish() }
                await model.update(dark) { image in
                    let result = await PreviewHistogram.fullHistogram(image)
                    started.continuation.yield()
                    for await _ in resume.stream { break }
                    return result
                }
            }
            var events = started.stream.makeAsyncIterator()
            let event: Void? = await events.next()
            try #require(event != nil)
            #expect(model.bins == nil && model.histogram == nil && model.sampled == nil)
            switch change {
            case .disappear: model.clear()
            case .reopen:
                model.expanded = false
                model.expanded = true
            case .supersede: await model.update(light)
            case .cancel: previous.cancel()
            }
            resume.continuation.finish()
            await previous.value
            if change == .supersede {
                #expect(model.sampled == ObjectIdentifier(light) && model.histogram?.clippedHigh == 1)
                #expect(model.bins?.last == 1 && model.bins == model.histogram?.bins)
            } else {
                #expect(model.bins == nil && model.histogram == nil && model.sampled == nil)
            }
        }
    }

    @Test func histogramRejectsTransparentPixelsAndUnpremultipliesVisibleColors() async throws {
        // 以精确的 sRGB 预乘字节给出期望值，避免设备颜色在写入样本时发生色彩转换。
        let rgba = Data([
            0, 0, 0, 0, 0, 0, 0, 255,
            128, 128, 128, 128, 255, 255, 255, 255,
            255, 0, 0, 255, 128, 0, 0, 128,
            0, 255, 0, 255, 0, 0, 255, 255,
            20, 40, 96, 128,  // 亮度 79，逐通道取整会误入下一档。
        ])
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try #require(CGDataProvider(data: rgba as CFData))
        let flags = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let image = try #require(
            CGImage(
                width: 9, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 36,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: flags), provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let histogram = try #require(await PreviewHistogram.fullHistogram(image))
        let bins = histogram.bins
        #expect(histogram.visiblePixels == 8)
        try #require(bins.count == 64)
        var expected = [Int](repeating: 0, count: 64)
        expected[0] = 1
        expected[63] = 2
        expected[13] = 2
        expected[19] = 1
        expected[45] = 1
        expected[4] = 1
        #expect(bins == expected)
        let transparent = try sampleImage([CGColor(gray: 0, alpha: 0)])
        let transparentResult = try #require(await PreviewHistogram.fullHistogram(transparent))
        let empty = transparentResult.bins
        #expect(transparentResult.visiblePixels == 0)
        #expect(empty.allSatisfy { $0 == 0 })
    }

    @MainActor @Test func failedHistogramCanRetryWithoutReusingOldChannels() async throws {
        let light = try sampleImage([CGColor(gray: 1, alpha: 1)])
        let dark = try sampleImage([CGColor(gray: 0, alpha: 1)])
        let model = PreviewHistogram()
        model.expanded = true
        await model.update(light)
        try #require(model.histogram?.clippedHigh == 1)
        await model.update(dark) { _ in nil }
        #expect(model.sampled == ObjectIdentifier(dark) && model.histogram == nil && model.bins == nil)
        await model.update(dark)
        #expect(model.sampled == ObjectIdentifier(dark) && model.histogram?.clippedLow == 1)
        #expect(model.bins?.first == 1 && model.bins == model.histogram?.bins)
    }

    @MainActor @Test func collapsedAndSupersededHistogramsCannotPublish() async throws {
        let dark = try sampleImage([CGColor(gray: 0, alpha: 1)], width: 1024, height: 512)
        let light = try sampleImage([CGColor(gray: 1, alpha: 1)])
        let model = PreviewHistogram()
        await model.update(dark)
        #expect(model.bins == nil)
        model.expanded = true
        await model.update(dark)
        #expect(model.bins?.first == 160 * 80)
        let cancelled = Task { await model.update(light) }
        cancelled.cancel()
        await cancelled.value
        #expect(model.sampled == ObjectIdentifier(dark))
        let old = Task { await model.update(dark) }
        await Task.yield()
        model.expanded = false
        await old.value
        #expect(model.bins == nil && model.sampled == nil)
        model.expanded = true
        await model.update(light)
        #expect(model.bins?.last == 1 && model.sampled == ObjectIdentifier(light))
        model.clear()
        #expect(model.bins == nil && model.sampled == nil)
    }
}
