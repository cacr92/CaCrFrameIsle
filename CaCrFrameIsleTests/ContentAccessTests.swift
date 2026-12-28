import Darwin
import SwiftUI
import Testing
@testable import CaCrFrameIsle

extension MediaFileTests {
    @Test func fileProbeRejectsDatalessFilesAndLinksBeforeContentAccess() async throws {
        var info = stat()
        info.st_mode = S_IFREG
        info.st_size = 456
        info.st_flags = UInt32(SF_DATALESS)
        #expect(throws: MediaFile.PreviewFailure.dataless) { try MediaFile.checkedSize(info) }
        info.st_flags = 0
        #expect(try MediaFile.checkedSize(info) == 456)
        info.st_mode = S_IFLNK
        #expect(throws: MediaFile.PreviewFailure.unreadable) { try MediaFile.checkedSize(info) }

        for name in ["01-photo.png", "02-video.mp4"] {
            let url = try #require(
                Bundle(for: ViewerFixtures.self).url(
                    forResource: name, withExtension: nil, subdirectory: "Fixtures"))
            let source = MediaFile(url)
            let offline: MediaFile.Probe = { _ in throw MediaFile.PreviewFailure.dataless }
            await #expect(throws: MediaFile.PreviewFailure.dataless) {
                _ = try await source.loadPreview(probe: offline)
            }
            #expect(await !CloudState.local.canRead(url, probe: offline))
            #expect(try await source.loadPreview().details.bytes > 0)
        }
    }
}
extension ViewerTests {

    @Test func placeholderPreviewLayout() async throws {
        let url = try #require(
            Bundle(for: ViewerFixtures.self).url(
                forResource: "01-photo.png", withExtension: nil, subdirectory: "Fixtures"))
        let item = MediaItem(url: url, kind: .photo, folderAccess: nil)
        let preview = MediaPreview(
            item: item, decoder: PhotoDecoder(), showInfo: .constant(false),
            probe: { _ in
                throw MediaFile.PreviewFailure.dataless
            })
        let host = NSHostingView(rootView: preview.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 660, height: 410),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer {
            window.contentView = nil
            #expect(!window.isVisible && !window.isKeyWindow && host.window == nil)
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(600))
        #expect(descendant(PhotoScrollView.self, in: host) == nil)
        try recordLayout(host, name: "Placeholder.png")
    }

}
