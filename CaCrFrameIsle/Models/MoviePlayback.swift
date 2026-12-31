import AVFoundation
import Observation

// AVPlayerView 解绑可能晚于视图消失，最后一个播放器引用释放前保留文件和目录授权。
final class ScopedPlayer: AVPlayer {
    private let source: MediaFile
    private let folder: MediaFile?

    init(item: AVPlayerItem, source: MediaFile, folder: MediaFile?) {
        self.source = source
        self.folder = folder
        super.init()
        replaceCurrentItem(with: item)
    }
}

@MainActor @Observable
final class MoviePlayback: NSObject {
    var player: AVPlayer?
    var mpv: MovieMPV?
    var tuning = MovieTuning()
    let pip = MoviePiP()
    var volume: Float = 1
    var muted = false
    var playing: Bool { player.map { $0.rate != 0 } ?? wantsPlayback }
    var instance: ObjectIdentifier? { player.map(ObjectIdentifier.init) ?? mpv.map(ObjectIdentifier.init) }
    var input: MovieSource?
    // 自绘章节只需要标题和时间。AVPlayerView 即使隐藏控件也会额外解码章节图片。
    var usesChapterLayer: Bool { input?.chapterLocales?.isEmpty == false }
    var transitionTime: Double?
    var recovered = false
    var engine: MovieEngine { mpv == nil ? .native : .mpv }
    private(set) var failed = false
    var trackInfo: VideoTrackInfo?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    // 选择归属于目录快照，播放历史、时长和收藏归属于实际打开的文件。
    private(set) var selectionID: MediaItem.PreviewID?
    var version: MediaItem.PreviewID? { input?.fileVersion ?? selectionID }
    private(set) var duration: Double = 0
    var position: Double = 0
    var speed: Float = 1
    var posterTime: Double?
    var loopStart: Double?
    var loopEnd: Double?
    private(set) var tracks = MovieTracks()
    private(set) var ready = false
    private(set) weak var browser: BrowserModel?
    private(set) var historyKey: String?
    var showingNavigation = false
    var exportingFrame = false
    var exportedFrame: URL?
    @ObservationIgnored var exportTask: Task<Void, Never>?
    var notice: Notice?
    private(set) var previews = MoviePreviewCache()
    @ObservationIgnored var changed = false
    @ObservationIgnored private var lastSaved: Double = 0
    @ObservationIgnored var seeking = false
    @ObservationIgnored var target: Double?
    @ObservationIgnored private var autoplay = false
    var wantsPlayback = false
    @ObservationIgnored var ended = false

    func prepare(
        _ asset: AVURLAsset, source: MediaFile, folder: MediaFile?, duration: Double = 0,
        version: MediaItem.PreviewID? = nil, browser: BrowserModel? = nil
    ) {
        let input = MovieSource(asset: asset, file: source, folder: folder, native: true, length: duration)
        prepare(input, version: version, browser: browser)
    }

    func prepare(_ input: MovieSource, version: MediaItem.PreviewID?, browser: BrowserModel?) {
        // 新实例没有旧会话，避免先销毁再创建轨道和预览缓存。
        if self.input != nil || instance != nil { stop() }
        failed = false
        recovered = false
        self.input = input
        duration = input.length.isFinite && input.length > 0 ? input.length : 0
        selectionID = version
        self.browser = browser
        if let browser, let version, browser.selected?.previewID == version {
            historyKey = MovieHistory.key(for: input.fileVersion ?? version)
            browser.history.attach(self)
            tuning = browser.movies.tuning
            autoplay = browser.movies.attach(self, version: version)
        }
        launch(useMPV: !input.native || tuning.preference == .mpv || tuning.settings.active)
    }

    private func launch(useMPV: Bool) {
        guard let input else { return }
        if useMPV {
            let backend = MovieMPV()
            mpv = backend
            backend.start(input, movie: self)
            backend.set("volume", String(volume * 100))
            backend.set("mute", muted ? "yes" : "no")
            backend.set("speed", String(speed))
            return
        }
        let item = AVPlayerItem(asset: input.asset)
        let player = ScopedPlayer(item: item, source: input.file, folder: input.folder)
        player.volume = volume
        player.isMuted = muted
        player.defaultRate = speed
        self.player = player
        NotificationCenter.default.addObserver(
            self, selector: #selector(playbackEnded), name: AVPlayerItem.didPlayToEndTimeNotification,
            object: item)
        NotificationCenter.default.addObserver(
            self, selector: #selector(playbackFailed), name: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: item)
        observation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor [weak item] in
                guard let item, let self, self.player?.currentItem === item else { return }
                if item.status == .failed { self.failIfCurrent(item) }
                if item.status == .readyToPlay { self.start(item) }
            }
        }
    }

    @objc nonisolated private func playbackFailed(_ note: Notification) {
        guard let item = note.object as? AVPlayerItem else { return }
        Task { @MainActor [weak self, weak item] in self?.failIfCurrent(item) }
    }

    private func failIfCurrent(_ item: AVPlayerItem?) {
        guard let item, player?.currentItem === item else { return }
        // 只有经过本地检查且带版本的媒体才能从系统 AVAsset 重新按文件路径打开。
        if version != nil && !recovered {
            recovered = true
            input?.native = false
            changeEngine(useMPV: true)
        } else {
            incompatible()
        }
    }

    func loadTrackInfo() async {
        guard trackInfo == nil, let player, let item = player.currentItem else { return }
        // 请求结束前持有原播放器及其访问对象，切换项目后丢弃迟到的结果。
        let info = await VideoTrackInfo.read(from: item.asset)
        guard !Task.isCancelled, self.player === player, player.currentItem === item else { return }
        trackInfo = info
    }

    func stop() {
        savePosition()
        if browser?.movies.active === self { tuning.showing = false }
        browser?.movies.detach(self)
        browser?.history.detach(self)
        browser = nil
        selectionID = nil
        historyKey = nil
        showingNavigation = false
        resetExport()
        notice = nil
        input = nil
        transitionTime = nil
        changed = false
        ready = false
        posterTime = nil
        position = 0
        duration = 0
        lastSaved = 0
        target = nil
        seeking = false
        autoplay = false
        ended = false
        wantsPlayback = false
        clearLoop()
        unbind()
    }

    private func unbind() {
        pip.disconnect(detaching: true)
        previews = MoviePreviewCache()
        ready = false
        posterTime = nil
        seeking = false
        target = nil
        mpv?.stop()
        mpv = nil
        trackInfo = nil
        tracks = MovieTracks()
        NotificationCenter.default.removeObserver(
            self, name: AVPlayerItem.didPlayToEndTimeNotification, object: nil)
        NotificationCenter.default.removeObserver(
            self, name: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil)
        observation?.invalidate()
        observation = nil
        player?.pause()
        player?.currentItem?.cancelPendingSeeks()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}

extension MoviePlayback {
    func incompatible() {
        if mpv != nil, input?.native == true, !recovered {
            recovered = true
            tuning.settings = MovieEffects()
            tuning.message = "兼容内核不可用，已返回系统播放器。"
            changeEngine(useMPV: false)
            return
        }
        stop()
        failed = true
    }

    func changeEngine(useMPV: Bool) {
        guard input != nil, (mpv != nil) != useMPV else { return }
        guard validateSource() else { return }
        let current = mediaTime
        transitionTime = current.isFinite ? current : position
        autoplay = wantsPlayback || playing || (!ready && autoplay)
        let captions = tracks.external
        let delay = tracks.subtitleDelay
        unbind()
        if let captions { tracks.openExternal(captions) }
        tracks.subtitleDelay = delay
        wantsPlayback = false
        launch(useMPV: useMPV)
    }

    private func start(_ item: AVPlayerItem) {
        guard player?.currentItem === item else { return }
        begin(duration: item.duration.seconds)
    }

    private var resumePosition: Double? {
        guard let historyKey else { return nil }
        return browser?.history.resume(for: historyKey, duration: duration)
    }

    // 内核异步打开文件期间或切换内核前，如果文件已变更则退出旧请求，避免混用元数据。
    private func validateSource() -> Bool {
        guard input?.stillCurrent == true else {
            changed = false
            stop()
            failed = true
            return false
        }
        return true
    }

    func begin(duration seconds: Double) {
        guard !ready, validateSource() else { return }
        ready = true
        if seconds.isFinite, seconds > 0 { duration = seconds }
        if let version { browser?.movies.durations.store(duration, for: version) }
        if let end = loopEnd {
            player?.currentItem?.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
            applyLoop()
        }
        if let transitionTime {
            self.transitionTime = nil
            if transitionTime > 0 { requestSeek(transitionTime) }
        } else if !changed, !playing, let resume = resumePosition {
            requestSeek(resume)
            lastSaved = resume
        }
        if autoplay && (browser == nil || browser?.currentMovie === self) || wantsPlayback {
            play()
        } else if !changed, !playing, player != nil {
            posterTime = position
        }
        autoplay = false
    }

    func advance(_ seconds: Double) {
        guard ready, seconds.isFinite, !seeking else { return }
        position = max(0, seconds)
        if playing {
            changed = true
            if abs(position - lastSaved) >= 15 { savePosition() }
        }
    }

    @objc nonisolated private func playbackEnded(_ note: Notification) {
        guard let item = note.object as? AVPlayerItem else { return }
        Task { @MainActor [weak self, weak item] in
            guard let self, let item, self.player?.currentItem === item else { return }
            self.finish()
        }
    }

    func finish() {
        guard wantsPlayback, !seeking, browser == nil || browser?.currentMovie === self else { return }
        if let loopStart, loopEnd != nil {
            requestSeek(loopStart)
            play()
            return
        }
        if let historyKey {
            browser?.history.record(historyKey, seconds: duration, duration: duration, finished: true)
            changed = false
        }
        position = duration
        ended = true
        wantsPlayback = false
        pip.update()
        guard let browser else { return }
        switch browser.movies.mode {
        case .stop: break
        case .repeatOne:
            seek(to: 0)
            play()
        case .sequential, .repeatAll, .shuffle:
            browser.skipMovie(forward: true)
        }
    }

    func savePosition() {
        guard changed, let historyKey, let browser else { return }
        let seconds = mediaTime
        guard seconds.isFinite else { return }
        browser.history.record(historyKey, seconds: seconds, duration: duration)
        lastSaved = seconds
        changed = false
    }

    // 只有进度视图读取高频时间。每次只消费最新值，取消时在同一播放器上移除令牌。
    func followTime(of player: AVPlayer) async {
        guard self.player === player else { return }
        let ticks = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let interval = CMTime(value: 1, timescale: tracks.external == nil ? 4 : 12)
        let token = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) {
            ticks.continuation.yield($0.seconds)
        }
        defer { player.removeTimeObserver(token) }
        for await seconds in ticks.stream {
            guard self.player === player, !Task.isCancelled else { return }
            if !seeking && seconds.isFinite {
                position = max(0, seconds)
                if player.rate != 0 {
                    posterTime = nil
                    changed = true
                    if abs(position - lastSaved) >= 15 { savePosition() }
                }
            }
        }
    }

    var mediaTime: Double { target ?? player?.currentTime().seconds ?? position }

    func togglePlayback() {
        if playing { pause() } else { play() }
    }

    func pause() {
        autoplay = false
        wantsPlayback = false
        player?.pause()
        mpv?.set("pause", "yes")
        pip.update()
        savePosition()
    }

    func play() {
        guard instance != nil else { return }
        changed = true
        wantsPlayback = true
        posterTime = nil
        let time = mediaTime
        if let loopStart, let loopEnd, time < loopStart || time >= loopEnd {
            requestSeek(loopStart)
        } else if ended || (duration > 0 && time >= duration) {
            requestSeek(0)
        }
        ended = false
        player?.play()
        mpv?.set("pause", "no")
        pip.update()
    }
}
