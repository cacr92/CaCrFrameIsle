import AVKit
import Testing

@testable import CaCrFrameIsle

// 数值使用秒和 MiB。用单行 JSON 传递，避免从本地化的附件文字反推计量单位。
func recordMetrics(_ name: String, _ measurements: [String: Double]) throws {
    let data = try JSONEncoder().encode(measurements)
    let json = try #require(String(data: data, encoding: .utf8))
    print("FrameIsleMetrics \(name) \(json)")
}

extension ViewerTests {
    // 同一段 3840×2160 / 30 fps 的 H.264 测试片，青色方块从左向右移动。
    @Test func measureUHD() async throws {
        let url = try filmURL("UHD", "mp4")
        let native = try await nativeMetrics(url)
        let compatible = try await mpvMetrics(url)
        Attachment.record(Data((native + "\n" + compatible).utf8), named: "DualPlayback4K.txt")
    }

    // 包含 Swift Testing 和系统框架的进程累计 CPU 时间与历史驻留峰值。
    // 在虚拟机里的两个内核顺序运行，峰值不能用于推算单个播放器的内存增量。
    private struct ProcessUsage {
        let cpu: Double
        let peakMiB: Double

        init() {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            let user = usage.ru_utime
            let system = usage.ru_stime
            cpu = Double(user.tv_sec + system.tv_sec) + Double(user.tv_usec + system.tv_usec) * 1.0e-6
            peakMiB = Double(usage.ru_maxrss) / 1_048_576
        }

        func report(
            _ engine: String, first: Duration, play: Duration, frames: Int, seek: Duration
        ) throws -> String {
            let current = ProcessUsage()
            try recordMetrics(
                engine,
                [
                    "first": first / .seconds(1), "play": play / .seconds(1), "frames": Double(frames),
                    "seek": seek / .seconds(1), "cpu": current.cpu - cpu, "peakMiB": current.peakMiB,
                ])
            return String(
                format: "本段测试宿主 CPU 时间 %.3f 秒，进程累计驻留峰值 %.1f MiB",
                current.cpu - cpu, current.peakMiB)
        }
    }

    private func nativeMetrics(_ url: URL) async throws -> String {
        let usage = ProcessUsage()
        let start = ContinuousClock.now
        let movie = MoviePlayback()
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        defer { movie.stop() }
        let player = try #require(movie.player)
        let item = try #require(player.currentItem)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        defer { item.remove(output) }
        try await waitForMovie { movie.ready }
        let ready = ContinuousClock.now
        var stamps = Set<Double>()
        var first: ContinuousClock.Instant?
        movie.play()
        while ContinuousClock.now < ready + .seconds(12) {
            let time = player.currentTime()
            if time.seconds >= 2 { break }
            if let stamp = videoTimestamp(output, at: time) {
                if first == nil { first = ContinuousClock.now }
                stamps.insert(stamp)
            }
            try await Task.sleep(for: .milliseconds(4))
        }
        movie.pause()
        let stopped = ContinuousClock.now
        let seen = try #require(first)
        try #require(stamps.count > 1 && player.currentTime().seconds >= 2)
        movie.seek(to: 3.5)
        try await waitForMovie {
            let time = player.currentTime()
            guard abs(time.seconds - 3.5) < 0.02, let stamp = videoTimestamp(output, at: time) else {
                return false
            }
            return abs(stamp - 3.5) < 0.04
        }
        let seek = stopped.duration(to: .now)
        let report = try usage.report(
            "avfoundation", first: start.duration(to: seen), play: ready.duration(to: stopped),
            frames: stamps.count, seek: seek)
        return """
            AVFoundation 3840×2160，首个原始帧 \(start.duration(to: seen))
            前两秒读到 \(stamps.count) 个独立时间戳，耗时 \(ready.duration(to: stopped))
            定位至 3.5 秒并读到目标帧 \(seek)
            \(report)
            """
    }

    private func videoTimestamp(_ output: AVPlayerItemVideoOutput, at time: CMTime) -> Double? {
        guard output.hasNewPixelBuffer(forItemTime: time) else { return nil }
        if #available(macOS 26.0, *) {
            let frame = output.pixelBufferAndDisplayTime(forItemTime: time)
            guard let image = frame.pixelBuffer, image.size.width == 3840, image.size.height == 2160 else {
                return nil
            }
            return frame.itemTimeForDisplay.seconds
        }
        var stamp = CMTime.invalid
        guard let image = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: &stamp),
            CVPixelBufferGetWidth(image) == 3840, CVPixelBufferGetHeight(image) == 2160
        else { return nil }
        return stamp.seconds
    }

    private func mpvMetrics(_ url: URL) async throws -> String {
        let usage = ProcessUsage()
        let start = ContinuousClock.now
        let movie = MoviePlayback()
        movie.tuning.preference = .mpv
        movie.prepare(AVURLAsset(url: url), source: MediaFile(url), folder: nil)
        defer { movie.stop() }
        let backend = try #require(movie.mpv)
        let client = backend.client
        client.resize(CGSize(width: 1920, height: 1080))
        try await waitForMovie { backend.loaded && hasTeal(client, at: 0.08) }
        let seen = ContinuousClock.now
        #expect(backend.size.width == 3840 && backend.size.height == 2160)
        let first = client.framesRendered
        movie.play()
        try await waitForMovie { movie.position >= 2 }
        movie.pause()
        let stopped = ContinuousClock.now
        let count = client.framesRendered - first
        try #require(count > 1)
        movie.seek(to: 3.5)
        try await waitForMovie { hasTeal(client, at: 0.62) }
        let seek = stopped.duration(to: .now)
        let report = try usage.report(
            "mpv", first: start.duration(to: seen), play: seen.duration(to: stopped), frames: Int(count),
            seek: seek)
        return """
            libmpv 3840×2160 → 1920×1080，\(backend.decoder)，GPU 渲染 \(backend.accelerated)
            首个渲染帧 \(start.duration(to: seen))，播放至 2 秒渲染 \(count) 帧，耗时 \(seen.duration(to: stopped))
            定位至 3.5 秒并验证色块位置 \(seek)
            \(report)
            """
    }

    private func hasTeal(_ client: FIPlayer, at fraction: Double) -> Bool {
        guard let image = client.renderedFrame(), CVPixelBufferLockBaseAddress(image, .readOnly) == 0 else {
            return false
        }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else {
            return false
        }
        let row = CVPixelBufferGetHeight(image) / 2
        let offset = Int(Double(CVPixelBufferGetWidth(image)) * fraction) * 4
        let pixel = bytes.advanced(by: row * CVPixelBufferGetBytesPerRow(image) + offset)
        return pixel[3] == 255 && pixel[0] > 130 && pixel[1] > 130 && pixel[2] < 145
    }
}

extension ViewerTests {
    // 普通套件只验一次实际路径。专项运行时由独立 xctestrun 指定工具，不把插桩时间算入基准。
    @Test func profileChapterPlayback() async throws {
        let mode = ProcessInfo.processInfo.environment["FRAMEISLE_PROFILE"]
        let tracing = ["time", "allocations", "leaks"].contains(mode ?? "")
        if let mode {
            let marker = "FrameIsleProfile \(mode) pid=\(getpid())\n"
            FileHandle.standardError.write(Data(marker.utf8))
        }
        let url = try filmURL("Tracks", "mp4")
        let library = try await MediaLibrary.read([url])
        let item = try #require(library.items.first)
        if tracing { try await Task.sleep(for: .seconds(5)) }
        let start = ContinuousClock.now
        var index = 0
        repeat {
            // 交替交换先后顺序，第一对仅预热。两种呈现方式走相同的探测、播放和解绑过程。
            let comparison = mode == "compare"
            let reference = comparison && [0, 3].contains(index % 4)
            weak var released: MoviePlayback?
            let usage = ProcessUsage()
            let elapsed: Double
            do {
                let movie = MoviePlayback()
                released = movie
                elapsed = try await chapterCycle(movie, item, reference: reference)
            }
            try await waitForMovie { released == nil }
            if mode != nil {
                let end = ProcessUsage()
                let label = reference ? "reference" : "current"
                try recordMetrics(
                    "\(label)-\(index)",
                    ["frame": elapsed, "cpu": end.cpu - usage.cpu, "peakMiB": end.peakMiB])
            }
            index += 1
        } while (mode == "compare" && index < 10) || (tracing && start.duration(to: .now) < .seconds(15))
        if let mode, mode == "allocations" || mode == "leaks" {
            // 在解绑和弱引用检查之后，留出系统工具读取同一测试进程的时间。
            FileHandle.standardError.write(Data("FrameIsleSnapshot \(mode) pid=\(getpid())\n".utf8))
            try await Task.sleep(for: .seconds(40))
        }
        if let mode { print("FrameIsleCompleted \(mode) cycles=\(index)") }
    }

    private func chapterCycle(_ movie: MoviePlayback, _ item: MediaItem, reference: Bool) async throws -> Double {
        let start = ContinuousClock.now
        var (input, _) = try await MovieSource.probe(
            item, source: MediaFile(item.url), checking: MediaFile.localSize)
        try #require(input.chapterLocales?.isEmpty == false)
        if reference { input.chapterLocales = nil }
        movie.prepare(input, version: nil, browser: nil)
        defer { movie.stop() }
        let player = try #require(movie.player)
        let current = try #require(player.currentItem)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        current.add(output)
        defer { current.remove(output) }
        var latency: Double?
        try await withHostedWindow(
            MovieStage(movie: movie, controls: nil, immersive: false), size: CGSize(width: 800, height: 500)
        ) { _, host in
            let surface = try await rendered(MovieSurface.CanvasView.self, in: host) { !$0.bounds.isEmpty }
            let layer = try #require(surface.layer as? AVPlayerLayer)
            if reference {
                _ = try await rendered(AVPlayerView.self, in: host) { $0.player === player }
                #expect(layer.player == nil)
            } else {
                #expect(layer.player === player && descendant(AVPlayerView.self, in: host) == nil)
            }
            try await waitForMovie { movie.ready && movie.tracks.chapters.count == 2 }
            movie.play()
            try await waitForMovie { output.hasNewPixelBuffer(forItemTime: player.currentTime()) }
            latency = start.duration(to: .now) / .seconds(1)
            try await waitForMovie { player.currentTime().seconds > 0.25 }
            movie.pause()
            movie.seek(to: 6)
            try await waitForMovie { !movie.seeking && abs(player.currentTime().seconds - 6) < 0.02 }
            movie.stop()
            #expect(layer.player == nil && player.currentItem == nil)
        }
        return try #require(latency)
    }
}
