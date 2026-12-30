import SwiftUI

struct MovieEngineMenu: View {
    let movie: MoviePlayback

    var body: some View {
        Divider()
        Menu("播放内核 · \(movie.engine.rawValue)") {
            Picker(
                "播放内核",
                selection: Binding(
                    get: { movie.tuning.preference }, set: movie.selectEngine
                )
            ) {
                ForEach(MovieEngine.allCases, id: \.self) { engine in
                    Text(engine.rawValue).tag(engine)
                        .disabled(engine == .native && movie.input?.native != true)
                }
            }
            .pickerStyle(.inline)
            if let backend = movie.mpv {
                Text("\(backend.decoder) · \(backend.accelerated ? "GPU 渲染" : "软件渲染")")
                if movie.tuning.settings.active || backend.external != nil {
                    Text("切回系统内核将重置调节并卸载特效字幕。")
                }
            }
        }
        Button("画面与音效…", systemImage: "slider.horizontal.3") { movie.tuning.showing = true }
        Button(movie.pip.active ? "退出画中画" : "进入画中画", systemImage: movie.pip.active ? "pip.exit" : "pip.enter") {
            movie.pip.toggle(movie)
        }
        .disabled(!movie.ready || !movie.pip.supported)
    }
}

/// 绑定在稳定的预览容器上，底下的画面更换内核时不销毁调节面板。
struct MovieStudioHost: ViewModifier {
    let movie: MoviePlayback

    func body(content: Content) -> some View {
        @Bindable var playback = movie
        @Bindable var tuning = movie.tuning
        content
            .sheet(isPresented: $playback.showingNavigation) { MovieNavigator(movie: movie) }
            .popover(isPresented: $tuning.showing, arrowEdge: .bottom) {
                MovieStudio(movie: movie)
            }
            .alert(
                "视频播放",
                isPresented: Binding(
                    get: { tuning.message != nil }, set: { if !$0 { tuning.message = nil } })
            ) {
                Button("好", role: .cancel) {}
            } message: {
                Text(tuning.message ?? "")
            }
    }
}

struct MovieStudio: View {
    let movie: MoviePlayback
    @State var audio = false

    private var settings: MovieEffects { movie.tuning.settings }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Label("画面与音效", systemImage: "slider.horizontal.3").font(.headline)
                Spacer()
                Button("重置", action: reset).controlSize(.small)
            }
            Picker("调节项目", selection: $audio) {
                Text("画面").tag(false)
                Text("均衡器").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if audio { equalizer } else { colors }
            Divider()
            HStack {
                Text(movie.engine.rawValue).fontWeight(.semibold)
                Spacer()
                Text(movie.mpv?.decoder ?? "调节后自动切换到 libmpv")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .padding(18)
        .frame(width: 344, height: 376)
        .tint(.mint)
        .background(Color(red: 0.095, green: 0.105, blue: 0.12))
        .environment(\.colorScheme, .dark)
    }

    private var colors: some View {
        VStack(spacing: 12) {
            ForEach(MovieEffects.ColorControl.allCases, id: \.self) { control in
                let amount = Binding<Double>(
                    get: { settings.color[control] ?? 0 },
                    set: { value in
                        var next = settings
                        next.color[control] = value
                        movie.adjust(next)
                    })
                HStack(spacing: 10) {
                    Text(control.rawValue).frame(width: 45, alignment: .leading)
                    Slider(value: amount, in: -100...100, step: 1)
                        .accessibilityLabel(control.rawValue)
                    number(amount.wrappedValue).frame(width: 34)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var equalizer: some View {
        VStack(spacing: 15) {
            HStack(spacing: 6) {
                ForEach(MovieEffects.Preset.allCases, id: \.self) { preset in
                    Button {
                        var next = settings
                        next.gains = preset.gains
                        movie.adjust(next)
                    } label: {
                        Text(preset.rawValue).frame(maxWidth: .infinity)
                            .foregroundStyle(preset.gains == settings.gains ? Color.mint : Color.primary)
                    }
                    .controlSize(.small)
                }
            }
            HStack(spacing: 3) {
                ForEach(MovieEffects.bands.indices, id: \.self) { index in
                    let frequency = MovieEffects.bands[index]
                    VStack(spacing: 6) {
                        number(settings.gains[index])
                        Slider(value: gain(index), in: -12...12, step: 1)
                            .frame(width: 114, height: 20)
                            .rotationEffect(.degrees(-90))
                            .frame(width: 22, height: 116)
                            .accessibilityLabel("\(frequency) 赫兹")
                            .accessibilityValue("\(Int(settings.gains[index])) 分贝")
                        Text(frequency < 1000 ? String(frequency) : "\(frequency / 1000)k")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .font(.caption.monospacedDigit())
        }
        .frame(maxHeight: .infinity)
    }

    private func number(_ value: Double) -> some View {
        Text(Int(value).formatted(.number.sign(strategy: .always(includingZero: false))))
            .monospacedDigit()
            .foregroundStyle(value == 0 ? Color.secondary : Color.mint)
    }

    private func gain(_ index: Int) -> Binding<Double> {
        Binding(
            get: { settings.gains[index] },
            set: { value in
                var next = settings
                next.gains[index] = value
                movie.adjust(next)
            })
    }

    private func reset() {
        var next = settings
        if audio { next.gains = MovieEffects.Preset.flat.gains } else { next.color = [:] }
        movie.adjust(next)
    }
}
