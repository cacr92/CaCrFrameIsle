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
        }.items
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

extension FolderCatalogTests {
    @Test func companionsRequireReadPermissionForBothFiles() async throws {
        try await withFolders { folder, _, _ in
            let raw = folder.appending(path: "同名.dng")
            let jpeg = folder.appending(path: "同名.jpg")
            try Data([1]).write(to: raw)
            try Data([2]).write(to: jpeg)
            func permissions(_ mode: Int, for file: URL) throws {
                try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
            }
            let browser = BrowserModel()
            browser.open([folder], directories: true)
            try await finish(browser)
            for denied in [raw, jpeg] {
                browser.select(denied == raw ? jpeg : raw)
                let original = try #require(browser.selected)
                try #require(browser.canOpenCompanion(of: original))
                try permissions(0, for: denied)
                defer { try? permissions(0o600, for: denied) }
                #expect(throws: CocoaError.self) { try Data(contentsOf: denied) }
                browser.refresh()
                try await finish(browser)
                try #require(browser.visible.count == 2)
                #expect(browser.visible.allSatisfy { $0.companion == nil })
                #expect(!browser.canOpenCompanion(of: original))
                browser.selectCompanion(of: original)
                #expect(browser.selected?.id == original.id)
                try permissions(0o600, for: denied)
                #expect(try Data(contentsOf: denied).count == 1)
                browser.refresh()
                try await finish(browser)
                let recovered = try #require(browser.selected)
                #expect(browser.canOpenCompanion(of: recovered))
                browser.selectCompanion(of: recovered)
                #expect(browser.selected?.url == denied)
            }
        }
    }
}
