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
}
