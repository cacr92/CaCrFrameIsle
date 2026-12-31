import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import CaCrFrameIsle

struct RawImageTests {
    @Test func rawMagicRecognizesFormatsWithoutTrustingExtension() {
        #expect(RawImage.isRawHeader(Data("FUJIFILMCCD-RAW 0201".utf8)))
        #expect(RawImage.isRawHeader(Data("IIRO".utf8)))
        #expect(RawImage.isRawHeader(Data("MMOR".utf8)))
        #expect(RawImage.isRawHeader(Data([0x49, 0x49, 0x55, 0x00, 0x10])))
        #expect(RawImage.isRawHeader(Data("FOVb".utf8)))
        #expect(RawImage.isRawHeader(cr2Header))
        #expect(RawImage.isRawHeader(cr3Header))
        #expect(RawImage.isRawHeader(dngHeader))
        #expect(RawImage.isRawHeader(tiffWithMake("NIKON CORPORATION")))
        #expect(RawImage.isRawHeader(tiffWithMake("SONY")))
        #expect(!RawImage.isRawHeader(plainTIFF))
        #expect(!RawImage.isRawHeader(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])))
        #expect(!RawImage.isRawHeader(Data([0xFF, 0xD8, 0xFF, 0xE0])))
        #expect(
            !RawImage.isRawHeader(Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63])))
        #expect(
            RawImage.isRawHeader(Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x63, 0x72, 0x78, 0x20])))
    }

    @Test func embeddedJPEGSkipsFalseCandidatesAndPicksLargestPreview() throws {
        let small = try jpegData(width: 320, height: 160, red: 1, green: 0, blue: 0, thumbnail: true)
        let large = try jpegData(width: 1024, height: 512, red: 0, green: 0, blue: 1)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "preview.raf")
        var data = Data("FUJIFILMCCD-RAW 0201".utf8)
        data.append(Data([0xFF, 0xD8, 0xFF, 0x67, 0x61, 0x72]))
        data.append(small)
        data.append(Data(repeating: 0x11, count: 64))
        data.append(large)
        try data.write(to: url)

        let embedded = try #require(RawImage.embeddedPreview(from: url, limit: 4096))
        #expect(embedded.image.width == 1024 && embedded.image.height == 512)
        #expect(embedded.maxPixel == 1024)
        #expect(isNear(embedded.image, red: 0, green: 0, blue: 1))
        let limited = try #require(RawImage.embeddedPreview(from: url, limit: 256))
        #expect(limited.image.width == 256 && limited.image.height == 128)
        #expect(limited.maxPixel == 256)
    }

    @Test func embeddedJPEGRejectsBrokenAndOutOfRangeInputs() throws {
        let jpeg = try jpegData(width: 640, height: 320, red: 1, green: 0, blue: 0)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let truncated = root.appending(path: "truncated.raf")
        try (Data("FUJIFILMCCD-RAW ".utf8) + Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 0, count: 64))
            .write(to: truncated)
        #expect(RawImage.embeddedPreview(from: truncated, limit: 1024) == nil)

        let exceeded = root.appending(path: "exceeded.raf")
        var far = Data("FUJIFILMCCD-RAW ".utf8)
        far.append(Data(repeating: 0x11, count: RawImage.scanLimit))
        far.append(jpeg)
        try far.write(to: exceeded)
        #expect(RawImage.embeddedPreview(from: exceeded, limit: 1024) == nil)

        let tooMany = root.appending(path: "many.raf")
        var many = Data("FUJIFILMCCD-RAW ".utf8)
        let fake = Data([0xFF, 0xD8, 0xFF, 0xD9])
        for _ in 0..<RawImage.maxCandidates { many.append(fake) }
        many.append(jpeg)
        try many.write(to: tooMany)
        #expect(RawImage.embeddedPreview(from: tooMany, limit: 1024) == nil)

        let broken = root.appending(path: "broken.raf")
        var brokenData = Data("FUJIFILMCCD-RAW ".utf8)
        brokenData.append(Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x16]))
        brokenData.append(Data(repeating: 0x22, count: 64))
        try brokenData.write(to: broken)
        #expect(RawImage.embeddedPreview(from: broken, limit: 1024) == nil)
    }

    @MainActor @Test func rawPreviewUsesEmbeddedJPEGAndFallsBackWhenRawDecodeFails() async throws {
        let jpeg = try jpegData(width: 640, height: 320, red: 1, green: 0, blue: 0)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).raf")
        defer { try? FileManager.default.removeItem(at: url) }
        var data = Data("FUJIFILMCCD-RAW 0201".utf8)
        data.append(Data(repeating: 0x11, count: 128))
        data.append(jpeg)
        try data.write(to: url)

        let file = MediaFile(url)
        let loaded = try await file.loadPreview()
        guard case .photo(let image) = loaded.preview else {
            Issue.record("缺少 RAW 预览")
            return
        }
        #expect(image.width == 640 && image.height == 320)
        #expect(loaded.details.width == 640 && loaded.details.height == 320)
        #expect(loaded.pixelLimit == 640)
        #expect(isNear(image, red: 1, green: 0, blue: 0))

        let upgrade = try await file.loadPreview(maxPixel: 1024, rawUpgrade: true)
        guard case .photo(let fallback) = upgrade.preview else {
            Issue.record("缺少 RAW 回退预览")
            return
        }
        #expect(fallback.width == 640 && fallback.height == 320)
        #expect(upgrade.pixelLimit == 640)

        let rawModel = PreviewHistogram()
        rawModel.expanded = true
        await rawModel.update(image, rawSource: file)
        let direct = PreviewHistogram()
        direct.expanded = true
        await direct.update(image)
        let bins = try #require(rawModel.bins)
        #expect(bins == direct.bins)
        #expect(rawModel.sampled == ObjectIdentifier(image))
    }
}

private let cr2Header = Data([0x49, 0x49, 0x2A, 0x00, 0x10, 0x00, 0x00, 0x00, 0x43, 0x52, 0x02, 0x00])
private let cr3Header = Data([
    0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x63, 0x72, 0x78, 0x20, 0x00, 0x00, 0x00, 0x00,
])
private let dngHeader = Data([
    0x49, 0x49, 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00, 0x01, 0x00, 0x12, 0xC6, 0x01, 0x00, 0x04, 0x00,
    0x00, 0x00, 0x01, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
])
private let plainTIFF = Data([
    0x49, 0x49, 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
])

private func le16(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }
private func le32(_ value: UInt32) -> [UInt8] {
    [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)]
}

private func tiffWithMake(_ make: String) -> Data {
    let ascii = Array(make.utf8) + [0]
    let offset = 8 + 2 + 12 + 4
    var data = Data([0x49, 0x49, 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00, 0x01, 0x00])
    data.append(contentsOf: [0x0F, 0x01, 0x02, 0x00] + le32(UInt32(ascii.count)) + le32(UInt32(offset)))
    data.append(contentsOf: [0, 0, 0, 0])
    data.append(contentsOf: ascii)
    return data
}

private func jpegData(
    width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat, thumbnail: Bool = false
) throws -> Data {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let output = NSMutableData()
    let destination = try #require(
        CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil))
    var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.95]
    if thumbnail { options[kCGImageDestinationEmbedThumbnail] = true }
    CGImageDestinationAddImage(destination, image, options as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    return output as Data
}

private func isNear(_ image: CGImage, red: Int, green: Int, blue: Int) -> Bool {
    var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
    guard
        let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(
            data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return false }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let index = ((image.height / 2) * image.width + image.width / 2) * 4
    if red > 0 { return pixels[index] > 200 && pixels[index + 1] < 70 && pixels[index + 2] < 70 }
    if green > 0 { return pixels[index + 1] > 200 && pixels[index] < 70 && pixels[index + 2] < 70 }
    return pixels[index + 2] > 200 && pixels[index] < 70 && pixels[index + 1] < 70
}
