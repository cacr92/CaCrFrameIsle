import AppKit
import CoreGraphics
import Foundation

/// 在当前缩放视口上异步补齐原始像素瓦片。未就绪的区域仍显示预览图。
@MainActor
final class PhotoTileOverlay: NSView {
    private struct Key: Hashable {
        let column: Int
        let row: Int
    }

    private weak var owner: PhotoScrollView?
    private let source: PhotoTileSource
    private let sourceID: ObjectIdentifier
    private var tiles: [Key: CachedPixels] = [:]
    private var pending: Set<Key> = []
    private var tasks: [Key: Task<Void, Never>] = [:]
    private var generation = UUID()

    init(owner: PhotoScrollView, source: PhotoTileSource) {
        self.owner = owner
        self.source = source
        sourceID = ObjectIdentifier(source)
        super.init(frame: .zero)
        isHidden = true
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.wantsExtendedDynamicRangeContent = true
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { cancel() }
        super.viewWillMove(toWindow: newWindow)
    }

    func cancel() {
        generation = UUID()
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        pending.removeAll()
        tiles.removeAll()
        isHidden = true
        let tileSource = source
        Task { await tileSource.clearCache() }
    }

    /// 显示坐标中的可见矩形映射到原图像素坐标，支持 0/90/180/270 度显示旋转。
    static func sourceRect(
        visible: CGRect, displaySize: CGSize, imageSize: CGSize, turns: Int
    ) -> CGRect {
        guard displaySize.width > 0, displaySize.height > 0,
            imageSize.width > 0, imageSize.height > 0,
            !visible.isNull, !visible.isEmpty
        else { return .null }
        let angle = -CGFloat(turns) * .pi / 2
        let transform =
            CGAffineTransform(
                translationX: displaySize.width / 2, y: displaySize.height / 2
            )
            .rotated(by: angle)
            .translatedBy(x: -imageSize.width / 2, y: -imageSize.height / 2)
        let rect = visible.applying(transform.inverted()).intersection(
            CGRect(origin: .zero, size: imageSize))
        return rect.isNull || rect.isEmpty ? .null : rect
    }

    /// 只保留视口附近会显示的瓦片；低倍率时完全隐藏等待，不抢首图解码。
    func refresh() {
        guard let owner else { return }
        let display = bounds.size
        let imageSize = source.pixelSize
        let scale = owner.magnification * owner.backingScale
        guard scale >= 0.5, display.width > 0, display.height > 0,
            imageSize.width > 0, imageSize.height > 0
        else {
            cancel()
            return
        }
        let visible = owner.contentView.documentVisibleRect.intersection(bounds)
        let sourceRect = Self.sourceRect(
            visible: visible, displaySize: display, imageSize: imageSize, turns: owner.turns)
        guard !sourceRect.isNull, !sourceRect.isEmpty else {
            cancel()
            return
        }
        isHidden = false
        let desired = Self.keys(in: sourceRect, imageSize: imageSize)
        let desiredSet = Set(desired)
        for key in tiles.keys where !desiredSet.contains(key) {
            tiles.removeValue(forKey: key)
            needsDisplay = true
        }
        for (key, task) in tasks where !desiredSet.contains(key) {
            task.cancel()
            tasks[key] = nil
            pending.remove(key)
        }
        let token = generation
        let tileSource = source
        let tileSourceID = sourceID
        for key in desired where tiles[key] == nil && !pending.contains(key) {
            pending.insert(key)
            let task = Task { @MainActor [weak self] in
                let image = await tileSource.displayTile(column: key.column, row: key.row)
                guard let self, self.generation == token, self.sourceID == tileSourceID,
                    !Task.isCancelled
                else { return }
                self.pending.remove(key)
                self.tasks[key] = nil
                if let image {
                    self.tiles[key] = image
                    self.needsDisplay = true
                }
            }
            tasks[key] = task
        }
    }

    #if DEBUG
        func renderedTileCount() async -> Int {
            await source.renderedTileCount
        }
    #endif

    private static func keys(in rect: CGRect, imageSize: CGSize) -> [Key] {
        let tile = CGFloat(PhotoTileSource.tileSize)
        let columns = Int(ceil(imageSize.width / tile))
        let rows = Int(ceil(imageSize.height / tile))
        let minColumn = max(0, Int(floor(rect.minX / tile)))
        let maxColumn = min(columns - 1, Int(floor((rect.maxX - 0.001) / tile)))
        let minRow = max(0, Int(floor((imageSize.height - rect.maxY) / tile)))
        let maxRow = min(rows - 1, Int(floor((imageSize.height - rect.minY - 0.001) / tile)))
        guard minColumn <= maxColumn, minRow <= maxRow else { return [] }
        var result: [Key] = []
        for row in minRow...maxRow {
            for column in minColumn...maxColumn {
                result.append(Key(column: column, row: row))
            }
        }
        return result
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner, !tiles.isEmpty, let context = NSGraphicsContext.current?.cgContext else {
            return
        }
        let display = bounds.size
        let imageSize = source.pixelSize
        let angle = -CGFloat(owner.turns) * .pi / 2
        let tile = CGFloat(PhotoTileSource.tileSize)
        context.saveGState()
        context.translateBy(x: display.width / 2, y: display.height / 2)
        context.rotate(by: angle)
        context.translateBy(x: -imageSize.width / 2, y: -imageSize.height / 2)
        for (key, pixels) in tiles {
            let originX = CGFloat(key.column) * tile
            let top = CGFloat(key.row) * tile
            let width = min(tile, imageSize.width - originX)
            let height = min(tile, imageSize.height - top)
            guard width > 0, height > 0 else { continue }
            let rect = CGRect(
                x: originX, y: imageSize.height - top - height, width: width, height: height)
            context.draw(pixels.image, in: rect)
        }
        context.restoreGState()
    }
}

extension PhotoScrollView {
    #if DEBUG
        var hasTileOverlay: Bool { tileOverlay != nil }

        func renderedTileCount() async -> Int {
            await tileOverlay?.renderedTileCount() ?? 0
        }
    #endif

    func attachTiles(_ tiles: PhotoTileSource?) {
        let id = tiles.map(ObjectIdentifier.init)
        guard id != tileSourceID else { return }
        tileOverlay?.cancel()
        tileOverlay?.removeFromSuperview()
        tileOverlay = nil
        tileSourceID = id
        guard let tiles, let document = documentView else { return }
        let overlay = PhotoTileOverlay(owner: self, source: tiles)
        overlay.frame = document.bounds
        document.addSubview(overlay, positioned: .above, relativeTo: nil)
        tileOverlay = overlay
        overlay.refresh()
    }
}
