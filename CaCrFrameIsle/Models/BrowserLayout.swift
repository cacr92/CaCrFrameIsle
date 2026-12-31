import AppKit
import CoreGraphics
import Foundation

enum BrowserLayoutMode: String, CaseIterable, Sendable {
    case filmstrip = "胶片条"
    case grid = "网格"
    case waterfall = "瀑布流"

    var symbol: String {
        switch self {
        case .filmstrip: "rectangle.bottomthird.inset.filled"
        case .grid: "square.grid.2x2"
        case .waterfall: "rectangle.grid.1x2"
        }
    }
}

struct FilmstripWheelStepper {
    private var accumulated: CGFloat = 0

    mutating func step(delta: CGFloat, precise: Bool, phase: NSEvent.Phase) -> Int {
        if phase.contains(.ended) || phase.contains(.cancelled) {
            accumulated = 0
            return 0
        }
        guard delta.isFinite, delta != 0 else { return 0 }
        if !precise { return delta < 0 ? 1 : -1 }
        if phase.contains(.began) { accumulated = 0 }
        accumulated += delta
        guard abs(accumulated) >= 30 else { return 0 }
        let direction = accumulated < 0 ? 1 : -1
        accumulated = 0
        return direction
    }
}

extension BrowserModel {
    func setStripHeight(_ height: CGFloat) {
        guard height.isFinite else { return }
        stripHeight = min(320, max(72, height))
    }
}
