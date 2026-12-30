import Foundation
import os
import Testing

@testable import CaCrFrameIsle

@MainActor
struct FolderWatchTests {
    private func withFolder(_ test: @MainActor (URL, BrowserModel) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appending(path: "1.jpg"))
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([folder]))
        #expect(!browser.automaticRefresh)
        try await test(folder, browser)
    }

    @Test func continuousEventsCannotPostponeTheSameBatchForever() {
        let origin = ContinuousClock.now
        var burst = FolderWatch.Burst()
        for index in 0..<50 {
            let now = origin + .milliseconds(index * 100)
            let scheduled = burst.schedule(at: now)
            let offset = index % 15
            if offset <= 12 {
                #expect(scheduled == now + .milliseconds(300))
            } else {
                #expect(scheduled == nil)
            }
        }
        let later = origin + .seconds(8)
        #expect(burst.schedule(at: later) == later + .milliseconds(300))
    }

    @Test func failedRecursiveStreamStopsWatchingAndReleasesAccess() async throws {
        weak var grant: MediaFile?
        try await withFolder { _, browser in
            grant = browser.selected?.folderAccess
            browser.automaticRefresh = true
            await browser.watchFolder { _, _ in nil }
            #expect(!browser.automaticRefresh && browser.request == nil)
            #expect(browser.openError == "自动刷新已停止")
            #expect(browser.selected?.name == "1.jpg")
        }
        let end = ContinuousClock.now + .seconds(3)
        while grant != nil && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        #expect(grant == nil)
    }

    @Test(arguments: [false, true])
    func changesDuringOpenOnlyRefreshTheRetainedFolder(succeeds: Bool) async throws {
        try await withFolder { folder, browser in
            let other = folder.appending(path: "目标", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            if succeeds { try Data().write(to: other.appending(path: "3.jpg")) }
            browser.automaticRefresh = true
            browser.open([other], directories: true)
            let pending = try #require(browser.request)
            try Data().write(to: folder.appending(path: "2.jpg"))
            for _ in 0..<3 { browser.refresh(automatic: true) }
            #expect(browser.request?.id == pending.id)
            await browser.load(pending)
            if succeeds {
                #expect(browser.selected?.name == "3.jpg" && !browser.automaticRefresh)
            } else {
                let queued = try #require(browser.request)
                #expect(queued.automatic && queued.refreshing?.id == browser.library?.id)
                await browser.load(queued)
                #expect(browser.visible.map(\.name) == ["1.jpg", "2.jpg"])
                #expect(browser.openError != nil && browser.automaticRefresh)
            }
            #expect(browser.request == nil && !browser.isLoading)
        }
    }

    @Test func burstOnlyQueuesOneRefreshAndRespectsManualRequests() async throws {
        try await withFolder { folder, browser in
            browser.refresh(automatic: true)
            #expect(browser.request == nil)
            browser.automaticRefresh = true
            browser.refresh()
            let manual = try #require(browser.request)
            for _ in 0..<12 { browser.refresh(automatic: true) }
            #expect(browser.request?.id == manual.id)
            await browser.load(manual)
            let followUp = try #require(browser.request)
            #expect(followUp.automatic)
            try FileManager.default.removeItem(at: folder.appending(path: "1.jpg"))
            await browser.load(followUp)
            #expect(browser.request == nil && browser.openError == nil)
            #expect(browser.selected?.name == "1.jpg")
            browser.refresh(automatic: true)
            let stale = try #require(browser.request)
            browser.automaticRefresh = false
            await browser.load(stale)
            #expect(browser.request == nil && !browser.isLoading)
            browser.automaticRefresh = true
            browser.refresh(automatic: true)
            browser.open([folder])
            #expect(browser.request?.automatic == false)
            browser.automaticRefresh = false
            #expect(browser.request?.urls == [folder])
        }
    }

    @Test func removedDirectoryStopsObservationWithoutDroppingSelection() async throws {
        try await withFolder { folder, browser in
            browser.automaticRefresh = true
            let task = Task { await browser.watchFolder() }
            defer { task.cancel() }
            let end = ContinuousClock.now + .seconds(8)
            while browser.request == nil && ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(10))
            }
            let ready = try #require(browser.request)
            await browser.load(ready)
            try FileManager.default.removeItem(at: folder)
            while browser.automaticRefresh && ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(!browser.automaticRefresh)
            #expect(browser.openError == "自动刷新已停止" && browser.request == nil)
            #expect(browser.selected?.name == "1.jpg")
        }
    }

    @Test func directoryEventRescansAndCancellationReleasesGrant() async throws {
        weak var grant: MediaFile?
        try await withFolder { folder, browser in
            grant = browser.selected?.folderAccess
            browser.automaticRefresh = true
            let task = Task { await browser.watchFolder() }
            defer { task.cancel() }
            @MainActor func finish() async throws {
                let end = ContinuousClock.now + .seconds(8)
                while browser.request == nil && ContinuousClock.now < end {
                    try await Task.sleep(for: .milliseconds(20))
                }
                let request = try #require(browser.request)
                try #require(request.automatic)
                await browser.load(request)
            }
            try await finish()
            try Data().write(to: folder.appending(path: "2.jpg"))
            try await finish()
            #expect(browser.visible.map(\.name) == ["1.jpg", "2.jpg"])
            #expect(browser.selected?.name == "1.jpg")
            browser.display(try await MediaLibrary.read([folder.appending(path: "1.jpg")]))
            #expect(!browser.automaticRefresh && grant != nil)
            task.cancel()
            await task.value
            #expect(browser.request == nil)
        }
        let end = ContinuousClock.now + .seconds(3)
        while grant != nil && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        #expect(grant == nil)
    }
}

extension FolderWatchTests {
    @Test func arrivalRequiresTwoConsistentNonemptySamples() async throws {
        try await withFolder { _, browser in
            let item = try #require(browser.selected)
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            let zero = FolderWatch.Stamp(bytes: 0, modified: date, identifier: nil)
            let first = FolderWatch.Stamp(bytes: 5, modified: date, identifier: nil)
            let last = FolderWatch.Stamp(bytes: 5, modified: date.addingTimeInterval(1), identifier: nil)
            let sequence = OSAllocatedUnfairLock(initialState: [zero, zero, first, last, last])
            let result = await FolderWatch.settled(item, interval: .zero) { _ in
                sequence.withLock { $0.isEmpty ? nil : $0.removeFirst() }
            }
            #expect(result == last && sequence.withLock { $0.isEmpty })
            let calls = OSAllocatedUnfairLock(initialState: 0)
            let empty = await FolderWatch.settled(item, interval: .zero) { _ in
                calls.withLock { $0 += 1 }
                return zero
            }
            #expect(empty == nil && calls.withLock { $0 } == 8)
            let missing = await FolderWatch.settled(item, interval: .zero) { _ in nil }
            #expect(missing == nil)
            let task = Task { await FolderWatch.settled(item, interval: .seconds(5)) }
            task.cancel()
            #expect(await task.value == nil)
        }
    }

    @Test func changedArrivalRefreshesOnlyWhileSelectedAndWatching() async throws {
        try await withFolder { folder, browser in
            let url = folder.appending(path: "2.png")
            try Data().write(to: url)
            browser.automaticRefresh = true
            browser.refresh(automatic: true)
            let pending = try #require(browser.request)
            await browser.load(pending)
            let first = try #require(browser.selected)
            #expect(!browser.isArrival(first))
            browser.select(url)
            let item = try #require(browser.selected)
            try #require(browser.isArrival(item))
            try Data([1, 2]).write(to: url)
            let stamp = try #require(await FolderWatch.settled(item, interval: .milliseconds(1)))
            browser.select(first.url)
            #expect(!browser.finishArrival(item, stamp: stamp) && browser.request == nil)
            browser.select(url)
            #expect(!browser.finishArrival(item, stamp: stamp))
            let refresh = try #require(browser.request)
            #expect(refresh.automatic)
            await browser.load(refresh)
            let updated = try #require(browser.selected)
            #expect(updated.previewID.size == 2 && !browser.isArrival(updated))
            #expect(!browser.finishArrival(item, stamp: stamp) && browser.request == nil)
        }
    }

    @Test(arguments: [false, true])
    func incompleteArrivalCanRetryOnlyOnce(disable: Bool) async throws {
        try await withFolder { folder, browser in
            let url = folder.appending(path: "2.png")
            try Data([1, 2, 3]).write(to: url)
            browser.automaticRefresh = true
            browser.refresh(automatic: true)
            let pending = try #require(browser.request)
            await browser.load(pending)
            browser.select(url)
            let item = try #require(browser.selected)
            let stamp = try #require(await FolderWatch.settled(item, interval: .zero))
            if disable { browser.automaticRefresh = false }
            #expect(browser.finishArrival(item, stamp: stamp) == !disable)
            #expect(!browser.finishArrival(item, stamp: stamp))
            #expect(browser.request == nil)
        }
    }
}
