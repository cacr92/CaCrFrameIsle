import os
import Foundation
import Testing

@testable import CaCrFrameIsle

struct FolderWatchPollTests {
    @MainActor @Test(arguments: [false, true])
    func pollingStopsWhenRootDisappears(_ rename: Bool) async throws {
        let files = FileManager.default
        let parent = files.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = parent.appending(path: "相册", directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: parent) }
        weak var grant: MediaFile?
        let state = OSAllocatedUnfairLock(initialState: (ready: false, stopped: false))
        let watcher = Task {
            let access = MediaFile(folder)
            grant = access
            defer { state.withLock { $0.stopped = true } }
            try await FolderWatch.observe(
                access, startStream: { _, _ in nil },
                pollInterval: rename ? .seconds(30) : .milliseconds(25), allowPolling: true,
                changed: { state.withLock { $0.ready = true } })
        }
        defer { watcher.cancel() }
        let start = ContinuousClock.now + .seconds(4)
        while !state.withLock({ $0.ready }) && ContinuousClock.now < start {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(state.withLock { $0.ready } && grant != nil)
        if rename {
            try files.moveItem(at: folder, to: parent.appending(path: "新相册"))
        } else {
            try files.removeItem(at: folder)
        }
        let end = ContinuousClock.now + .seconds(4)
        while !state.withLock({ $0.stopped }) && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(20))
        }
        let stopped = state.withLock { $0.stopped }
        if !stopped { watcher.cancel() }
        #expect(stopped, "根目录已经失效，轮询仍未自行停止")
        do {
            try await watcher.value
            Issue.record("失效的根目录没有报告错误")
        } catch {
            #expect((error as? CocoaError)?.code == .fileReadNoSuchFile)
        }
        let release = ContinuousClock.now + .seconds(3)
        while grant != nil && ContinuousClock.now < release { try await Task.sleep(for: .milliseconds(20)) }
        #expect(grant == nil)
    }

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
