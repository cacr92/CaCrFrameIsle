import Foundation

/// 仅内存中的惰性本地索引，合并文件名、评分标记、拍摄信息与按需 OCR 文本。
struct LocalSearchIndex: Sendable {
    struct Document: Sendable {
        let url: URL
        let text: String
        let rating: Int
        let label: String
        let pick: Int
    }

    private(set) var documents: [Document] = []

    init(
        items: [MediaItem], marks: [URL: ReviewMark] = [:], metadata: [URL: String] = [:], ocr: [URL: String] = [:]
    ) {
        documents = items.map { item in
            let mark = marks[item.url] ?? ReviewMark()
            let parts = [
                item.name, item.kind.rawValue, metadata[item.url] ?? "", ocr[item.url] ?? "",
                mark.label == .none ? "" : mark.label.rawValue, mark.pick == .none ? "" : mark.pick.title,
            ].filter { !$0.isEmpty }
            return Document(
                url: item.url, text: parts.joined(separator: "\n").lowercased(), rating: mark.rating,
                label: mark.label.rawValue, pick: mark.pick.rawValue)
        }
    }

    func search(
        _ query: String, minRating: Int = 0, label: ReviewLabel? = nil, pick: ReviewPick? = nil
    ) async -> [URL] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var result: [URL] = []
        for document in documents {
            if Task.isCancelled { return [] }
            if document.rating < minRating { continue }
            if let label, document.label != label.rawValue { continue }
            if let pick, document.pick != pick.rawValue { continue }
            if terms.allSatisfy({ document.text.contains($0) }) { result.append(document.url) }
        }
        return result
    }
}
