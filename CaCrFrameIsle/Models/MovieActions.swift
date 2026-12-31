import AVFoundation

extension MoviePlayback {
    func setVolume(_ value: Float) {
        guard value.isFinite else { return }
        volume = min(1, max(0, value))
        muted = false
        player?.volume = volume
        player?.isMuted = muted
        mpv?.set("volume", String(volume * 100))
        mpv?.set("mute", "no")
    }

    func toggleSound() {
        if (player?.volume ?? volume) == 0 { setVolume(1); return }
        muted = !(player?.isMuted ?? muted)
        player?.isMuted = muted
        mpv?.set("mute", muted ? "yes" : "no")
    }

    static let speeds: [Float] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    func setSpeed(_ value: Float) {
        guard Self.speeds.contains(value) else { return }
        speed = value
        player?.defaultRate = value
        if let player, player.rate != 0 { player.rate = value }
        mpv?.set("speed", String(value))
    }

    func changeSpeed(faster: Bool) {
        guard let index = Self.speeds.firstIndex(of: speed) else { return }
        let next = index + (faster ? 1 : -1)
        if Self.speeds.indices.contains(next) { setSpeed(Self.speeds[next]) }
    }
}

extension MoviePlayback {
    func skip(_ seconds: Double) {
        seek(to: mediaTime + seconds)
    }

    func seek(to seconds: Double) {
        guard instance != nil, duration > 0, seconds.isFinite else { return }
        let time = min(duration, max(0, seconds))
        if let loopStart, let loopEnd, time < loopStart || time >= loopEnd { clearLoop() }
        changed = true
        ended = false
        posterTime = nil
        requestSeek(time)
    }

    // 连续按键只保留一个正在执行的定位和最后一个目标，完成旧定位后再追到最新位置。
    func requestSeek(_ time: Double) {
        guard instance != nil else { return }
        target = time
        position = time
        guard !seeking else { return }
        seeking = true
        if let mpv {
            mpv.seek(time, owner: self)
            return
        }
        guard let player else { return }
        let point = CMTime(seconds: time, preferredTimescale: 600)
        player.seek(to: point, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] _ in
            Task { @MainActor in
                guard let self, let player, self.player === player else { return }
                self.seeking = false
                if let latest = self.target, latest != time {
                    self.requestSeek(latest)
                } else {
                    self.target = nil
                }
            }
        }
    }

    func step(forward: Bool) {
        if let mpv {
            pause()
            clearLoop()
            ended = false
            changed = true
            mpv.client.send([forward ? "frame-step" : "frame-back-step"])
            return
        }
        guard let player, let item = player.currentItem, !seeking,
            forward ? item.canStepForward : item.canStepBackward
        else { return }
        wantsPlayback = false
        ended = false
        player.pause()
        posterTime = nil
        changed = true
        clearLoop()
        item.step(byCount: forward ? 1 : -1)
    }

    func markLoop() {
        guard instance != nil, duration > 0 else { return }
        if loopEnd != nil {
            clearLoop()
            return
        }
        let current = mediaTime
        guard current.isFinite, current >= 0, current <= duration else { return }
        guard let start = loopStart, current >= start + 0.1 else {
            if current < duration { loopStart = current }
            return
        }
        loopEnd = current
        applyLoop()
        player?.currentItem?.forwardPlaybackEndTime = CMTime(seconds: current, preferredTimescale: 600)
        seek(to: start)
    }

    func clearLoop() {
        if loopEnd != nil { player?.currentItem?.forwardPlaybackEndTime = .invalid }
        loopStart = nil
        loopEnd = nil
        applyLoop()
    }

    func applyLoop() {
        mpv?.set("ab-loop-a", loopStart.map { String($0) } ?? "no")
        mpv?.set("ab-loop-b", loopEnd.map { String($0) } ?? "no")
    }
}

extension MoviePlayback {
    // 偏好可以是自动选择，实际播放内核则始终是 AVFoundation 或 libmpv。
    var enginePreference: MovieEngine {
        get { tuning.preference }
        set { selectEngine(newValue) }
    }

    func selectEngine(_ selection: MovieEngine) {
        guard let input, selection != .native || input.native else { return }
        tuning.preference = selection
        if selection == .native {
            tuning.settings = MovieEffects()
        }
        let needsMPV = !input.native || tuning.settings.active || mpv?.external != nil && selection != .native
        changeEngine(useMPV: needsMPV || selection == .mpv)
    }

    func adjust(_ settings: MovieEffects) {
        guard settings != tuning.settings else { return }
        tuning.settings = settings
        if settings.active {
            if tuning.preference == .native { tuning.preference = .automatic }
            changeEngine(useMPV: true)
        }
        mpv?.tune(settings)
    }

    func importSubtitle(_ url: URL) async throws {
        let prior = tracks
        if ["ass", "ssa"].contains(url.pathExtension.lowercased()) {
            let access = try await MovieCaptions.styled(url)
            guard !Task.isCancelled, prior === tracks, input != nil else { return }
            if tuning.preference == .native { tuning.preference = .automatic }
            changeEngine(useMPV: true)
            tracks.closeExternal()
            mpv?.set("sub-delay", "0")
            mpv?.load(access)
        } else {
            let file = try await MovieCaptions.read(url)
            guard !Task.isCancelled, prior === tracks, input != nil else { return }
            mpv?.set("sid", "no")
            tracks.openExternal(file)
        }
    }

    func chooseSubtitle(_ id: Int?) {
        tracks.closeExternal()
        mpv?.set("sub-delay", "0")
        mpv?.set("sid", id.map(String.init) ?? "no")
    }

    func delaySubtitle(_ value: Double) {
        guard value.isFinite else { return }
        tracks.subtitleDelay = min(60, max(-60, value))
        if tracks.external == nil { mpv?.set("sub-delay", String(tracks.subtitleDelay)) }
    }
}
