import AVFoundation

@MainActor @Observable
final class MovieMPV {
    struct Stream: Identifiable {
        let id: Int
        let title: String
        let kind: String
        let codec: String
        let selected: Bool
        let isExternal: Bool
        let sampleRate: Double?
        let channels: UInt32?

        init?(_ data: [String: Any]) {
            guard let id = data["id"] as? Int, let kind = data["type"] as? String else { return nil }
            self.id = id
            self.kind = kind
            codec = data["codec"] as? String ?? ""
            sampleRate = data["demux-samplerate"] as? Double
            channels = data["demux-channel-count"] as? UInt32
            isExternal = data["external"] as? Bool ?? false
            selected = data["selected"] as? Bool ?? false
            let tag = data["lang"] as? String
            let language = tag.flatMap { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }
            title = [data["title"] as? String, language, codec.uppercased()].compactMap { $0 }
                .filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    let client = FIPlayer()
    private(set) var audio: [Stream] = []
    private(set) var subtitles: [Stream] = []
    private(set) var chapters: [MovieTracks.Chapter] = []
    private(set) var size: CGSize = .zero
    private(set) var decoder = ""
    private(set) var accelerated = false
    private(set) var loaded = false
    private(set) var audioSampleRate: Double?
    private(set) var external: MediaFile?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var applied = MovieEffects()
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var inFlight: Double?
    @ObservationIgnored private var deadline: Task<Void, Never>?

    isolated deinit {
        deadline?.cancel()
        client.close(holding: external)
    }

    func start(_ source: MovieSource, movie: MoviePlayback) {
        client.receive = { [weak self, weak movie] event, details in
            guard let self, let movie, movie.mpv === self else { return }
            switch event {
            case "failed": movie.incompatible()
            case "position": movie.advance(details["time"] as? Double ?? 0)
            case "seeked": self.completeSeek(movie, position: details["time"] as? Double)
            case "ended": movie.finish()
            case "media": self.update(details, owner: movie)
            case "error": movie.tuning.message = "播放器未能完成这项操作，请检查所选轨道或滤镜。"
            default: break
            }
        }
        client.open(source.file.url, access: [source.file, source.folder].compactMap { $0 })
    }

    private func update(_ values: [String: Any], owner: MoviePlayback) {
        let streams = (values["track-list"] as? [[String: Any]] ?? []).compactMap(Stream.init)
        guard let video = streams.first(where: { $0.kind == "video" }),
            let length = values["duration"] as? Double, length.isFinite, length > 0
        else {
            owner.incompatible()
            return
        }
        audio = streams.filter { $0.kind == "audio" }
        subtitles = streams.filter { $0.kind == "sub" }
        chapters = (values["chapter-list"] as? [[String: Any]] ?? []).compactMap { entry -> MovieTracks.Chapter? in
            guard let time = entry["time"] as? Double, time >= 0, time < length else { return nil }
            return .init(time: time, title: entry["title"] as? String ?? "章节")
        }.sorted { $0.time < $1.time }
        let audioParams = values["audio-params"] as? [String: Any]
        audioSampleRate = audioParams?["samplerate"] as? Double
        accelerated = values["gpu"] as? Bool ?? false
        let hardware = values["hwdec-current"] as? String ?? "no"
        decoder = hardware == "no" ? "软件解码" : "VideoToolbox"
        let width = values["dwidth"] as? Double ?? 0
        let height = values["dheight"] as? Double ?? 0
        if width > 0, height > 0, width < 100_000, height < 100_000 {
            size = CGSize(width: width, height: height)
        }
        owner.trackInfo = VideoTrackInfo(
            format: video.codec, rate: values["container-fps"] as? Double, audioTracks: audio)
        guard !loaded else { return }
        loaded = true
        owner.begin(duration: length)
        guard owner.mpv === self else { return }
        if let external { addSubtitle(external) }
        if owner.tracks.external != nil { set("sid", "no") }
        apply(owner.tuning.settings)
    }

    func set(_ property: String, _ value: String) { client.send(["set", property, value]) }

    // loadfile 的旧 time-pos、字幕刷新和异步定位信号可能交错。收到 SEEK 后的
    // PLAYBACK_RESTART 才算完成，期间连续定位只保留最新目标。
    func seek(_ time: Double, owner: MoviePlayback) {
        inFlight = time
        client.send(["seek", String(time), "absolute+exact"])
        deadline?.cancel()
        deadline = Task { [weak self, weak owner] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, let owner, owner.mpv === self else { return }
            self.completeSeek(owner, position: nil)
        }
    }

    private func completeSeek(_ movie: MoviePlayback, position: Double?) {
        guard let sent = inFlight else {
            if let position { movie.advance(position) }
            return
        }
        deadline?.cancel()
        deadline = nil
        inFlight = nil
        movie.seeking = false
        if let latest = movie.target, latest != sent {
            movie.requestSeek(latest)
        } else {
            movie.target = nil
            if let position { movie.advance(position) }
        }
    }

    func load(_ file: MediaFile) {
        external = file
        if loaded { addSubtitle(file) }
    }

    private func addSubtitle(_ file: MediaFile) {
        client.replaceSubtitle(file.url, access: file)
    }

    func tune(_ effects: MovieEffects) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(55))
            if !Task.isCancelled, self?.loaded == true { self?.apply(effects) }
        }
    }

    private func apply(_ effects: MovieEffects) {
        if effects.gains != applied.gains {
            client.send(["af", "set", effects.audioFilter])
        }
        if effects.color != applied.color {
            if accelerated {
                for control in MovieEffects.ColorControl.allCases {
                    set(control.option, String(Int(effects.color[control] ?? 0)))
                }
            } else {
                client.send(["vf", "set", effects.softwareFilter])
            }
        }
        applied = effects
    }

    func stop() {
        guard !closed else { return }
        closed = true
        pending?.cancel()
        deadline?.cancel()
        client.close(holding: external)
        external = nil
    }
}
