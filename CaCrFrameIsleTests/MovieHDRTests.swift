import AVFoundation
import Foundation
import QuartzCore
import Testing

@testable import CaCrFrameIsle

struct MovieHDRTests {
    @MainActor @Test func bufferSizeRemoves4096CapAndSelectsTenBitEDROutput() {
        let large = FIPlayer.bufferSize(
            request: CGSize(width: 6144, height: 3456), aspect: 16.0 / 9.0)
        #expect(large.width == 6144 && large.height == 3456)
        let rounded = FIPlayer.bufferSize(
            request: CGSize(width: 513, height: 289), aspect: 16.0 / 9.0)
        #expect(rounded.width.truncatingRemainder(dividingBy: 2) == 0)
        #expect(rounded.height.truncatingRemainder(dividingBy: 2) == 0)
        let invalid = FIPlayer.bufferSize(request: CGSize(width: 1920, height: 1080), aspect: 0)
        #expect(invalid == CGSize(width: 2, height: 2))
        #expect(FIPlayer.bufferFormat(hdr: true) == kCVPixelFormatType_64RGBAHalf)
        #expect(FIPlayer.bufferFormat(hdr: false) == kCVPixelFormatType_32BGRA)
        let layer = FIPlayer().surface
        if #available(macOS 26.0, *) {
            #expect(layer.preferredDynamicRange == .high)
        }
    }
}
