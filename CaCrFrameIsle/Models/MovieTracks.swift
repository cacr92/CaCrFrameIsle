import AVFoundation
import Observation

/// 同一组内用选项本身区分重名音轨，切换视频后不能给新项目设置旧选项。
@MainActor @Observable
final class MovieTracks {
    struct Chapter: Sendable {
        let time: Double
        let title: String
    }

    var pickingSubtitles = false
    var subtitleDelay = 0.0
    private(set) var external: MovieCaptions?
    private weak var item: AVPlayerItem?
    private(set) var audio: AVMediaSelectionGroup?
    private(set) var subtitles: AVMediaSelectionGroup?
    private(set) var chapters: [Chapter] = []
    private(set) var selectedAudio: AVMediaSelectionOption?
    private(set) var selectedSubtitle: AVMediaSelectionOption?

    func load(from player: AVPlayer, chapterLocales: [Locale]? = nil) async {
        guard let current = player.currentItem else { return }
        item = current
        let asset = current.asset
        let sounds = try? await asset.loadMediaSelectionGroup(for: .audible)
        guard !Task.isCancelled, current === player.currentItem, current === item else { return }
        audio = sounds
        let captions = try? await asset.loadMediaSelectionGroup(for: .legible)
        guard !Task.isCancelled, current === player.currentItem, current === item else { return }
        subtitles = captions
        if let captions, external != nil, captions.allowsEmptySelection { current.select(nil, in: captions) }
        refresh()
        let list = await Self.readChapters(current.asset, cached: chapterLocales)
        guard !Task.isCancelled, current === player.currentItem, current === item else { return }
        chapters = list.sorted { $0.time < $1.time }
    }

    func refresh() {
        guard let item else { return }
        let selection = item.currentMediaSelection
        selectedAudio = audio.flatMap { selection.selectedMediaOption(in: $0) }
        selectedSubtitle = subtitles.flatMap { selection.selectedMediaOption(in: $0) }
    }

    func choose(_ option: AVMediaSelectionOption?, in group: AVMediaSelectionGroup) {
        guard let item, group === audio || group === subtitles else { return }
        if let option {
            guard option.isPlayable, group.options.contains(option) else { return }
        } else if !group.allowsEmptySelection {
            return
        }
        if group === subtitles { closeExternal() }
        item.select(option, in: group)
        refresh()
    }

    func automatic(_ group: AVMediaSelectionGroup) {
        guard group === audio || group === subtitles else { return }
        if group === subtitles { closeExternal() }
        item?.selectMediaOptionAutomatically(in: group)
        refresh()
    }

    func openExternal(_ captions: MovieCaptions) {
        if let subtitles { choose(nil, in: subtitles) }
        subtitleDelay = 0
        external = captions
    }

    func closeExternal() {
        external = nil
        subtitleDelay = 0
    }

    private nonisolated static func readChapters(_ asset: AVAsset, cached: [Locale]?) async -> [Chapter] {
        let locales: [Locale]
        if let cached {
            locales = cached
        } else {
            locales = (try? await asset.load(.availableChapterLocales)) ?? []
        }
        guard let first = locales.first, !Task.isCancelled else { return [] }
        // 标题语言可能与系统的首选语言完全不同。只请求标题，跳过章节插图。
        let languages = Bundle.preferredLocalizations(
            from: locales.map(\.identifier), forPreferences: Locale.preferredLanguages)
        let locale = locales.first { $0.identifier == languages.first } ?? first
        guard
            let groups = try? await asset.loadChapterMetadataGroups(
                withTitleLocale: locale, containingItemsWithCommonKeys: [])
        else { return [] }
        var chapters: [Chapter] = []
        for group in groups {
            guard !Task.isCancelled else { return [] }
            let time = group.timeRange.start.seconds
            guard time.isFinite, time >= 0 else { continue }
            let title = group.items.first { $0.commonKey == .commonKeyTitle }
            let name = try? await title?.load(.stringValue)
            chapters.append(Chapter(time: time, title: name ?? "第 \(chapters.count + 1) 章"))
        }
        return chapters
    }
}
