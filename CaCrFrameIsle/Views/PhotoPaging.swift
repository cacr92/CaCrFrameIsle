import SwiftUI

/// 每个窗口独立。只在相邻图片间传递一次手动视口，不保留图像、目录访问或控件。
@MainActor @Observable
final class PhotoPaging {
    struct Page {
        let version: MediaItem.PreviewID
        let size: CGSize
        let orientation: Int
    }

    struct Position {
        let scale: CGFloat
        let center: CGPoint
    }

    private struct Transfer {
        let target: MediaItem.PreviewID
        let previous: Page
        let position: Position
    }

    var enabled = false {
        didSet { if !enabled { reset() } }
    }
    @ObservationIgnored private weak var view: PhotoScrollView?
    @ObservationIgnored private var current: Page?
    @ObservationIgnored private var pending: Transfer?

    func reset() { pending = nil }

    func scroll(for version: MediaItem.PreviewID) -> PhotoScrollView? {
        current?.version == version ? view : nil
    }

    func prepare(from source: MediaItem, to target: MediaItem) {
        reset()
        guard enabled, source.kind == .photo, target.kind == .photo, target.cloud.readable,
            let current, current.version == source.previewID, let position = view?.manualPosition
        else { return }
        pending = Transfer(target: target.previewID, previous: current, position: position)
    }

    func attach(_ scroll: PhotoScrollView, page: Page) {
        view = scroll
        current = page
        guard enabled, let transfer = pending, transfer.target == page.version else { return }
        reset()
        guard page.size == transfer.previous.size, page.orientation == transfer.previous.orientation,
            (1...8).contains(page.orientation)
        else { return }
        scroll.pendingPosition = transfer.position
    }
}
