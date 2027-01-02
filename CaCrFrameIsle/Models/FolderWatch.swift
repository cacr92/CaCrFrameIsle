import CoreServices
import Darwin
import Foundation

enum FolderWatch {
    // 一条事件流覆盖整个授权目录，空分支后续出现的媒体也能被发现。根目录仍用描述符跟踪卸载和改名。
    private final class Changes: Sendable {
        let continuation: AsyncStream<Bool>.Continuation

        init(_ continuation: AsyncStream<Bool>.Continuation) {
            self.continuation = continuation
        }

        func start(at root: URL) -> FSEventStreamRef? {
            var context = FSEventStreamContext(
                version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                retain: { pointer in
                    guard let pointer else { return nil }
                    _ = Unmanaged<Changes>.fromOpaque(pointer).retain()
                    return pointer
                },
                release: { pointer in
                    if let pointer { Unmanaged<Changes>.fromOpaque(pointer).release() }
                }, copyDescription: nil)
            guard
                let stream = FSEventStreamCreate(
                    nil,
                    { _, pointer, _, _, _, _ in
                        guard let pointer else { return }
                        let changes = Unmanaged<Changes>.fromOpaque(pointer).takeUnretainedValue()
                        changes.continuation.yield(true)
                    }, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                    0.1, 0)
            else { return nil }
            FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "CaCrFrameIsle.FolderWatch", qos: .utility))
            guard FSEventStreamStart(stream) else {
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                return nil
            }
            return stream
        }
    }

    // 静默 300 毫秒后扫描。连续导入时固定每批的最晚触发点，到达上限后不再取消定时任务。
    struct Burst {
        private(set) var deadline: ContinuousClock.Instant?
        private var limit: ContinuousClock.Instant?

        mutating func schedule(at now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
            if let deadline, deadline <= now { limit = nil }
            let latest = limit ?? now + .milliseconds(1500)
            limit = latest
            let next = min(latest, now + .milliseconds(300))
            guard next != deadline else { return nil }
            deadline = next
            return next
        }
    }

    typealias Start = @Sendable (AsyncStream<Bool>.Continuation, URL) -> FSEventStreamRef?

    static func start(_ events: AsyncStream<Bool>.Continuation, at url: URL) -> FSEventStreamRef? {
        Changes(events).start(at: url)
    }

    static func directoryStamp(_ url: URL) -> String? {
        guard
            let values = try? MediaFile.freshResourceValues(
                of: url, forKeys: [.contentModificationDateKey, .fileSizeKey, .volumeIsLocalKey])
        else { return nil }
        let time = values.values.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(time)|\(values.values.fileSize ?? -1)|\(values.values.volumeIsLocal ?? false)"
    }

    private static func poll(
        _ url: URL, interval: Duration, changed: @escaping @MainActor @Sendable () -> Void
    ) async throws {
        var previous = directoryStamp(url)
        try Task.checkCancellation()
        await changed()
        while !Task.isCancelled {
            try await Task.sleep(for: interval)
            let current = directoryStamp(url)
            try Task.checkCancellation()
            guard current != previous else { continue }
            previous = current
            await changed()
        }
    }

    static func observe(
        _ access: MediaFile, startStream: Start = start, pollInterval: Duration = .seconds(2),
        allowPolling: Bool? = nil, changed: @escaping @MainActor @Sendable () -> Void
    ) async throws {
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
        source.activate()
        let stream = startStream(events.continuation, access.url)
        defer {
            if let stream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
            source.cancel()
        }
        if stream == nil, !(allowPolling ?? PersistentThumbnailStore.isSlowVolume(access.url)) {
            throw CocoaError(.fileReadUnknown)
        }
        // 建立监听后补扫一次，覆盖从打开目录到监听生效之间的变化。
        if stream != nil {
            await changed()
            try await consume(events.stream, changed: changed)
        } else {
            // 轮询负责变化检测。时间戳暂时不可读时，仍以描述符的终止事件判断根目录失效。
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await consume(events.stream, changed: nil) }
                group.addTask { try await poll(access.url, interval: pollInterval, changed: changed) }
                defer { group.cancelAll() }
                _ = try await group.next()
            }
        }
    }

    private static func consume(
        _ events: AsyncStream<Bool>, changed: (@MainActor @Sendable () -> Void)?
    ) async throws {
        var debounce: Task<Void, Never>?
        defer { debounce?.cancel() }
        var burst = Burst()
        for await available in events {
            try Task.checkCancellation()
            guard available else { throw CocoaError(.fileReadNoSuchFile) }
            guard let changed else { continue }
            let now = ContinuousClock.now
            if let last = burst.deadline, last <= now {
                // 边界处先让已到期的回调完成，不能被下一批的事件取消。
                await debounce?.value
                try Task.checkCancellation()
            }
            guard let deadline = burst.schedule(at: now) else { continue }
            debounce?.cancel()
            debounce = Task {
                try? await Task.sleep(until: deadline, clock: .continuous)
                if !Task.isCancelled { await changed() }
            }
        }
    }
}

extension BrowserModel {
    func watchFolder(startStream: FolderWatch.Start = FolderWatch.start) async {
        guard automaticRefresh, let id = library?.id, library?.folder != nil,
            let access = library?.items.first?.folderAccess
        else { return }
        do {
            try await FolderWatch.observe(access, startStream: startStream) { [weak self] in
                guard !Task.isCancelled, self?.library?.id == id else { return }
                self?.refresh(automatic: true)
            }
        } catch {
            guard !Task.isCancelled, self.library?.id == id, automaticRefresh else { return }
            automaticRefresh = false
            reportError("自动刷新已停止", message: "无法监听当前文件夹及其子文件夹。请手动刷新，或检查磁盘连接后重新开启自动刷新。")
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
            guard
                let fresh = try? MediaFile.freshResourceValues(
                    of: url,
                    forKeys: [
                        .volumeIsLocalKey, .isUbiquitousItemKey, .contentModificationDateKey,
                        .fileIdentifierKey, .volumeIdentifierKey, .fileResourceIdentifierKey,
                    ]),
                MediaFile.isLocal(fresh.url, values: fresh.values),
                let bytes = try? MediaFile.localSize(fresh.url),
                let modified = fresh.values.contentModificationDate
            else { return nil }
            return Self(bytes: bytes, modified: modified, identifier: MediaItem.FileIdentity(fresh.values))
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
