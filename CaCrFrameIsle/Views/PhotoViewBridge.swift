import SwiftUI

struct DeviationKey: PreferenceKey {
    static let defaultValue: Int? = nil
    static func reduce(value: inout Int?, nextValue: () -> Int?) { value = nextValue() ?? value }
}

/// 只把当前预览的百分比传给标题，切页、解码失败或退出时不保留上张图的读数。
struct PhotoDeviation: ViewModifier {
    let item: MediaItem
    let image: CGImage
    let first: PhotoComparison.Reference?
    @State private var result: (pair: Pair, percent: Int?)?

    private struct Pair: Equatable {
        let current: MediaItem.PreviewID
        let first: MediaItem.PreviewID
        let preview: ObjectIdentifier
    }

    func body(content: Content) -> some View {
        let pair = first.map { Pair(current: item.previewID, first: $0.version, preview: ObjectIdentifier(image)) }
        content.preference(key: DeviationKey.self, value: result?.pair == pair ? result?.percent : nil)
            .task(id: pair) {
                guard let pair, let first else {
                    result = nil
                    return
                }
                let percent = await Self.sample(image, first.image)
                if !Task.isCancelled { result = (pair, percent) }
            }
    }

    @concurrent private static func sample(_ image: CGImage, _ first: CGImage) async -> Int? {
        Task.isCancelled ? nil : PhotoComparison.deviation(image, from: first)
    }
}

@MainActor @Observable
final class PhotoControls {
    @ObservationIgnored weak var scroll: PhotoScrollView?
    var pixelLimit = 0
    var scale: CGFloat = 1
    var playbackID: UUID?
    var showClipping = false
    var showPeaking = false
    var afPoint: CGPoint?

    func toggleGIF() { playbackID = playbackID == nil ? UUID() : nil }
}

struct PhotoView: NSViewRepresentable {
    let image: CGImage
    let controls: PhotoControls
    let originalSize: CGSize?
    var paging: PhotoPaging?
    var version: MediaItem.PreviewID?
    var orientation = 1
    var initialTurns = 0
    var showCheckerboard = false
    var fullScreen = false
    var tiles: PhotoTileSource?
    var sync: PhotoViewportSync?

    func makeNSView(context: Context) -> PhotoScrollView {
        let scroll = PhotoScrollView()
        controls.scroll = scroll
        scroll.controls = controls
        scroll.fullScreen = fullScreen
        scroll.showCheckerboard = showCheckerboard
        scroll.show(image, originalSize: originalSize, tiles: tiles)
        for _ in 0..<initialTurns { scroll.rotate() }
        if let version, let originalSize {
            paging?.attach(scroll, page: .init(version: version, size: originalSize, orientation: orientation))
        }
        scroll.sync = sync
        return scroll
    }

    func updateNSView(_ scroll: PhotoScrollView, context: Context) {
        scroll.fullScreen = fullScreen
        scroll.showCheckerboard = showCheckerboard
        scroll.sync = sync
        scroll.attachTiles(tiles)
        if scroll.source !== image { scroll.upgrade(image) }
    }

    static func dismantleNSView(_ scroll: PhotoScrollView, coordinator: ()) {
        scroll.sync = nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PhotoScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}
