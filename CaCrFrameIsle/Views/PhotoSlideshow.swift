import SwiftUI

/// 每张图片在首次完成布局后独立计时。播放、暂停和更改间隔都会使旧任务的编号失效。
@MainActor @Observable
final class PhotoSlideshow {
    enum Interval: Int, CaseIterable {
        case two = 2
        case three = 3
        case five = 5
        case ten = 10
    }

    var interval = Interval.three {
        didSet { if interval != oldValue && tick != nil { tick = UUID() } }
    }
    private(set) var page: MediaItem.PreviewID?
    private(set) var tick: UUID?

    func canStart(in browser: BrowserModel) -> Bool {
        page == nil && browser.kind == .photo && browser.selected?.kind == .photo
            && browser.selected?.cloud == .local && browser.visible.count >= 2
            && browser.filterTask == nil && browser.request == nil && !browser.isPicking
            && browser.comparison.reference == nil
    }

    func start(in browser: BrowserModel) {
        guard browser.slideshow === self, canStart(in: browser), let index = browser.index else { return }
        if next(after: index, in: browser) != nil {
            page = browser.selected?.previewID
        } else if let first = next(after: -1, in: browser), first != index {
            // 已经位于末张时，用户明确再次开始才从首张播放。
            page = browser.visible[first].previewID
            browser.select(browser.visible[first].id, at: first)
        } else {
            browser.reportError("无法播放幻灯片", message: "请在筛选结果中保留至少两张本地图片。")
            return
        }
        tick = UUID()
    }

    func pauseOrResume() {
        guard page != nil else { return }
        tick = tick == nil ? UUID() : nil
    }

    func stop(ifShowing item: MediaItem? = nil) {
        guard page != nil, item == nil || item?.previewID == page else { return }
        page = nil
        tick = nil
    }

    private func next(after index: Int, in browser: BrowserModel) -> Int? {
        browser.visible.dropFirst(index + 1).firstIndex { $0.kind == .photo && $0.cloud == .local }
    }

    func display(
        _ item: MediaItem, token: UUID, in browser: BrowserModel,
        wait: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async {
        guard !Task.isCancelled, tick == token, page == item.previewID, browser.slideshow === self,
            browser.selected?.previewID == item.previewID
        else { return }
        do {
            try await wait(.seconds(interval.rawValue))
        } catch {
            return
        }
        guard !Task.isCancelled, tick == token, page == item.previewID, browser.selected?.previewID == page,
            let index = browser.index
        else { return }
        guard let nextIndex = next(after: index, in: browser) else {
            stop()
            return
        }
        let target = browser.visible[nextIndex]
        if next(after: nextIndex, in: browser) == nil {
            stop()
        } else {
            page = target.previewID
            tick = UUID()
        }
        browser.select(target.id, at: nextIndex)
    }
}

struct SlideTiming: ViewModifier {
    let browser: BrowserModel?
    let item: MediaItem
    let ready: Bool

    func body(content: Content) -> some View {
        let token = ready ? browser?.slideshow.tick : nil
        content.task(id: token) {
            guard let browser, let token else { return }
            await browser.slideshow.display(item, token: token, in: browser)
        }
    }
}

struct SlideshowControls: View {
    @Bindable var slideshow: PhotoSlideshow

    var body: some View {
        let paused = slideshow.tick == nil
        HStack(spacing: 6) {
            Button(paused ? "继续播放" : "暂停播放", systemImage: paused ? "play.fill" : "pause.fill") {
                slideshow.pauseOrResume()
            }
            .buttonStyle(ViewingButtonStyle()).labelStyle(.iconOnly)
            .accessibilityIdentifier("pauseSlideshow").help(paused ? "继续播放" : "暂停播放")
            Text(paused ? "已暂停" : "幻灯片").font(.callout.weight(.medium))
            Divider().frame(height: 16)
            Menu {
                Picker("每张显示时长", selection: $slideshow.interval) {
                    ForEach(PhotoSlideshow.Interval.allCases, id: \.self) { interval in
                        Text("\(interval.rawValue) 秒").tag(interval)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "timer")
                    Text("\(slideshow.interval.rawValue) 秒").monospacedDigit()
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .font(.callout)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("每张显示时长").help("选择每张图片的显示时长")
            Button("停止幻灯片", systemImage: "stop.fill") { slideshow.stop() }
                .buttonStyle(ViewingButtonStyle()).labelStyle(.iconOnly)
                .accessibilityIdentifier("stopSlideshow").help("停止幻灯片")
        }
        .padding(.horizontal, 8).frame(height: 44).viewerGlass()
    }
}
