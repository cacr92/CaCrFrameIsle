import Foundation

/// 目录节点只记录路径和它在本次深度优先扫描中的连续区间，不单独申请或持有子目录授权。
struct FolderTree: Sendable {
    struct Node: Identifiable, Sendable, Equatable {
        let path: String
        let depth: Int
        var range: Range<Int>
        var hasChildren = false

        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
    }

    private(set) var nodes = [Node]()
    private(set) var incomplete = false

    func branch(at path: String?) -> Node? {
        guard let path else { return nil }
        return nodes.first { $0.depth > 0 && $0.path == path }
    }

    func visibleNodes(collapsed: Set<String>) -> [Node] {
        guard !collapsed.isEmpty else { return nodes }
        var hiddenBelow: Int?
        return nodes.filter { node in
            if let depth = hiddenBelow, node.depth > depth { return false }
            hiddenBelow = collapsed.contains(node.path) ? node.depth : nil
            return true
        }
    }

    struct Contents: Sendable {
        var tree = FolderTree()
        var items = [MediaItem]()

        var issue: SavedFolder.Issue? {
            if tree.incomplete { return .incomplete }
            return items.isEmpty ? .empty : nil
        }
    }

    // 显式栈遍历，单个目录排好序和配好 RAW 后再进入子目录。回退时剪去没有媒体的整条分支。
    static func scan(_ folder: MediaFile, caseSensitive: (URL) -> Bool?) throws -> Contents {
        var result = Contents()
        var pending = [(folder.url, 0)]
        var ancestors = [Int]()

        func closeBranches(to depth: Int) {
            while ancestors.count > depth {
                let index = ancestors.removeLast()
                let start = result.tree.nodes[index].range.lowerBound
                if start == result.items.count {
                    result.tree.nodes.removeLast()
                } else {
                    result.tree.nodes[index].range = start..<result.items.count
                    result.tree.nodes[index].hasChildren = index + 1 < result.tree.nodes.count
                }
            }
        }

        while let (url, depth) = pending.popLast() {
            try Task.checkCancellation()
            closeBranches(to: depth)
            var children = [URL]()
            var files = [MediaItem]()
            do {
                try MediaLibrary.enumerate(url) { child in
                    let file = MediaLibrary.inspect(child, folder: folder) { children.append($0) }
                    if let file { files.append(file) }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if depth == 0 { throw error }
                result.tree.incomplete = true
                continue
            }

            guard !children.isEmpty || !files.isEmpty else { continue }
            try MediaLibrary.prepare(&files, in: url, caseSensitive: caseSensitive)
            let start = result.items.count
            ancestors.append(result.tree.nodes.count)
            result.tree.nodes.append(Node(path: url.path, depth: depth, range: start..<start))
            result.items += files
            try children.sort { left, right in
                try Task.checkCancellation()
                let order = left.lastPathComponent.localizedStandardCompare(right.lastPathComponent)
                return order == .orderedSame
                    ? left.absoluteString > right.absoluteString : order == .orderedDescending
            }
            pending += children.map { ($0, depth + 1) }
        }
        closeBranches(to: 0)
        try Task.checkCancellation()
        return result
    }
}

extension MediaLibrary {
    // 按完整目录快照计算一次，过滤和滚动时复用。只有重名的一组才继续向上取父目录。
    static func sourceNames(for urls: Set<URL>) -> [URL: String] {
        var remaining = Dictionary(uniqueKeysWithValues: urls.map { ($0, $0.pathComponents) })
        var names = [URL: String]()
        var depth = 1
        while !remaining.isEmpty {
            let groups = Dictionary(grouping: remaining) { pair in
                pair.value.count <= depth ? pair.key.path : pair.value.suffix(depth).joined(separator: "/")
            }
            for (name, folders) in groups {
                for (url, components) in folders where folders.count == 1 || components.count <= depth {
                    names[url] = name
                    remaining.removeValue(forKey: url)
                }
            }
            depth += 1
        }
        return names
    }
}
