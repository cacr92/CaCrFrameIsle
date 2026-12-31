import AVKit
import SwiftUI

struct MovieModes: View {
    @Bindable var queue: MovieQueue

    var body: some View {
        Picker("播放模式", selection: $queue.mode) {
            ForEach(MovieQueue.Mode.allCases, id: \.self) { mode in
                Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
            }
        }
        .pickerStyle(.inline)
    }
}

struct MovieSpeeds: View {
    let movie: MoviePlayback
    let speed: Float

    var selection: Binding<Float> {
        Binding(get: { speed }, set: { movie.setSpeed($0) })
    }

    var body: some View {
        Picker("播放速度", selection: selection) {
            ForEach(MoviePlayback.speeds, id: \.self) { value in
                Text("\(value.formatted())×").tag(value)
            }
        }
        .pickerStyle(.inline)
    }
}

extension MovieTracks {
    var hasChoices: Bool { audio != nil || subtitles != nil || external != nil || !chapters.isEmpty }
}

struct MovieTrackMenu: View {
    let movie: MoviePlayback
    private var tracks: MovieTracks { movie.tracks }
    private var chapters: [MovieTracks.Chapter] { movie.chapters }

    var body: some View {
        if let backend = movie.mpv {
            if !backend.audio.isEmpty {
                Menu("音轨") {
                    ForEach(backend.audio) { stream in
                        Toggle(
                            "\(stream.id) · \(stream.title)",
                            isOn: Binding(
                                get: { stream.selected }, set: { _ in backend.set("aid", String(stream.id)) }))
                    }
                }
            }
            if !backend.subtitles.isEmpty {
                Menu("字幕") {
                    Button("关闭字幕") { movie.chooseSubtitle(nil) }
                    ForEach(backend.subtitles) { stream in
                        Toggle(
                            "\(stream.id) · \(stream.title)",
                            isOn: Binding(
                                get: { stream.selected && tracks.external == nil },
                                set: { _ in movie.chooseSubtitle(stream.id) }))
                    }
                }
            }
        }
        if let audio = tracks.audio {
            groupMenu("音轨", group: audio, selection: tracks.selectedAudio)
        }
        if let captions = tracks.subtitles {
            groupMenu("字幕", group: captions, selection: tracks.selectedSubtitle)
        }
        Button("载入字幕文件…", systemImage: "text.badge.plus") { tracks.pickingSubtitles = true }
        if let name = tracks.external?.name ?? movie.mpv?.subtitles.first(where: \.selected)?.title {
            Menu("字幕同步 · \(name)") {
                Text("延迟 \(tracks.subtitleDelay.formatted(.number.precision(.fractionLength(1)))) 秒")
                Button("提前 0.1 秒") { movie.delaySubtitle(tracks.subtitleDelay - 0.1) }
                Button("推迟 0.1 秒") { movie.delaySubtitle(tracks.subtitleDelay + 0.1) }
                Button("重置时间") { movie.delaySubtitle(0) }
                Divider()
                Button("关闭字幕") { movie.chooseSubtitle(nil) }
            }
        }
        if !chapters.isEmpty {
            Menu("章节") {
                Button("上一章（Y）") { movie.skipChapter(forward: false) }
                Button("下一章（U）") { movie.skipChapter(forward: true) }
                Divider()
                ForEach(chapters.indices, id: \.self) { index in
                    let chapter = chapters[index]
                    Button("\(MovieControls.timestamp(chapter.time))   \(chapter.title)") {
                        movie.seek(to: chapter.time)
                    }
                }
            }
        }
    }

    private func groupMenu(
        _ name: String, group: AVMediaSelectionGroup, selection: AVMediaSelectionOption?
    ) -> some View {
        Menu(name) {
            Button("跟随系统") { tracks.automatic(group) }
            if group.allowsEmptySelection {
                Toggle("关闭", isOn: Binding(get: { selection == nil }, set: { _ in tracks.choose(nil, in: group) }))
            }
            Divider()
            ForEach(group.options.indices, id: \.self) { index in
                let option = group.options[index]
                Toggle(
                    "\(index + 1) · \(option.displayName)",
                    isOn: Binding(get: { selection == option }, set: { _ in tracks.choose(option, in: group) })
                )
                .disabled(!option.isPlayable)
            }
        }
    }
}

struct MovieOptions: View {
    let movie: MoviePlayback
    let speed: Float

    var body: some View {
        Button("从头播放", systemImage: "backward.end") {
            movie.clearLoop()
            movie.seek(to: 0)
            movie.play()
        }
        if let browser = movie.browser {
            Button("上一部视频") { browser.skipMovie(forward: false) }
                .disabled(browser.adjacentMovie(forward: false, wrap: browser.movies.mode == .repeatAll) == nil)
            Button("下一部视频") { browser.skipMovie(forward: true) }
                .disabled(browser.adjacentMovie(forward: true, wrap: browser.movies.mode == .repeatAll) == nil)
            Menu("播放模式 · \(browser.movies.mode.rawValue)") { MovieModes(queue: browser.movies) }
        }
        Divider()
        Button("截帧并导出 PNG", systemImage: "camera") { movie.exportFrame() }
            .disabled(!movie.ready || movie.exportingFrame)
        if let exported = movie.exportedFrame {
            ShareLink(item: exported) {
                Label("分享最近截帧", systemImage: "square.and.arrow.up")
            }
        }
        Button("定位与书签…（G）", systemImage: "clock") { movie.showingNavigation = true }
            .disabled(!movie.ready)
        Button("添加当前位置书签（S）", systemImage: "bookmark") { movie.addBookmark() }
            .disabled(!movie.ready || movie.historyKey == nil)
        Divider()
        Menu("播放速度 · \(speed.formatted())×") { MovieSpeeds(movie: movie, speed: speed) }
        Menu("音量") {
            Button(movie.muted || movie.volume == 0 ? "取消静音" : "静音", action: movie.toggleSound)
            Button("提高音量") { movie.setVolume(movie.volume + 0.1) }
            Button("降低音量") { movie.setVolume(movie.volume - 0.1) }
        }
        MovieTrackMenu(movie: movie)
        MovieEngineMenu(movie: movie)
        Divider()
        Button("后退 10 秒（J）") { movie.skip(-10) }
        Button("前进 10 秒（L）") { movie.skip(10) }
        Button("上一帧（,）") { movie.step(forward: false) }
            .disabled(!movie.ready || (movie.mpv == nil && movie.player?.currentItem?.canStepBackward != true))
        Button("下一帧（.）") { movie.step(forward: true) }
            .disabled(!movie.ready || (movie.mpv == nil && movie.player?.currentItem?.canStepForward != true))
        loop
        if let browser = movie.browser, let version = movie.version {
            let key = MovieHistory.key(for: version)
            Divider()
            FavoriteMovieButton(history: browser.history, key: key)
            MovieMembership(lists: browser.history.playlists, key: key)
            MovieHistoryOptions(history: browser.history)
        }
    }

    @ViewBuilder private var loop: some View {
        if let start = movie.loopStart {
            let startLabel = MovieControls.timestamp(start)
            if let end = movie.loopEnd {
                Button("取消区间循环 · \(startLabel) – \(MovieControls.timestamp(end))", action: movie.clearLoop)
            } else {
                Button("设为终点 B（起点 \(startLabel)）", action: movie.markLoop)
                Button("取消起点", action: movie.clearLoop)
            }
        } else {
            Button("标记循环起点 A（按 B）", action: movie.markLoop).disabled(movie.duration <= 0)
        }
    }
}

struct MovieHistoryOptions: View {
    let history: MovieHistory

    var rememberPosition: Binding<Bool> {
        Binding(get: { history.enabled }, set: { history.setEnabled($0) })
    }

    var body: some View {
        Toggle("记住播放位置", isOn: rememberPosition)
        Button("清除观看记录", action: history.clear).disabled(!history.enabled)
    }
}

struct FavoriteMovieButton: View {
    let history: MovieHistory
    let key: String

    var body: some View {
        let saved = history.isFavorite(key)
        Button(saved ? "取消收藏" : "收藏视频", systemImage: saved ? "star.fill" : "star") {
            history.toggleFavorite(key)
        }
    }
}
