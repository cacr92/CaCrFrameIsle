import Testing
@testable import CaCrFrameIsle

struct MixedSlideshowTests {
    @Test func policyAdvanceWaitAndSkipRules() {
        let policy = MixedSlideshowPolicy()
        #expect(policy.action(kind: .photo, ready: true, duration: nil, playing: false, ended: false) == .advance)
        #expect(policy.action(kind: .movie, ready: true, duration: 12, playing: true, ended: false) == .waitVideo)
        #expect(policy.action(kind: .movie, ready: true, duration: 12, playing: true, ended: true) == .advance)
        #expect(
            policy.action(kind: .movie, ready: false, duration: nil, playing: false, ended: false)
                == .skipAndStopIfExhausted)
        #expect(
            policy.action(kind: .movie, ready: false, duration: .nan, playing: false, ended: false)
                == .skipAndStopIfExhausted)
        #expect(policy.action(kind: .movie, ready: true, duration: 5, playing: false, ended: false) == .advance)
    }

    @Test func trackerStopsAfterFourUnreadableVideosAndResetsOnSuccess() {
        var tracker = MixedSlideshowTracker()
        for _ in 0..<3 { #expect(tracker.consume(ended: false, duration: nil) == .advance) }
        #expect(tracker.consume(ended: false, duration: nil) == .stop)
        #expect(tracker.unreadableSkips == 4)
        var second = MixedSlideshowTracker()
        #expect(second.consume(ended: false, duration: nil) == .advance)
        #expect(second.consume(ended: false, duration: 8) == .stay)
        #expect(second.unreadableSkips == 0)
        #expect(second.consume(ended: true, duration: nil) == .advance)
        #expect(second.unreadableSkips == 0)
    }
}
