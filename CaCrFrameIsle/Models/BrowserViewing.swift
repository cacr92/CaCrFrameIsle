import Foundation

extension BrowserModel {
    struct ViewingMode {
        var immersive = false
        var immersiveInfo = false
        var windowedImmersive: Bool?
        var focusSearch = false
        var editingSearch = false
    }

    var immersive: Bool {
        get { viewing.immersive }
        set {
            viewing.immersive = newValue
            if newValue {
                viewing.focusSearch = false
                viewing.editingSearch = false
            } else {
                viewing.immersiveInfo = false
            }
        }
    }

    // 无边框和全屏都能临时查看信息，退出后仍沿用普通窗口的面板状态。
    var inspectorVisible: Bool {
        get { immersive ? viewing.immersiveInfo : showInfo }
        set {
            if immersive { viewing.immersiveInfo = newValue } else { showInfo = newValue }
        }
    }

    var isFullScreen: Bool { viewing.windowedImmersive != nil }

    func setFullScreen(_ active: Bool) {
        guard isFullScreen != active else { return }
        if active {
            viewing.windowedImmersive = immersive
            immersive = selected != nil
        } else {
            immersive = viewing.windowedImmersive == true && selected != nil
            viewing.windowedImmersive = nil
        }
    }

    func moveToEdge(last: Bool) {
        guard let next = last ? visible.indices.last : visible.indices.first else { return }
        select(visible[next].id, at: next)
    }

    func findFilename() {
        guard library != nil else { return }
        immersive = false
        viewing.focusSearch = true
    }
}

extension BrowserModel {
    func choose(_ picker: Picker) {
        slideshow.stop()
        self.picker = picker
        isPicking = true
    }

    func restoreFolders() {
        guard library == nil, request == nil, !folders.entries.isEmpty else { return }
        let last = folders.entries.first { $0.id == folders.lastFolder }
        browse(last, restoring: true)
    }

    var canReloadPhoto: Bool {
        guard let library, library.folder == nil, !library.combined, library.sources.isEmpty else { return false }
        return selected?.kind == .photo
    }

    func reloadPhoto() {
        guard canReloadPhoto, request == nil, let selected else { return }
        request = OpenRequest(urls: [selected.url], refreshing: library, photo: selected.previewID)
    }

    func reloadPhoto(_ photo: MediaItem.PreviewID, request pending: OpenRequest) async {
        guard let previous = pending.refreshing, previous.id == library?.id, selected?.previewID == photo else {
            return
        }
        let next = await previous.reloading(photo, revision: pending.id)
        guard !Task.isCancelled, request?.id == pending.id, previous.id == library?.id,
            selected?.previewID == photo
        else { return }
        guard let next else {
            reportError("无法重新读取图片", message: "请确认图片仍在原位置、已下载到本机且可以读取。")
            return
        }
        display(next)
        openError = nil
    }
}

extension BrowserModel {
    func pickerFailed(_ error: Error) {
        guard !(error is CancellationError), (error as? CocoaError)?.code != .userCancelled else { return }
        reportError(picker == .folder ? "无法添加文件夹" : "无法打开文件", message: error.localizedDescription)
    }
}

extension BrowserModel {
    func prefetchNeighbor(after item: MediaItem, decoder: PhotoDecoder) async {
        guard item.previewID == selected?.previewID, let index, filterTask == nil, request == nil,
            thumbnails.permitsPrefetch()
        else { return }
        thumbnails.prefetch.setNeighbors(around: index, in: visible)
        for neighbor in [index - 1, index + 1] where visible.indices.contains(neighbor) {
            guard !Task.isCancelled, thumbnails.prefetch.accepts(visible[neighbor].previewID) else { continue }
            await thumbnails.prefetch.prepare(visible[neighbor], decoder: decoder)
        }
    }
}

extension BrowserModel {
    // 访达可能把一批同类项目逐个交给 onOpenURL。合并尚未完成的同类打开请求。
    func openExternal(_ url: URL) {
        var urls = [url]
        if let request, request.external, request.urls.first?.hasDirectoryPath == url.hasDirectoryPath {
            urls = request.urls + urls
        }
        request = OpenRequest(urls: urls, external: true)
    }

    /// 只在同一窗口、同一根目录的子目录间复用。记录完整 URL，不保存媒体、授权或索引。
    struct BranchMemory {
        private var visits: [(path: String, url: URL)] = []

        mutating func switching(from path: String?, selection: URL?, to target: String?) -> URL? {
            guard path != target else { return nil }
            if let path, let selection {
                visits.removeAll { $0.path == path }
                if visits.count >= 32 { visits.removeFirst() }
                visits.append((path, selection))
            }
            return visits.first { $0.path == target }?.url
        }
    }
}

extension BrowserModel {
    func selectCompanion(of item: MediaItem) {
        guard canOpenCompanion(of: item) else { return }
        select(item.companion?.url)
    }

    func canMove(by offset: Int) -> Bool {
        guard let index else { return false }
        return visible.indices.contains(index + offset)
    }
}
