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
        if repeating && [" ", "k", "m", "p", "n", "b"].contains(key) { return true }
        switch key {
        case " ", "k": movie.togglePlayback()
        case "j": movie.skip(-10)
        case "l": movie.skip(10)
        case "m": movie.toggleSound()
        case "p", "n": browser.skipMovie(forward: key == "n")
        default:
            guard movie.adjust(key: key) else { return false }
        }
        controls?.reveal()
        return true
    }
}

extension MoviePlayback {
    fileprivate func adjust(key: String) -> Bool {
        guard instance != nil else { return false }
        switch key {
        case "[", "]": changeSpeed(faster: key == "]")
        case ",", ".": step(forward: key == ".")
        case "b": markLoop()
        case "0"..."9" where key.count == 1:
            guard let digit = Double(key) else { return false }
            seek(to: duration * digit / 10)
        case "-", "=", "+": setVolume(volume + (key == "-" ? -0.05 : 0.05))
        default: return false
        }
        return true
    }
}
