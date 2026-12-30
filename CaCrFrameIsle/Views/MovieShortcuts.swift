import AppKit
import AVFoundation

extension ViewingWindow.Anchor {
    /// 方向键仍浏览混合媒体。只在视频已经挂载且焦点不在编辑器等控件上时接收单键。
    func movieShortcut(
        _ text: String?, flags: NSEvent.ModifierFlags, repeating: Bool, browser: BrowserModel
    ) -> Bool {
        guard flags.isDisjoint(with: [.command, .control, .option, .shift]),
            !browser.viewing.editingSearch, let movie = browser.currentMovie,
            let key = text?.lowercased()
        else { return false }
        if repeating && [" ", "k", "m", "p", "n", "b", "s", "g", "y", "u"].contains(key) { return true }
        switch key {
        case " ", "k": movie.togglePlayback()
        case "j", "l":
            movie.skip(key == "l" ? 10 : -10)
            movie.notify(
                MovieControls.timestamp(movie.position), symbol: key == "l" ? "goforward.10" : "gobackward.10")
        case "m":
            movie.toggleSound()
            movie.showVolume()
        case "p", "n": browser.skipMovie(forward: key == "n")
        default:
            guard movie.adjust(key: key) else { return false }
        }
        controls?.reveal()
        return true
    }
}

extension MoviePlayback {
    fileprivate func showVolume() {
        notify(
            muted ? "已静音" : "音量 \(Int((volume * 100).rounded()))%",
            symbol: muted || volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
    }

    fileprivate func adjust(key: String) -> Bool {
        guard instance != nil else { return false }
        switch key {
        case "[", "]":
            changeSpeed(faster: key == "]")
            notify("\(speed.formatted())×", symbol: "speedometer")
        case ",", ".": step(forward: key == ".")
        case "b":
            markLoop()
            let title = loopEnd != nil ? "区间循环" : loopStart != nil ? "已标记起点 A" : "已取消循环"
            notify(title, symbol: "repeat")
        case "0"..."9" where key.count == 1:
            guard let digit = Double(key) else { return false }
            seek(to: duration * digit / 10)
        case "-", "=", "+":
            setVolume(volume + (key == "-" ? -0.05 : 0.05))
            showVolume()
        default: return navigate(key: key)
        }
        return true
    }

    private func navigate(key: String) -> Bool {
        switch key {
        case "s": addBookmark()
        case "g": if ready { showingNavigation = true }
        case "y", "u": skipChapter(forward: key == "u")
        default: return false
        }
        return true
    }
}
