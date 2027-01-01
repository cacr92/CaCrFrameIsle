import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 截帧只导出到应用容器的 Exports 目录，不向用户目录或原文件位置写文件。
enum MovieFrameExporter {
    static let maxPixelLimit = 8192

    static func defaultDirectory() -> URL {
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appending(path: "CaCrFrameIsle/Exports", directoryHint: .isDirectory)
    }

    // 取帧、缩放、PNG 编码和文件操作均不依赖界面状态，沿用调用任务的取消信号。
    @concurrent static func export(
        source: MovieSource? = nil, fileURL: URL? = nil, time: Double, preferNative: Bool = false,
        maxPixel: Int = 7680, directory: URL? = nil,
        finalize: @Sendable (CGImageDestination) -> Bool = { CGImageDestinationFinalize($0) }
    ) async -> URL? {
        guard !Task.isCancelled, let url = source?.file.url ?? fileURL, url.isFileURL,
            time.isFinite, time >= 0, maxPixel > 0
        else { return nil }
        let limit = min(maxPixelLimit, maxPixel)
        var image: CGImage?
        if preferNative, let source, source.native {
            image = await nativeImage(asset: source.asset, time: time, maxPixel: limit)
        }
        if image == nil {
            image = await mpvImage(url: url, time: time, maxPixel: limit)
        }
        guard let image, !Task.isCancelled, source?.stillCurrent ?? true else { return nil }
        let folder = directory ?? defaultDirectory()
        let manager = FileManager.default
        let staging = folder.appending(path: ".\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        } catch {
            return nil
        }
        // 未完成的 ImageIO 目标可能留下临时文件，提交前只在本次导出的目录里写入。
        defer { try? manager.removeItem(at: staging) }
        let temporary = staging.appending(path: "frame.png")
        guard writePNG(image, to: temporary, finalize: finalize), !Task.isCancelled,
            source?.stillCurrent ?? true
        else { return nil }
        let stem = url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "/", with: "_").prefix(40)
        let name = "\(stem)-\(Int((time * 1000).rounded()))-\(UUID().uuidString.prefix(8)).png"
        let output = folder.appending(path: name)
        do {
            try manager.moveItem(at: temporary, to: output)
            return output
        } catch {
            return nil
        }
    }

    private static func writePNG(
        _ image: CGImage, to url: URL, finalize: (CGImageDestination) -> Bool
    ) -> Bool {
        guard
            !Task.isCancelled,
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return !Task.isCancelled && finalize(destination)
    }

    private static func nativeImage(asset: AVAsset, time: Double, maxPixel: Int) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let requested = CMTime(seconds: time, preferredTimescale: 600)
        let generated: CGImage? = await withCheckedContinuation { continuation in
            generator.generateCGImageAsynchronously(for: requested) { image, _, _ in
                continuation.resume(returning: image)
            }
        }
        guard let image = generated else { return nil }
        let longest = max(image.width, image.height)
        guard longest > maxPixel, longest > 0 else { return image }
        let scale = CGFloat(maxPixel) / CGFloat(longest)
        let scaled = CIImage(cgImage: image).transformed(
            by: CGAffineTransform(scaleX: scale, y: scale))
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(
            scaled, from: scaled.extent.integral)
    }

    private static func mpvImage(url: URL, time: Double, maxPixel: Int) async -> CGImage? {
        let cancellation = Progress(totalUnitCount: 1)
        let queue = DispatchQueue(label: "frameisle.movie.export", qos: .userInitiated)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    var duration: Double = 0
                    let image = FICopyMovieExportFrame(
                        url, time, Int32(maxPixel), cancellation, &duration)
                    let valid = !cancellation.isCancelled && duration.isFinite && duration > 0
                    continuation.resume(returning: valid ? image : nil)
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }
}
