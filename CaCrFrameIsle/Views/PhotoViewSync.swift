import AppKit
import CoreGraphics

extension PhotoScrollView {
    var viewportState: PhotoViewportState? {
        let rect = contentView.bounds
        let frame = photo.frame
        guard rect.width > 0, rect.height > 0, frame.width > 0, frame.height > 0 else { return nil }
        return PhotoViewportState(
            turns: turns, pixelScale: magnification / nativeScale,
            center: CGPoint(x: rect.midX / frame.width, y: rect.midY / frame.height))
    }

    func applyViewportState(_ state: PhotoViewportState) {
        let changedTurns = turns != state.turns
        turns = state.turns
        if changedTurns { updateImage() }
        sizing = .manual
        let target = min(maxMagnification, max(minMagnification, state.pixelScale * nativeScale))
        let anchor = CGPoint(
            x: state.center.x * photo.frame.width, y: state.center.y * photo.frame.height)
        if abs(magnification - target) > 0.0001 || changedTurns {
            setMagnification(target, centeredAt: anchor)
        }
        let visible = contentView.bounds.size
        if visible.width > 0, visible.height > 0 {
            var rect = CGRect(origin: .zero, size: visible)
            rect.origin = CGPoint(
                x: state.center.x * photo.frame.width - visible.width / 2,
                y: state.center.y * photo.frame.height - visible.height / 2)
            contentView.scroll(to: contentView.constrainBoundsRect(rect).origin)
        }
        reflectScrolledClipView(contentView)
        tileOverlay?.refresh()
    }

    func setAnalysis() {
        guard let source else { return }
        let clipping = controls?.showClipping == true
        let peaking = controls?.showPeaking == true
        guard clipping || peaking else {
            analysisOverlay?.removeFromSuperview()
            analysisOverlay = nil
            return
        }
        let mask = PhotoAnalysis.mask(source, clipping: clipping, peaking: peaking)
        let overlay: NSImageView
        if let existing = analysisOverlay {
            overlay = existing
        } else {
            overlay = NSImageView()
            overlay.imageScaling = .scaleAxesIndependently
            overlay.autoresizingMask = [.width, .height]
            overlay.frame = photo.bounds
            overlay.isEditable = false
            photo.addSubview(overlay)
            analysisOverlay = overlay
        }
        overlay.image = mask.map { NSImage(cgImage: $0, size: displaySizeForPaint()) }
        overlay.frame = photo.bounds
        analysisOverlay?.isHidden = mask == nil
    }

    private func displaySizeForPaint() -> CGSize {
        let frame = photo.frame.size
        return frame.width > 0 && frame.height > 0 ? frame : canvas
    }
}
