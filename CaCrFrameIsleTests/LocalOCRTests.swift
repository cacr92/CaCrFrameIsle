import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import CaCrFrameIsle

struct LocalOCRTests {
    @Test func blankImageReturnsNoTextAndCancelledTaskExits() async throws {
        let blank = try bitmap { _ in }
        #expect(await LocalTextRecognizer.recognize(blank).isEmpty)
        #expect(await LocalTextRecognizer.text(blank).isEmpty)
        let task = Task { await LocalTextRecognizer.text(blank) }
        task.cancel()
        #expect(await task.value.isEmpty)
    }

    @Test func recognizesRenderedEnglishTextLocally() async throws {
        let image = try bitmap { context in
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 640, height: 160))
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 72, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
            ]
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: "HELLO", attributes: attributes))
            context.textPosition = CGPoint(x: 60, y: 50)
            CTLineDraw(line, context)
        }
        let lines = await LocalTextRecognizer.recognize(image)
        let text = lines.map(\.text).joined(separator: " ").uppercased()
        #expect(text.contains("HELLO"))
    }
}

private func bitmap(_ draw: (CGContext) -> Void) throws -> CGImage {
    let context = try #require(
        CGContext(
            data: nil, width: 640, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 640, height: 160))
    draw(context)
    return try #require(context.makeImage())
}
