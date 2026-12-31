import Foundation

/// 一轮只随机抽取一次每个位置。菜单查询可以预看下一项，只有实际切换才移动游标。
final class MovieShuffle {
    private let list: UUID?
    private var revision: UUID?
    private let source: [Int]
    private var rows: [Int]
    private var cursor: Int
    private var drawn: Int
    private let origin: Int
    var current: Int { cursor < 0 ? origin : rows[cursor] }

    init(rows: [Int], startingAt index: Int, list: UUID?, revision: UUID?) {
        source = rows
        self.list = list
        self.revision = revision
        self.rows = rows
        origin = index
        if let first = rows.firstIndex(of: index) {
            if first != 0 { self.rows.swapAt(0, first) }
            cursor = 0
            drawn = 1
        } else {
            // 从图片开始时没有已播放的视频。
            cursor = -1
            drawn = 0
        }
    }

    // 其他片单的编辑也会更新全局版本。仅在版本变化时复核本片单的可播放条目。
    func matches(rows: [Int], list: UUID?, revision: UUID?) -> Bool {
        guard self.list == list else { return false }
        guard self.revision != revision else { return true }
        guard source == rows else { return false }
        self.revision = revision
        return true
    }

    func neighbor(forward: Bool, moving: Bool) -> Int? {
        let next = cursor + (forward ? 1 : -1)
        guard next >= 0, next < rows.count else { return nil }
        if next == drawn {
            if drawn + 1 < rows.count {
                let pick = Int.random(in: drawn..<rows.count)
                if pick != drawn { rows.swapAt(drawn, pick) }
            }
            drawn += 1
        }
        if moving { cursor = next }
        return rows[next]
    }
}
