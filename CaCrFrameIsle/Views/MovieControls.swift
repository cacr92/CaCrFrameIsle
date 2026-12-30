import AVKit
import SwiftUI

/// 时间轴独占一行，画面下方始终留出控制区，调整分栏时播放器本身不换实例。
struct MovieControls: View {
    let movie: MoviePlayback
    static let height: CGFloat = 68

    let playing: Bool
    private var muted: Bool { movie.muted }
    private var volume: Float { movie.volume }
    private var speed: Float { movie.speed }

    var body: some View {
        GeometryReader { area in
            let width = area.size.width
            VStack(spacing: 1) {
                MovieTimeline(movie: movie)
                    .frame(height: 19)
                transport(width)
            }
            .padding(.horizontal, width < 320 ? 9 : 17)
            .padding(.top, 3)
            .frame(maxWidth: 1180, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
        }
        .frame(height: Self.height)
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(.white)
        .tint(.mint)
        .controlSize(.small)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.105, green: 0.125, blue: 0.15),
                    Color(red: 0.055, green: 0.063, blue: 0.082),
                ],
                startPoint: .top, endPoint: .bottom)
        )
        .overlay(alignment: .top) { Color.white.opacity(0.1).frame(height: 0.5) }
        .environment(\.colorScheme, .dark)
    }

    private func transport(_ width: CGFloat) -> some View {
        ZStack {
            HStack(spacing: width < 290 ? 1 : 6) {
                audioControls(width)
                Spacer(minLength: 0)
                tools(width)
                if width >= 210, let browser = movie.browser { MovieListButton(browser: browser) }
                options
                MovieFullScreenButton().frame(width: 26, height: 30)
            }
            HStack(spacing: width >= 680 ? 13 : 6) {
                if width >= 540 { adjacent(forward: false) }
                if width >= 345 { skip(forward: false) }
                play
                if width >= 345 { skip(forward: true) }
                if width >= 540 { adjacent(forward: true) }
            }
            .fixedSize()
            .padding(.horizontal, width >= 540 ? 9 : 0)
            .frame(height: 39)
            .background(.white.opacity(width >= 540 ? 0.065 : 0), in: Capsule())
            .frame(maxWidth: .infinity, alignment: width < 330 ? .leading : .center)
        }
    }

    @ViewBuilder private func tools(_ width: CGFloat) -> some View {
        if width >= 816 { favorite }
        if width >= 760 {
            button("画中画", movie.pip.active ? "pip.exit" : "pip.enter") { movie.pip.toggle(movie) }
                .disabled(!movie.ready || !movie.pip.supported)
        }
        if width >= 710 { button("画面与音效", "slider.horizontal.3") { movie.tuning.showing = true } }
        if width >= 660 { modeMenu }
        if width >= 610 && (movie.mpv != nil || movie.tracks.hasChoices) { trackMenu }
        if width >= 500 || (205..<330).contains(width) {
            button("定位与书签（G）", movie.bookmarks.isEmpty ? "bookmark" : "bookmark.fill") {
                movie.showingNavigation = true
            }
            .foregroundStyle(movie.bookmarks.isEmpty ? Color.white : Color.orange)
            .disabled(!movie.ready)
        }
    }

    @ViewBuilder private func audioControls(_ width: CGFloat) -> some View {
        if width >= 330 { sound }
        if width >= 580 {
            PlaybackSlider(title: "音量", value: muted ? 0 : Double(volume), maximum: 1) {
                movie.setVolume(Float($0))
            }
            .frame(width: width < 680 ? 58 : 80)
        }
        if width >= 680 || (440..<540).contains(width) { speedMenu }
        if width >= 800 {
            Text(movie.engine.rawValue)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 6).padding(.vertical, 3)
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.2)) }
                .accessibilityLabel(movie.engine.rawValue)
                .help(movie.engine.rawValue)
        }
    }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(ViewingButtonStyle())
            .frame(width: 27)
            .accessibilityLabel(title)
            .help(title)
    }

    private var play: some View {
        let title = playing ? "暂停" : "播放"
        return Button(action: movie.togglePlayback) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .bold))
                .offset(x: playing ? 0 : 1)
                .foregroundStyle(.black)
                .frame(width: 34, height: 34)
                .background(.mint.gradient, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("moviePlay")
        .help("\(title)（空格）")
    }

    private func adjacent(forward: Bool) -> some View {
        let browser = movie.browser
        let wrap = browser?.movies.mode == .repeatAll
        return button(forward ? "下一部视频" : "上一部视频", forward ? "forward.end.fill" : "backward.end.fill") {
            browser?.skipMovie(forward: forward)
        }
        .disabled(browser?.adjacentMovie(forward: forward, wrap: wrap) == nil)
    }

    private func skip(forward: Bool) -> some View {
        button(forward ? "前进 10 秒（L）" : "后退 10 秒（J）", forward ? "goforward.10" : "gobackward.10") {
            movie.skip(forward ? 10 : -10)
        }
        .disabled(movie.duration == 0)
    }

    private var sound: some View {
        let silent = muted || volume == 0
        return button(
            silent ? "取消静音（M）" : "静音（M）", silent ? "speaker.slash.fill" : "speaker.wave.2.fill",
            action: movie.toggleSound)
    }

    @ViewBuilder private var favorite: some View {
        if let browser = movie.browser, let version = movie.version {
            let key = MovieHistory.key(for: version)
            let saved = browser.history.isFavorite(key)
            button(saved ? "取消收藏" : "收藏视频", saved ? "star.fill" : "star") {
                browser.history.toggleFavorite(key)
            }
            .foregroundStyle(saved ? Color.yellow : Color.white)
        }
    }

    private var speedMenu: some View {
        Menu {
            MovieSpeeds(movie: movie, speed: speed)
        } label: {
            Text("\(speed.formatted())×")
                .font(.callout.monospacedDigit().weight(.semibold))
                .frame(width: 48, height: 24)
        }
        .movieMenu("播放速度")
        .frame(width: 48, height: 24)
        .background(.white.opacity(0.09), in: Capsule())
        .accessibilityValue("\(speed.formatted()) 倍")
    }

    @ViewBuilder private var modeMenu: some View {
        if let browser = movie.browser {
            let mode = browser.movies.mode
            Menu {
                MovieModes(queue: browser.movies)
            } label: {
                Image(systemName: mode.symbol)
                    .foregroundStyle(mode == .stop ? Color.white : Color.mint)
                    .frame(width: 24, height: 30)
            }
            .movieMenu("播放模式 · \(mode.rawValue)")
        }
    }

    private var trackMenu: some View {
        Menu {
            MovieTrackMenu(movie: movie)
        } label: {
            Image(systemName: "captions.bubble").frame(width: 24, height: 30)
        }
        .movieMenu("音轨、字幕和章节")
    }

    private var options: some View {
        Menu {
            MovieOptions(movie: movie, speed: speed)
        } label: {
            Image(systemName: movie.loopStart == nil ? "ellipsis.circle" : "repeat")
                .foregroundStyle(movie.loopStart == nil ? Color.white : Color.mint)
                .frame(width: 24, height: 30)
        }
        .movieMenu("更多播放选项")
    }

    static func timestamp(_ seconds: TimeInterval) -> String {
        MediaFile.formattedDuration(seconds) ?? "–:––"
    }
}

extension View {
    fileprivate func movieMenu(_ title: String) -> some View {
        menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .controlSize(.regular)
            .fixedSize()
            .accessibilityLabel(title)
            .help(title)
    }
}
