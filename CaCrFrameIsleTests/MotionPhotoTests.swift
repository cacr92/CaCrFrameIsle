import Foundation
import Testing

@testable import CaCrFrameIsle

struct MotionPhotoTests {
    @Test func pairsSameStemMovieAndFindsEmbeddedTail() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = root.appending(path: "IMG_0001.jpg")
        let movie = root.appending(path: "IMG_0001.mov")
        try Data("photo".utf8).write(to: photo)
        #expect(MotionPhoto.pairedMovie(for: photo) == nil)
        try Data("movie".utf8).write(to: movie)
        #expect(MotionPhoto.pairedMovie(for: photo) == movie)

        var payload = Data([0xFF, 0xD8, 0xFF, 0xD9])
        payload.append(Data(repeating: 0, count: 16))
        var box = Data([0x00, 0x00, 0x00, 0x14])
        box.append(contentsOf: Array("ftypqt  ".utf8))
        box.append(Data(repeating: 0x20, count: 8))
        payload.append(box)
        let motion = root.appending(path: "motion.jpg")
        try payload.write(to: motion)
        let range = try #require(MotionPhoto.embeddedVideoRange(in: motion))
        #expect(range.length == box.count)
        let exported = root.appending(path: "out/clip.mov")
        #expect(MotionPhoto.exportEmbeddedVideo(from: motion, to: exported))
        #expect(try Data(contentsOf: exported) == box)
        #expect(try Data(contentsOf: motion) == payload)
    }

    @Test func readsLivePhotoContentIdentifier() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "live.mov")
        var data = Data("....".utf8)
        data.append(Data("content.identifier".utf8))
        data.append(Data([0x00, 0x00, 0x00]))
        data.append(Data("A1B2C3D4-E5F6-7890-ABCD-EF1234567890".utf8))
        try data.write(to: file)
        #expect(
            MotionPhoto.contentIdentifier(in: file) == "A1B2C3D4-E5F6-7890-ABCD-EF1234567890")
        #expect(MotionPhoto.contentIdentifier(in: root.appending(path: "missing.mov")) == nil)
    }
}
