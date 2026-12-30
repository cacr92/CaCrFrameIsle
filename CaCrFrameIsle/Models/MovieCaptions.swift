import Foundation

/// 只处理用户明确选择的 UTF-8 纯文本 SRT / WebVTT。不访问字幕中的链接或相邻文件。
struct MovieCaptions: Sendable {
    struct Cue: Sendable {
        let start: Double
        let end: Double
        let text: String
    }

    private static let byteLimit = 4 * 1024 * 1024
    let name: String
    private let cues: [Cue]
    private let latestEnd: [Double]

    static func styled(_ url: URL) async throws -> MediaFile {
        try Task.checkCancellation()
        let access = MediaFile(url)
        guard ["ass", "ssa"].contains(url.pathExtension.lowercased()),
            try MediaFile.localSize(url) <= byteLimit
        else { throw CocoaError(.fileReadTooLarge) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: byteLimit + 1), data.count <= byteLimit,
            let text = String(data: data, encoding: .utf8),
            text.localizedCaseInsensitiveContains("[Events]"),
            text.localizedCaseInsensitiveContains("Dialogue:")
        else { throw CocoaError(.fileReadCorruptFile) }
        return access
    }

    static func read(_ url: URL) async throws -> Self {
        try Task.checkCancellation()
        let access = MediaFile(url)
        defer { withExtendedLifetime(access) {} }
        guard ["srt", "vtt"].contains(url.pathExtension.lowercased()),
            try MediaFile.localSize(url) <= byteLimit
        else { throw CocoaError(.fileReadTooLarge) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: byteLimit + 1), data.count <= byteLimit,
            let text = String(data: data, encoding: .utf8)
        else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return try Self(name: url.lastPathComponent, text: text)
    }

    init(name: String, text: String) throws {
        self.name = name
        var result: [Cue] = []
        var lines: [Substring] = []
        // 逐行切片，避免为大量空行一次性分配数百万个 Substring。
        var remaining = text.drop(while: { $0 == "\u{feff}" })
        while !remaining.isEmpty {
            try Task.checkCancellation()
            let end = remaining.firstIndex(where: \.isNewline) ?? remaining.endIndex
            let line = remaining[..<end]
            remaining = end == remaining.endIndex ? "" : remaining[remaining.index(after: end)...]
            if !line.allSatisfy(\.isWhitespace) {
                if lines.count < 16 { lines.append(line) }
                continue
            }
            guard !lines.isEmpty else { continue }
            if let cue = Self.parse(lines) { result.append(cue) }
            guard result.count <= 50_000 else { throw CocoaError(.fileReadTooLarge) }
            lines.removeAll(keepingCapacity: true)
        }
        if let cue = Self.parse(lines) { result.append(cue) }
        guard result.count <= 50_000 else { throw CocoaError(.fileReadTooLarge) }
        guard !result.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        cues = result.sorted { $0.start < $1.start }
        var latest = 0.0
        latestEnd = cues.map {
            latest = max(latest, $0.end)
            return latest
        }
    }

    private static func parse(_ lines: [Substring]) -> Cue? {
        guard let index = lines.prefix(2).firstIndex(where: { $0.contains("-->") }),
            index + 1 < lines.count, lines[index].utf8.count <= 256
        else { return nil }
        let times = lines[index].split(whereSeparator: \.isWhitespace)
        guard times.count >= 3, times[1] == "-->", let start = seconds(times[0]), let end = seconds(times[2]),
            end > start
        else { return nil }
        let value = lines[(index + 1)...].joined(separator: "\n")
        guard value.utf8.count <= 4096 else { return nil }
        if !value.contains("<") { return Cue(start: start, end: end, text: value) }
        let plain = value.replacingOccurrences(
            of: "</?(?:i|b|u|c|v|font)(?:[ .][^>]{0,128})?>", with: "",
            options: [.regularExpression, .caseInsensitive])
        return Cue(start: start, end: end, text: plain)
    }

    private static func seconds(_ stamp: Substring) -> Double? {
        let parts = stamp.split(omittingEmptySubsequences: false) { $0 == ":" || $0 == "," || $0 == "." }
        guard (3...4).contains(parts.count), let last = parts.last, last.count == 3,
            parts.allSatisfy({ !$0.isEmpty && $0.count <= 4 && $0.allSatisfy(\.isNumber) })
        else { return nil }
        let values = parts.compactMap { Int($0) }
        guard values.count == parts.count else { return nil }
        let offset = values.count - 3
        let hours = offset == 1 ? values[0] : 0
        let minutes = values[offset]
        let seconds = values[offset + 1]
        guard minutes < 60, seconds < 60 else { return nil }
        return Double(hours * 3600 + minutes * 60 + seconds) + Double(values[offset + 2]) / 1000
    }

    /// 跳转后同样按播放时间二分定位。重叠的字幕优先显示最近开始的一条。
    func text(at time: Double) -> String? {
        guard time.isFinite else { return nil }
        var lower = 0
        var upper = cues.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if cues[middle].start <= time { lower = middle + 1 } else { upper = middle }
        }
        while lower > 0 && time < latestEnd[lower - 1] {
            lower -= 1
            if time < cues[lower].end { return cues[lower].text }
        }
        return nil
    }
}
