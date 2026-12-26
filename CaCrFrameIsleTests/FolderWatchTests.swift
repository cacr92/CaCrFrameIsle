import Foundation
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
            #expect(browser.openError != nil && browser.request == nil)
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
