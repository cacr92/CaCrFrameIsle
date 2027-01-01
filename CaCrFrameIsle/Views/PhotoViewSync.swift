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
            analysisMask = nil
            return
        }
        analysisMask = PhotoAnalysis.mask(source, clipping: clipping, peaking: peaking)
        if analysisOverlay == nil {
            let overlay = NSImageView()
            overlay.imageScaling = .scaleAxesIndependently
            overlay.autoresizingMask = [.width, .height]
            overlay.isEditable = false
            photo.addSubview(overlay)
            analysisOverlay = overlay
        }
        positionAnalysis()
    }

    // 用户旋转只更新绘制变换，沿用已计算的遮罩。
    func positionAnalysis() {
        guard let overlay = analysisOverlay else { return }
        let drawing = PhotoCanvas(original: canvas, turns: turns)
        overlay.image = analysisMask.map { drawing.image($0) }
        overlay.frame = photo.bounds
        overlay.isHidden = analysisMask == nil
    }
}

/// 原图、分析遮罩与瓦片使用相同的显示方向。源像素已由解码器按 EXIF 转正。
struct PhotoCanvas {
    let original: CGSize
    let size: CGSize
    let transform: CGAffineTransform

    init(original: CGSize, turns: Int, display: CGSize? = nil) {
        self.original = original
        let rotated = CGSize(width: original.height, height: original.width)
        size = display ?? (turns.isMultiple(of: 2) ? original : rotated)
        transform = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .rotated(by: -CGFloat(turns) * .pi / 2)
            .translatedBy(x: -original.width / 2, y: -original.height / 2)
    }

    func image(_ source: CGImage, checkerboard: CGImage? = nil) -> NSImage {
        NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            if let checkerboard {
                context.clip(to: CGRect(origin: .zero, size: size))
                context.draw(checkerboard, in: CGRect(x: 0, y: 0, width: 16, height: 16), byTiling: true)
            }
            context.concatenate(transform)
            context.draw(source, in: CGRect(origin: .zero, size: original))
            return true
        }
    }
}
