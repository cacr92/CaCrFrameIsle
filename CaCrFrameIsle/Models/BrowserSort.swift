import Foundation

enum MediaSortOrder: String, CaseIterable, Sendable {
    case name = "名称"
    case modifiedNewest = "最近修改"
    case modifiedOldest = "最早修改"
    case sizeLargest = "最大文件"
    case sizeSmallest = "最小文件"

    func sorted(_ items: [MediaItem]) -> [MediaItem] {
        switch self {
        case .name:
            return items.sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                if order == .orderedSame { return $0.url.absoluteString < $1.url.absoluteString }
                return order == .orderedAscending
            }
        case .modifiedNewest, .modifiedOldest:
            let forward = self == .modifiedOldest
            return items.sorted { left, right in
                let lhs = left.previewID.modified ?? .distantPast
                let rhs = right.previewID.modified ?? .distantPast
                if lhs == rhs { return tieBreak(left, right) }
                return forward ? lhs < rhs : lhs > rhs
            }
        case .sizeLargest, .sizeSmallest:
            let smallest = self == .sizeSmallest
            return items.sorted { left, right in
                let lhs = left.previewID.size ?? -1
                let rhs = right.previewID.size ?? -1
                if lhs == rhs { return tieBreak(left, right) }
                return smallest ? lhs < rhs : lhs > rhs
            }
        }
    }

    private func tieBreak(_ left: MediaItem, _ right: MediaItem) -> Bool {
        let order = left.name.localizedStandardCompare(right.name)
        if order == .orderedSame { return left.url.absoluteString < right.url.absoluteString }
        return order == .orderedAscending
    }
}

extension BrowserModel {
    var sortOrder: MediaSortOrder {
        get { sort }
        set {
            guard newValue != sort else { return }
            sort = newValue
            sortExplicit = true
            if library != nil { refilter(remembered: selected?.url) }
        }
    }
}
