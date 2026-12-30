import SwiftUI

@MainActor @Observable
final class PhotoControls {
    @ObservationIgnored weak var scroll: PhotoScrollView?
    var pixelLimit = 0
    var scale: CGFloat = 1
    var playbackID: UUID?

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

    func makeNSView(context: Context) -> PhotoScrollView {
        let scroll = PhotoScrollView()
        controls.scroll = scroll
        scroll.controls = controls
        scroll.fullScreen = fullScreen
        scroll.showCheckerboard = showCheckerboard
        scroll.show(image, originalSize: originalSize)
        for _ in 0..<initialTurns { scroll.rotate() }
        if let version, let originalSize {
            paging?.attach(scroll, page: .init(version: version, size: originalSize, orientation: orientation))
        }
        return scroll
    }

    func updateNSView(_ scroll: PhotoScrollView, context: Context) {
        scroll.fullScreen = fullScreen
        scroll.showCheckerboard = showCheckerboard
        if scroll.source !== image { scroll.upgrade(image) }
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

/// 点回图片时允许窗口把焦点从搜索框交还给预览，解码和翻页本身不抢焦点。
private final class PhotoImageView: NSImageView {
    override var acceptsFirstResponder: Bool { true }
}

/// NSScrollView handles pinch, scrolling, zoom limits and scroll indicators.
final class PhotoScrollView: NSScrollView {
    private let photo = PhotoImageView()
    private(set) var source: CGImage?
    private enum Sizing { case automatic, fit, manual }
    private var sizing = Sizing.automatic
    var fullScreen = false {
        didSet {
            if fullScreen != oldValue && sizing == .automatic { resizePhoto() }
        }
    }
    private(set) var turns = 0
    private var fittedSize = CGSize.zero
    private var dragOrigin: CGPoint?
    var pendingPosition: PhotoPaging.Position?

    weak var controls: PhotoControls?
    private var canvas = CGSize.zero
    private var requested = 0
    private var reportedScale: CGFloat = 0
    var showCheckerboard = false {
        didSet {
            if oldValue != showCheckerboard { updateImage(reset: false) }
        }
    }

    private static let checkerboard: CGImage? = {
        guard
            let context = CGContext(
                data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.setFillColor(gray: 0.88, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        context.setFillColor(gray: 0.65, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        context.fill(CGRect(x: 8, y: 8, width: 8, height: 8))
        return context.makeImage()
    }()

    func show(_ image: CGImage, originalSize: CGSize? = nil) {
        // 不随解码档位改变文档坐标。旋转、锚点及滚动范围都以同一张画布为准。
        let size = originalSize ?? CGSize(width: image.width, height: image.height)
        let ratio = min(1, CGFloat(MediaFile.previewLimit) / max(size.width, size.height))
        canvas = CGSize(width: max(1, size.width * ratio), height: max(1, size.height * ratio))
        requested = 0
        pendingPosition = nil
        if source == nil {
            let click = NSClickGestureRecognizer(target: self, action: #selector(doubleClick))
            click.numberOfClicksRequired = 2
            photo.addGestureRecognizer(click)
            let drag = NSPanGestureRecognizer(target: self, action: #selector(dragPhoto(_:)))
            drag.buttonMask = 1
            drag.delegate = self
            photo.addGestureRecognizer(drag)
        }
        source = image
        sizing = .automatic
        turns = 0
        drawsBackground = false
        // 视口由 SwiftUI 排好，避免滚动视图再为隐藏的工具栏留出顶部空间。
        automaticallyAdjustsContentInsets = false
        contentInsets = NSEdgeInsets()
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

    func rotate(clockwise: Bool = true) {
        pendingPosition = nil
        turns = (turns + (clockwise ? 1 : 3)) % 4
        updateImage()
    }

    func replaceFrame(_ frame: CGImage) {
        guard let source, source !== frame, source.width == frame.width, source.height == frame.height else {
            return
        }
        self.source = frame
        updateImage(reset: false)
    }

    func upgrade(_ image: CGImage) {
        guard let source, max(image.width, image.height) > max(source.width, source.height) else { return }
        self.source = image
        updateImage(reset: false)
    }

    private func updateImage(reset: Bool = true) {
        guard let source else { return }
        let original = canvas
        let size = turns.isMultiple(of: 2) ? original : CGSize(width: original.height, height: original.width)
        let angle = -CGFloat(turns) * .pi / 2
        let tile = showCheckerboard ? Self.checkerboard : nil
        // Draw from the original decoded preview on every turn, without resampling or writing to disk.
        photo.image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            if let tile {
                context.clip(to: CGRect(origin: .zero, size: size))
                context.draw(tile, in: CGRect(x: 0, y: 0, width: 16, height: 16), byTiling: true)
            }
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
        guard reset else { return }
        photo.frame = CGRect(origin: .zero, size: size)
        if sizing == .manual { sizing = .automatic }
        resizePhoto()
    }

    override func layout() {
        super.layout()
        if sizing != .manual && fittedSize != bounds.size { resizePhoto() }
        restorePositionIfReady()
        requestDetail()
    }

    private var backingScale: CGFloat = 1

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { updateBackingScale(window.backingScaleFactor) }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let window { updateBackingScale(window.backingScaleFactor) }
    }

    func updateBackingScale(_ scale: CGFloat) {
        guard scale.isFinite, scale > 0, scale != backingScale else { return }
        let previous = backingScale
        backingScale = scale
        if sizing == .manual {
            // 文档坐标在换屏时不变。保留预览像素倍率，并围绕当前可见区中心换算。
            zoom(by: previous / scale)
        } else {
            resizePhoto()
        }
        requestDetail()
    }

    func fit() {
        pendingPosition = nil
        sizing = .fit
        resizePhoto()
    }

    private func resizePhoto() {
        dragOrigin = nil
        fittedSize = bounds.size
        let size = photo.frame.size
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let fitScale = min(bounds.width / size.width, bounds.height / size.height)
        let scale = sizing == .automatic && !fullScreen ? min(nativeScale, fitScale) : fitScale
        magnification = min(maxMagnification, max(minMagnification, scale))
        contentView.scroll(to: contentView.constrainBoundsRect(contentView.bounds).origin)
        requestDetail()
    }

    private func requestDetail() {
        guard controls != nil, bounds.width > 0, bounds.height > 0 else { return }
        let length = max(canvas.width, canvas.height) * magnification
        let limit = MediaFile.pixelLimit(for: length, scale: backingScale)
        let scale = magnification / nativeScale
        guard limit != requested || scale != reportedScale else { return }
        requested = limit
        reportedScale = scale
        // 等本轮布局完成后再通知 SwiftUI，连续缩放只保留最后的需求。
        Task { @MainActor [weak self] in
            guard let self, requested == limit, reportedScale == scale else { return }
            if controls?.pixelLimit != limit { controls?.pixelLimit = limit }
            controls?.scale = scale
        }
    }

    private var nativeScale: CGFloat { 1 / backingScale }

    func zoom(toPixelScale scale: CGFloat) {
        zoom(by: scale * nativeScale / magnification)
    }

    private var fitExceedsNative: Bool {
        bounds.width > photo.frame.width * nativeScale && bounds.height > photo.frame.height * nativeScale
    }

    @objc func doubleClick() {
        window?.toggleFullScreen(nil)
    }

    override func smartMagnify(with event: NSEvent) {
        toggleZoom(at: contentView.convert(event.locationInWindow, from: nil))
    }

    func toggleZoom(at point: CGPoint) {
        guard photo.frame.contains(point), contentView.bounds.contains(point) else { return }
        if sizing == .manual {
            fit()
        } else if fullScreen && magnification > nativeScale {
            zoom(by: nativeScale / magnification, at: point)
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
        dragOrigin = nil
        sizing = .manual
        let anchor = point ?? CGPoint(x: rect.midX, y: rect.midY)
        let scale = min(maxMagnification, max(minMagnification, magnification * factor))
        setMagnification(scale, centeredAt: anchor)
        requestDetail()
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY)
        let point = contentView.convert(event.locationInWindow, from: nil)
        let handled = zoomWheel(
            delta: delta, precise: event.hasPreciseScrollingDeltas, modifiers: event.modifierFlags,
            momentum: event.momentumPhase, at: point)
        if !handled { super.scrollWheel(with: event) }
    }

    override func magnify(with event: NSEvent) {
        dragOrigin = nil
        sizing = .manual
        super.magnify(with: event)
        requestDetail()
    }
}

extension PhotoScrollView: NSGestureRecognizerDelegate {
    private var canPan: Bool {
        let viewport = contentView.bounds
        return photo.frame.width > viewport.width || photo.frame.height > viewport.height
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
        canPan
    }

    @objc private func dragPhoto(_ gesture: NSPanGestureRecognizer) {
        pan(gesture.state, translation: gesture.translation(in: contentView))
    }

    func pan(_ state: NSGestureRecognizer.State, translation: CGPoint) {
        switch state {
        case .began:
            dragOrigin = canPan ? contentView.bounds.origin : nil
        case .changed, .ended:
            break
        default:
            dragOrigin = nil
            return
        }
        defer { if state == .ended { dragOrigin = nil } }
        // 手势返回视口坐标系里的累计位移，缩放已计入转换，不能再次除以放大倍数。
        guard let start = dragOrigin, translation.x.isFinite, translation.y.isFinite else { return }
        var rect = contentView.bounds
        rect.origin = CGPoint(x: start.x - translation.x, y: start.y - translation.y)
        contentView.scroll(to: contentView.constrainBoundsRect(rect).origin)
        reflectScrolledClipView(contentView)
    }
}

extension PhotoScrollView {
    @discardableResult
    func zoomWheel(
        delta: CGPoint, precise: Bool, modifiers: NSEvent.ModifierFlags,
        momentum: NSEvent.Phase, at point: CGPoint
    ) -> Bool {
        let keys: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        guard modifiers.intersection(keys) == .command, momentum.isEmpty,
            delta.x.isFinite, delta.y.isFinite, abs(delta.y) > abs(delta.x),
            contentView.bounds.contains(point), photo.frame.contains(point)
        else { return false }
        // 连续滚动的增量以点计，普通滚轮按刻度计。单个事件最多改变一档。
        let steps = min(1, max(-1, precise ? delta.y / 100 : delta.y))
        zoom(by: pow(1.2, steps), at: point)
        return true
    }
}

extension PhotoScrollView {
    var manualPosition: PhotoPaging.Position? {
        let rect = contentView.bounds
        guard sizing == .manual, turns == 0, canvas.width > 0, canvas.height > 0,
            rect.width > 0, rect.height > 0
        else { return nil }
        let center = CGPoint(x: rect.midX / canvas.width, y: rect.midY / canvas.height)
        return .init(scale: magnification / nativeScale, center: center)
    }

    private func restorePositionIfReady() {
        guard let position = pendingPosition, window != nil, !bounds.isEmpty,
            !contentView.bounds.isEmpty, !photo.frame.isEmpty
        else { return }
        pendingPosition = nil
        zoom(toPixelScale: position.scale)
        var rect = contentView.bounds
        rect.origin = CGPoint(
            x: position.center.x * canvas.width - rect.width / 2,
            y: position.center.y * canvas.height - rect.height / 2)
        contentView.scroll(to: contentView.constrainBoundsRect(rect).origin)
        reflectScrolledClipView(contentView)
    }
}
