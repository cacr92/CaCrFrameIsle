import SwiftUI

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
