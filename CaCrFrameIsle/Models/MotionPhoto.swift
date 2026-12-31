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

    /// 仅检查文件尾部 64 MiB 内追加的完整 MP4：必须从 ftyp 开始、按 box 边界恰好走到文件末尾，
    /// 且包含 moov 与 mdat。只找到 ftyp 或尾部被截断时不返回范围。
    static func embeddedVideoRange(in url: URL, limit: Int = tailLimit) -> EmbeddedRange? {
        guard limit > 0, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let total = try? handle.seekToEnd(), total > 0, total <= UInt64(Int.max) else { return nil }
        let limit = UInt64(min(limit, Int.max))
        let start = total > limit ? total - limit : 0
        guard (try? handle.seek(toOffset: start)) != nil,
            let data = try? handle.readToEnd(), data.count >= 24
        else { return nil }
        let bytes = [UInt8](data)
        guard let movieStart = movieStart(in: bytes) else { return nil }
        return EmbeddedRange(
            offset: Int(start) + movieStart,
            length: bytes.count - movieStart
        )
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

    /// 只从顶级非 mdat 容器读取 QuickTime content.identifier，并要求合法的 UUID 文本。
    static func contentIdentifier(in url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        let bytes = [UInt8](data)
        guard let boxes = boxes(in: bytes, from: 0) else { return nil }
        let needle = Array("content.identifier".utf8)
        for box in boxes where box.type != "mdat" {
            let payloadStart = box.start + box.headerLength
            guard box.end - payloadStart >= needle.count else { continue }
            var index = payloadStart
            while index + needle.count <= box.end {
                let matches = bytes[index..<(index + needle.count)].elementsEqual(needle)
                if matches, let value = identifier(in: bytes, from: index + needle.count, end: box.end) {
                    return value
                }
                index += 1
            }
        }
        return nil
    }

    private struct Box {
        let type: String
        let start: Int
        let headerLength: Int
        let end: Int
    }

    private static func movieStart(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 24 else { return nil }
        let marker = Array("ftyp".utf8)
        var index = 4
        while index + 4 <= bytes.count {
            guard bytes[index..<(index + 4)].elementsEqual(marker) else {
                index += 1
                continue
            }
            let start = index - 4
            if let parsed = boxes(in: bytes, from: start), parsed.first?.type == "ftyp" {
                let playable = parsed.contains { $0.type == "moov" } && parsed.contains { $0.type == "mdat" }
                if playable { return start }
            }
            index += 4
        }
        return nil
    }

    /// 严格解析从 start 到文件末尾的顶级 box 链；size==0 表示延伸到末尾。
    private static func boxes(in bytes: [UInt8], from start: Int) -> [Box]? {
        guard start >= 0, start < bytes.count else { return nil }
        var result = [Box]()
        var position = start
        while position < bytes.count {
            guard bytes.count - position >= 8,
                let type = String(bytes: bytes[(position + 4)..<(position + 8)], encoding: .ascii)
            else { return nil }
            let compactSize = readUInt32(bytes, at: position)
            let headerLength: Int
            let length: UInt64
            if compactSize == 1 {
                guard bytes.count - position >= 16 else { return nil }
                headerLength = 16
                length = readUInt64(bytes, at: position + 8)
            } else if compactSize == 0 {
                headerLength = 8
                length = UInt64(bytes.count - position)
            } else {
                headerLength = 8
                length = UInt64(compactSize)
            }
            guard length >= UInt64(headerLength), length <= UInt64(bytes.count - position) else {
                return nil
            }
            let end = position + Int(length)
            result.append(Box(type: type, start: position, headerLength: headerLength, end: end))
            position = end
            if compactSize == 0 { break }
        }
        return position == bytes.count && !result.isEmpty ? result : nil
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8
            | UInt32(bytes[offset + 3])
    }

    private static func readUInt64(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        (0..<8).reduce(UInt64(0)) { value, index in
            value << 8 | UInt64(bytes[offset + index])
        }
    }

    private static func identifier(in bytes: [UInt8], from start: Int, end: Int) -> String? {
        let limit = min(end, start + 80)
        var index = start
        while index < limit {
            guard isHex(bytes[index]) else {
                index += 1
                continue
            }
            var cursor = index
            while cursor < limit, isHex(bytes[cursor]) || bytes[cursor] == 45 {
                cursor += 1
            }
            guard let text = String(bytes: bytes[index..<cursor], encoding: .utf8) else {
                index = cursor
                continue
            }
            if text.count == 36, validHyphenatedUUID(text) { return text }
            if text.count == 32, text.allSatisfy({ $0.isHexDigit }) { return hyphenatedUUID(text) }
            index = cursor
        }
        return nil
    }

    private static func validHyphenatedUUID(_ text: String) -> Bool {
        let characters = Array(text)
        guard characters.count == 36 else { return false }
        let hyphenPositions: Set<Int> = [8, 13, 18, 23]
        return characters.enumerated().allSatisfy { offset, character in
            hyphenPositions.contains(offset) ? character == "-" : character.isHexDigit
        }
    }

    private static func hyphenatedUUID(_ text: String) -> String {
        let characters = Array(text)
        return [
            String(characters[0..<8]), String(characters[8..<12]), String(characters[12..<16]),
            String(characters[16..<20]), String(characters[20..<32]),
        ].joined(separator: "-")
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }
}
