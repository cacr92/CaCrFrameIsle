import Foundation
import Testing

@testable import CaCrFrameIsle

struct ReviewMarksTests {
    @MainActor @Test func marksPersistAsContainerXMPWithoutTouchingOriginals() throws {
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
        #expect(try Data(contentsOf: url) == original)
        let mediaFiles = try FileManager.default.contentsOfDirectory(atPath: media.path)
        #expect(mediaFiles == ["photo.jpg"])
        let containerFiles = try FileManager.default.contentsOfDirectory(atPath: container.path)
        #expect(containerFiles.count == 1 && containerFiles[0].hasSuffix(".xmp"))
        let xmp = try String(contentsOf: container.appending(path: containerFiles[0]), encoding: .utf8)
        #expect(xmp.contains("xmp:Rating=\"4\"") && xmp.contains("xmp:Label=\"Green\""))
        #expect(xmp.contains("xmp:PickStatus=\"1\""))

        let reloaded = ReviewMarksStore(directory: container)
        #expect(reloaded.mark(for: url) == ReviewMark(rating: 4, label: .green, pick: .keep))
        #expect(
            ReviewMark(rating: 99, label: .purple, pick: .reject)
                == ReviewMark(rating: 5, label: .purple, pick: .reject))
        #expect(ReviewMark(rating: -3) == ReviewMark(rating: 0))
    }

    @MainActor @Test func undoRestoresPriorMarksAndPersistsRemoval() throws {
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
        #expect(ReviewMarksStore(directory: container).mark(for: url) == ReviewMark(rating: 3))
        #expect(store.undo())
        #expect(store.mark(for: url).isEmpty)
        #expect(ReviewMarksStore(directory: container).mark(for: url).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: container.path).isEmpty)
        #expect(!store.canUndo)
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

    @MainActor @Test func markFiltersAndUndoUpdateVisibleList() throws {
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
    }
}
