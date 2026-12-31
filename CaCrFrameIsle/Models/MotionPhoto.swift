import Foundation

/// Live Photo / 运动照片配对：同名实况影片，或照片尾部内嵌的 MP4 片段。
enum MotionPhoto {
    static let tailLimit = 64 * 1024 * 1024
    static let movieExtensions = ["mov", "mp4", "m4v"]

    struct EmbeddedRange: Equatable, Sendable {
        let offset: Int
        let length: Int
    }

    /// 在照片所在目录查找同名实况影片，不扩大目录授权。
    static func pairedMovie(for photo: URL) -> URL? {
        let directory = photo.deletingLastPathComponent()
        let stem = photo.deletingPathExtension().lastPathComponent
        for ext in movieExtensions {
            let candidate = directory.appending(path: "\(stem).\(ext)")
            if candidate != photo, FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            let upper = directory.appending(path: "\(stem).\(ext.uppercased())")
            if FileManager.default.fileExists(atPath: upper.path) { return upper }
        }
        return nil
    }

    /// 仅检查文件尾部 64 MiB 内是否追加了 MP4 容器，不把整张照片读入内存。
    static func embeddedVideoRange(in url: URL, limit: Int = tailLimit) -> EmbeddedRange? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let total = try? handle.seekToEnd(), total > 0 else { return nil }
        let start = total > UInt64(limit) ? total - UInt64(limit) : 0
        guard (try? handle.seek(toOffset: start)) != nil,
            let data = try? handle.readToEnd(), data.count >= 12
        else { return nil }
        let bytes = [UInt8](data)
        var index = 0
        while index + 12 <= bytes.count {
            if let box = box(at: index, in: bytes) {
                return EmbeddedRange(offset: Int(start) + box.0, length: box.1)
            }
            index += 1
        }
        return nil
    }

    private static func box(at index: Int, in bytes: [UInt8]) -> (Int, Int)? {
        guard index + 12 <= bytes.count, bytes[index] == 0, bytes[index + 1] == 0,
            bytes[index + 2] == 0, bytes[index + 3] >= 8
        else { return nil }
        let tag = Array(bytes[(index + 4)..<(index + 8)])
        guard tag == Array("ftyp".utf8) else { return nil }
        let length =
            (Int(bytes[index]) << 24) | (Int(bytes[index + 1]) << 16) | (Int(bytes[index + 2]) << 8)
            | Int(bytes[index + 3])
        return length >= 8 && index + length <= bytes.count ? (index, length) : nil
    }

    /// 将尾部内嵌视频复制到指定容器文件，原照片保持不变。
    static func exportEmbeddedVideo(from photo: URL, to output: URL) -> Bool {
        guard let range = embeddedVideoRange(in: photo),
            let input = try? FileHandle(forReadingFrom: photo)
        else { return false }
        defer { try? input.close() }
        do {
            try input.seek(toOffset: UInt64(range.offset))
            guard let data = try input.read(upToCount: range.length), data.count == range.length else {
                return false
            }
            try FileManager.default.createDirectory(
                at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: output, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// 校验 QuickTime 文件内的 content.identifier（Live Photo 配对键）。
    static func contentIdentifier(in url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        let needle = Data("content.identifier".utf8)
        guard let range = data.range(of: needle) else { return nil }
        let tail = data.subdata(in: range.upperBound..<min(data.count, range.upperBound + 80))
        guard let text = String(data: tail, encoding: .utf8) else { return nil }
        let uuid =
            text.components(
                separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-")).inverted
            )
            .first { $0.count >= 32 } ?? nil
        return uuid
    }
}
