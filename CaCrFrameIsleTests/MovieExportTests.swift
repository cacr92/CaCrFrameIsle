import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import CaCrFrameIsle

struct MovieExportTests {
    @MainActor @Test func exportFrameWritesContainerPNGAndKeepsSourceUntouched() async throws {
        let sourceURL = try ViewerTests().filmURL("Tracks", "mp4")
        let original = try Data(contentsOf: sourceURL)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let output = root.appending(path: "Exports")
        defer { try? FileManager.default.removeItem(at: root) }

        let exported = try #require(
            await MovieFrameExporter.export(
                fileURL: sourceURL, time: 1, maxPixel: 512, directory: output))
        #expect(exported.pathExtension == "png")
        #expect(exported.deletingLastPathComponent().standardizedFileURL == output.standardizedFileURL)
        let source = try #require(CGImageSourceCreateWithURL(exported as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(max(image.width, image.height) == 512)
        #expect(try Data(contentsOf: sourceURL) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Exports"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path).count == 1)
    }

    @MainActor @Test func exportRejectsInvalidRequestsAndCancellation() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = try ViewerTests().filmURL("Tracks", "mp4")
        #expect(
            await MovieFrameExporter.export(
                fileURL: sourceURL, time: .nan, maxPixel: 512, directory: directory) == nil)
        #expect(
            await MovieFrameExporter.export(
                fileURL: sourceURL, time: -1, maxPixel: 512, directory: directory) == nil)
        #expect(
            await MovieFrameExporter.export(
                fileURL: sourceURL, time: 1, maxPixel: 0, directory: directory) == nil)
        #expect(
            await MovieFrameExporter.export(
                fileURL: URL(fileURLWithPath: "/tmp/missing-\(UUID()).mp4"), time: 0,
                maxPixel: 512, directory: directory) == nil)
        let task = Task { @MainActor in
            await MovieFrameExporter.export(
                fileURL: sourceURL, time: 1, maxPixel: 512, directory: directory)
        }
        task.cancel()
        #expect(await task.value == nil)
    }
}
