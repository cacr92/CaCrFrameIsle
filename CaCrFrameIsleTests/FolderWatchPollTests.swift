import os
import Foundation
import Testing

@testable import CaCrFrameIsle

struct FolderWatchPollTests {
    @MainActor @Test func pollingDetectsDirectoryChangeAndCancels() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let access = MediaFile(root)
        let changes = OSAllocatedUnfairLock(initialState: 0)
        let task = Task {
            try await FolderWatch.observe(
                access, startStream: { _, _ in nil }, pollInterval: .milliseconds(20), allowPolling: true,
                changed: { changes.withLock { $0 += 1 } })
        }
        let deadline = ContinuousClock.now + .seconds(4)
        while changes.withLock({ $0 }) == 0 && ContinuousClock.now < deadline {
            await Task.yield()
        }
        #expect(changes.withLock { $0 } >= 1)
        try Data("x".utf8).write(to: root.appending(path: "new.txt"))
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: root.path)
        while changes.withLock({ $0 }) < 2 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(changes.withLock { $0 } >= 2)
        task.cancel()
        _ = try? await task.value
        #expect(FolderWatch.directoryStamp(root) != nil)
    }
}
