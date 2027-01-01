import CoreGraphics
import Dispatch
import Foundation

/// 进程内共享的像素预算与内存压力广播。达到预算时先请求所有缓存释放，再决定是否继续缓存。
@MainActor
final class DecodeMemory {
    static let shared = DecodeMemory(limit: 256 * 1024 * 1024)

    let limit: Int
    private(set) var used = 0
    private var observers: [UUID: @MainActor () -> Void] = [:]
    private var pressureSource: DispatchSourceMemoryPressure?

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    func reserve(_ bytes: Int) -> Bool {
        guard bytes > 0 else { return false }
        if used > limit - bytes {
            for clear in Array(observers.values) { clear() }
        }
        guard used <= limit - bytes else { return false }
        used += bytes
        return true
    }

    func release(_ bytes: Int) {
        used = max(0, used - max(0, bytes))
    }

    @discardableResult
    func observe(token: UUID = UUID(), _ clear: @escaping @MainActor () -> Void) -> UUID {
        ensurePressureSource()
        observers[token] = clear
        return token
    }

    func unregister(_ id: UUID) {
        observers.removeValue(forKey: id)
    }

    func handlePressure(_ event: DispatchSource.MemoryPressureEvent) {
        if event.contains(.warning) || event.contains(.critical) {
            for clear in Array(observers.values) { clear() }
        }
    }

    private func ensurePressureSource() {
        guard pressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, let event = self.pressureSource?.data else { return }
            self.handlePressure(event)
        }
        source.activate()
        pressureSource = source
    }

    #if DEBUG
        var observerCount: Int { observers.count }
    #endif

    /// 订阅的寿命跟随窗口缓存或瓦片源，不在共享表内留下已经失效的弱引用。
    @MainActor
    final class Subscription {
        private let memory: DecodeMemory
        private let token: UUID

        init(_ budget: DecodeMemory?, clear: @escaping @MainActor @Sendable () -> Void) {
            let memory = budget ?? .shared
            self.memory = memory
            token = memory.observe(clear)
        }

        isolated deinit { memory.unregister(token) }
    }
}

/// 缓存和显示层共享这份像素。最后一个使用者释放时只归还一次额度。
@MainActor
final class CachedPixels {
    nonisolated let image: CGImage
    nonisolated let cost: Int
    private let memory: DecodeMemory

    init?(_ image: CGImage, limit: Int, memory budget: DecodeMemory?) {
        let memory = budget ?? .shared
        let (cost, overflow) = image.bytesPerRow.multipliedReportingOverflow(by: image.height)
        guard !overflow, cost > 0, cost <= limit, memory.reserve(cost) else { return nil }
        self.image = image
        self.cost = cost
        self.memory = memory
    }

    isolated deinit { memory.release(cost) }
}
