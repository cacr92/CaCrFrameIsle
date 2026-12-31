import CoreGraphics
import Foundation
import Testing

@testable import CaCrFrameIsle

struct VideoScopesTests {
    @Test func waveformAndVectorscopeHandleBlackWhiteAndColor() throws {
        let black = try solid(red: 0, green: 0, blue: 0)
        let white = try solid(red: 1, green: 1, blue: 1)
        let red = try solid(red: 1, green: 0, blue: 0)
        let blackWave = try #require(VideoScopes.waveform(black))
        #expect(blackWave.counts.count == VideoScopes.waveformColumns * VideoScopes.waveformLevels)
        let blackLevelTotal = stride(from: 0, to: blackWave.counts.count, by: VideoScopes.waveformLevels)
            .reduce(0) { $0 + blackWave.counts[$1] }
        #expect(blackLevelTotal == VideoScopes.waveformColumns * 64)
        let whiteWave = try #require(VideoScopes.waveform(white))
        let whiteTop = stride(
            from: VideoScopes.waveformLevels - 1, to: whiteWave.counts.count, by: VideoScopes.waveformLevels
        )
        .reduce(0) { $0 + whiteWave.counts[$1] }
        #expect(whiteTop == VideoScopes.waveformColumns * 64)
        let redScope = try #require(VideoScopes.vectorscope(red))
        let whiteScope = try #require(VideoScopes.vectorscope(white))
        #expect(redScope.counts.reduce(0, +) == 32 * 32)
        #expect(redScope.counts != whiteScope.counts)
        #expect((redScope.counts.max() ?? 0) > 0)
    }

    @Test func loudnessFollowsBS1770WithGatingAndTruePeak() throws {
        let rate = 48_000.0
        let empty = VideoScopes.loudness([])
        #expect(empty.integratedLUFS == nil && empty.sampleCount == 0 && empty.truePeak == 0)

        let fullScale = sine(frequency: 997, amplitude: 1, seconds: 1, sampleRate: rate)
        let fullScaleLoudness = VideoScopes.loudness(fullScale, sampleRate: rate)
        #expect(fullScaleLoudness.sampleCount == fullScale.count)
        #expect(abs(try #require(fullScaleLoudness.integratedLUFS) - (-3.01)) < 0.15)
        #expect(abs(fullScaleLoudness.truePeak - 1) < 0.05)

        var gated = sine(frequency: 997, amplitude: 0.1, seconds: 8, sampleRate: rate)
        gated += sine(frequency: 997, amplitude: 0.0031623, seconds: 4, sampleRate: rate)
        let gatedLoudness = try #require(VideoScopes.loudness(gated, sampleRate: rate).integratedLUFS)
        #expect(abs(gatedLoudness - (-23)) < 0.2)

        let short = VideoScopes.loudness(Array(repeating: 0.5, count: 100))
        #expect(short.sampleCount == 100)
        #expect(short.integratedLUFS == nil)
        #expect(short.truePeak > 0.5 && short.truePeak < 0.6)

        let withNaN = VideoScopes.loudness([Float.nan, 0.25, -0.75])
        #expect(withNaN.truePeak >= 0.75 && withNaN.sampleCount == 3)
        #expect(VideoScopes.loudness([0], sampleRate: 0).integratedLUFS == nil)
    }

    @Test func truePeakDetectsIntersampleOvershoot() {
        let rate = 48_000.0
        // 12 kHz at 45 degrees: samples are only ±0.707, while the continuous wave reaches 1.0.
        let interleaved = sine(frequency: 12_000, amplitude: 1, seconds: 0.5, sampleRate: rate, phase: .pi / 4)
        let samplePeak = interleaved.map { abs(Double($0)) }.max() ?? 0
        let measured = VideoScopes.loudness(interleaved, sampleRate: rate)
        #expect(abs(samplePeak - 0.7071) < 0.01)
        #expect(measured.truePeak > 0.95 && measured.truePeak < 1.05)
    }
}

private func sine(
    frequency: Double, amplitude: Double, seconds: Double, sampleRate: Double, phase: Double = 0
) -> [Float] {
    let count = Int(seconds * sampleRate)
    return (0..<count).map { index in
        Float(amplitude * sin(2 * .pi * frequency * Double(index) / sampleRate + phase))
    }
}

private func solid(red: CGFloat, green: CGFloat, blue: CGFloat) throws -> CGImage {
    let context = try #require(
        CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
    return try #require(context.makeImage())
}
