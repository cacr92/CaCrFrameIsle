import Foundation
import Testing

@testable import CaCrFrameIsle

struct SessionStoreTests {
    @Test func sessionRoundTripsHistoryLimitsAndClear() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DirectorySessionStore(directory: directory, historyLimit: 3)
        let root = URL(fileURLWithPath: "/Volumes/Photos/Trip")
        let other = URL(fileURLWithPath: "/Volumes/Photos/Other")
        #expect(await store.load(for: root) == nil)
        let session = DirectorySession(
            selectedURL: "file:///Volumes/Photos/Trip/IMG_1.jpg", query: "海",
            kind: "photo", sortRaw: "最近修改", stripLayoutRaw: "网格", stripHeight: 240,
            history: ["a", "b", "c", "d", "e"])
        #expect(await store.save(session, for: root))
        let loaded = try #require(await store.load(for: root))
        #expect(loaded.selectedURL == session.selectedURL && loaded.query == "海")
        #expect(loaded.history == ["a", "b", "c"] && loaded.stripHeight == 240)
        #expect(await store.load(for: other) == nil)
        await store.remove(for: root)
        #expect(await store.load(for: root) == nil)
        #expect(await store.save(DirectorySession(), for: other))
        #expect(await store.load(for: other) == nil)
        #expect(await store.save(session, for: root))
        await store.removeAll()
        #expect(await store.load(for: root) == nil)
    }
}
