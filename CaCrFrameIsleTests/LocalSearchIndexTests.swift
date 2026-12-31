import Foundation
import Testing

@testable import CaCrFrameIsle

struct LocalSearchIndexTests {
    @Test func searchesFilenameMetadataOcrAndMarks() async {
        let first = MediaItem(url: URL(fileURLWithPath: "/tmp/coast.jpg"), kind: .photo, folderAccess: nil)
        let second = MediaItem(url: URL(fileURLWithPath: "/tmp/city.png"), kind: .photo, folderAccess: nil)
        let marks: [URL: ReviewMark] = [
            first.url: ReviewMark(rating: 5, label: .green, pick: .keep),
            second.url: ReviewMark(rating: 1, label: .red, pick: .reject),
        ]
        let index = LocalSearchIndex(
            items: [first, second], marks: marks,
            metadata: [first.url: "Camera X 日落", second.url: "Camera Y"],
            ocr: [second.url: "OPEN 24 HOURS"])
        #expect(await index.search("日落") == [first.url])
        #expect(await index.search("open 24") == [second.url])
        #expect(await index.search("", minRating: 4) == [first.url])
        #expect(await index.search("camera", label: .green) == [first.url])
        #expect(await index.search("camera", pick: .reject) == [second.url])
        #expect(await index.search("不存在").isEmpty)
    }
}
