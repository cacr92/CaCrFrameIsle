import AVKit
import SwiftUI
import Testing
@testable import CaCrFrameIsle

extension ViewerTests {
    @Test func matchingFolderNamesHaveDistinctOrigins() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try ViewerFixtures.file("01-photo.png")
        var items = [MediaItem]()
        for path in ["东/旅行/相册", "西/旅行/相册", "街景"] {
            let folder = root.appending(path: path, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "封面.png")
            try FileManager.default.copyItem(at: source, to: file)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: file.path)
            items += try await MediaLibrary.read([folder]).items
        }
        let browser = BrowserModel()
        browser.display(MediaLibrary(id: UUID(), items: items, folder: nil, combined: true))
        let library = try #require(browser.library)
        let expected = ["东/旅行/相册", "西/旅行/相册", "街景"]
        #expect(browser.visible.compactMap(library.sourceName) == expected)
        let single = MediaLibrary(id: UUID(), items: [items[0]], folder: items[0].folderAccess?.url)
        #expect(single.sourceName(for: items[0]) == "相册")
        let index = MediaLibrary(id: UUID(), items: items.reversed(), folder: nil, combined: true)
        #expect(browser.visible.compactMap(index.sourceName) == expected)
        browser.showInfo = true
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            _ = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            try await Task.sleep(for: .milliseconds(600))
            try recordLayout(host, name: "Origins.png")
            #expect(browser.selected?.url == items.first?.url)
            browser.query = "不匹配"
            #expect(browser.visible.isEmpty)
            browser.clearFilters()
            #expect(browser.visible.compactMap(library.sourceName) == expected)
        }
    }
}

extension ViewerTests {
    @Test func commandWheelKeepsThePointUnderThePointer() async throws {
        let source = try ViewerFixtures.file("01-photo.png")
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read([source]))
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            let photo = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            photo.zoom(by: 9 / photo.magnification)
            try await Task.sleep(for: .milliseconds(350))
            let bounds = photo.contentView.bounds
            let anchor = CGPoint(x: bounds.midX - 16, y: bounds.midY + 10)
            let position = photo.convert(anchor, from: photo.contentView)
            try #require(photo.bounds.contains(position))
            for _ in 0..<3 {
                #expect(
                    photo.zoomWheel(
                        delta: CGPoint(x: 0, y: 1), precise: false, modifiers: .command, momentum: [], at: anchor))
                let current = photo.convert(anchor, from: photo.contentView)
                #expect(abs(position.x - current.x) <= 1 && abs(position.y - current.y) <= 1)
            }
            #expect(abs(photo.magnification - 9 * 1.2 * 1.2 * 1.2) < 0.001)
            try await Task.sleep(for: .milliseconds(350))
            try recordLayout(host, name: "Wheel.png")
        }
    }
}

extension PreviewTests {
    @MainActor @Test func movingBetweenScalesPreservesPixelsAndCenter() async throws {
        let result = try await MediaFile(ViewerFixtures.file("01-photo.png")).loadPreview()
        guard case .photo(let image) = result.preview else {
            Issue.record("缺少图片")
            return
        }
        let view = PhotoScrollView(frame: CGRect(x: 0, y: 0, width: 240, height: 160))
        let controls = PhotoControls()
        view.controls = controls
        view.show(image, originalSize: CGSize(width: 3072, height: 2048))
        view.layoutSubtreeIfNeeded()
        for pixels in [CGFloat(0.25), 0.5, 1, 2, 4] {
            view.zoom(toPixelScale: pixels)
            view.contentView.scroll(to: CGPoint(x: 650, y: 360))
            let rect = view.contentView.bounds
            view.updateBackingScale(2)
            #expect(abs(view.magnification * 2 - pixels) < 0.001)
            #expect(abs(rect.midX - view.contentView.bounds.midX) <= 2)
            #expect(abs(rect.midY - view.contentView.bounds.midY) <= 2)
            view.updateBackingScale(2)
            #expect(abs(view.magnification * 2 - pixels) < 0.001)
            view.updateBackingScale(1)
            #expect(abs(view.magnification - pixels) < 0.001)
        }
        view.rotate()
        view.zoom(toPixelScale: 1)
        view.updateBackingScale(2)
        await Task.yield()
        #expect(view.magnification == 0.5)
        #expect(controls.scale == 1 && controls.pixelLimit == 3072)
        view.zoom(by: 100)
        view.updateBackingScale(1)
        #expect(view.magnification == view.maxMagnification)
        view.fit()
        let fit = view.magnification
        view.updateBackingScale(2)
        #expect(view.magnification == fit)
    }

    @MainActor @Test func wheelFiltersModifiersAndInertiaAndBoundsTheDelta() async throws {
        let source = try ViewerFixtures.file("01-photo.png")
        let loaded = try await MediaFile(source).loadPreview()
        guard case .photo(let image) = loaded.preview else {
            Issue.record("缺少滚轮测试图片")
            return
        }
        let view = PhotoScrollView(frame: CGRect(x: 0, y: 0, width: 96, height: 96))
        view.show(image)
        view.layoutSubtreeIfNeeded()
        func scroll(
            _ delta: CGFloat, keys: NSEvent.ModifierFlags = .command,
            phase: NSEvent.Phase = [], horizontal: CGFloat = 0, precise: Bool = false
        ) -> Bool {
            let clip = view.contentView.bounds
            return view.zoomWheel(
                delta: CGPoint(x: horizontal, y: delta), precise: precise, modifiers: keys,
                momentum: phase, at: CGPoint(x: clip.midX, y: clip.midY))
        }
        let scale = view.magnification
        #expect(!scroll(1, keys: []) && !scroll(1, keys: [.option, .command]))
        #expect(!scroll(1, phase: .changed) && !scroll(1, horizontal: 2))
        #expect(!scroll(0) && !scroll(.nan) && !scroll(.infinity))
        #expect(!view.zoomWheel(delta: .zero, precise: false, modifiers: .command, momentum: [], at: .zero))
        #expect(view.magnification == scale)
        #expect(scroll(10, precise: true))
        #expect(view.magnification > scale && view.magnification < scale * 1.2)
        #expect(scroll(-10, precise: true))
        #expect(abs(view.magnification - scale) < 0.0001)
        #expect(scroll(1000) && abs(view.magnification - scale * 1.2) < 0.0001)
        view.rotate()
        #expect(scroll(-1) && view.magnification < scale)
        view.fit()
        #expect(view.magnification == scale)
    }
}

extension ViewerTests {
    @Test func adjacentPhotosRestoreManualViewportOnlyWhenEnabled() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try ViewerFixtures.file("01-photo.png")
        let urls = ["第一张.png", "第二张.png"].map { folder.appending(path: $0) }
        for destination in urls { try FileManager.default.copyItem(at: url, to: destination) }
        let browser = BrowserModel()
        browser.display(try await MediaLibrary.read(urls))
        try await withWindow(browser) { window, host in
            window.appearance = NSAppearance(named: .aqua)
            let first = try await rendered(PhotoScrollView.self, in: host) {
                $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            #expect(!browser.paging.enabled)
            browser.paging.enabled = true
            #expect(!BrowserModel().paging.enabled)
            first.zoom(by: 12 / first.magnification)
            first.pan(.began, translation: .zero)
            first.pan(.ended, translation: CGPoint(x: 11, y: -15))
            let position = first.contentView.bounds
            try #require(position.width < 128 && position.height < 128)
            browser.move(by: 1)
            let second = try await rendered(PhotoScrollView.self, in: host) {
                $0 !== first && $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            try await Task.sleep(for: .milliseconds(450))
            try recordLayout(host, name: "NextPhoto.png")
            #expect(second.source != nil && browser.index == 1)
            #expect(abs(second.magnification - 12) < 0.001)
            let restored = second.contentView.bounds
            #expect(abs(restored.midX - position.midX) < 1 && abs(restored.midY - position.midY) < 1)
            let expected = MediaFile.pixelLimit(for: 128 * 12, scale: window.backingScaleFactor)
            #expect(second.controls?.pixelLimit == expected)
            #expect(second.source?.width == 128 && second.source?.height == 128)
            second.fit()
            browser.select(urls[0], at: 0)
            let back = try await rendered(PhotoScrollView.self, in: host) {
                $0 !== second && $0.window === window && !$0.bounds.isEmpty && ($0.controls?.pixelLimit ?? 0) > 0
            }
            #expect(back.manualPosition == nil && back.controls?.scale == 1)
        }
    }
}

extension PreviewTests {
    @MainActor @Test(arguments: ["关闭", "旋转", "方向", "尺寸", "视频", "跳转", "目录", "快速切换", "相邻"])
    func pagingDiscardsIncompatibleViewports(_ scenario: String) async throws {
        let source = try ViewerFixtures.file("01-photo.png")
        let result = try await MediaFile(source).loadPreview()
        guard case .photo(let image) = result.preview else {
            Issue.record("缺少翻页测试图片")
            return
        }
        let items = (0..<3).map { index in
            MediaItem(
                url: source.appendingPathExtension(String(index)),
                kind: scenario == "视频" && index == 1 ? .movie : .photo, folderAccess: nil)
        }
        let browser = BrowserModel()
        browser.display(MediaLibrary(id: UUID(), items: items, folder: nil))
        let paging = browser.paging
        paging.enabled = true
        let size = CGSize(width: 128, height: 128)
        let first = PhotoScrollView(frame: CGRect(x: 0, y: 0, width: 72, height: 84))
        first.show(image)
        paging.attach(first, page: .init(version: items[0].previewID, size: size, orientation: 1))
        if scenario == "旋转" { first.rotate() }
        first.zoom(by: 3)
        browser.select(items[scenario == "跳转" ? 2 : 1].id)
        if scenario == "快速切换" { browser.move(by: 1) }
        if scenario == "关闭" { paging.enabled = false }
        if scenario == "目录" { browser.display(MediaLibrary(id: UUID(), items: [items[1]], folder: nil)) }
        let target = try #require(browser.selected)
        let next = PhotoScrollView(frame: first.frame)
        let page = PhotoPaging.Page(
            version: target.previewID, size: scenario == "尺寸" ? CGSize(width: 127, height: 128) : size,
            orientation: scenario == "方向" ? 3 : 1)
        paging.attach(next, page: page)
        #expect((next.pendingPosition != nil) == (scenario == "相邻"))
        let repeated = PhotoScrollView(frame: first.frame)
        paging.attach(repeated, page: page)
        #expect(repeated.pendingPosition == nil)
    }
}

extension ViewerTests {
    @Test func videoInspectorKeepsTrackFieldsTogether() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let item = MediaItem(url: folder.appending(path: "片段.mov"), kind: .movie, folderAccess: nil)
        let details = MediaFile.Details(bytes: 96000, width: 160, height: 90, duration: 1)
        var format = AudioStreamBasicDescription()
        format.mSampleRate = 48_000
        format.mFormatID = kAudioFormatMPEG4AAC
        format.mChannelsPerFrame = 2
        let tracks = VideoTrackInfo(
            subtypes: [kCMVideoCodecType_H264], rate: 12, estimatedDataRate: 68_512,
            audio: .init(count: 2, format: format))
        let inspector = MediaInfoView(item: item, details: details, trackInfo: tracks)
        try await withHostedWindow(
            inspector.background(Color(nsColor: .windowBackgroundColor)), size: NSSize(width: 320, height: 680),
            appearance: .aqua
        ) { _, host in
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(350))
            try recordLayout(host, name: "VideoInfo.png")
        }
    }
}

extension PreviewTests {
    @Test func realStereoAudioFormatIsReadWithoutPlayback() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
            buffer.frameLength = 4800
            let data = try #require(buffer.floatChannelData)
            for channel in 0..<2 { data[channel].update(repeating: 0, count: 4800) }
            try file.write(from: buffer)
        }
        let audio = try #require(await VideoTrackInfo.readAudio(from: AVURLAsset(url: url)))
        #expect(audio.count == 1 && audio.codec == "PCM")
        #expect(audio.channels == 2 && audio.sampleRate == 48_000)
    }

    @Test func missingOrInvalidTrackDataStaysIndependent() throws {
        #expect(VideoTrackInfo.Audio(count: 0, format: nil) == nil)
        let unavailable = try #require(VideoTrackInfo.Audio(count: 3, format: nil))
        #expect(unavailable.count == 3 && unavailable.codec == nil && unavailable.sampleRate == nil)
        for invalid: Float in [-1, 0, .nan, .infinity] {
            var format = AudioStreamBasicDescription()
            format.mFormatID = kAudioFormatMPEG4AAC
            format.mSampleRate = Double(invalid)
            let audio = try #require(VideoTrackInfo.Audio(count: 2, format: format))
            let info = VideoTrackInfo(subtypes: [], rate: 12, estimatedDataRate: invalid, audio: audio)
            #expect(info.audio?.codec == "AAC" && info.audio?.count == 2)
            #expect(info.audio?.channels == nil && info.audio?.sampleRate == nil)
            #expect(info.estimatedDataRate == nil && info.nominalRate == 12)
        }
    }
}
