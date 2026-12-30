import AVFoundation
import UniformTypeIdentifiers

enum MovieEngine: String, CaseIterable {
    case automatic = "自动选择"
    case native = "AVFoundation"
    case mpv = "libmpv"

    static let extraTypes = ["mkv", "webm", "avi", "flv", "wmv", "m2ts", "mts", "ts", "ogv", "vob", "divx"]
    static var fileTypes: [UTType] { [.movie] + extraTypes.compactMap { UTType(filenameExtension: $0) } }

    static func mediaKind(_ url: URL, type: UTType) -> MediaKind? {
        guard url.pathExtension.lowercased() != "ts" || !type.conforms(to: .sourceCode) else { return nil }
        return prefersMPV(url) ? .movie : MediaKind(type)
    }

    static func prefersMPV(_ url: URL) -> Bool {
        extraTypes.contains(url.pathExtension.lowercased())
    }
}

/// 保持原文件及所在目录的授权。只在受支持、可读的本地媒体之间选择内核。
struct MovieSource: Sendable {
    let asset: AVURLAsset
    let file: MediaFile
    let folder: MediaFile?
    var native: Bool
    var length: Double
    var fileVersion: MediaItem.PreviewID?
    var chapterLocales: [Locale]?

    var stillCurrent: Bool {
        guard let fileVersion else { return true }
        return (try? fileVersion.checking(MediaFile.localSize)(file.url)) != nil
    }

    static func probe(
        _ item: MediaItem, source: MediaFile, checking: @escaping MediaFile.Probe
    ) async throws -> (MovieSource, MediaFile.Details) {
        let state = await item.cloud.availability(item.url)
        guard state.readable else {
            throw state == .notDownloaded ? MediaFile.CloudError.notDownloaded : .unknown
        }
        try Task.checkCancellation()
        guard source.url == item.url else { throw MediaFile.PreviewFailure.unreadable }
        let current = try source.snapshot(cloud: item.cloud, probe: checking)
        let version = current.version
        let size = current.bytes
        guard size > 0 else { throw MediaFile.PreviewFailure.incomplete }
        let asset = AVURLAsset(url: item.url)
        var details = MediaFile.Details(bytes: size, modified: version.modified)
        var native = false
        var locales: [Locale]?
        if !MovieEngine.prefersMPV(item.url), let result = try? await MediaFile.movieProperties(asset) {
            details.duration = result.duration
            details.width = result.size.flatMap { Int(exactly: $0.width.rounded()) }
            details.height = result.size.flatMap { Int(exactly: $0.height.rounded()) }
            native = await canDecode(asset, video: result.video)
            try Task.checkCancellation()
            if native { locales = try? await asset.load(.availableChapterLocales) }
        }
        try Task.checkCancellation()
        // 加载轨道和选择内核时，原路径可能已被同名文件替换。
        guard try version.checking(checking)(item.url) == size else { throw MediaFile.PreviewFailure.unreadable }
        let input = MovieSource(
            asset: asset, file: source, folder: item.folderAccess, native: native, length: details.duration ?? 0,
            fileVersion: version, chapterLocales: locales)
        return (input, details)
    }

    private static func canDecode(_ asset: AVURLAsset, video: AVAssetTrack) async -> Bool {
        guard (try? await video.load(.isDecodable)) == true, !Task.isCancelled else { return false }
        // 有画面但系统解不了首条音轨时也优先选择 libmpv，避免无声播放。
        if let audio = try? await asset.loadTracks(withMediaType: .audio).first {
            return (try? await audio.load(.isDecodable)) == true
        }
        return true
    }
}

extension MediaFile {
    struct MovieProperties {
        let duration: Double
        let size: CGSize?
        let video: AVAssetTrack
    }

    static func movieProperties(_ asset: AVURLAsset) async throws -> MovieProperties {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let (playable, duration) = try await asset.load(.isPlayable, .duration)
            try Task.checkCancellation()
            guard playable, duration.seconds.isFinite, duration.seconds > 0,
                let track = try await asset.loadTracks(withMediaType: .video).first
            else { throw PreviewFailure.unplayable }
            try Task.checkCancellation()
            let dimensions = try? await track.load(.naturalSize, .preferredTransform)
            let display = dimensions.map { CGRect(origin: .zero, size: $0.0).applying($0.1).size }
            return MovieProperties(duration: duration.seconds, size: display, video: track)
        } onCancel: {
            asset.cancelLoading()
        }
    }
}
