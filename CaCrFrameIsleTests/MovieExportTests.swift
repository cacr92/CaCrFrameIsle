import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import CaCrFrameIsle

struct MovieExportTests {
    @MainActor @Test func exportEncodesPNGOffMainAndKeepsTheRequestedResolution() async throws {
        let url = try ViewerTests().filmURL("UHD", "mp4")
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let movie = MovieSource(
            asset: AVURLAsset(url: url), file: MediaFile(url), folder: nil, native: true, length: 4)
        for round in 1...3 {
            for width in [160, 3840] {
                let start = ContinuousClock.now
                let pulse = Task { @MainActor in
                    var last = start
                    var longest = Duration.zero
                    repeat {
                        try? await Task.sleep(for: .milliseconds(10))
                        let now = ContinuousClock.now
                        longest = max(longest, now - last)
                        last = now
                    } while !Task.isCancelled
                    return longest
                }
                let result = await MovieFrameExporter.export(
                    source: movie, time: 1, maxPixel: width, directory: directory
                ) { destination in
                    #expect(!Thread.isMainThread)
                    return CGImageDestinationFinalize(destination)
                }
                let elapsed = ContinuousClock.now - start
                pulse.cancel()
                let gap = await pulse.value
                try recordMetrics(
                    "png\(width)trial\(round)", ["elapsed": elapsed / .seconds(1), "gap": gap / .seconds(1)])
                let output = try #require(result)
                let source = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
                let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
                #expect(image.width == width && image.height == width * 9 / 16)
                try FileManager.default.removeItem(at: output)
            }
        }
    }

    @MainActor @Test func cancelledOrFailedFinalizationLeavesNoPNG() async throws {
        let url = try ViewerTests().filmURL("Tracks", "mp4")
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let movie = MovieSource(
            asset: AVURLAsset(url: url), file: MediaFile(url), folder: nil, native: true, length: 4)
        let task = Task {
            await MovieFrameExporter.export(
                source: movie, time: 1, preferNative: true, directory: directory
            ) { destination in
                #expect(!Thread.isMainThread)
                let saved = CGImageDestinationFinalize(destination)
                #expect(saved)
                withUnsafeCurrentTask { $0?.cancel() }
                return saved
            }
        }
        let result = await task.value
        #expect(task.isCancelled && result == nil)
        let afterCancellation = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(afterCancellation.isEmpty)
        let failed = await MovieFrameExporter.export(
            source: movie, time: 1, preferNative: true, directory: directory
        ) { _ in false }
        #expect(failed == nil)
        let afterFailure = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(afterFailure.isEmpty)
    }

    @MainActor @Test func sourceChangedDuringEncodingDiscardsTheFrame() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "video.mp4")
        let output = root.appending(path: "Exports")
        try FileManager.default.copyItem(at: ViewerTests().filmURL("Tracks", "mp4"), to: url)
        let item = try #require(MediaLibrary.inspect(url, folder: nil))
        let movie = MovieSource(
            asset: AVURLAsset(url: url), file: MediaFile(url), folder: nil, native: true, length: 4,
            fileVersion: item.previewID)
        try #require(movie.stillCurrent)
        let result = await MovieFrameExporter.export(
            source: movie, time: 1, preferNative: true, directory: output
        ) { destination in
            let saved = CGImageDestinationFinalize(destination)
            #expect(saved)
            do {
                let entries = try FileManager.default.contentsOfDirectory(atPath: output.path)
                #expect(!entries.contains { $0.hasSuffix(".png") })
                try Data("replacement".utf8).write(to: url, options: .atomic)
            } catch {
                Issue.record(error)
            }
            return saved
        }
        #expect(!movie.stillCurrent && result == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }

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
