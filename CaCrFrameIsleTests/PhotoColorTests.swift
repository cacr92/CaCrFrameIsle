import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import CaCrFrameIsle

struct PhotoColorTests {
    @Test func displaySpacesKeepWideGamutAndHDRRange() {
        let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)
        #expect(PhotoDisplayColor.isWideGamut(displayP3))
        #expect(!PhotoDisplayColor.isWideGamut(srgb))
        #expect(PhotoDisplayColor.outputSpace(for: displayP3).name == CGColorSpace.extendedLinearDisplayP3)
        #expect(PhotoDisplayColor.outputSpace(for: srgb).name == CGColorSpace.extendedLinearSRGB)
        let pqSpace = CGColorSpace(name: CGColorSpace.displayP3_PQ)
        let hlg = CGColorSpace(name: CGColorSpace.displayP3_HLG)
        #expect(PhotoDisplayColor.isHDR(pqSpace) && PhotoDisplayColor.isHDR(hlg))
        #expect(!PhotoDisplayColor.isHDR(srgb))
    }

    @Test func hdrRenderPreservesValuesAboveOne() throws {
        let space = PhotoDisplayColor.linearSRGB
        let color = try #require(CIColor(red: 2, green: 0, blue: 0, colorSpace: space))
        let image = CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        let output = try #require(
            PhotoDisplayColor.render(
                image, from: image.extent, colorSpace: space, extended: true))
        #expect(output.width == 4 && output.height == 4)
        #expect(output.bitsPerComponent == 16)
        #expect(output.bitmapInfo.contains(.floatComponents))
        #expect(output.colorSpace?.name == CGColorSpace.extendedLinearSRGB)
        let sample = try floatSample(output, space: space)
        #expect(sample.red > 1.5 && sample.green < 0.1 && sample.blue < 0.1)
    }

    @Test func averageUsesLinearLight() throws {
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let pixels = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
        pixels[0] = 0
        pixels[1] = 0
        pixels[2] = 0
        pixels[3] = 255
        pixels[4] = 255
        pixels[5] = 255
        pixels[6] = 255
        pixels[7] = 255
        let source = CIImage(cgImage: try #require(context.makeImage()))
        let average = try #require(CIFilter(name: "CIAreaAverage"))
        average.setValue(source, forKey: kCIInputImageKey)
        average.setValue(CIVector(cgRect: source.extent), forKey: kCIInputExtentKey)
        let output = try #require(average.outputImage)
        let rendered = try #require(
            PhotoDisplayColor.render(
                output, from: output.extent.integral, colorSpace: PhotoDisplayColor.linearSRGB,
                extended: false))
        let sample = try byteSample(rendered)
        #expect(sample.red > 170 && sample.red < 205)
    }

    @Test func displayP3TileKeepsExtendedLinearColorSpaceAndSixteenBits() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let displayP3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(
            CGContext(
                data: nil, width: 2200, height: 1200, bitsPerComponent: 8, bytesPerRow: 0,
                space: displayP3, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2200, height: 1200))
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))

        let source = PhotoTileSource(
            file: MediaFile(url), expected: nil, pixelSize: CGSize(width: 2200, height: 1200))
        let tile = try #require(await source.tile(column: 0, row: 0))
        #expect(tile.colorSpace?.name == CGColorSpace.extendedLinearDisplayP3)
        #expect(tile.bitsPerComponent == 16)
        #expect(tile.width == 1024 && tile.height == 1024)
        let sample = try byteSample(tile)
        #expect(sample.red > 200 && sample.green < 80 && sample.blue < 80)
    }
}

private struct RGBSample {
    let red: Int
    let green: Int
    let blue: Int
}

private struct FloatSample {
    let red: Float
    let green: Float
    let blue: Float
}

private func byteSample(_ image: CGImage) throws -> RGBSample {
    var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(
            data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let index = ((image.height / 2) * image.width + image.width / 2) * 4
    return RGBSample(red: Int(pixels[index]), green: Int(pixels[index + 1]), blue: Int(pixels[index + 2]))
}

private func floatSample(
    _ image: CGImage, space: CGColorSpace
) throws -> FloatSample {
    let flags =
        CGBitmapInfo.floatComponents.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        | CGBitmapInfo.byteOrder32Little.rawValue
    let context = try #require(
        CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 32,
            bytesPerRow: image.width * 16, space: space, bitmapInfo: flags))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let values = try #require(context.data?.assumingMemoryBound(to: Float.self))
    let index = ((image.height / 2) * image.width + image.width / 2) * 4
    return FloatSample(red: values[index], green: values[index + 1], blue: values[index + 2])
}
