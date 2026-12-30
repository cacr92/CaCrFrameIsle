import Foundation

/// 书签由用户主动添加。只记文件版本摘要、时间和自填名称，不持有 URL 或目录授权。
@MainActor @Observable
final class MovieBookmarks {
    struct Point: Identifiable, Codable, Equatable, Sendable {
        let id: UUID
        let seconds: Double
        var name: String
    }

    enum Result {
        case added, existing, full, invalid
    }

    private static let storage = "movieBookmarks.v1"
    private let defaults: UserDefaults?
    private(set) var entries: [String: [Point]] = [:]
    private(set) var count = 0

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        guard let data = defaults?.data(forKey: Self.storage),
            let saved = try? JSONDecoder().decode([String: [Point]].self, from: data)
        else { return }
        for (key, values) in saved where !key.isEmpty {
            var ids = Set<UUID>()
            let valid = values.filter {
                $0.seconds >= 0 && $0.seconds.isFinite && $0.name.count <= 64 && ids.insert($0.id).inserted
            }.sorted { $0.seconds < $1.seconds }
            if !valid.isEmpty {
                entries[key] = valid
                count += valid.count
            }
        }
    }

    func points(for key: String) -> [Point] { entries[key] ?? [] }

    @discardableResult
    func add(_ key: String, seconds: Double, duration: Double) -> Result {
        guard !key.isEmpty, seconds.isFinite, duration.isFinite, seconds >= 0, seconds < duration else {
            return .invalid
        }
        var points = points(for: key)
        if points.contains(where: { abs($0.seconds - seconds) < 0.01 }) { return .existing }
        guard points.count < 100, count < 2000 else { return .full }
        let offset = points.firstIndex { $0.seconds > seconds } ?? points.count
        points.insert(Point(id: UUID(), seconds: seconds, name: ""), at: offset)
        entries[key] = points
        count += 1
        save()
        return .added
    }

    func rename(_ id: UUID, for key: String, to name: String) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count <= 64, let index = entries[key]?.firstIndex(where: { $0.id == id }) else { return }
        entries[key]?[index].name = title
        save()
    }

    func remove(_ id: UUID, for key: String) {
        guard let index = entries[key]?.firstIndex(where: { $0.id == id }) else { return }
        entries[key]?.remove(at: index)
        if entries[key]?.isEmpty == true { entries[key] = nil }
        count -= 1
        save()
    }

    func clear() {
        entries.removeAll()
        count = 0
        defaults?.removeObject(forKey: Self.storage)
    }

    private func save() {
        if let defaults, let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.storage)
        }
    }
}
