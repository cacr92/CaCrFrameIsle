import AppKit
import Foundation
import SwiftUI
import Testing

@testable import CaCrFrameIsle

struct MediaGalleryTests {
    @MainActor @Test func stripDragUsesTotalTranslationAndDiscardsCancelledPreview() {
        let browser = BrowserModel()
        let other = BrowserModel()
        let offsets: [CGFloat] = [-10, -20, -30, -30, -5, 0, 5, 100, -300, 0]
        let heights = offsets.map { browser.heightForStripDrag($0) }
        #expect(heights == [106, 116, 126, 126, 101, 96, 91, 72, 320, 96])
        #expect(browser.stripHeight == 96)
        #expect(browser.heightForStripDrag(.nan) == 96)
        #expect(browser.heightForStripDrag(.infinity) == 96)
        browser.setStripHeight(browser.heightForStripDrag(-30))
        #expect(browser.stripHeight == 126)
        #expect(browser.heightForStripDrag(10) == 116)
        #expect(browser.stripHeight == 126 && other.stripHeight == 96)
    }

    @MainActor @Test func gridAndWaterfallResizeFromTheirVisibleHeight() {
        for layout in [BrowserLayoutMode.grid, .waterfall] {
            let browser = BrowserModel()
            browser.stripLayout = layout
            #expect(browser.heightForStripDrag(0) == 200)
            #expect(browser.heightForStripDrag(-10) == 210)
            #expect(browser.heightForStripDrag(20) == 200)
            browser.setStripHeight(240)
            #expect(browser.heightForStripDrag(-100) == 320)
            #expect(browser.heightForStripDrag(100) == 200)
            #expect(browser.heightForStripDrag(5) == 235)
            #expect(browser.stripHeight == 240)
        }
    }

    @Test func filmstripWheelStepsAndResetsAccumulation() {
        var stepper = FilmstripWheelStepper()
        #expect(stepper.step(delta: 0, precise: false, phase: []) == 0)
        #expect(stepper.step(delta: .nan, precise: false, phase: []) == 0)
        #expect(stepper.step(delta: -1, precise: false, phase: []) == 1)
        #expect(stepper.step(delta: 1, precise: false, phase: []) == -1)
        #expect(stepper.step(delta: -10, precise: true, phase: .began) == 0)
        #expect(stepper.step(delta: -15, precise: true, phase: .changed) == 0)
        #expect(stepper.step(delta: -10, precise: true, phase: .changed) == 1)
        #expect(stepper.step(delta: 40, precise: true, phase: .changed) == -1)
        #expect(stepper.step(delta: 45, precise: true, phase: .ended) == 0)
        #expect(stepper.step(delta: -10, precise: true, phase: .began) == 0)
        #expect(stepper.step(delta: -25, precise: true, phase: .changed) == 1)
        #expect(stepper.step(delta: 20, precise: true, phase: .cancelled) == 0)
        #expect(stepper.step(delta: 0, precise: true, phase: .began) == 0)
        #expect(stepper.step(delta: 5, precise: true, phase: .changed) == 0)
    }

    @MainActor @Test func stripLayoutAndHeightAreClampedAndSelectedItemSurvivesMoves() {
        let browser = BrowserModel()
        #expect(browser.stripLayout == .filmstrip)
        #expect(browser.stripHeight == 96)
        browser.setStripHeight(10)
        #expect(browser.stripHeight == 72)
        browser.setStripHeight(400)
        #expect(browser.stripHeight == 320)
        browser.setStripHeight(.nan)
        #expect(browser.stripHeight == 320)
        browser.stripLayout = .grid
        #expect(browser.stripLayout == .grid)
        browser.stripLayout = .waterfall
        #expect(browser.stripLayout == .waterfall)
        let items = (0..<4).map {
            MediaItem(
                url: URL(fileURLWithPath: "/tmp/gallery-\($0).jpg"), kind: .photo, folderAccess: nil)
        }
        browser.display(MediaLibrary(id: UUID(), items: items, folder: nil))
        browser.move(by: 1)
        #expect(browser.selected?.url == items[1].url)
        browser.move(by: -1)
        #expect(browser.selected?.url == items[0].url)
        browser.stripLayout = .filmstrip
        #expect(browser.stripLayout.symbol == "rectangle.bottomthird.inset.filled")
        #expect(BrowserLayoutMode.allCases.map(\.rawValue) == ["胶片条", "网格", "瀑布流"])
    }
}

extension ViewerTests {
    @Test func stripDragKeepsSelectedPhotoAndMovesByTotalDistance() async throws {
        let browser = BrowserModel()
        let sample = try ViewerFixtures.file("01-photo.png")
        browser.display(try await MediaLibrary.read([sample]))
        let strip = MediaStrip(browser: browser, thumbnails: browser.thumbnails)
        let view = strip.frame(width: 700, height: 300, alignment: .bottom)
            .background(Color(nsColor: .windowBackgroundColor))
        try await withHostedWindow(view, appearance: .aqua) { _, host in
            _ = try await rendered(NSSearchField.self, in: host)
            let offsets: [CGFloat] = [-10, -20, -30]
            let heights = offsets.map { browser.heightForStripDrag($0) }
            browser.setStripHeight(try #require(heights.last))
            try await Task.sleep(for: .milliseconds(450))
            try recordLayout(host, name: "StripDrag.png")
            #expect(heights == [106, 116, 126])
            #expect(browser.stripHeight == 126 && browser.selected?.url == sample)
        }
    }
}
