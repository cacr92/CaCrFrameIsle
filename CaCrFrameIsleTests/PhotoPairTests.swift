import Foundation
import Testing
@testable import CaCrFrameIsle

extension BrowserTests {
    @Test(arguments: [true, false, nil] as [Bool?])
    func rawMatchingUsesOnlyConfirmedVolumeRules(_ sensitive: Bool?) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let names = [
            "SHOT.NEF", "shot.JPG", "海岸.dng", "海岸.heic", "山A.dng", "山a.jpg",
            "Café.dng", "Cafe.jpg", "É.dng", "é.jpg", "B\u{301}.dng", "b\u{301}.jpg", "A001.dng", "a001.jpg",
            "A001.heic",
        ]
        for name in names { try Data([1]).write(to: folder.appending(path: name)) }
        var calls = 0
        let items = try MediaLibrary.contents(of: MediaFile(folder)) { path in
            #expect(path == folder)
            calls += 1
            return sensitive
        }
        #expect(calls == 1 && items.count == names.count)
        func companion(_ name: String) -> String? {
            items.first { $0.name == name }?.companion?.url.lastPathComponent
        }
        #expect(companion("SHOT.NEF") == (sensitive == false ? "shot.JPG" : nil))
        #expect(companion("shot.JPG") == (sensitive == false ? "SHOT.NEF" : nil))
        #expect(companion("山A.dng") == (sensitive == false ? "山a.jpg" : nil))
        #expect(companion("海岸.dng") == "海岸.heic")
        #expect(companion("Café.dng") == nil)
        #expect(companion("É.dng") == nil)
        #expect(companion("B\u{301}.dng") == nil)
        #expect(companion("A001.dng") == (sensitive == false ? nil : "A001.heic"))
        #expect(companion("a001.jpg") == nil)
        for name in names { #expect(try Data(contentsOf: folder.appending(path: name)) == Data([1])) }
    }
}
