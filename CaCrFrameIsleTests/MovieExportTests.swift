import AVFoundation
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import CaCrFrameIsle

struct MovieExportTests {
    @MainActor @Test func exportUsesSteppedFrameBeforeNextProgressTick() async throws {
        let viewer = ViewerTests()
        let url = try viewer.filmURL("UHD", "mp4")
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let movie = MoviePlayback()
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        defer { movie.stop() }
        let player = try #require(movie.player)
        try await viewer.waitForMovie { movie.ready }
        movie.seek(to: 1)
        try await viewer.waitForMovie { !movie.seeking && abs(player.currentTime().seconds - 1) < 0.01 }

        // 不挂载进度视图，确定性地停在下一次周期回调之前。移动色块可以区分相邻两帧。
        let previous = player.currentTime()
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let last = try await generator.image(at: previous)
        movie.step(forward: true)
        try await viewer.waitForMovie { player.currentTime().seconds > previous.seconds + 0.02 }
        let displayed = player.currentTime()
        try #require(movie.position == 1 && !movie.playing)
        let next = try await generator.image(at: displayed)
        try await checkExport(movie, at: displayed, previous: last.image, reference: next.image, in: directory)

        movie.advance(displayed.seconds)
        movie.step(forward: false)
        try await viewer.waitForMovie { player.currentTime().seconds < displayed.seconds - 0.02 }
        let backward = player.currentTime()
        let earlier = try await generator.image(at: backward)
        try await checkExport(movie, at: backward, previous: next.image, reference: earlier.image, in: directory)
    }

    @MainActor private func checkExport(
        _ movie: MoviePlayback, at displayed: CMTime, previous: CGImage, reference: CGImage, in directory: URL
    ) async throws {
        movie.exportFrame(directory: directory)
        await movie.exportTask?.value
        let exported = try #require(movie.exportedFrame)
        let source = try #require(CGImageSourceCreateWithURL(exported as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let expected = try tealEdge(reference)
        let previousEdge = try tealEdge(previous)
        try #require(previousEdge != expected)
        let edge = try tealEdge(image)
        #expect(edge == expected)
        let milliseconds = Int((displayed.seconds * 1000).rounded())
        #expect(exported.lastPathComponent.hasPrefix("UHD-\(milliseconds)-"))
        #expect(!movie.exportingFrame && !movie.playing)
    }

    @MainActor @Test func exportKeepsLatestSeekAndCancelsWhenMovieChanges() async throws {
        let viewer = ViewerTests()
        let url = try viewer.filmURL("Tracks", "mp4")
        let other = try viewer.filmURL("UHD", "mp4")
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let movie = MoviePlayback()
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        defer { movie.stop() }
        try await viewer.waitForMovie { movie.ready }
        movie.seek(to: 1)
        movie.seek(to: 6)
        try #require(movie.seeking && movie.target == 6)
        movie.exportFrame(directory: directory)
        movie.seek(to: 9)
        await movie.exportTask?.value
        let file = try #require(movie.exportedFrame)
        #expect(file.lastPathComponent.hasPrefix("Tracks-6000-"))
        try await viewer.waitForMovie { !movie.seeking && abs(movie.mediaTime - 9) < 0.01 }

        movie.exportFrame(directory: directory)
        let pending = try #require(movie.exportTask)
        movie.prepare(AVURLAsset(url: other), source: MediaFile(other), folder: nil)
        await pending.value
        #expect(pending.isCancelled && movie.exportedFrame == nil && !movie.exportingFrame)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == [file.lastPathComponent])
    }

    private func tealEdge(_ image: CGImage) throws -> Int {
        let row = try #require(
            image.cropping(to: CGRect(x: 0, y: image.height / 2, width: image.width, height: 1)))
        let pixels = NSBitmapImageRep(cgImage: row)
        return try #require(
            (0..<pixels.pixelsWide).first { index in
                guard let color = pixels.colorAt(x: index, y: 0)?.usingColorSpace(.sRGB) else { return false }
                return color.redComponent < 0.55 && color.greenComponent > 0.55 && color.blueComponent > 0.55
            })
    }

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
        let sourceURL = try ViewerTests().filmURL("UHD", "mp4")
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
        #expect(image.width == 512 && image.height == 288)
        #expect(try Data(contentsOf: sourceURL) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Exports"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path).count == 1)
    }

    @MainActor @Test func exportKeepsSmallSourcePixelsWithoutChangingCoverSize() async throws {
        let url = try ViewerTests().filmURL("Tracks", "mp4")
        let original = try Data(contentsOf: url)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let movie = MovieSource(
            asset: AVURLAsset(url: url), file: MediaFile(url), folder: nil, native: true, length: 12)
        let native = await MovieFrameExporter.export(
            source: movie, time: 1, preferNative: true, directory: directory)
        let capped = await MovieFrameExporter.export(
            source: movie, time: 1, maxPixel: 512, directory: directory)
        let standard = await MovieFrameExporter.export(source: movie, time: 1, directory: directory)
        for output in [native, capped, standard] {
            let file = try #require(output)
            let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == 160)
            #expect(image.height == 90)
        }
        let cover = try #require(await MovieStills.shared.sample(url, version: nil)?.image)
        #expect(cover.width == 256 && cover.height == 144)
        #expect(try Data(contentsOf: url) == original)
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
