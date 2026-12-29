import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import CaCrFrameIsle

struct MediaFileTests {
    @Test func failedImageReadOnlyLabelsAnUnexpectedEndAsIncomplete() {
        typealias Failure = MediaFile.PreviewFailure
        #expect(Failure(status: .statusUnexpectedEOF) == .incomplete)
        #expect(Failure(status: .statusUnknownType) == .unknownFormat)
        #expect(Failure(status: .statusInvalidData) == .undecodable)
        #expect(Failure(status: .statusIncomplete) == .undecodable)
        #expect(Failure(status: .statusComplete) == .undecodable)
    }

    @Test func exposureAndInvalidCaptureFields() {
        var details = MediaFile.Details(bytes: 0)
        for denominator in [2, 3, 125, 8000] {
            details.exposure = 1 / Double(denominator)
            #expect(details.exposureText == "1/\(denominator) s")
        }
        for seconds in [0.4, 0.6, 0.8, 1, 1.3, 30] {
            details.exposure = seconds
            #expect(details.exposureText == "\(seconds.formatted()) s")
        }
        for invalid in [0.0, -1, .nan, .infinity, -.infinity] {
            let exif: [CFString: Any] = [
                kCGImagePropertyExifDateTimeOriginal: "  ",
                kCGImagePropertyExifFNumber: invalid,
                kCGImagePropertyExifExposureTime: invalid,
                kCGImagePropertyExifFocalLength: invalid,
                kCGImagePropertyExifISOSpeedRatings: [invalid],
            ]
            details.readImageProperties([kCGImagePropertyExifDictionary: exif])
            #expect(!details.hasCaptureInfo)
            #expect(details.exposureText == nil)
        }
        details.exposure = .leastNonzeroMagnitude
        #expect(details.exposureText?.hasPrefix("1/") == false)
    }

    @Test func signedBiasAndEquivalentFocalLengthStayOptional() {
        var details = MediaFile.Details(bytes: 1)
        func read(_ exif: [CFString: Any]) {
            details.readImageProperties([kCGImagePropertyExifDictionary: exif])
        }
        for bias in [-1.0, 0, 1] {
            read([kCGImagePropertyExifExposureBiasValue: bias])
            #expect(details.hasCaptureInfo)
            #expect(details.exposureBiasText == "\(bias > 0 ? "+" : "")\(bias.formatted()) EV")
        }
        for invalid in [Double.infinity, .nan, -.infinity] {
            read([kCGImagePropertyExifExposureBiasValue: invalid])
            #expect(details.exposureBiasText == nil && !details.hasCaptureInfo)
        }
        for invalid in [0.0, -1, 1.25, .infinity, 65536] {
            read([kCGImagePropertyExifFocalLenIn35mmFilm: invalid])
            #expect(!details.hasCaptureInfo)
        }
        read([kCGImagePropertyExifFocalLenIn35mmFilm: 50])
        #expect(details.hasCaptureInfo && details.equivalentFocalLength == 50)
        read([kCGImagePropertyExifFocalLenIn35mmFilm: 50, kCGImagePropertyExifFocalLength: 50])
        #expect(details.focalLength == 50 && details.equivalentFocalLength == nil)
        read([:])
        #expect(!details.hasCaptureInfo)
    }

    @Test func colorMetadataIsOptionalAndIndependentOfCapture() {
        var details = MediaFile.Details(bytes: 0)
        details.readImageProperties([
            kCGImagePropertyDepth: 16, kCGImagePropertyColorModel: " RGB ",
            kCGImagePropertyProfileName: " Display P3 ", kCGImagePropertyHasAlpha: false,
        ])
        #expect(details.bitDepth == 16 && details.colorModel == "RGB")
        #expect(details.profile == "Display P3" && details.hasAlpha == false)
        #expect(!details.hasCaptureInfo)
        details.readImageProperties([kCGImagePropertyDepth: 0, kCGImagePropertyProfileName: " "])
        #expect(details.profile == nil && details.colorModel == nil)
        #expect(details.bitDepth == nil && details.hasAlpha == nil)
    }

    @Test func formatAndAlphaComeFromTheSource() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try #require(
            CGContext(
                data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let output = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, image, nil)
        try #require(CGImageDestinationFinalize(output))
        let details = try await MediaFile(url).loadPreview(maxPixel: 16).details
        #expect(details.imageType == .png)
        #expect(details.bitDepth == 8 && details.colorModel == "RGB")
        #expect(details.hasAlpha == true && !details.hasCaptureInfo)
    }

    @Test func extendedSensitivityPreservesOrdinaryRatings() {
        func sensitivity(_ rating: Any?, speed: Double? = nil) -> Int? {
            var exif: [CFString: Any] = [kCGImagePropertyExifRecommendedExposureIndex: 1600]
            exif[kCGImagePropertyExifISOSpeedRatings] = rating
            exif[kCGImagePropertyExifISOSpeed] = speed
            var details = MediaFile.Details(bytes: 1)
            details.readImageProperties([kCGImagePropertyExifDictionary: exif])
            return details.iso
        }
        #expect(sensitivity(nil) == nil)
        #expect(sensitivity(800, speed: 1200) == 800)
        #expect(sensitivity([65535], speed: 102400) == 102400)
        #expect(sensitivity([65535]) == 65535)
        #expect(sensitivity([0], speed: 51200) == 51200)
        #expect(sensitivity(nil, speed: 12800) == 12800)
        #expect(sensitivity([Int](), speed: .infinity) == nil)
        #expect(sensitivity(-1, speed: 1.5) == nil)
    }

    // HEIC 编码同步等待 ImageIO 的工作线程，样本生成不继承测试调用方的高优先级。
    private func encodeFixture(_ encode: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .utility).async(qos: .utility, flags: .enforceQoS) {
                continuation.resume(with: Result { try encode() })
            }
        }
    }

    @Test(arguments: [UTType.heic, .tiff])
    func containerPreviewAndDetailsUseTheSamePrimaryImage(_ type: UTType) async throws {
        let suffix = try #require(type.preferredFilenameExtension)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).\(suffix)")
        defer { try? FileManager.default.removeItem(at: url) }
        try await encodeFixture {
            let output = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 2, nil))
            for width in [64, 128] {
                let context = try #require(
                    CGContext(
                        data: nil, width: width, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
                let image = try #require(context.makeImage())
                let properties = [kCGImagePropertyPrimaryImage: width == 128]
                CGImageDestinationAddImage(output, image, properties as CFDictionary)
            }
            try #require(CGImageDestinationFinalize(output))
        }
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        try #require(CGImageSourceGetCount(source) == 2)
        let expectedIndex = type == .heic ? 1 : 0
        try #require(CGImageSourceGetPrimaryImageIndex(source) == expectedIndex)
        let result = try await MediaFile(url).loadPreview()
        guard case let .photo(preview) = result.preview else {
            Issue.record("多图文件应生成静态预览")
            return
        }
        // ImageIO 可缩小 HEIF 主图。两幅图的宽高比分别为 1 和 2，可以独立确认选图与原始尺寸。
        let ratio = expectedIndex + 1
        #expect(preview.width == ratio * preview.height)
        #expect(preview.width <= ratio * 64 && preview.height <= 64)
        #expect(result.details.width == ratio * 64)
        #expect(result.details.height == 64)
        #expect(result.pixelLimit == MediaFile.previewLimit)

        // 96 介于 HEIC 首图和主图长边之间，32 小于两者。两次都应按主图比例缩小。
        for limit in [96, 32] {
            let reduced = try await MediaFile(url).loadPreview(maxPixel: limit)
            guard case .photo(let image) = reduced.preview else {
                Issue.record("多图文件应支持限尺寸预览")
                return
            }
            #expect(image.width == min(64, limit) && image.width == ratio * image.height)
            #expect(reduced.pixelLimit == limit)
            #expect(reduced.details.width == result.details.width)
            #expect(reduced.details.height == result.details.height)
        }
    }

    @Test(arguments: [UTType.heic, .png])
    func smallPhotoUsesSourceSizeForPreviewAndFallback(_ type: UTType) async throws {
        let suffix = try #require(type.preferredFilenameExtension)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).\(suffix)")
        defer { try? FileManager.default.removeItem(at: url) }
        try await encodeFixture {
            let image = try #require(
                CGContext(
                    data: nil, width: 64, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
                    .makeImage())
            let output = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(output, image, nil)
            try #require(CGImageDestinationFinalize(output))
        }
        let original = try Data(contentsOf: url)
        let file = MediaFile(url)
        let full = try await file.loadPreview()
        let reduced = try await file.loadPreview(maxPixel: 48)
        guard case .photo(let preview) = full.preview, case .photo(let small) = reduced.preview else {
            Issue.record("小图应生成预览")
            return
        }
        #expect(preview.width == 64 && preview.height == 96)
        #expect(full.pixelLimit == MediaFile.previewLimit)
        #expect(small.width == 32 && small.height == 48)
        #expect(reduced.details.width == 64 && reduced.details.height == 96)
        let fallback = await ThumbnailRequest(url: url, scale: 4).localPhotoThumbnail()
        #expect(fallback?.width == 64 && fallback?.height == 96)
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func cloudStateKeepsLocalAndUncertainFilesDistinct() async throws {
        #expect(CloudState(ubiquitous: false, status: .notDownloaded) == .local)
        #expect(CloudState(ubiquitous: nil, status: nil) == .local)
        #expect(CloudState(ubiquitous: true, status: nil) == .unknown)
        #expect(CloudState(ubiquitous: true, status: .current) == .current)
        #expect(CloudState(ubiquitous: true, status: .downloaded) == .stale)
        #expect(CloudState(ubiquitous: true, status: .notDownloaded) == .notDownloaded)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jpg")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let remote = MediaItem(url: url, kind: .photo, folderAccess: nil, values: values, cloud: .notDownloaded)
        let current = MediaItem(url: url, kind: .photo, folderAccess: nil, values: values, cloud: .current)
        #expect(remote.id == current.id)
        #expect(remote.previewID != current.previewID)
        #expect(await remote.cloud.canRead(url) == false)
        #expect(await CloudState.local.canRead(url))
        #expect(await current.cloud.availability(url, recheck: { _ in .current }) == .current)
        #expect(await current.cloud.availability(url, recheck: { _ in .unknown }) == .unknown)
        let refresh = MediaItem(url: url, kind: .photo, folderAccess: nil, values: values, cloud: .current)
        #expect(current.previewID == refresh.previewID)
        #expect(current.cloudRevision != refresh.cloudRevision)
        await #expect(throws: MediaFile.CloudError.notDownloaded) {
            _ = try await MediaFile(url).loadPreview(cloud: .notDownloaded)
        }
    }

    @Test func cloudRecheckRequiresPositiveEvidence() async throws {
        #expect(CloudState.rechecked(ubiquitous: nil, status: nil) == .unknown)
        #expect(CloudState.rechecked(ubiquitous: true, status: nil) == .unknown)
        #expect(CloudState.rechecked(ubiquitous: false, status: nil) == .local)
        #expect(CloudState.rechecked(ubiquitous: true, status: .current).readable)
        #expect(CloudState.rechecked(ubiquitous: true, status: .downloaded).readable)
        #expect(!CloudState.rechecked(ubiquitous: true, status: .notDownloaded).readable)
        let missing = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        for state in [CloudState.current, .stale, .unknown] {
            #expect(await state.canRead(missing) == false)
            await #expect(throws: MediaFile.CloudError.unknown) {
                _ = try await MediaFile(missing).loadPreview(cloud: state)
            }
        }
    }

}

extension MediaFileTests {
    @Test func viewportAndBackingScaleChooseBoundedTiers() {
        #expect(MediaFile.pixelLimit(for: 0, scale: 1) == 1024)
        #expect(MediaFile.pixelLimit(for: .nan, scale: 2) == 1024)
        #expect(MediaFile.pixelLimit(for: 720, scale: 1) == 1024)
        #expect(MediaFile.pixelLimit(for: 720, scale: 2) == 1536)
        #expect(MediaFile.pixelLimit(for: 1024, scale: 2) == 2048)
        #expect(MediaFile.pixelLimit(for: 1100, scale: 2) == 3072)
        #expect(MediaFile.pixelLimit(for: 6000, scale: 2) == 4096)
    }

    @Test func onlyRapidChangesBetweenDistinctPhotosUseTheLowestTier() async {
        let decoder = PhotoDecoder()
        let start = ContinuousClock.now
        let first = FileManager.default.temporaryDirectory.appending(path: "1.jpg")
        let second = FileManager.default.temporaryDirectory.appending(path: "2.jpg")
        let initial = await decoder.firstPassLimit(for: first, at: start)
        let quick = await decoder.firstPassLimit(for: second, at: start + .milliseconds(50))
        let repeated = await decoder.firstPassLimit(for: second, at: start + .milliseconds(60))
        let settled = await decoder.firstPassLimit(for: first, at: start + .milliseconds(210))
        let separate = await PhotoDecoder().firstPassLimit(for: second, at: start + .milliseconds(215))
        #expect(initial == 4096 && quick == 1024 && repeated == 4096)
        #expect(settled == 4096 && separate == 4096)
    }

    @Test func firstDecodeFitsBothAxesWithoutUpscaling() {
        let portrait = CGSize(width: 4000, height: 6000)
        let wide = CGSize(width: 2880, height: 1280)
        #expect(MediaFile.fittedPixelLimit(for: portrait, in: wide) == 1536)
        #expect(MediaFile.fittedPixelLimit(for: CGSize(width: 6000, height: 2000), in: wide) == 3072)
        #expect(MediaFile.fittedPixelLimit(for: portrait, in: .zero) == 1024)
        #expect(MediaFile.fittedPixelLimit(for: portrait, in: portrait) == 4096)
        #expect(MediaFile.fittedPixelLimit(for: CGSize(width: 100, height: 80), in: wide) == 1024)
    }

    @Test(arguments: [48, 8192])
    func rotatedPhotoReportsDisplayedDimensions(_ sourceWidth: Int) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try #require(
            CGContext(
                data: nil, width: sourceWidth, height: 32,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let output = try #require(
            CGImageDestinationCreateWithURL(
                url as CFURL,
                UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Test camera"],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2025:01:02 03:04:05",
                kCGImagePropertyExifISOSpeedRatings: [200],
                kCGImagePropertyExifFNumber: 2.8,
                kCGImagePropertyExifExposureTime: 0.01,
                kCGImagePropertyExifFocalLength: 50.0,
                kCGImagePropertyExifFocalLenIn35mmFilm: 75,
                kCGImagePropertyExifExposureBiasValue: -0.5,
            ] as [CFString: Any],
        ]
        CGImageDestinationAddImage(output, image, properties as CFDictionary)
        try #require(CGImageDestinationFinalize(output))

        let result = try await MediaFile(url).loadPreview()
        guard case let .photo(preview) = result.preview else {
            Issue.record("Expected a photo")
            return
        }
        try await checkSmallerDecode(url, full: preview, originalHeight: sourceWidth)
        let width = result.details.width
        let height = result.details.height
        #expect(width == 32)
        #expect(height == sourceWidth)
        #expect(preview.height == min(4096, sourceWidth))
        #expect(preview.width == 32 * preview.height / sourceWidth)
        #expect(result.details.hasCaptureInfo)
        #expect(result.details.camera == "Test camera")
        #expect(result.details.captured == "2025:01:02 03:04:05")
        #expect(result.details.iso == 200)
        #expect(result.details.aperture == 2.8)
        #expect(result.details.exposure == 0.01)
        #expect(result.details.focalLength == 50)
        #expect(result.details.equivalentFocalLength == 75)
        #expect(result.details.exposureBias == -0.5)
        let data = try Data(contentsOf: url)
        #expect(result.details.bytes == Int64(data.count))
    }

    private func checkSmallerDecode(_ url: URL, full: CGImage, originalHeight: Int) async throws {
        let file = MediaFile(url)
        let fitted = try await file.loadPreview(viewportPixels: CGSize(width: 2880, height: 1280))
        guard case .photo(let first) = fitted.preview else {
            Issue.record("缺少首图")
            return
        }
        #expect(fitted.pixelLimit == (originalHeight > 1024 ? 1536 : 1024))
        #expect(first.height == min(1536, originalHeight))
        #expect(fitted.details.height == originalHeight)
        let decoder = PhotoDecoder()
        let start = ContinuousClock.now
        _ = await decoder.firstPassLimit(for: url.appendingPathExtension("previous"), at: start)
        let quick = await decoder.firstPassLimit(for: url, at: start + .milliseconds(40))
        let smaller = try await file.loadPreview(
            decoder: decoder, maxPixel: quick, viewportPixels: CGSize(width: 2880, height: 1280))
        let capped = try await file.loadPreview(maxPixel: Int.max)
        guard case .photo(let small) = smaller.preview, case .photo(let large) = capped.preview else {
            Issue.record("缺少分档图像")
            return
        }
        #expect(smaller.details.width == 32)
        #expect(smaller.details.height == originalHeight)
        #expect(small.height == min(1024, originalHeight))
        #expect(large.height == full.height)
        if originalHeight > 4096 {
            #expect(small.bytesPerRow * small.height < first.bytesPerRow * first.height)
            #expect(small.bytesPerRow * small.height < full.bytesPerRow * full.height)
            let upgraded = try await file.loadPreview(decoder: decoder, maxPixel: fitted.pixelLimit)
            guard case .photo(let final) = upgraded.preview else {
                Issue.record("快速切换后未能恢复预览")
                return
            }
            #expect(final.height == first.height)
            #expect(upgraded.details.height == smaller.details.height)
        }
    }

    @Test(arguments: ["png", "mp4"])
    func rejectsCorruptFiles(_ ext: String) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).\(ext)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("Invalid media".utf8).write(to: url)
        await #expect(throws: Error.self) {
            _ = try await MediaFile(url).loadPreview()
        }
    }
}
