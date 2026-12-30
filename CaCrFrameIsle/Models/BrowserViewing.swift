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
