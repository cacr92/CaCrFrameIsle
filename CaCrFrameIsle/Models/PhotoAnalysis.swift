import CoreGraphics
import Foundation

struct PhotoHistogram: Equatable, Sendable {
    var red: [Int]
    var green: [Int]
    var blue: [Int]
    var luma: [Int]
    var visiblePixels: Int
    var clippedLow: Double
    var clippedHigh: Double

    var bins: [Int] { luma }
}

enum PhotoAnalysis {
    /// 64 级 RGB 与亮度直方图，同时统计完全死黑与过曝像素比例。
    nonisolated static func histogram(_ image: CGImage) -> PhotoHistogram? {
        guard !Task.isCancelled else { return nil }
        let scale = min(1, 160.0 / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let flags = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: flags),
            let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        defer { withExtendedLifetime(context) {} }
        context.setBlendMode(.copy)
        context.interpolationQuality = scale == 1 ? .none : .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var red = [Int](repeating: 0, count: 64)
        var green = [Int](repeating: 0, count: 64)
        var blue = [Int](repeating: 0, count: 64)
        var luma = [Int](repeating: 0, count: 64)
        var visible = 0
        var low = 0
        var high = 0
        for row in 0..<height {
            guard !Task.isCancelled else { return nil }
            for column in 0..<width {
                let point = pixels.advanced(by: row * context.bytesPerRow + column * 4)
                let alpha = Int(point[3])
                guard alpha > 0 else { continue }
                let redValue = min(255, (Int(point[0]) * 255 + alpha / 2) / alpha)
                let greenValue = min(255, (Int(point[1]) * 255 + alpha / 2) / alpha)
                let blueValue = min(255, (Int(point[2]) * 255 + alpha / 2) / alpha)
                red[redValue >> 2] += 1
                green[greenValue >> 2] += 1
                blue[blueValue >> 2] += 1
                // 沿用预览亮度的计算顺序，先加权再消除预乘，避免半透明像素逐通道舍入后跨档。
                let weighted = 2126 * Int(point[0]) + 7152 * Int(point[1]) + 722 * Int(point[2])
                let lightness = min(255, (weighted * 255 + 5000 * alpha) / (10000 * alpha))
                luma[lightness >> 2] += 1
                visible += 1
                if lightness <= 2 { low += 1 }
                if lightness >= 253 { high += 1 }
            }
        }
        guard visible > 0 else {
            return PhotoHistogram(
                red: red, green: green, blue: blue, luma: luma, visiblePixels: 0,
                clippedLow: 0, clippedHigh: 0)
        }
        return PhotoHistogram(
            red: red, green: green, blue: blue, luma: luma, visiblePixels: visible,
            clippedLow: Double(low) / Double(visible), clippedHigh: Double(high) / Double(visible))
    }

    /// 生成过曝、死黑与焦点峰值遮罩：红/蓝标出剪切像素，洋红标出高反差边缘。
    nonisolated static func mask(
        _ image: CGImage, clipping: Bool, peaking: Bool
    ) -> CGImage? {
        guard !Task.isCancelled, clipping || peaking else { return nil }
        let scale = min(1, 320.0 / Double(max(image.width, image.height)))
        let width = max(2, Int((Double(image.width) * scale).rounded()))
        let height = max(2, Int((Double(image.height) * scale).rounded()))
        let flags = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let source = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: flags),
            let input = source.data?.assumingMemoryBound(to: UInt8.self),
            let output = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: flags),
            let out = output.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        source.setBlendMode(.copy)
        source.interpolationQuality = .medium
        source.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        memset(out, 0, width * height * 4)
        func luma(_ column: Int, _ row: Int) -> Int {
            let pixel = input.advanced(by: row * width * 4 + column * 4)
            return (2126 * Int(pixel[0]) + 7152 * Int(pixel[1]) + 722 * Int(pixel[2])) >> 13
        }
        Self.paintMask(input, out, width: width, height: height, clipping: clipping, peaking: peaking, luma: luma)
        return output.makeImage()
    }

    // swiftlint:disable:next function_parameter_count
    private nonisolated static func paintMask(
        _ input: UnsafeMutablePointer<UInt8>, _ out: UnsafeMutablePointer<UInt8>,
        width: Int, height: Int, clipping: Bool, peaking: Bool, luma: (Int, Int) -> Int
    ) {
        for row in 0..<height {
            for column in 0..<width {
                let sourcePixel = input.advanced(by: row * width * 4 + column * 4)
                let alpha = Int(sourcePixel[3])
                guard alpha > 0 else { continue }
                let redValue = (Int(sourcePixel[0]) * 255) / alpha
                let greenValue = (Int(sourcePixel[1]) * 255) / alpha
                let blueValue = (Int(sourcePixel[2]) * 255) / alpha
                let target = out.advanced(by: row * width * 4 + column * 4)
                let light = (2126 * redValue + 7152 * greenValue + 722 * blueValue) / 10000
                if clipping, light >= 253 {
                    target[0] = 255; target[1] = 40; target[2] = 30; target[3] = 220
                    continue
                }
                if clipping, light <= 2 {
                    target[0] = 30; target[1] = 90; target[2] = 255; target[3] = 220
                    continue
                }
                if peaking, column > 0, row > 0, column + 1 < width, row + 1 < height {
                    let gradientX = abs(luma(column + 1, row) - luma(column - 1, row))
                    let gradientY = abs(luma(column, row + 1) - luma(column, row - 1))
                    if gradientX + gradientY > 70 {
                        target[0] = 255; target[1] = 0; target[2] = 200; target[3] = 210
                    }
                }
            }
        }
    }
}
