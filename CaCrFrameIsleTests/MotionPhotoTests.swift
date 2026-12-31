import Foundation
import Testing

@testable import CaCrFrameIsle

struct MotionPhotoTests {
    @Test func pairsSameStemMovieAndExtractsCompleteAppendedMovie() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = root.appending(path: "IMG_0001.jpg")
        let movie = root.appending(path: "IMG_0001.mov")
        try Data("photo".utf8).write(to: photo)
        #expect(MotionPhoto.pairedMovie(for: photo) == nil)
        try Data("movie".utf8).write(to: movie)
        #expect(MotionPhoto.pairedMovie(for: photo) == movie)

        let header = box("ftyp", Data("qt  ".utf8) + Data(repeating: 0, count: 8))
        let metadata = box("moov", Data("metadata".utf8))
        let media = box("mdat", Data(repeating: 0x20, count: 64))
        let movieData = header + metadata + media
        let prefix = Data([0xFF, 0xD8, 0xFF, 0xD9]) + Data(repeating: 0, count: 16)
        let motion = root.appending(path: "motion.jpg")
        try (prefix + movieData).write(to: motion)
        let range = try #require(MotionPhoto.embeddedVideoRange(in: motion))
        #expect(range.offset == prefix.count)
        #expect(range.length == movieData.count)
        let exported = root.appending(path: "out/clip.mov")
        #expect(MotionPhoto.exportEmbeddedVideo(from: motion, to: exported))
        #expect(try Data(contentsOf: exported) == movieData)
        #expect(try Data(contentsOf: motion) == prefix + movieData)
    }

    @Test func rejectsIncompleteOrHeaderOnlyAppendedData() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let header = box("ftyp", Data("qt  ".utf8) + Data(repeating: 0, count: 8))
        let metadata = box("moov", Data("metadata".utf8))
        let media = box("mdat", Data(repeating: 0x20, count: 32))

        let headerOnly = root.appending(path: "header-only.jpg")
        try (Data([0xFF, 0xD8, 0xFF, 0xD9]) + header).write(to: headerOnly)
        #expect(MotionPhoto.embeddedVideoRange(in: headerOnly) == nil)
        #expect(!MotionPhoto.exportEmbeddedVideo(from: headerOnly, to: root.appending(path: "bad.mov")))

        let truncated = root.appending(path: "truncated.jpg")
        try (Data([0xFF, 0xD8, 0xFF, 0xD9]) + header + metadata + media.dropLast()).write(to: truncated)
        #expect(MotionPhoto.embeddedVideoRange(in: truncated) == nil)
    }

    @Test func readsContentIdentifierOnlyFromMovieMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let identifier = "A1B2C3D4-E5F6-7890-ABCD-EF1234567890"
        let decoy = "11111111-2222-3333-4444-555555555555"
        let header = box("ftyp", Data("qt  ".utf8) + Data(repeating: 0, count: 8))
        let metadata = Data("content.identifier".utf8) + Data([0, 0, 0]) + Data(identifier.utf8)
        let movie = box("moov", metadata)
        let payload = Data("content.identifier".utf8) + Data([0, 0, 0]) + Data(decoy.utf8)
        let live = root.appending(path: "live.mov")
        try (header + box("mdat", payload) + movie).write(to: live)
        #expect(MotionPhoto.contentIdentifier(in: live) == identifier)

        let decoyOnly = root.appending(path: "decoy.mov")
        try (header + box("mdat", payload) + box("moov", Data("other.mov".utf8))).write(to: decoyOnly)
        #expect(MotionPhoto.contentIdentifier(in: decoyOnly) == nil)

        let arbitrary = root.appending(path: "arbitrary.mov")
        try (Data("....".utf8) + metadata).write(to: arbitrary)
        #expect(MotionPhoto.contentIdentifier(in: arbitrary) == nil)
    }
}

private func box(_ type: String, _ payload: Data) -> Data {
    var size = UInt32(payload.count + 8).bigEndian
    var result = withUnsafeBytes(of: &size) { Data($0) }
    result.append(contentsOf: type.utf8)
    result.append(payload)
    return result
}
