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
