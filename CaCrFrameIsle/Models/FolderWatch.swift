import Darwin
import Foundation

enum FolderWatch {
    static func observe(_ access: MediaFile, changed: @escaping @MainActor @Sendable () -> Void) async throws {
        try Task.checkCancellation()
        let descriptor = access.url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return open(path, O_EVTONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        }
        guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
        let end: DispatchSource.FileSystemEvent = [.delete, .rename, .revoke]
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: end.union([.write, .extend, .attrib]),
            queue: .global(qos: .utility))
        let events = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
        source.setEventHandler(
            handler: DispatchWorkItem {
                if source.data.isDisjoint(with: end) {
                    events.continuation.yield(true)
                } else {
                    events.continuation.yield(false)
                    events.continuation.finish()
                }
            })
        source.setCancelHandler {
            close(descriptor)
            withExtendedLifetime(access) {}
        }
        var debounce: Task<Void, Never>?
        source.activate()
        defer {
            debounce?.cancel()
            source.cancel()
        }
        // 建立监听后补扫一次，覆盖从打开目录到监听生效之间的变化。
        await changed()
        for await available in events.stream {
            try Task.checkCancellation()
            guard available else { throw CocoaError(.fileReadNoSuchFile) }
            debounce?.cancel()
            debounce = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { await changed() }
            }
        }
    }
}

extension BrowserModel {
    func watchFolder() async {
        guard automaticRefresh, let id = library?.id, library?.folder != nil,
            let access = library?.items.first?.folderAccess
        else { return }
        do {
            try await FolderWatch.observe(access) { [weak self] in
                guard !Task.isCancelled, self?.library?.id == id else { return }
                self?.refresh(automatic: true)
            }
        } catch {
            guard !Task.isCancelled, self.library?.id == id, automaticRefresh else { return }
            automaticRefresh = false
            openError = "无法继续监听当前文件夹，已关闭自动刷新。请检查文件夹是否仍然可用。"
        }
    }
}
