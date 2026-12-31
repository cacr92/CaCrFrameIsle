import AppKit
import Foundation
import Testing

@testable import CaCrFrameIsle

struct MediaGalleryTests {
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
