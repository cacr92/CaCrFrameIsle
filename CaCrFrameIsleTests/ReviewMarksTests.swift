import SwiftUI
import Testing

@testable import CaCrFrameIsle

struct ReviewMarksTests {
    @MainActor @Test func failedSaveCanRetryTheSameMarkAcrossWindows() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = root.appending(path: "container")
        try Data().write(to: container)
        let store = ReviewMarksStore(directory: container)
        let item = MediaItem(url: root.appending(path: "a.jpg"), kind: .photo, folderAccess: nil)
        let library = MediaLibrary(id: UUID(), items: [item], folder: nil)
        let writer = BrowserModel(review: store)
        let reader = BrowserModel(review: store)
        writer.display(library)
        reader.display(library)
        reader.minRating = 4
        #expect(reader.visible.isEmpty)
        let choice = ReviewMark(rating: 5, pick: .keep)
        writer.setMark(choice)
        #expect(reader.visible.map(\.url) == [item.url])
        #expect(writer.currentMark == choice)
        await store.flush()
        #expect(store.failures[item.url] != nil && store.hasUnsavedChanges)
        try FileManager.default.removeItem(at: container)
        writer.setMark(choice)
        await store.flush()
        #expect(!store.hasUnsavedChanges)
        #expect(await reloadedMark(for: item.url, in: container) == choice)
        reader.undoMark()
        await store.flush()
        #expect(reader.visible.isEmpty && writer.currentMark.isEmpty)
    }

    @MainActor @Test func marksPersistAsContainerXMPWithoutTouchingOriginals() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let media = root.appending(path: "media")
        let container = root.appending(path: "container")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = media.appending(path: "photo.jpg")
        let original = Data("original-photo-bytes".utf8)
        try original.write(to: url)

        let store = ReviewMarksStore(directory: container)
        store.set(ReviewMark(rating: 4, label: .green, pick: .keep), for: url)
        #expect(store.mark(for: url) == ReviewMark(rating: 4, label: .green, pick: .keep))
        await store.flush()
        #expect(try Data(contentsOf: url) == original)
        let mediaFiles = try FileManager.default.contentsOfDirectory(atPath: media.path)
        #expect(mediaFiles == ["photo.jpg"])
        let containerFiles = try FileManager.default.contentsOfDirectory(atPath: container.path)
        #expect(containerFiles.count == 1 && containerFiles[0].hasSuffix(".xmp"))
        let xmp = try String(contentsOf: container.appending(path: containerFiles[0]), encoding: .utf8)
        #expect(xmp.contains("xmp:Rating=\"4\"") && xmp.contains("xmp:Label=\"Green\""))
        #expect(xmp.contains("xmp:PickStatus=\"1\""))

        let reloaded = ReviewMarksStore(directory: container)
        await reloaded.flush()
        #expect(reloaded.mark(for: url) == ReviewMark(rating: 4, label: .green, pick: .keep))
        #expect(
            ReviewMark(rating: 99, label: .purple, pick: .reject)
                == ReviewMark(rating: 5, label: .purple, pick: .reject))
        #expect(ReviewMark(rating: -3) == ReviewMark(rating: 0))
    }

    @MainActor @Test func undoRestoresPriorMarksAndPersistsRemoval() async throws {
        let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: container) }
        let url = URL(fileURLWithPath: "/tmp/review-\(UUID()).jpg")
        let store = ReviewMarksStore(directory: container)
        #expect(!store.canUndo)
        #expect(!store.undo())
        store.set(ReviewMark(rating: 3), for: url)
        store.set(ReviewMark(rating: 5, label: .blue, pick: .reject), for: url)
        store.set(ReviewMark(rating: 5, label: .blue, pick: .reject), for: url)
        #expect(store.undo())
        #expect(store.mark(for: url) == ReviewMark(rating: 3))
        await store.flush()
        #expect(await reloadedMark(for: url, in: container) == ReviewMark(rating: 3))
        #expect(store.undo())
        #expect(store.mark(for: url).isEmpty)
        await store.flush()
        #expect(await reloadedMark(for: url, in: container).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: container.path).isEmpty)
        #expect(!store.canUndo)
    }

    @MainActor @Test func failedRemovalKeepsTheLatestDecisionAndProtectsUnexpectedDirectories() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = root.appending(path: "container")
        let store = ReviewMarksStore(directory: container)
        let url = root.appending(path: "photo.jpg")
        store.set(ReviewMark(rating: 2), for: url)
        await store.flush()
        let manager = FileManager.default
        let files = try manager.contentsOfDirectory(at: container, includingPropertiesForKeys: nil)
        let file = try #require(files.first)
        let backup = root.appending(path: "backup")
        try manager.moveItem(at: file, to: backup)
        try manager.createDirectory(at: file, withIntermediateDirectories: false)
        let sentinel = file.appending(path: "keep")
        try Data([42]).write(to: sentinel)
        store.set(ReviewMark(), for: url)
        await store.flush()
        #expect(store.mark(for: url).isEmpty)
        #expect(store.failures[url] != nil && store.hasUnsavedChanges)
        #expect(try Data(contentsOf: sentinel) == Data([42]))
        let cancelled = await store.finishSaving { _ in .cancel }
        let discarded = await store.finishSaving { _ in .discard }
        #expect(!cancelled && discarded)
        try manager.removeItem(at: file)
        try manager.moveItem(at: backup, to: file)
        var attempts = 0
        let saved = await store.finishSaving { _ in
            attempts += 1
            return attempts == 1 ? .retry : .cancel
        }
        #expect(saved && !store.hasUnsavedChanges)
        #expect(!manager.fileExists(atPath: file.path))
        #expect(await reloadedMark(for: url, in: container).isEmpty)
    }

    @MainActor @Test func pendingEditsAndUndoSupersedeSavedAndFailedValues() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let container = root.appending(path: "container")
        try Data().write(to: container)
        let store = ReviewMarksStore(directory: container)
        let first = root.appending(path: "a.jpg")
        let second = root.appending(path: "b.jpg")
        store.set(ReviewMark(rating: 1), for: first)
        store.set(ReviewMark(rating: 2), for: second)
        await store.flush()
        #expect(store.failures.count == 2)
        try manager.removeItem(at: container)
        store.retry()
        await Task.yield()
        let latest = ReviewMark(rating: 4, label: .yellow)
        store.set(latest, for: first)
        store.set(ReviewMark(rating: 5), for: first)
        #expect(store.undo())
        #expect(store.isSaving && store.mark(for: first) == latest)
        await store.flush()
        #expect(!store.hasUnsavedChanges)
        #expect(await reloadedMark(for: first, in: container) == latest)
        #expect(await reloadedMark(for: second, in: container) == ReviewMark(rating: 2))
        let reload = ReviewMarksStore(directory: container)
        reload.set(ReviewMark(rating: 3), for: first)
        await reload.flush()
        #expect(reload.mark(for: first) == ReviewMark(rating: 3))
        #expect(reload.undo())
        await reload.flush()
        #expect(await reloadedMark(for: first, in: container) == latest)
    }

    @MainActor private func reloadedMark(for url: URL, in container: URL) async -> ReviewMark {
        let store = ReviewMarksStore(directory: container)
        await store.flush()
        return store.mark(for: url)
    }

    @Test func xmpRoundTripHandlesLabelsPicksAndEscaping() throws {
        let url = URL(fileURLWithPath: "/tmp/A & B \"quoted\"/photo.jpg")
        for label in ReviewLabel.allCases {
            for pick in ReviewPick.allCases {
                let mark = ReviewMark(rating: 2, label: label, pick: pick)
                let parsed = try #require(ReviewXMP.parse(ReviewXMP.string(for: mark, url: url)))
                #expect(parsed.url == url)
                #expect(parsed.mark == mark)
            }
        }
        #expect(
            ReviewXMP.parse(
                """
                <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF><rdf:Description
                xmp:Rating="7" xmp:Label="Yellow" xmp:PickStatus="-1" fi:URL="file:///tmp/other.jpg"/>
                </rdf:RDF></x:xmpmeta>
                """)?.mark == ReviewMark(rating: 5, label: .yellow, pick: .reject))
        #expect(ReviewXMP.parse("<broken") == nil)
    }

    @MainActor @Test func markFiltersAndUndoUpdateVisibleList() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReviewMarksStore(directory: root.appending(path: "container"))
        let first = MediaItem(
            url: root.appending(path: "a.jpg"), kind: .photo, folderAccess: nil)
        let second = MediaItem(
            url: root.appending(path: "b.jpg"), kind: .photo, folderAccess: nil)
        store.set(ReviewMark(rating: 5, label: .green, pick: .keep), for: first.url)
        store.set(ReviewMark(rating: 2, label: .red, pick: .reject), for: second.url)
        let browser = BrowserModel(review: store)
        browser.display(MediaLibrary(id: UUID(), items: [first, second], folder: nil))
        #expect(browser.visible.map(\.url) == [first.url, second.url])
        browser.minRating = 4
        #expect(browser.visible.map(\.url) == [first.url])
        browser.minRating = 0
        browser.pickFilter = .reject
        #expect(browser.visible.map(\.url) == [second.url])
        browser.pickFilter = nil
        browser.labelFilter = .green
        #expect(browser.visible.map(\.url) == [first.url])
        browser.labelFilter = nil
        #expect(browser.visible.count == 2)
        #expect(browser.currentMark.rating == 5)
        browser.minRating = 4
        browser.setMark(ReviewMark(rating: 1))
        #expect(browser.visible.isEmpty)
        browser.undoMark()
        #expect(browser.visible.map(\.url) == [first.url])
        #expect(browser.currentMark.rating == 5)
        browser.clearFilters()
        #expect(browser.visible.count == 2 && !browser.hasMarkFilter)
        await store.flush()
    }
}

extension ViewerTests {
    @Test func reviewSaveFailureInInspector() async throws {
        let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: container)
        defer { try? FileManager.default.removeItem(at: container) }
        let store = ReviewMarksStore(directory: container)
        let item = MediaItem(url: try ViewerFixtures.file("01-photo.png"), kind: .photo, folderAccess: nil)
        store.set(ReviewMark(rating: 4, label: .green, pick: .keep), for: item.url)
        await store.flush()
        try #require(store.failures[item.url] != nil)
        let inspector = MediaInfoView(item: item, details: nil, review: store)
        try await withHostedWindow(
            inspector.background(Color(nsColor: .windowBackgroundColor)),
            size: NSSize(width: 350, height: 430), appearance: .aqua
        ) { _, host in
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            try recordLayout(host, name: "ReviewSaveFailure.png")
        }
    }
}
