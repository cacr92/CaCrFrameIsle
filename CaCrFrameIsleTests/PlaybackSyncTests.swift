import Foundation
import Testing

@testable import CaCrFrameIsle

struct PlaybackSyncTests {
    @MainActor @Test func broadcastSkipsSourceAndSuppressesEcho() {
        final class Peer {}
        let group = PlaybackSyncGroup()
        let first = Peer()
        let second = Peer()
        let firstID = UUID()
        let secondID = UUID()
        var receivedFirst: [PlaybackSyncCommand] = []
        var receivedSecond: [PlaybackSyncCommand] = []
        group.register(firstID, owner: first) { command in
            receivedFirst.append(command)
            group.broadcast(.pause, from: firstID)
        }
        group.register(secondID, owner: second) { receivedSecond.append($0) }
        #expect(group.count == 2)
        group.broadcast(.seek(12.5), from: firstID)
        #expect(receivedFirst.isEmpty)
        #expect(receivedSecond == [.seek(12.5)])
        #expect(group.lastCommand == .seek(12.5))
        group.unregister(secondID)
        group.broadcast(.play, from: firstID)
        #expect(receivedSecond == [.seek(12.5)])
        #expect(group.count == 1)
    }

    @Test func comparisonSummaryReportsDifferences() {
        let left = VideoComparisonSummary(
            codec: "H.264", width: 1920, height: 1080, frameRate: 24, colorRange: "tv")
        let right = VideoComparisonSummary(
            codec: "HEVC", width: 3840, height: 2160, frameRate: 30, colorRange: "pc")
        #expect(left.differences(from: right) == ["编码", "分辨率", "帧率", "色彩范围"])
        #expect(left.differences(from: left).isEmpty)
    }
}
