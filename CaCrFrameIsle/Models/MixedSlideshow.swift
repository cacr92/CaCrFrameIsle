import Foundation

/// 图片与视频混合幻灯片的推进规则：视频播完推进，缺片长连续跳过上限后停止。
struct MixedSlideshowPolicy: Sendable {
    var maxUnreadableVideoSkips = 4
    var unreadableTimeout: Duration = .seconds(2)

    enum Action: Equatable, Sendable {
        case advance
        case waitVideo
        case skipAndStopIfExhausted
    }

    func action(kind: MediaKind, ready: Bool, duration: Double?, playing: Bool, ended: Bool) -> Action {
        switch kind {
        case .photo:
            return .advance
        case .movie:
            if ended { return .advance }
            guard ready, let duration, duration.isFinite, duration > 0 else { return .skipAndStopIfExhausted }
            return playing ? .waitVideo : .advance
        }
    }
}

/// 维护连续无法读取片长的视频计数，成功播放或恢复后清零。
struct MixedSlideshowTracker: Sendable {
    let policy: MixedSlideshowPolicy
    private(set) var unreadableSkips = 0

    init(policy: MixedSlideshowPolicy = MixedSlideshowPolicy()) {
        self.policy = policy
    }

    enum Decision: Equatable, Sendable {
        case advance
        case stay
        case stop
    }

    mutating func consume(ended: Bool, duration: Double?) -> Decision {
        if ended { unreadableSkips = 0; return .advance }
        guard let duration, duration.isFinite, duration > 0 else {
            unreadableSkips += 1
            return unreadableSkips >= policy.maxUnreadableVideoSkips ? .stop : .advance
        }
        unreadableSkips = 0
        return .stay
    }
}
