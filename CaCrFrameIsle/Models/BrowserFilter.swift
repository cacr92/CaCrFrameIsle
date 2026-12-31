import Foundation

struct BrowserFilter: Equatable, Sendable {
    var query = ""
    var kind: MediaKind?
    var minRating = 0
    var pick: ReviewPick?
    var label: ReviewLabel?

    var normalized: Self {
        Self(
            query: query.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind,
            minRating: min(5, max(0, minRating)), pick: pick, label: label)
    }

    var hasMarks: Bool { minRating > 0 || pick != nil || label != nil }

    func matches(_ item: MediaItem, marks: [URL: ReviewMark]) -> Bool {
        guard kind == nil || kind == item.kind else { return false }
        guard query.isEmpty || item.name.localizedStandardContains(query) else { return false }
        guard hasMarks else { return true }
        let mark = marks[item.url] ?? ReviewMark()
        if minRating > 0, mark.rating < minRating { return false }
        if let pick, mark.pick != pick { return false }
        if let label, mark.label != label { return false }
        return true
    }

    // 在非主执行器上处理大列表，连续输入时及时放弃旧结果。
    func matching(_ items: ArraySlice<MediaItem>, marks: [URL: ReviewMark]) async -> [MediaItem] {
        var result: [MediaItem] = []
        for item in items {
            if Task.isCancelled { break }
            if matches(item, marks: marks) { result.append(item) }
        }
        return result
    }
}
