import Foundation

struct MovieEffects: Equatable {
    enum ColorControl: String, CaseIterable {
        case brightness = "亮度"
        case contrast = "对比度"
        case saturation = "饱和度"
        case gamma = "伽马"
        case hue = "色相"

        var option: String {
            switch self {
            case .brightness: "brightness"
            case .contrast: "contrast"
            case .saturation: "saturation"
            case .gamma: "gamma"
            case .hue: "hue"
            }
        }
    }

    enum Preset: String, CaseIterable {
        case flat = "平直"
        case dialogue = "人声"
        case bass = "低音"
        case theater = "影院"
        var gains: [Double] {
            switch self {
            case .flat: Array(repeating: 0, count: 10)
            case .dialogue: [-5, -4, -3, -1, 1, 3, 4, 3, 0, -1]
            case .bass: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
            case .theater: [4, 3, 2, 0, -1, 1, 2, 3, 3, 2]
            }
        }
    }

    var color: [ColorControl: Double] = [:]
    var gains = Preset.flat.gains
    var active: Bool { color.values.contains { $0 != 0 } || gains.contains { $0 != 0 } }

    // IINA PlayerCore.setAudioEq(fromGains:) 的十段中心频率及带宽。零增益不占用滤波器。
    static let bands = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    var audioFilter: String {
        let filters = zip(Self.bands, gains).compactMap { frequency, gain -> String? in
            guard gain.isFinite, gain != 0 else { return nil }
            let width = Double(frequency) / 1.224744871
            return "equalizer=f=\(frequency):t=h:width=\(width):g=\(min(12, max(-12, gain)))"
        }
        return filters.isEmpty ? "" : "@frameisle:lavfi=[\(filters.joined(separator: ","))]"
    }

    // 软件渲染器不提供 GPU 调色控件。使用同一个 libavfilter 后端完成调色。
    var softwareFilter: String {
        guard color.values.contains(where: { $0 != 0 }) else { return "" }
        let light = (color[.brightness] ?? 0) / 100
        let contrast = 1 + (color[.contrast] ?? 0) / 100
        let saturation = 1 + (color[.saturation] ?? 0) / 100
        let gamma = pow(2, (color[.gamma] ?? 0) / 100)
        let hue = (color[.hue] ?? 0) * 1.8
        return "@frameisle:lavfi=[eq=brightness=\(light):contrast=\(contrast):saturation=\(saturation)"
            + ":gamma=\(gamma),hue=h=\(hue)]"
    }
}

@MainActor @Observable
final class MovieTuning {
    var preference = MovieEngine.automatic
    var settings = MovieEffects()
    var showing = false
    var message: String?
}
