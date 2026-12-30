import Foundation

enum MovieTimecode {
    /// 无符号为绝对时间，有符号为相对时间。拒绝非时间数值及越界输入。
    static func target(_ text: String, from current: Double, duration: Double) -> Double? {
        guard duration.isFinite, duration > 0 else { return nil }
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, input.count <= 24 else { return nil }
        let sign = input.first == "+" || input.first == "-" ? input.removeFirst() : nil
        let parts = input.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), let tail = parts.last else { return nil }
        let last = tail.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(last.count), last.count == 1 || last[1].count <= 3,
            (parts.dropLast() + last).allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
            let seconds = Double(tail), parts.count == 1 || seconds < 60
        else { return nil }
        var time = seconds
        if parts.count > 1 {
            guard let minutes = Double(parts[parts.count - 2]), parts.count == 2 || minutes < 60 else {
                return nil
            }
            time += minutes * 60
        }
        if parts.count == 3, let hours = Double(parts[0]) { time += hours * 3600 }
        if let sign { time = current + (sign == "-" ? -time : time) }
        return time.isFinite && (0...duration).contains(time) ? time : nil
    }

    static func precise(_ seconds: Double) -> String {
        guard seconds >= 0, let total = Int(exactly: (seconds * 1000).rounded()),
            let stamp = MediaFile.formattedDuration(Double(total / 1000))
        else { return "–:––" }
        return stamp + String(format: ".%03d", total % 1000)
    }
}

extension Array where Element == MovieTracks.Chapter {
    func chapterIndex(at time: Double) -> Int? {
        guard time.isFinite else { return nil }
        var lower = 0
        var upper = count
        while lower < upper {
            let middle = (lower + upper) / 2
            if self[middle].time <= time { lower = middle + 1 } else { upper = middle }
        }
        return lower == 0 ? nil : lower - 1
    }

    func adjacentChapter(at time: Double, forward: Bool) -> MovieTracks.Chapter? {
        guard time.isFinite else { return nil }
        let current = chapterIndex(at: time + 0.001)
        if !forward, current == nil { return nil }
        let index = current ?? -1
        let target = forward ? index + 1 : Swift.max(0, index - 1)
        return indices.contains(target) ? self[target] : nil
    }
}

extension MoviePlayback {
    var chapters: [MovieTracks.Chapter] { mpv?.chapters ?? tracks.chapters }

    var bookmarks: [MovieBookmarks.Point] {
        guard let historyKey, let browser else { return [] }
        return browser.history.bookmarks.points(for: historyKey)
    }

    @discardableResult
    func addBookmark() -> MovieBookmarks.Result {
        guard ready, let browser, browser.currentMovie === self, let historyKey else { return .invalid }
        let time = mediaTime
        let result = browser.history.bookmarks.add(historyKey, seconds: time, duration: duration)
        switch result {
        case .added: notify("已添加书签  \(MovieTimecode.precise(time))", symbol: "bookmark.fill")
        case .existing: notify("这里已有书签", symbol: "bookmark.fill")
        case .full: notify("书签已满，请先删除部分书签", symbol: "bookmark.slash")
        case .invalid: notify("请在片尾前添加书签", symbol: "bookmark.slash")
        }
        return result
    }

    func jump(to text: String) -> Bool {
        guard ready, let target = MovieTimecode.target(text, from: mediaTime, duration: duration) else {
            return false
        }
        seek(to: target)
        return true
    }

    func skipChapter(forward: Bool) {
        guard ready, let next = chapters.adjacentChapter(at: mediaTime, forward: forward) else { return }
        seek(to: next.time)
        notify(next.title, symbol: "list.bullet")
    }

    func notify(_ text: String, symbol: String) {
        notice = Notice(text: text, symbol: symbol)
    }

    struct Notice: Identifiable {
        let id = UUID()
        let text: String
        let symbol: String
    }
}
