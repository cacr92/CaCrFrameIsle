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
    private func clampedStripHeight(_ height: CGFloat) -> CGFloat {
        let minimum: CGFloat = stripLayout == .filmstrip ? 72 : 200
        return min(320, max(minimum, height))
    }

    // 手势给出从起点开始的累计位移。预览时不改动已保存的高度，取消后即可恢复。
    func heightForStripDrag(_ translation: CGFloat) -> CGFloat {
        let start = clampedStripHeight(stripHeight)
        return translation.isFinite ? clampedStripHeight(start - translation) : start
    }

    func setStripHeight(_ height: CGFloat) {
        guard height.isFinite else { return }
        stripHeight = clampedStripHeight(height)
    }
}
