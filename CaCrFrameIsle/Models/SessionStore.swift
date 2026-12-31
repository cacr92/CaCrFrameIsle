import CryptoKit
import Foundation

/// 仅保存轻量显示状态，不含书签、媒体数据或授权；可整体清除。
struct DirectorySession: Codable, Equatable, Sendable {
    var selectedURL: String?
    var query = ""
    var kind: String?
    var sortRaw: String?
    var stripLayoutRaw: String?
    var stripHeight: Double?
    var history: [String] = []

    var isEmpty: Bool {
        selectedURL == nil && query.isEmpty && kind == nil && sortRaw == nil && stripLayoutRaw == nil
            && stripHeight == nil && history.isEmpty
    }
}

actor DirectorySessionStore {
    static let shared = DirectorySessionStore()

    private let directory: URL
    private let historyLimit: Int

    init(directory: URL? = nil, historyLimit: Int = 20) {
        self.directory = directory ?? Self.defaultDirectory()
        self.historyLimit = max(1, historyLimit)
    }

    static func defaultDirectory() -> URL {
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appending(path: "CaCrFrameIsle/Sessions", directoryHint: .isDirectory)
    }

    private func file(for root: URL) -> URL {
        let digest = SHA256.hash(data: Data(root.standardizedFileURL.path.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: digest + ".json")
    }

    func load(for root: URL) -> DirectorySession? {
        guard let data = try? Data(contentsOf: file(for: root)),
            let session = try? JSONDecoder().decode(DirectorySession.self, from: data),
            !session.isEmpty
        else { return nil }
        return session
    }

    @discardableResult
    func save(_ session: DirectorySession, for root: URL) -> Bool {
        var trimmed = session
        trimmed.query = String(session.query.prefix(200))
        trimmed.history = Array(session.history.prefix(historyLimit))
        guard !trimmed.isEmpty else {
            remove(for: root)
            return true
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(trimmed).write(to: file(for: root), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func remove(for root: URL) {
        try? FileManager.default.removeItem(at: file(for: root))
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }
}
