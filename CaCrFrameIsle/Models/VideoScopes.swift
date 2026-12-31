import CoreGraphics
import Foundation

/// 视频监看数据：波形、矢量示波器与响度，仅在用户请求时计算。
struct VideoScopes: Sendable {
    static let waveformColumns = 64
    static let waveformLevels = 32
    static let vectorscopeSize = 64

    struct Waveform: Equatable, Sendable {
        /// 每列 32 级亮度计数，行优先（column * levels + level）。
        let counts: [Int]
        var columnCount: Int { VideoScopes.waveformColumns }
        var levelCount: Int { VideoScopes.waveformLevels }
    }

    struct Vectorscope: Equatable, Sendable {
        /// 64×64 色度平面计数，绕中心为中性色。
        let counts: [Int]
    }

    struct Loudness: Equatable, Sendable {
        let integratedLUFS: Double?
        let truePeak: Double
        let sampleCount: Int
    }

    nonisolated static func waveform(_ image: CGImage) -> Waveform? {
        guard let grid = rgbaGrid(image, columns: waveformColumns, rows: 64) else { return nil }
        var counts = [Int](repeating: 0, count: waveformColumns * waveformLevels)
        for column in 0..<waveformColumns {
            for row in 0..<64 {
                let offset = (row * waveformColumns + column) * 4
                let light =
                    (2126 * Int(grid[offset]) + 7152 * Int(grid[offset + 1]) + 722 * Int(grid[offset + 2]))
                    / 10000
                let level = min(waveformLevels - 1, light * waveformLevels / 256)
                counts[column * waveformLevels + level] += 1
            }
        }
        return Waveform(counts: counts)
    }

    nonisolated static func vectorscope(_ image: CGImage) -> Vectorscope? {
        guard let grid = rgbaGrid(image, columns: 32, rows: 32) else { return nil }
        var counts = [Int](repeating: 0, count: vectorscopeSize * vectorscopeSize)
        for index in stride(from: 0, to: grid.count, by: 4) {
            let red = Double(grid[index]) / 255
            let green = Double(grid[index + 1]) / 255
            let blue = Double(grid[index + 2]) / 255
            let blueChroma = -0.168736 * red - 0.331264 * green + 0.5 * blue
            let redChroma = 0.5 * red - 0.418688 * green - 0.081312 * blue
            let column = min(vectorscopeSize - 1, max(0, Int((blueChroma + 0.5) * Double(vectorscopeSize))))
            let row = min(vectorscopeSize - 1, max(0, Int((redChroma + 0.5) * Double(vectorscopeSize))))
            counts[row * vectorscopeSize + column] += 1
        }
        return Vectorscope(counts: counts)
    }

    nonisolated static func loudness(_ samples: [Float], sampleRate: Double = 48_000) -> Loudness {
        guard !samples.isEmpty, sampleRate > 0 else {
            return Loudness(integratedLUFS: nil, truePeak: 0, sampleCount: 0)
        }
        var sumSquares = 0.0
        var peak = 0.0
        for sample in samples {
            let value = Double(sample.isFinite ? sample : 0)
            sumSquares += value * value
            peak = max(peak, abs(value))
        }
        let mean = sumSquares / Double(samples.count)
        let lufs = mean > 0 ? -0.691 + 10 * log10(mean) : nil
        return Loudness(integratedLUFS: lufs, truePeak: peak, sampleCount: samples.count)
    }

    private nonisolated static func rgbaGrid(_ image: CGImage, columns: Int, rows: Int) -> [UInt8]? {
        guard !Task.isCancelled, image.width > 0, image.height > 0,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let data = context.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        context.setBlendMode(.copy)
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        return Array(UnsafeBufferPointer(start: data, count: columns * rows * 4))
    }
}
