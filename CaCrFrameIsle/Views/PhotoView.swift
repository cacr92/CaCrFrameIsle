import SwiftUI

@MainActor
final class PhotoControls {
    weak var scroll: PhotoScrollView?
}

struct PhotoView: NSViewRepresentable {
    let image: CGImage
    let controls: PhotoControls

    func makeNSView(context: Context) -> PhotoScrollView {
        let scroll = PhotoScrollView()
        controls.scroll = scroll
        scroll.show(image)
        return scroll
    }

    func updateNSView(_ scroll: PhotoScrollView, context: Context) {
        if scroll.source !== image { scroll.show(image) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PhotoScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}

private final class CenteredClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return rect }
        let size = documentView.frame.size
        if size.width < rect.width { rect.origin.x = (size.width - rect.width) / 2 }
        if size.height < rect.height { rect.origin.y = (size.height - rect.height) / 2 }
        return rect
    }
}

/// NSScrollView handles pinch, scrolling, zoom limits and scroll indicators.
final class PhotoScrollView: NSScrollView {
    private let photo = NSImageView()
    private(set) var source: CGImage?
    private enum Sizing { case automatic, fit, manual }
    private var sizing = Sizing.automatic
    private var turns = 0
    private var fittedSize = CGSize.zero

    func show(_ image: CGImage) {
        if source == nil {
            let click = NSClickGestureRecognizer(target: self, action: #selector(doubleClick(_:)))
            click.numberOfClicksRequired = 2
            photo.addGestureRecognizer(click)
        }
        source = image
        sizing = .automatic
        turns = 0
        drawsBackground = false
        contentView = CenteredClipView()
        contentView.drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = true
        scrollerStyle = .overlay
        autohidesScrollers = true
        allowsMagnification = true
        minMagnification = 0.01
        maxMagnification = 16
        documentView = photo
        updateImage()
    }

    func rotate() {
        turns = (turns + 1) % 4
        updateImage()
    }

    private func updateImage() {
        guard let source else { return }
        let original = CGSize(width: source.width, height: source.height)
        let size = turns.isMultiple(of: 2) ? original : CGSize(width: source.height, height: source.width)
        let angle = -CGFloat(turns) * .pi / 2
        // Draw from the original decoded preview on every turn, without resampling or writing to disk.
        photo.image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: angle)
            context.draw(
                source,
                in: CGRect(
                    x: -original.width / 2, y: -original.height / 2,
                    width: original.width, height: original.height))
            context.restoreGState()
            return true
        }
        photo.frame = CGRect(origin: .zero, size: size)
        if sizing == .manual { sizing = .automatic }
        resizePhoto()
    }

    override func layout() {
        super.layout()
        if sizing != .manual && fittedSize != bounds.size { resizePhoto() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if sizing == .automatic { resizePhoto() }
    }

    func fit() {
        sizing = .fit
        resizePhoto()
    }

    private func resizePhoto() {
        fittedSize = bounds.size
        let size = photo.frame.size
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let fitScale = min(bounds.width / size.width, bounds.height / size.height)
        let scale = sizing == .automatic ? min(nativeScale, fitScale) : fitScale
        magnification = min(maxMagnification, max(minMagnification, scale))
        contentView.scroll(to: contentView.constrainBoundsRect(contentView.bounds).origin)
    }

    private var nativeScale: CGFloat { 1 / (window?.backingScaleFactor ?? 1) }

    private var fitExceedsNative: Bool {
        bounds.width > photo.frame.width * nativeScale && bounds.height > photo.frame.height * nativeScale
    }

    @objc private func doubleClick(_ click: NSClickGestureRecognizer) {
        toggleZoom(at: click.location(in: contentView))
    }

    override func smartMagnify(with event: NSEvent) {
        toggleZoom(at: contentView.convert(event.locationInWindow, from: nil))
    }

    func toggleZoom(at point: CGPoint) {
        guard photo.frame.contains(point), contentView.bounds.contains(point) else { return }
        if sizing == .manual {
            fit()
        } else if sizing == .fit && magnification > nativeScale {
            sizing = .automatic
            resizePhoto()
        } else if sizing == .automatic && fitExceedsNative {
            fit()
        } else {
            zoom(by: magnification < nativeScale ? nativeScale / magnification : 2, at: point)
        }
    }

    func zoom(by factor: CGFloat, at point: CGPoint? = nil) {
        guard factor.isFinite, factor > 0 else { return }
        let rect = contentView.bounds
        guard rect.width > 0, rect.height > 0 else { return }
        sizing = .manual
        let anchor = point ?? CGPoint(x: rect.midX, y: rect.midY)
        let scale = min(maxMagnification, max(minMagnification, magnification * factor))
        setMagnification(scale, centeredAt: anchor)
    }

    override func magnify(with event: NSEvent) {
        sizing = .manual
        super.magnify(with: event)
    }
}
