import Foundation

extension MoviePlayback {
    func exportFrame(directory: URL? = nil) {
        guard !exportingFrame, let input else { return }
        exportingFrame = true
        // 进度条按周期更新。点击时立即固定最新定位目标或播放器时间，避免导出上一帧。
        let time = mediaTime
        let preferNative = player != nil
        exportTask?.cancel()
        exportTask = Task { [weak self, input] in
            let url = await MovieFrameExporter.export(
                source: input, time: time, preferNative: preferNative, directory: directory)
            guard let self, !Task.isCancelled else { return }
            self.exportingFrame = false
            self.exportedFrame = url
            if url != nil {
                self.notify("已导出截帧", symbol: "camera")
            } else {
                self.notify("截帧失败", symbol: "camera")
            }
        }
    }

    func resetExport() {
        exportTask?.cancel()
        exportTask = nil
        exportingFrame = false
        exportedFrame = nil
    }
}
