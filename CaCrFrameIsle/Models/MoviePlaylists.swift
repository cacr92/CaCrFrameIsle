import Foundation

/// 片单条目只保存和播放历史相同的版本摘要。没有 URL、文件书签或长期目录授权。
@MainActor @Observable
final class MoviePlaylists {
    struct List: Identifiable, Codable {
        var id = UUID()
        var name: String
        var keys: [String]
    }

    private static let storage = "moviePlaylists.v1"
    private let defaults: UserDefaults?
    private(set) var revision = UUID()
    private(set) var lists: [List] = []

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        guard let data = defaults?.data(forKey: Self.storage),
            let stored = try? JSONDecoder().decode([List].self, from: data)
        else { return }
        var ids: Set<UUID> = []
        for list in stored where ids.insert(list.id).inserted {
            var seen: Set<String> = []
            lists.append(List(id: list.id, name: list.name, keys: list.keys.filter { seen.insert($0).inserted }))
        }
    }

    func list(_ id: UUID?) -> List? { lists.first { $0.id == id } }

    @discardableResult
    func create(_ name: String, keys: [String] = []) -> UUID? {
        guard let title = validTitle(name) else { return nil }
        var unique: Set<String> = []
        let list = List(name: title, keys: keys.filter { unique.insert($0).inserted })
        lists.append(list)
        save()
        return list.id
    }

    func validTitle(_ name: String, excluding id: UUID? = nil) -> String? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 64,
            !lists.contains(where: {
                $0.id != id && $0.name.localizedCaseInsensitiveCompare(title) == .orderedSame
            })
        else { return nil }
        return title
    }

    func rename(_ id: UUID, to name: String) {
        guard let title = validTitle(name, excluding: id), let index = lists.firstIndex(where: { $0.id == id })
        else { return }
        lists[index].name = title
        save()
    }

    func delete(_ id: UUID) {
        lists.removeAll { $0.id == id }
        save()
    }

    func append(_ keys: [String], to id: UUID) {
        guard let index = lists.firstIndex(where: { $0.id == id }) else { return }
        var existing = Set(lists[index].keys)
        lists[index].keys.append(contentsOf: keys.filter { existing.insert($0).inserted })
        save()
    }

    func set(_ id: UUID, key: String, included: Bool) {
        guard let index = lists.firstIndex(where: { $0.id == id }) else { return }
        if let current = lists[index].keys.firstIndex(of: key) {
            guard !included else { return }
            lists[index].keys.remove(at: current)
        } else {
            guard included else { return }
            lists[index].keys.append(key)
        }
        save()
    }

    @discardableResult
    func move(_ id: UUID, key: String, to target: String) -> Bool {
        guard key != target, let index = lists.firstIndex(where: { $0.id == id }),
            let old = lists[index].keys.firstIndex(of: key),
            let new = lists[index].keys.firstIndex(of: target)
        else { return false }
        lists[index].keys.remove(at: old)
        lists[index].keys.insert(key, at: new)
        save()
        return true
    }

    private func save() {
        revision = UUID()
        if let defaults, let data = try? JSONEncoder().encode(lists) {
            defaults.set(data, forKey: Self.storage)
        }
    }
}
