import Foundation

enum PlaybackSyncCommand: Equatable, Sendable {
    case play
    case pause
    case toggle
    case seek(Double)
    case speed(Float)
}

/// 多窗口视频同步：只保存 peers 的应用闭包，不持有播放器；应用期间屏蔽回传避免循环。
@MainActor
final class PlaybackSyncGroup {
    private struct Peer {
        weak var owner: AnyObject?
        let apply: @MainActor (PlaybackSyncCommand) -> Void
    }

    private var peers: [UUID: Peer] = [:]
    private var applying = false
    private(set) var lastCommand: PlaybackSyncCommand?

    var count: Int { peers.count }

    func register(
        _ id: UUID = UUID(), owner: AnyObject, apply: @escaping @MainActor (PlaybackSyncCommand) -> Void
    ) {
        peers[id] = Peer(owner: owner, apply: apply)
    }

    func unregister(_ id: UUID) {
        peers.removeValue(forKey: id)
    }

    func prune() {
        peers = peers.filter { $0.value.owner != nil }
    }

    func broadcast(_ command: PlaybackSyncCommand, from source: UUID) {
        guard !applying else { return }
        prune()
        lastCommand = command
        applying = true
        defer { applying = false }
        for (id, peer) in peers where id != source {
            peer.apply(command)
        }
    }
}

struct VideoComparisonSummary: Equatable, Sendable {
    let codec: String?
    let width: Int?
    let height: Int?
    let frameRate: Double?
    let colorRange: String?

    func differences(from other: Self) -> [String] {
        var result: [String] = []
        if codec != other.codec { result.append("编码") }
        if width != other.width || height != other.height { result.append("分辨率") }
        if let frameRate, let otherRate = other.frameRate, abs(frameRate - otherRate) > 0.01 {
            result.append("帧率")
        }
        if colorRange != other.colorRange { result.append("色彩范围") }
        return result
    }
}
