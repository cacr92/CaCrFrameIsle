import Foundation

/// 一个浏览范围只构建一份索引。只保留文件版本和显示文字，不延长目录授权。
struct MovieCatalog: Sendable {
    struct Row: Identifiable, Sendable {
        let index: Int
        let id: MediaItem.PreviewID
        let key: String
        let name: String
        let folder: String
    }

    enum Selection: Equatable, Sendable {
        case all
        case ordered([String])
        case favorites(Set<String>)
    }

    enum Order: String, CaseIterable, Sendable {
        case original = "默认顺序"
        case name = "文件名"
        case newest = "最新修改"
        case largest = "文件最大"
    }

    struct Filter: Equatable, Sendable {
        var selection = Selection.all
        var query = ""
        var order = Order.original
        var bookmarked: Set<String>?
    }

    let revision: UUID
    private(set) var rows: [Row] = []
    private var offsets: [String: Int] = [:]

    func row(for key: String) -> Row? {
        offsets[key].map { rows[$0] }
    }

    init?(revision: UUID, items: [MediaItem], indices: [Int]) async {
        self.revision = revision
        rows.reserveCapacity(indices.count)
        offsets.reserveCapacity(indices.count)
        for index in indices {
            guard !Task.isCancelled, items.indices.contains(index) else { return nil }
            let item = items[index]
            let key = MovieHistory.key(for: item.previewID)
            if offsets[key] == nil { offsets[key] = rows.count }
            rows.append(
                Row(
                    index: index, id: item.previewID, key: key, name: item.name,
                    folder: item.url.deletingLastPathComponent().lastPathComponent))
        }
    }

    private func selected(_ selection: Selection) -> [Row] {
        switch selection {
        case .all: rows
        case .ordered(let keys): keys.compactMap { row(for: $0) }
        case .favorites(let keys): rows.filter { keys.contains($0.key) }
        }
    }

    func matching(_ filter: Filter) async -> [Row] {
        guard !Task.isCancelled else { return [] }
        let query = filter.query.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = selected(filter.selection)
        if !query.isEmpty || filter.bookmarked != nil {
            var matches: [Row] = []
            // 同一目录的影片通常相邻。只复用本次查询中上一个目录的匹配结果，不跨查询缓存。
            var lastFolder: String?
            var folderMatches = false
            for row in result {
                guard !Task.isCancelled else { return [] }
                if let marked = filter.bookmarked, !marked.contains(row.key) { continue }
                if !query.isEmpty && lastFolder != row.folder {
                    lastFolder = row.folder
                    folderMatches = row.folder.localizedStandardContains(query)
                }
                if query.isEmpty || folderMatches || row.name.localizedStandardContains(query) {
                    matches.append(row)
                }
            }
            result = matches
        }
        guard !Task.isCancelled else { return [] }
        sort(&result, by: filter.order)
        return result
    }

    private func sort(_ result: inout [Row], by order: Order) {
        switch order {
        case .original: break
        case .name: result.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .newest: result.sort { ($0.id.modified ?? .distantPast) > ($1.id.modified ?? .distantPast) }
        case .largest: result.sort { ($0.id.size ?? -1) > ($1.id.size ?? -1) }
        }
    }
}
