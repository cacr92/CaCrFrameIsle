import Foundation

extension MoviePlayback {
    func exportFrame() {
        guard !exportingFrame, let input else { return }
        exportingFrame = true
        let time = position
        let preferNative = player != nil
        exportTask?.cancel()
        exportTask = Task { [weak self, input] in
            let url = await MovieFrameExporter.export(
                source: input, time: time, preferNative: preferNative)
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
