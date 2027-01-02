import CryptoKit
import Foundation

/// 记录不带路径和书签。重新打开文件仍须由用户授权，不能从观看记录取得访问权。
@MainActor @Observable
final class MovieHistory {
    struct Position: Equatable {
        let seconds: Double
        let duration: Double
        var finished: Bool { seconds >= duration }
        var fraction: Double { seconds / duration }

        init?(_ seconds: Double, duration: Double) {
            guard seconds.isFinite, duration.isFinite, duration > 0, seconds > 0, seconds <= duration else {
                return nil
            }
            self.seconds = seconds
            self.duration = duration
        }
    }

    private static let storage = "movieHistory.v1"
    private static let favorites = "movieFavorites.v1"
    private static let disabled = "movieHistoryDisabled"
    private static let capacity = 200
    let playlists: MoviePlaylists
    let bookmarks: MovieBookmarks
    // 各窗口共用记录。删除进度时也要撤销播放器尚未写入的旧定位，不延长播放器的生命周期。
    private let viewers = NSHashTable<MoviePlayback>.weakObjects()
    private let defaults: UserDefaults?
    private var positions: [String: Position] = [:]
    private var recent: [String] = []
    private var stars: Set<String>
    private(set) var enabled: Bool

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        bookmarks = MovieBookmarks(defaults: defaults)
        playlists = MoviePlaylists(defaults: defaults)
        enabled = defaults?.bool(forKey: Self.disabled) != true
        stars = Set(defaults?.stringArray(forKey: Self.favorites) ?? [])
        guard enabled, let records = defaults?.array(forKey: Self.storage) as? [[String: Any]] else { return }
        for record in records.suffix(Self.capacity) {
            guard let key = record["id"] as? String, positions[key] == nil,
                let seconds = record["time"] as? Double, let length = record["duration"] as? Double,
                let position = Position(seconds, duration: length)
            else { continue }
            recent.append(key)
            positions[key] = position
        }
    }

    // 文件名相同、路径不同，或同一路径替换了内容，都不能沿用旧进度。
    nonisolated static func key(for version: MediaItem.PreviewID) -> String {
        let stamp = version.modified?.timeIntervalSinceReferenceDate.bitPattern ?? 0
        let created = version.created?.timeIntervalSinceReferenceDate.bitPattern ?? 0
        let identity = "\(version.url.standardizedFileURL.path)\0\(version.size ?? -1):\(stamp):\(created)"
        return Data(SHA256.hash(data: Data(identity.utf8))).base64EncodedString()
    }

    var favoriteKeys: Set<String> { stars }

    func recentKeys(finished: Bool) -> [String] {
        recent.reversed().filter { positions[$0]?.finished == finished }
    }

    func isFavorite(_ key: String) -> Bool { stars.contains(key) }

    func toggleFavorite(_ key: String) {
        if !stars.insert(key).inserted { stars.remove(key) }
        defaults?.set(Array(stars), forKey: Self.favorites)
    }

    func position(for key: String) -> Position? { positions[key] }

    func attach(_ movie: MoviePlayback) { viewers.add(movie) }
    func detach(_ movie: MoviePlayback) { viewers.remove(movie) }

    func resume(for key: String, duration: Double) -> Double? {
        guard let position = positions[key], !position.finished, abs(position.duration - duration) < 0.5,
            position.seconds < duration
        else { return nil }
        return position.seconds
    }

    func record(_ key: String, seconds: Double, duration: Double, finished: Bool = false) {
        guard enabled, duration.isFinite, duration > 0, seconds.isFinite, seconds >= 0 else { return }
        // 短片也能标记看完。刚开头和临近片尾不自动跳转。
        let edge = min(5, duration * 0.05)
        let time = finished || seconds >= duration - edge ? duration : seconds
        let next = time < edge ? nil : Position(time, duration: duration)
        if positions[key] == next {
            // 短片重播可能没有中途进度。只有实际播完才更新相同记录的顺序。
            guard finished, next != nil, recent.last != key else { return }
        } else {
            positions[key] = next
        }
        recent.removeAll { $0 == key }
        if next != nil { recent.append(key) }
        if recent.count > Self.capacity { positions.removeValue(forKey: recent.removeFirst()) }
        save()
    }

    func forget(_ key: String) {
        for movie in viewers.allObjects where movie.historyKey == key { movie.changed = false }
        guard positions.removeValue(forKey: key) != nil else { return }
        recent.removeAll { $0 == key }
        save()
    }

    private func save() {
        guard let defaults else { return }
        let records = recent.compactMap { id -> [String: Any]? in
            guard let value = positions[id] else { return nil }
            return ["id": id, "time": value.seconds, "duration": value.duration]
        }
        defaults.set(records, forKey: Self.storage)
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        defaults?.set(!value, forKey: Self.disabled)
        if !value { clear() }
    }

    func clear() {
        for movie in viewers.allObjects { movie.changed = false }
        positions.removeAll()
        recent.removeAll()
        defaults?.removeObject(forKey: Self.storage)
    }
}
