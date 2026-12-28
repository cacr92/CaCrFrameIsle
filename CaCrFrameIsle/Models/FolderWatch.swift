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
            reportError("自动刷新已停止", message: "无法继续访问当前文件夹。请检查磁盘连接或重新添加文件夹，再开启自动刷新。")
        }
    }
}

extension FolderWatch {
    struct Stamp: Equatable, Sendable {
        let bytes: Int64
        let modified: Date
        let identifier: MediaItem.FileIdentity?

        func matches(_ version: MediaItem.PreviewID) -> Bool {
            version.size == Int(exactly: bytes) && version.modified == modified
                && (version.identifier == nil || version.identifier == identifier)
        }

        static func read(_ url: URL) -> Self? {
            var fresh = url
            fresh.removeAllCachedResourceValues()
            guard let bytes = try? MediaFile.localSize(fresh),
                let values = try? fresh.resourceValues(forKeys: [
                    .volumeIsLocalKey, .isUbiquitousItemKey, .contentModificationDateKey,
                    .fileIdentifierKey, .volumeIdentifierKey, .fileResourceIdentifierKey,
                ]), values.volumeIsLocal == true, values.isUbiquitousItem != true,
                let modified = values.contentModificationDate
            else { return nil }
            return Self(bytes: bytes, modified: modified, identifier: MediaItem.FileIdentity(values))
        }
    }

    // 目录事件可能只在创建空文件时出现。仅探测选中项，连续两次非空且稳定才允许重读。
    static func settled(
        _ item: MediaItem, interval: Duration = .milliseconds(350),
        sample: @Sendable (URL) -> Stamp? = Stamp.read
    ) async -> Stamp? {
        guard let access = item.folderAccess, item.kind == .photo, item.cloud == .local else { return nil }
        defer { withExtendedLifetime(access) {} }
        var last: Stamp?
        for _ in 0..<8 {
            do { try await Task.sleep(for: interval) } catch { return nil }
            guard !Task.isCancelled, let value = sample(item.url) else { return nil }
            if value.bytes > 0 && value == last { return value }
            last = value
        }
        return nil
    }
}
