import SwiftUI

struct MediaInfoView: View {
    let item: MediaItem
    let details: MediaFile.Details?
    var trackInfo: VideoTrackInfo?
    var openCompanion: (() -> Void)?

    var body: some View {
        Form {
            Section("文件信息") {
                Text(item.name).font(.headline).textSelection(.enabled)
                if let type = details?.imageType {
                    LabeledContent("图像格式", value: type.preferredFilenameExtension?.uppercased() ?? type.identifier)
                } else if !item.url.pathExtension.isEmpty {
                    LabeledContent("扩展名", value: item.url.pathExtension.uppercased())
                }
                if let details {
                    LabeledContent("大小", value: details.size)
                    if let dimensions = details.dimensions { LabeledContent("尺寸", value: dimensions) }
                    if let depth = details.bitDepth { LabeledContent("每通道位深", value: "\(depth) 位") }
                    if let model = details.colorModel { LabeledContent("颜色模型", value: model) }
                    if let profile = details.profile { LabeledContent("色彩描述文件", value: profile) }
                    if let alpha = details.hasAlpha {
                        LabeledContent("Alpha 通道", value: alpha ? "有" : "无")
                    }
                    if let duration = details.time { LabeledContent("时长", value: duration) }
                    if let trackInfo, item.kind == .movie {
                        if !trackInfo.codecs.isEmpty {
                            LabeledContent("视频编码", value: trackInfo.codecs.joined(separator: "、"))
                        }
                        if let rate = trackInfo.nominalRate {
                            let value = rate.formatted(.number.precision(.fractionLength(0...3)))
                            LabeledContent("标称帧率", value: "\(value) fps")
                                .help("视频轨标称值，逐场存储的视频可能报告场率。")
                        }
                    }
                    if let modified = details.modified {
                        LabeledContent("修改时间", value: modified.formatted(date: .numeric, time: .shortened))
                    }
                }
                if let companion = item.companion, let openCompanion {
                    Button(
                        "查看对应 \(companion.format.rawValue)", systemImage: "rectangle.on.rectangle",
                        action: openCompanion
                    )
                    .help(companion.url.lastPathComponent)
                    .accessibilityIdentifier("openCompanion")
                }
                Button("在访达中显示", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                }
                .accessibilityIdentifier("revealFile")
            }
            if let details, item.kind == .photo, details.hasCaptureInfo {
                Section("拍摄信息") {
                    if let captured = details.captured { LabeledContent("时间", value: captured) }
                    if let camera = details.camera { LabeledContent("相机", value: camera) }
                    if let lens = details.lens { LabeledContent("镜头", value: lens) }
                    if let iso = details.iso { LabeledContent("ISO", value: String(iso)) }
                    if let aperture = details.aperture { LabeledContent("光圈", value: "ƒ/\(aperture.formatted())") }
                    if let focalLength = details.focalLength {
                        LabeledContent("焦距", value: "\(focalLength.formatted()) mm")
                    }
                    if let equivalent = details.equivalentFocalLength {
                        LabeledContent("35 mm 等效焦距", value: "\(equivalent) mm")
                    }
                    if let bias = details.exposureBiasText {
                        LabeledContent("曝光补偿", value: bias)
                    }
                    if let value = details.exposureText {
                        LabeledContent("曝光", value: value)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
