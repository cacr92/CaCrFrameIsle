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

    /// 单声道 BS.1770：K 加权、400 毫秒重叠块、绝对/相对门限与 4 倍过采样真峰值。
    /// 不足 400 毫秒时没有完整门限块，integratedLUFS 为 nil，真峰值仍有效。
    nonisolated static func loudness(_ samples: [Float], sampleRate: Double = 48_000) -> Loudness {
        guard !samples.isEmpty, sampleRate.isFinite, sampleRate > 0 else {
            return Loudness(integratedLUFS: nil, truePeak: 0, sampleCount: 0)
        }
        let values = samples.map { sample in sample.isFinite ? Double(sample) : 0 }
        let truePeak = truePeak(values)
        let blockSize = Int((sampleRate * 0.4).rounded())
        let hopSize = Int((sampleRate * 0.1).rounded())
        guard blockSize > 0, hopSize > 0, values.count >= blockSize else {
            return Loudness(integratedLUFS: nil, truePeak: truePeak, sampleCount: samples.count)
        }

        var filter = KWeighting(sampleRate: sampleRate)
        var prefix = [Double](repeating: 0, count: values.count + 1)
        for index in values.indices {
            let filtered = filter.process(values[index])
            prefix[index + 1] = prefix[index] + filtered * filtered
        }
        var blockEnergies = [Double]()
        blockEnergies.reserveCapacity((values.count - blockSize) / hopSize + 1)
        var start = 0
        while start + blockSize <= values.count {
            let energy = (prefix[start + blockSize] - prefix[start]) / Double(blockSize)
            if energy.isFinite { blockEnergies.append(energy) }
            start += hopSize
        }
        let absoluteGate = pow(10, (-70 + 0.691) / 10)
        let aboveAbsolute = blockEnergies.filter { $0 >= absoluteGate }
        guard !aboveAbsolute.isEmpty else {
            return Loudness(integratedLUFS: nil, truePeak: truePeak, sampleCount: samples.count)
        }
        let absoluteMean = aboveAbsolute.reduce(0, +) / Double(aboveAbsolute.count)
        let relativeGate = max(absoluteGate, absoluteMean * 0.1)
        let gated = aboveAbsolute.filter { $0 >= relativeGate }
        let mean = gated.reduce(0, +) / Double(gated.count)
        let integrated = -0.691 + 10 * log10(mean)
        return Loudness(integratedLUFS: integrated, truePeak: truePeak, sampleCount: samples.count)
    }

    private nonisolated static func truePeak(_ samples: [Double]) -> Double {
        // ITU-R BS.1770-5 Annex 2 的 48 抽头 4 倍过采样插值，按 12 样本滑动历史分四个相位。
        let phases: [[Double]] = [
            [14, 90, -161, 272, -487, 1125, 7964, -838, 390, -218, 122, -68],
            [-239, 240, -424, 730, -1364, 3810, 6388, -1641, 832, -477, 271, -155],
            [-155, 271, -477, 832, -1641, 6388, 3810, -1364, 730, -424, 240, -239],
            [-68, 122, -218, 390, -838, 7964, 1125, -487, 272, -161, 90, 14],
        ].map { $0.map { Double($0) / 8192 } }
        var history = [Double](repeating: 0, count: 12)
        var cursor = 0
        var peak = 0.0
        for sample in samples {
            peak = max(peak, abs(sample))
            history[cursor] = sample
            for phase in phases {
                var value = 0.0
                for tap in 0..<12 {
                    value += phase[tap] * history[(cursor + 12 - tap) % 12]
                }
                peak = max(peak, abs(value))
            }
            cursor = (cursor + 1) % 12
        }
        return peak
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

/// K 加权是 1.68 kHz 高架滤波后接 38 Hz 高通；系数随采样率计算，状态仅属于当前测量。
private struct KWeighting {
    private var shelf: Biquad
    private var highPass: Biquad

    init(sampleRate: Double) {
        let shelfTangent = tan(.pi * 1681.974450955533 / sampleRate)
        let shelfQ = 0.7071752369554196
        let shelfGain = pow(10, 3.999843853973347 / 20)
        let bandGain = pow(shelfGain, 0.4996667741545416)
        let shelfNorm = 1 + shelfTangent / shelfQ + shelfTangent * shelfTangent
        shelf = Biquad(
            feedforward0: (shelfGain + bandGain * shelfTangent / shelfQ + shelfTangent * shelfTangent) / shelfNorm,
            feedforward1: 2 * (shelfTangent * shelfTangent - shelfGain) / shelfNorm,
            feedforward2: (shelfGain - bandGain * shelfTangent / shelfQ + shelfTangent * shelfTangent) / shelfNorm,
            feedback1: 2 * (shelfTangent * shelfTangent - 1) / shelfNorm,
            feedback2: (1 - shelfTangent / shelfQ + shelfTangent * shelfTangent) / shelfNorm
        )
        let passTangent = tan(.pi * 38.13547087602444 / sampleRate)
        let passQ = 0.5003270373238773
        let passNorm = 1 + passTangent / passQ + passTangent * passTangent
        highPass = Biquad(
            feedforward0: 1,
            feedforward1: -2,
            feedforward2: 1,
            feedback1: 2 * (passTangent * passTangent - 1) / passNorm,
            feedback2: (1 - passTangent / passQ + passTangent * passTangent) / passNorm
        )
    }

    mutating func process(_ input: Double) -> Double {
        highPass.process(shelf.process(input))
    }
}

private struct Biquad {
    let feedforward0: Double
    let feedforward1: Double
    let feedforward2: Double
    let feedback1: Double
    let feedback2: Double
    private var state1 = 0.0
    private var state2 = 0.0

    mutating func process(_ input: Double) -> Double {
        let output = feedforward0 * input + state1
        state1 = feedforward1 * input - feedback1 * output + state2
        state2 = feedforward2 * input - feedback2 * output
        return output
    }
}
